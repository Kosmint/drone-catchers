--!strict
-- PurchaseFxController (Stage 5, #193): pooled world & UI purchase/sale feedback.
--   * BaseEvents.UpgradeBought(category, id, newLevel):
--       gold coin sparkles + soft flash on the station terminal's Screen + "LEVEL UP!" / "+1"
--       BillboardGui pop above the terminal (~1 s) + AudioController.play("Click").
--   * BaseEvents.CreaturesSold(count, coins):
--       8-16 curved UI coins flying from screen centre to the HUD credits panel (top-right),
--       credits panel pulse + gold glow, and floating "+1.2K" text (NumberFormat.short).
-- All world rigs, SurfaceGuis, coin icons and floating labels are pooled and reused so rapid
-- purchases never leak instances. No camera shake; audio respects settings via AudioController.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Base = require(Shared.Config.Base)
local NumberFormat = require(Shared.Util.NumberFormat)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local PlotLocator = require(Controllers.PlotLocator)
local ModalState = require(Controllers.ModalState)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local PurchaseFxController = {}

local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BOLD = Enum.Font.GothamBold

-- Palette matching Mission Control HUD + warm gold coin accents
local C = {
	panel = Color3.fromRGB(11, 18, 32),
	goldBright = Color3.fromRGB(255, 240, 150),
	gold = Color3.fromRGB(255, 204, 72),
	goldDeep = Color3.fromRGB(232, 146, 26),
	goldRim = Color3.fromRGB(156, 86, 12),
	cyan = Color3.fromRGB(57, 213, 255),
	white = Color3.fromRGB(245, 250, 255),
}

local WORLD_POOL_SIZE = 6
local SCREEN_FLASH_POOL_SIZE = 4
local COIN_POOL_SIZE = 32
local TEXT_POP_POOL_SIZE = 6

local WORLD_POP_DURATION = 0.95
local WORLD_LIGHT_DURATION = 0.38
local SCREEN_FLASH_DURATION = 0.42
local COIN_BASE_SIZE = 28
local COIN_STAGGER_SPAN = 0.22
local COIN_MIN_DURATION = 0.54
local COIN_MAX_DURATION = 0.68
local TEXT_POP_DURATION = 0.95
local WALLET_PULSE_DURATION = 0.20
local WALLET_GLOW_DURATION = 0.26

-- Map Config/Base upgrade category -> station id (drone -> Hangar, rocket -> Workshop, base -> Storage)
local stationByCategory: { [string]: string } = {}
for _, stationDef in Base.stations do
	if stationDef.upgrades then
		stationByCategory[stationDef.upgrades] = stationDef.id
	end
end

type WorldSlot = {
	part: Part,
	coinEmitter: ParticleEmitter,
	sparkleEmitter: ParticleEmitter,
	light: PointLight,
	billboard: BillboardGui,
	billboardScale: UIScale,
	titleLabel: TextLabel,
	subLabel: TextLabel,
	active: boolean,
	elapsed: number,
	startedAt: number,
	startOffsetY: number,
	riseStuds: number,
}

type ScreenFlashSlot = {
	gui: SurfaceGui,
	overlay: Frame,
	active: boolean,
	elapsed: number,
	startedAt: number,
	targetPart: BasePart?,
}

type CoinSlot = {
	frame: Frame,
	scale: UIScale,
	active: boolean,
	elapsed: number,
	delay: number,
	duration: number,
	startedAt: number,
	p0: Vector2,
	p1: Vector2,
	p2: Vector2,
	baseScale: number,
	rot0: number,
	rotSpeed: number,
	onArrivePulse: boolean,
	onArriveSound: boolean,
	targetWidget: GuiObject?,
}

type TextPopSlot = {
	frame: Frame,
	scale: UIScale,
	label: TextLabel,
	active: boolean,
	elapsed: number,
	startedAt: number,
	startPos: Vector2,
	risePx: number,
	baseScale: number,
}

local rng = Random.new()

local worldFolder: Folder? = nil
local worldSlots: { WorldSlot } = {}
local screenFlashSlots: { ScreenFlashSlot } = {}

local fxGui: ScreenGui? = nil
local coinSlots: { CoinSlot } = {}
local textPopSlots: { TextPopSlot } = {}
local walletGlowFrame: Frame? = nil
local walletGlowStroke: UIStroke? = nil

local walletPulseTarget: GuiObject? = nil
local walletPulseScale: UIScale? = nil
local walletPulseRest = 1
local walletPulseElapsed = 0
local walletPulseActive = false

local walletGlowTarget: GuiObject? = nil
local walletGlowElapsed = 0
local walletGlowActive = false

local heartbeatConn: RBXScriptConnection? = nil
local started = false

----------------------------------------------------------------------------
-- Math & screen helpers
----------------------------------------------------------------------------
local function easeOutBack(t: number): number
	local c1 = 1.70158
	local c3 = c1 + 1
	local inv = t - 1
	return 1 + c3 * inv * inv * inv + c1 * inv * inv
end

local function computeScreenScale(): number
	local cam = workspace.CurrentCamera
	if not cam then
		return 1
	end
	local vp = cam.ViewportSize
	return math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.65, 1.25)
end

local function coinsForAmount(coins: number): number
	local clamped = math.max(10, coins)
	return math.clamp(math.floor(6 + math.log10(clamped) * 2.2 + 0.5), 8, 16)
end

----------------------------------------------------------------------------
-- Station & HUD lookup (runtime, no edits to other controllers)
----------------------------------------------------------------------------
-- the player's own plot (PlotLocator)
local function stationContainer(): Instance?
	return PlotLocator.root()
end

local function findStationModel(stationId: string): Instance?
	local container = stationContainer()
	if not container then
		return nil
	end
	local direct = container:FindFirstChild(stationId)
	if direct and (direct:IsA("Model") or direct:IsA("BasePart")) then
		return direct
	end
	for _, desc in container:GetDescendants() do
		if desc.Name == stationId and (desc:IsA("Model") or desc:IsA("BasePart")) then
			return desc
		end
	end
	return nil
end

local function findPartByName(root: Instance, partName: string): BasePart?
	local direct = root:FindFirstChild(partName)
	if direct and direct:IsA("BasePart") then
		return direct
	end
	local found = root:FindFirstChild(partName, true)
	if found and found:IsA("BasePart") then
		return found
	end
	return nil
end

local function stationCenter(station: Instance, fallback: Vector3): Vector3
	if station:IsA("Model") then
		local cf = station:GetBoundingBox()
		return cf.Position
	elseif station:IsA("BasePart") then
		return station.Position
	end
	return fallback
end

local function chooseScreenFace(part: BasePart, station: Instance): Enum.NormalId
	local existingGui = part:FindFirstChild("AmbienceScreenGui")
	if existingGui and existingGui:IsA("SurfaceGui") then
		return existingGui.Face
	end
	local anyGui = part:FindFirstChildOfClass("SurfaceGui")
	if anyGui then
		return anyGui.Face
	end

	local sz = part.Size
	local cf = part.CFrame
	if sz.Y < sz.X and sz.Y < sz.Z then
		return if cf.UpVector.Y >= 0 then Enum.NormalId.Top else Enum.NormalId.Bottom
	end

	local faceA: Enum.NormalId
	local normalA: Vector3
	local faceB: Enum.NormalId
	local normalB: Vector3
	if sz.X < sz.Z then
		faceA, normalA = Enum.NormalId.Right, cf.RightVector
		faceB, normalB = Enum.NormalId.Left, -cf.RightVector
	else
		faceA, normalA = Enum.NormalId.Front, cf.LookVector
		faceB, normalB = Enum.NormalId.Back, -cf.LookVector
	end

	local outward = part.Position - stationCenter(station, part.Position)
	if outward.Magnitude > 0.15 then
		return if outward:Dot(normalA) >= outward:Dot(normalB) then faceA else faceB
	end
	return faceA
end

local function isVisibleOnScreen(obj: GuiObject): boolean
	local cur: Instance? = obj
	while cur do
		if cur:IsA("GuiObject") then
			if not cur.Visible then
				return false
			end
		elseif cur:IsA("LayerCollector") then
			return cur.Enabled
		end
		cur = cur.Parent
	end
	return false
end

local function findCreditsPanel(): GuiObject?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local hud = pg:FindFirstChild("HUD")
	if not hud then
		return nil
	end
	local base = hud:FindFirstChild("Base")
	if base then
		local wallet = base:FindFirstChild("Wallet")
		if wallet and wallet:IsA("GuiObject") and isVisibleOnScreen(wallet) then
			return wallet
		end
	end
	local fallback = hud:FindFirstChild("Wallet", true)
	if fallback and fallback:IsA("GuiObject") and isVisibleOnScreen(fallback) then
		return fallback
	end
	return nil
end

----------------------------------------------------------------------------
-- Pooled world FX (coin sparkles + light pulse + "LEVEL UP!" BillboardGui)
----------------------------------------------------------------------------
local function ensureWorldFolder(): Folder
	local existing = worldFolder
	if existing and existing.Parent then
		return existing
	end
	table.clear(worldSlots)
	local f = Instance.new("Folder")
	f.Name = "PurchaseFxPool"
	f.Parent = workspace
	worldFolder = f
	return f
end

local function createWorldSlot(index: number): WorldSlot
	local p = Instance.new("Part")
	p.Name = "PurchaseFxSlot" .. tostring(index)
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = Vector3.new(0.2, 0.2, 0.2)
	p.Parent = ensureWorldFolder()

	local att = Instance.new("Attachment")
	att.Name = "BurstOrigin"
	att.Parent = p

	local coinEmitter = Instance.new("ParticleEmitter")
	coinEmitter.Name = "GoldCoins"
	coinEmitter.Texture = SPARK_TEX
	coinEmitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, C.goldBright),
		ColorSequenceKeypoint.new(0.45, C.gold),
		ColorSequenceKeypoint.new(1, C.goldDeep),
	})
	coinEmitter.EmissionDirection = Enum.NormalId.Top
	coinEmitter.SpreadAngle = Vector2.new(44, 44)
	coinEmitter.Speed = NumberRange.new(10, 17)
	coinEmitter.Acceleration = Vector3.new(0, -24, 0)
	coinEmitter.Drag = 1.8
	coinEmitter.Lifetime = NumberRange.new(0.55, 0.9)
	coinEmitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(0.35, 0.72),
		NumberSequenceKeypoint.new(1, 0),
	})
	coinEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.72, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	coinEmitter.Rotation = NumberRange.new(0, 360)
	coinEmitter.RotSpeed = NumberRange.new(-220, 220)
	coinEmitter.LightEmission = 0.85
	coinEmitter.Enabled = false
	coinEmitter.Rate = 0
	coinEmitter.Parent = att

	local sparkleEmitter = Instance.new("ParticleEmitter")
	sparkleEmitter.Name = "GoldSparkles"
	sparkleEmitter.Texture = SPARK_TEX
	sparkleEmitter.Color = ColorSequence.new(C.white, C.goldBright)
	sparkleEmitter.EmissionDirection = Enum.NormalId.Top
	sparkleEmitter.SpreadAngle = Vector2.new(60, 60)
	sparkleEmitter.Speed = NumberRange.new(4, 10)
	sparkleEmitter.Acceleration = Vector3.new(0, 3.5, 0)
	sparkleEmitter.Drag = 2.4
	sparkleEmitter.Lifetime = NumberRange.new(0.38, 0.7)
	sparkleEmitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 0),
	})
	sparkleEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.6, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparkleEmitter.LightEmission = 1
	sparkleEmitter.Enabled = false
	sparkleEmitter.Rate = 0
	sparkleEmitter.Parent = att

	local light = Instance.new("PointLight")
	light.Name = "BurstGlow"
	light.Color = C.gold
	light.Range = 11
	light.Brightness = 0
	light.Shadows = false
	light.Enabled = false
	light.Parent = p

	local bb = Instance.new("BillboardGui")
	bb.Name = "LevelUpPop"
	bb.Adornee = p
	bb.Size = UDim2.fromOffset(180, 58)
	bb.StudsOffsetWorldSpace = Vector3.new(0, 1.4, 0)
	bb.MaxDistance = 85
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.ResetOnSpawn = false
	bb.Enabled = false
	bb.Parent = p

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.fromScale(1, 1)
	holder.BackgroundTransparency = 1
	holder.BorderSizePixel = 0
	holder.Parent = bb

	local bbScale = Instance.new("UIScale")
	bbScale.Scale = 1
	bbScale.Parent = holder

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, 0, 0, 30)
	title.Position = UDim2.fromOffset(0, 0)
	title.Font = FONT_HEAVY
	title.Text = "LEVEL UP!"
	title.TextSize = 24
	title.TextColor3 = C.goldBright
	title.TextStrokeColor3 = C.panel
	title.TextStrokeTransparency = 0.18
	title.Parent = holder

	local sub = Instance.new("TextLabel")
	sub.Name = "Sub"
	sub.BackgroundTransparency = 1
	sub.Size = UDim2.new(1, 0, 0, 22)
	sub.Position = UDim2.fromOffset(0, 30)
	sub.Font = FONT_BOLD
	sub.Text = "+1"
	sub.TextSize = 17
	sub.TextColor3 = C.cyan
	sub.TextStrokeColor3 = C.panel
	sub.TextStrokeTransparency = 0.22
	sub.Parent = holder

	return {
		part = p,
		coinEmitter = coinEmitter,
		sparkleEmitter = sparkleEmitter,
		light = light,
		billboard = bb,
		billboardScale = bbScale,
		titleLabel = title,
		subLabel = sub,
		active = false,
		elapsed = 0,
		startedAt = 0,
		startOffsetY = 1.2,
		riseStuds = 2.0,
	}
end

local function acquireWorldSlot(): WorldSlot
	local oldest: WorldSlot? = nil
	for _, slot in worldSlots do
		if not slot.active then
			return slot
		end
		if not oldest or slot.startedAt < oldest.startedAt then
			oldest = slot
		end
	end
	if #worldSlots < WORLD_POOL_SIZE then
		local created = createWorldSlot(#worldSlots + 1)
		table.insert(worldSlots, created)
		return created
	end
	return oldest :: WorldSlot
end

----------------------------------------------------------------------------
-- Pooled terminal Screen flash (SurfaceGui under PlayerGui, ResetOnSpawn=false)
----------------------------------------------------------------------------
local function createScreenFlashSlot(index: number, pg: PlayerGui): ScreenFlashSlot
	local sg = Instance.new("SurfaceGui")
	sg.Name = "PurchaseFxScreenFlash" .. tostring(index)
	sg.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	sg.CanvasSize = Vector2.new(160, 100)
	sg.LightInfluence = 0
	sg.Brightness = 1.6
	sg.ZOffset = 0.04
	sg.ClipsDescendants = true
	sg.ResetOnSpawn = false
	sg.Enabled = false
	sg.Parent = pg

	local overlay = Instance.new("Frame")
	overlay.Name = "Flash"
	overlay.Size = UDim2.fromScale(1, 1)
	overlay.BackgroundColor3 = C.goldBright
	overlay.BackgroundTransparency = 1
	overlay.BorderSizePixel = 0
	overlay.Parent = sg

	local grad = Instance.new("UIGradient")
	grad.Rotation = 90
	grad.Color = ColorSequence.new(C.goldBright, C.cyan)
	grad.Parent = overlay

	return {
		gui = sg,
		overlay = overlay,
		active = false,
		elapsed = 0,
		startedAt = 0,
		targetPart = nil,
	}
end

local function acquireScreenFlashSlot(screenPart: BasePart): ScreenFlashSlot?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	for i = #screenFlashSlots, 1, -1 do
		if not screenFlashSlots[i].gui.Parent then
			table.remove(screenFlashSlots, i)
		end
	end
	-- Reuse the slot already flashing this exact Screen to avoid stacking overlays
	for _, slot in screenFlashSlots do
		if slot.targetPart == screenPart then
			return slot
		end
	end
	local oldest: ScreenFlashSlot? = nil
	for _, slot in screenFlashSlots do
		if not slot.active then
			return slot
		end
		if not oldest or slot.startedAt < oldest.startedAt then
			oldest = slot
		end
	end
	if #screenFlashSlots < SCREEN_FLASH_POOL_SIZE then
		local created = createScreenFlashSlot(#screenFlashSlots + 1, pg)
		table.insert(screenFlashSlots, created)
		return created
	end
	return oldest
end

----------------------------------------------------------------------------
-- Pooled ScreenGui (UI coins, floating "+1.2K" text, wallet glow overlay)
----------------------------------------------------------------------------
local function ensureFxGui(): ScreenGui?
	local existing = fxGui
	if existing and existing.Parent then
		return existing
	end
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local sg = Instance.new("ScreenGui")
	sg.Name = "PurchaseFxUI"
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.DisplayOrder = UiLayers.Popup
	sg.Parent = pg
	fxGui = sg

	-- Clear old pool entries if the ScreenGui had to be recreated
	table.clear(coinSlots)
	table.clear(textPopSlots)
	walletGlowActive = false
	walletGlowTarget = nil

	-- Soft gold glow overlay that hugs HUD.Base.Wallet when coins arrive
	local glow = Instance.new("Frame")
	glow.Name = "WalletGlow"
	glow.AnchorPoint = Vector2.new(0.5, 0.5)
	glow.Size = UDim2.fromOffset(272, 88)
	glow.BackgroundColor3 = C.gold
	glow.BackgroundTransparency = 1
	glow.BorderSizePixel = 0
	glow.Visible = false
	glow.ZIndex = 4
	glow.Parent = sg

	local glowCorner = Instance.new("UICorner")
	glowCorner.CornerRadius = UDim.new(0, 8)
	glowCorner.Parent = glow

	local glowStroke = Instance.new("UIStroke")
	glowStroke.Color = C.goldBright
	glowStroke.Thickness = 2.2
	glowStroke.Transparency = 1
	glowStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	glowStroke.Parent = glow

	walletGlowFrame = glow
	walletGlowStroke = glowStroke

	return sg
end

local function createCoinSlot(index: number, parent: ScreenGui): CoinSlot
	local frame = Instance.new("Frame")
	frame.Name = "Coin" .. tostring(index)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Size = UDim2.fromOffset(COIN_BASE_SIZE, COIN_BASE_SIZE)
	frame.BackgroundColor3 = C.gold
	frame.BorderSizePixel = 0
	frame.Visible = false
	frame.ZIndex = 6
	frame.Parent = parent

	local coinCorner = Instance.new("UICorner")
	coinCorner.CornerRadius = UDim.new(1, 0)
	coinCorner.Parent = frame

	local coinGrad = Instance.new("UIGradient")
	coinGrad.Rotation = 45
	coinGrad.Color = ColorSequence.new(C.goldBright, C.goldDeep)
	coinGrad.Parent = frame

	local coinStroke = Instance.new("UIStroke")
	coinStroke.Color = C.goldRim
	coinStroke.Thickness = 2
	coinStroke.Transparency = 0.1
	coinStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	coinStroke.Parent = frame

	local innerRing = Instance.new("Frame")
	innerRing.Name = "Ring"
	innerRing.AnchorPoint = Vector2.new(0.5, 0.5)
	innerRing.Position = UDim2.fromScale(0.5, 0.5)
	innerRing.Size = UDim2.fromScale(0.7, 0.7)
	innerRing.BackgroundTransparency = 1
	innerRing.BorderSizePixel = 0
	innerRing.ZIndex = 7
	innerRing.Parent = frame

	local ringCorner = Instance.new("UICorner")
	ringCorner.CornerRadius = UDim.new(1, 0)
	ringCorner.Parent = innerRing

	local ringStroke = Instance.new("UIStroke")
	ringStroke.Color = C.goldBright
	ringStroke.Thickness = 1.2
	ringStroke.Transparency = 0.35
	ringStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	ringStroke.Parent = innerRing

	local shine = Instance.new("Frame")
	shine.Name = "Shine"
	shine.AnchorPoint = Vector2.new(0.5, 0.5)
	shine.Position = UDim2.fromScale(0.32, 0.28)
	shine.Size = UDim2.fromScale(0.24, 0.24)
	shine.BackgroundColor3 = C.white
	shine.BackgroundTransparency = 0.28
	shine.BorderSizePixel = 0
	shine.ZIndex = 8
	shine.Parent = frame

	local shineCorner = Instance.new("UICorner")
	shineCorner.CornerRadius = UDim.new(1, 0)
	shineCorner.Parent = shine

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = 1
	uiScale.Parent = frame

	return {
		frame = frame,
		scale = uiScale,
		active = false,
		elapsed = 0,
		delay = 0,
		duration = COIN_MIN_DURATION,
		startedAt = 0,
		p0 = Vector2.zero,
		p1 = Vector2.zero,
		p2 = Vector2.zero,
		baseScale = 1,
		rot0 = 0,
		rotSpeed = 0,
		onArrivePulse = false,
		onArriveSound = false,
		targetWidget = nil,
	}
end

local function acquireCoinSlot(parent: ScreenGui): CoinSlot
	local oldest: CoinSlot? = nil
	for _, slot in coinSlots do
		if not slot.active then
			return slot
		end
		if not oldest or slot.startedAt < oldest.startedAt then
			oldest = slot
		end
	end
	if #coinSlots < COIN_POOL_SIZE then
		local created = createCoinSlot(#coinSlots + 1, parent)
		table.insert(coinSlots, created)
		return created
	end
	return oldest :: CoinSlot
end

local function createTextPopSlot(index: number, parent: ScreenGui): TextPopSlot
	local frame = Instance.new("Frame")
	frame.Name = "SalePop" .. tostring(index)
	frame.AnchorPoint = Vector2.new(0.5, 0.5)
	frame.Size = UDim2.fromOffset(0, 0)
	frame.AutomaticSize = Enum.AutomaticSize.XY
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Visible = false
	frame.ZIndex = 10
	frame.Parent = parent

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = 1
	uiScale.Parent = frame

	local lbl = Instance.new("TextLabel")
	lbl.Name = "Amount"
	lbl.BackgroundTransparency = 1
	lbl.Size = UDim2.fromOffset(0, 0)
	lbl.AutomaticSize = Enum.AutomaticSize.XY
	lbl.Font = FONT_HEAVY
	lbl.Text = "+0"
	lbl.TextSize = 32
	lbl.TextColor3 = C.goldBright
	lbl.TextStrokeColor3 = C.panel
	lbl.TextStrokeTransparency = 0.16
	lbl.ZIndex = 11
	lbl.Parent = frame

	return {
		frame = frame,
		scale = uiScale,
		label = lbl,
		active = false,
		elapsed = 0,
		startedAt = 0,
		startPos = Vector2.zero,
		risePx = 64,
		baseScale = 1,
	}
end

local function acquireTextPopSlot(parent: ScreenGui): TextPopSlot
	local oldest: TextPopSlot? = nil
	for _, slot in textPopSlots do
		if not slot.active then
			return slot
		end
		if not oldest or slot.startedAt < oldest.startedAt then
			oldest = slot
		end
	end
	if #textPopSlots < TEXT_POP_POOL_SIZE then
		local created = createTextPopSlot(#textPopSlots + 1, parent)
		table.insert(textPopSlots, created)
		return created
	end
	return oldest :: TextPopSlot
end

----------------------------------------------------------------------------
-- Animation loop (runs only while at least one effect is active)
----------------------------------------------------------------------------
local function triggerWalletPulse(wallet: GuiObject)
	-- a wallet hidden since the coins took off (Launch Console / Observatory opened, #443): no glow
	if not wallet.Parent or not isVisibleOnScreen(wallet) then
		return
	end
	local resolvedScale: UIScale
	local existingNamed = wallet:FindFirstChild("PurchaseFxPulse")
	if existingNamed and existingNamed:IsA("UIScale") then
		resolvedScale = existingNamed
	else
		local existingAny = wallet:FindFirstChildOfClass("UIScale")
		if existingAny then
			resolvedScale = existingAny
		else
			local created = Instance.new("UIScale")
			created.Name = "PurchaseFxPulse"
			created.Scale = 1
			created.Parent = wallet
			resolvedScale = created
		end
	end

	if walletPulseActive and walletPulseScale and walletPulseScale ~= resolvedScale then
		if walletPulseScale.Parent then
			walletPulseScale.Scale = walletPulseRest
		end
		walletPulseActive = false
	end

	if not walletPulseActive or walletPulseTarget ~= wallet then
		walletPulseTarget = wallet
		walletPulseScale = resolvedScale
		walletPulseRest = resolvedScale.Scale
	end
	walletPulseElapsed = 0
	walletPulseActive = true

	local sg = fxGui
	local glow = walletGlowFrame
	local glowStroke = walletGlowStroke
	-- the glow lives in the Popup layer, above station panels: while a window covers the base
	-- (Market after a sale) it would draw over the panel's X button (#751), so skip it then
	if sg and sg.Parent and glow and glowStroke and not ModalState.isCovered() then
		local sz = wallet.AbsoluteSize
		if sz.X > 0 and sz.Y > 0 then
			local center = wallet.AbsolutePosition + sz * 0.5 - sg.AbsolutePosition
			glow.Position = UDim2.fromOffset(center.X, center.Y)
			glow.Size = UDim2.fromOffset(sz.X, sz.Y)
			glow.BackgroundTransparency = 0.72
			glowStroke.Transparency = 0.1
			glow.Visible = true
			walletGlowTarget = wallet
			walletGlowElapsed = 0
			walletGlowActive = true
		end
	end
end

local function step(dt: number)
	local anyActive = false
	local sg = fxGui

	-- 1. World upgrade bursts + "LEVEL UP!" BillboardGuis
	for _, slot in worldSlots do
		if slot.active then
			slot.elapsed += dt
			if not slot.part.Parent then
				slot.active = false
				continue
			end
			if slot.elapsed < WORLD_LIGHT_DURATION then
				local lt = math.clamp(slot.elapsed / WORLD_LIGHT_DURATION, 0, 1)
				slot.light.Brightness = 1.8 * (1 - lt) * (1 - lt)
			elseif slot.light.Enabled then
				slot.light.Brightness = 0
				slot.light.Enabled = false
			end

			if slot.elapsed >= WORLD_POP_DURATION then
				slot.billboard.Enabled = false
				slot.light.Brightness = 0
				slot.light.Enabled = false
				slot.active = false
			else
				anyActive = true
				local t = math.clamp(slot.elapsed / WORLD_POP_DURATION, 0, 1)
				local easeOut = 1 - (1 - t) * (1 - t)
				slot.billboard.StudsOffsetWorldSpace = Vector3.new(0, slot.startOffsetY + slot.riseStuds * easeOut, 0)
				if t < 0.22 then
					slot.billboardScale.Scale = 0.55 + 0.45 * easeOutBack(t / 0.22)
				else
					slot.billboardScale.Scale = 1
				end
				if t > 0.58 then
					local ft = math.clamp((t - 0.58) / 0.42, 0, 1)
					local alpha = ft * ft
					slot.titleLabel.TextTransparency = alpha
					slot.titleLabel.TextStrokeTransparency = 0.18 + 0.82 * alpha
					slot.subLabel.TextTransparency = alpha
					slot.subLabel.TextStrokeTransparency = 0.22 + 0.78 * alpha
				end
			end
		end
	end

	-- 2. Terminal Screen soft flashes
	for _, slot in screenFlashSlots do
		if slot.active then
			slot.elapsed += dt
			local target = slot.targetPart
			if not target or not target.Parent or slot.elapsed >= SCREEN_FLASH_DURATION then
				slot.gui.Enabled = false
				local sgAny: any = slot.gui
				sgAny.Adornee = nil
				slot.overlay.BackgroundTransparency = 1
				slot.targetPart = nil
				slot.active = false
			else
				anyActive = true
				local t = math.clamp(slot.elapsed / SCREEN_FLASH_DURATION, 0, 1)
				local fade = 1 - (1 - t) * (1 - t)
				slot.overlay.BackgroundTransparency = 0.22 + 0.78 * fade
			end
		end
	end

	-- 3. Curved UI coin flights
	for _, slot in coinSlots do
		if slot.active then
			slot.elapsed += dt
			if slot.elapsed < slot.delay then
				anyActive = true
			else
				local localT = slot.elapsed - slot.delay
				if localT >= slot.duration then
					slot.frame.Visible = false
					slot.active = false
					local target = slot.targetWidget
					slot.targetWidget = nil
					if slot.onArrivePulse and target and target.Parent then
						triggerWalletPulse(target)
						anyActive = true
					end
					if slot.onArriveSound then
						AudioController.play("Click", { pitch = 1.25, volume = 0.8 })
					end
				else
					anyActive = true
					if not slot.frame.Visible then
						slot.frame.Visible = true
					end
					local target = slot.targetWidget
					if target and target.Parent and sg and sg.Parent then
						local sz = target.AbsoluteSize
						if sz.X > 0 and sz.Y > 0 then
							slot.p2 = target.AbsolutePosition + sz * 0.5 - sg.AbsolutePosition
						end
					end

					local u = math.clamp(localT / slot.duration, 0, 1)
					local e = 0.22 * u + 0.78 * u * u
					local inv = 1 - e
					local pos = slot.p0 * (inv * inv) + slot.p1 * (2 * inv * e) + slot.p2 * (e * e)
					slot.frame.Position = UDim2.fromOffset(pos.X, pos.Y)
					slot.frame.Rotation = slot.rot0 + slot.rotSpeed * localT

					local sMult = 1
					if u < 0.18 then
						sMult = 0.35 + 0.65 * easeOutBack(u / 0.18)
					elseif u > 0.84 then
						sMult = 1 - 0.35 * ((u - 0.84) / 0.16)
					end
					slot.scale.Scale = slot.baseScale * sMult
				end
			end
		end
	end

	-- 4. Floating "+1.2K" text pops
	for _, slot in textPopSlots do
		if slot.active then
			slot.elapsed += dt
			if slot.elapsed >= TEXT_POP_DURATION then
				slot.frame.Visible = false
				slot.active = false
			else
				anyActive = true
				local t = math.clamp(slot.elapsed / TEXT_POP_DURATION, 0, 1)
				local easeOut = 1 - (1 - t) * (1 - t)
				slot.frame.Position = UDim2.fromOffset(slot.startPos.X, slot.startPos.Y - slot.risePx * easeOut)
				if t < 0.2 then
					slot.scale.Scale = slot.baseScale * (0.55 + 0.45 * easeOutBack(t / 0.2))
				else
					slot.scale.Scale = slot.baseScale
				end
				if t > 0.58 then
					local ft = math.clamp((t - 0.58) / 0.42, 0, 1)
					local alpha = ft * ft
					slot.label.TextTransparency = alpha
					slot.label.TextStrokeTransparency = 0.16 + 0.84 * alpha
				end
			end
		end
	end

	-- 5. HUD credits panel pulse
	if walletPulseActive then
		walletPulseElapsed += dt
		local scale = walletPulseScale
		if not scale or not scale.Parent or walletPulseElapsed >= WALLET_PULSE_DURATION then
			if scale and scale.Parent then
				scale.Scale = walletPulseRest
			end
			walletPulseActive = false
			walletPulseTarget = nil
		else
			anyActive = true
			local t = math.clamp(walletPulseElapsed / WALLET_PULSE_DURATION, 0, 1)
			local bump = math.sin(t * math.pi) * (1 - 0.2 * t)
			scale.Scale = walletPulseRest * (1 + 0.095 * bump)
		end
	end

	-- 6. HUD credits panel soft gold border glow
	if walletGlowActive then
		walletGlowElapsed += dt
		local glow = walletGlowFrame
		local glowStroke = walletGlowStroke
		if not glow or not glow.Parent or not glowStroke or walletGlowElapsed >= WALLET_GLOW_DURATION then
			if glow and glow.Parent then
				glow.Visible = false
			end
			walletGlowActive = false
			walletGlowTarget = nil
		else
			anyActive = true
			local target = walletGlowTarget
			if target and target.Parent and sg and sg.Parent then
				local sz = target.AbsoluteSize
				if sz.X > 0 and sz.Y > 0 then
					local center = target.AbsolutePosition + sz * 0.5 - sg.AbsolutePosition
					glow.Position = UDim2.fromOffset(center.X, center.Y)
					glow.Size = UDim2.fromOffset(sz.X, sz.Y)
				end
			end
			local t = math.clamp(walletGlowElapsed / WALLET_GLOW_DURATION, 0, 1)
			local fade = 1 - (1 - t) * (1 - t)
			glow.BackgroundTransparency = 0.72 + 0.28 * fade
			glowStroke.Transparency = 0.1 + 0.9 * fade
		end
	end

	if not anyActive and heartbeatConn then
		heartbeatConn:Disconnect()
		heartbeatConn = nil
	end
end

local function ensureLoop()
	if not heartbeatConn then
		heartbeatConn = RunService.Heartbeat:Connect(step)
	end
end

----------------------------------------------------------------------------
-- Event handlers
----------------------------------------------------------------------------
local function onUpgradeBought(category: string, _id: string, newLevel: number)
	AudioController.play("Click", { pitch = 1.12, volume = 1.0 })

	if typeof(category) ~= "string" then
		return
	end
	local stationId = stationByCategory[category]
	if not stationId then
		return
	end
	local station = findStationModel(stationId)
	if not station then
		return
	end

	local screenPart = findPartByName(station, "Screen")
	local promptPart = findPartByName(station, "Prompt")
	local burstPos: Vector3
	if screenPart then
		burstPos = screenPart.Position + Vector3.new(0, screenPart.Size.Y * 0.35, 0)
	elseif promptPart then
		burstPos = promptPart.Position + Vector3.new(0, promptPart.Size.Y * 0.5 + 0.3, 0)
	elseif station:IsA("Model") then
		local cf, sz = station:GetBoundingBox()
		burstPos = cf.Position + Vector3.new(0, sz.Y * 0.3, 0)
	elseif station:IsA("BasePart") then
		burstPos = station.Position + Vector3.new(0, station.Size.Y * 0.5 + 0.3, 0)
	else
		return
	end

	ensureWorldFolder()
	local worldSlot = acquireWorldSlot()
	worldSlot.part.CFrame = CFrame.new(burstPos)
	worldSlot.coinEmitter:Emit(18)
	worldSlot.sparkleEmitter:Emit(10)
	worldSlot.light.Brightness = 1.8
	worldSlot.light.Enabled = true

	worldSlot.titleLabel.Text = "LEVEL UP!"
	if typeof(newLevel) == "number" and newLevel == newLevel and newLevel >= 1 then
		worldSlot.subLabel.Text = string.format("+1  LV %d", math.floor(newLevel))
	else
		worldSlot.subLabel.Text = "+1"
	end
	worldSlot.titleLabel.TextTransparency = 0
	worldSlot.titleLabel.TextStrokeTransparency = 0.18
	worldSlot.subLabel.TextTransparency = 0
	worldSlot.subLabel.TextStrokeTransparency = 0.22
	worldSlot.billboard.StudsOffsetWorldSpace = Vector3.new(0, worldSlot.startOffsetY, 0)
	worldSlot.billboardScale.Scale = 0.55
	worldSlot.billboard.Enabled = true
	worldSlot.elapsed = 0
	worldSlot.startedAt = os.clock()
	worldSlot.active = true

	if screenPart then
		local flashSlot = acquireScreenFlashSlot(screenPart)
		if flashSlot then
			flashSlot.gui.Face = chooseScreenFace(screenPart, station)
			flashSlot.gui.Adornee = screenPart
			flashSlot.gui.Enabled = true
			flashSlot.overlay.BackgroundTransparency = 0.22
			flashSlot.targetPart = screenPart
			flashSlot.elapsed = 0
			flashSlot.startedAt = os.clock()
			flashSlot.active = true
		end
	end

	ensureLoop()
end

local function onCreaturesSold(_count: number, coins: number)
	if typeof(coins) ~= "number" or coins ~= coins or coins <= 0 then
		return
	end

	AudioController.play("Click", { pitch = 1.0, volume = 0.7 })

	local sg = ensureFxGui()
	if not sg then
		return
	end

	local sScale = computeScreenScale()
	local guiPos = sg.AbsolutePosition
	local guiSize = sg.AbsoluteSize
	if guiSize.X <= 0 or guiSize.Y <= 0 then
		local cam = workspace.CurrentCamera
		if cam then
			guiSize = cam.ViewportSize
		end
	end
	local center = guiSize * 0.5

	-- Floating "+1.2K" text (always shown, even if HUD credits panel isn't found)
	local textSlot = acquireTextPopSlot(sg)
	local jitterX = rng:NextNumber(-24, 24) * sScale
	textSlot.startPos = center + Vector2.new(jitterX, -18 * sScale)
	textSlot.risePx = 68 * sScale
	textSlot.baseScale = sScale
	textSlot.label.Text = "+" .. NumberFormat.short(coins)
	textSlot.label.TextTransparency = 0
	textSlot.label.TextStrokeTransparency = 0.16
	textSlot.frame.Position = UDim2.fromOffset(textSlot.startPos.X, textSlot.startPos.Y)
	textSlot.scale.Scale = sScale * 0.55
	textSlot.frame.Visible = true
	textSlot.elapsed = 0
	textSlot.startedAt = os.clock()
	textSlot.active = true

	-- Fly 8-16 curved coins to HUD credits panel if found
	local wallet = findCreditsPanel()
	if wallet and wallet.AbsoluteSize.X > 0 and wallet.AbsoluteSize.Y > 0 then
		local targetCenter = wallet.AbsolutePosition + wallet.AbsoluteSize * 0.5 - guiPos
		local coinCount = coinsForAmount(coins)
		local now = os.clock()

		for i = 1, coinCount do
			local slot = acquireCoinSlot(sg)
			local angle = ((i - 1) / coinCount) * math.pi * 2 + rng:NextNumber(-0.28, 0.28)
			local radius = rng:NextNumber(16, 46) * sScale
			local p0 = center + Vector2.new(math.cos(angle) * radius, math.sin(angle) * radius)
			local delta = targetCenter - p0
			local dist = math.max(delta.Magnitude, 1)
			local perp = Vector2.new(-delta.Y / dist, delta.X / dist)
			local side = if i % 2 == 0 then 1 else -0.68
			local arcMag = dist * rng:NextNumber(0.16, 0.34) * side
			local p1 = (p0 + targetCenter) * 0.5 + perp * arcMag + Vector2.new(0, rng:NextNumber(-20, 28) * sScale)

			slot.p0 = p0
			slot.p1 = p1
			slot.p2 = targetCenter
			slot.delay = ((i - 1) / math.max(1, coinCount - 1)) * COIN_STAGGER_SPAN
			slot.duration = rng:NextNumber(COIN_MIN_DURATION, COIN_MAX_DURATION)
			slot.baseScale = sScale * rng:NextNumber(0.92, 1.08)
			slot.rot0 = rng:NextNumber(-28, 28)
			slot.rotSpeed = rng:NextNumber(-190, 190)
			slot.onArrivePulse = true
			slot.onArriveSound = i == 1
			slot.targetWidget = wallet
			slot.frame.Position = UDim2.fromOffset(p0.X, p0.Y)
			slot.frame.Rotation = slot.rot0
			slot.scale.Scale = slot.baseScale * 0.35
			slot.frame.Visible = false
			slot.elapsed = 0
			slot.startedAt = now + i * 0.0001
			slot.active = true
		end
	end

	ensureLoop()
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------
-- The same coin burst the Market sale uses, for coins that arrive another way (a coin pack, #772).
function PurchaseFxController.coinBurst(coins: number)
	onCreaturesSold(0, coins)
end

function PurchaseFxController.start()
	if started then
		return
	end
	started = true
	BaseEvents.UpgradeBought:Connect(onUpgradeBought)
	BaseEvents.CreaturesSold:Connect(onCreaturesSold)
end

return PurchaseFxController
