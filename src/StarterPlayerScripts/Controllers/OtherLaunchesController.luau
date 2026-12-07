--!strict
-- OtherLaunchesController (Stage 5 social, #215): when another player on the server launches,
-- everyone at the base sees their rocket rise from their own pad with a grade-matched flame and
-- fading contrail, plus a small top-centre Mission Control toast ("<DisplayName> launched!").
-- Driven purely by plot attributes replicated by BaseService (LaunchSeq, LaunchGrade,
-- LaunchEngine, LaunchTech, InFlight, OwnerUserId). Cleans up every instance and connection with Troves.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Audio = require(Shared.Config.Audio)
local Quality = require(Shared.Quality)
local Rocket = require(Shared.Config.Rocket)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local CloudTransition = require(Controllers.CloudTransition)
local FlightController = require(Controllers.FlightController)
local PlotLocator = require(Controllers.PlotLocator)
local SettingsController = require(Controllers.SettingsController)
local SkinFx = require(Controllers.SkinFx)
local UiLayers = require(script.Parent.UiLayers)

local localPlayer = Players.LocalPlayer

local OtherLaunchesController = {}

local DISPLAY_NAME = "RocketDisplay"
local BASE_ENABLED_ATTR = "_OtherLaunchBaseEnabled"
local ASCENT_SECONDS = Rocket.ascentSeconds -- matches AscentController & the server deploy clock
local TRAIL_FADE_SECONDS = 3.2 -- contrail lingers & fades after the rocket disappears (total ~ascent + 3.2 s)
local BASE_CLIMB = 300 -- studs climbed (matches AscentController.CLIMB; 255..345 across Bad/Good/Perfect)
local TOAST_COOLDOWN = 60 -- seconds per player between launch alerts
local TOAST_DURATION = 2.8
local MAX_TOASTS = 3
local LOW_MAX_LAUNCH_DIST = 250 -- studs, horizontal camera -> pad; low tier only (plots are 400 apart)
local MAX_CONCURRENT_LAUNCHES = 2 -- at most 2 other-player launches animating at once

local SMOKE_TEX = "rbxasset://textures/particles/smoke_main.dds"
local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"

-- Mission Control palette (matches HUDController / SettingsController)
local C = {
	panel = Color3.fromRGB(11, 18, 32),
	fg = Color3.fromRGB(237, 244, 255),
	cyan = Color3.fromRGB(57, 213, 255),
	gold = Color3.fromRGB(255, 214, 80),
	amber = Color3.fromRGB(255, 184, 77),
}

local FLAME_COLOR = Color3.fromRGB(255, 196, 110)
local GOLD_CORE = Color3.fromRGB(255, 232, 150)
local GOLD_TAIL = Color3.fromRGB(255, 176, 40)
local CONTRAIL_WHITE = Color3.fromRGB(244, 247, 255)
local COUGH_GREY = Color3.fromRGB(118, 118, 132)
local FALLBACK_WHITE = Color3.fromRGB(236, 240, 246)
local FALLBACK_ACCENT = Color3.fromRGB(255, 140, 92)

-- Matches AscentController's grade feel (power, lean, flame scale, climb factor)
type GradeLook = { power: number, lean: number, flame: number, climb: number }
local GRADE_LOOK: { [string]: GradeLook } = {
	Perfect = { power = 1.6, lean = 3, flame = 1.35, climb = 1.15 },
	Good = { power = 2, lean = 6, flame = 1, climb = 1 },
	Bad = { power = 2.4, lean = 6, flame = 0.7, climb = 0.85 },
}

local BAD_COUGHS = { 0.15, 0.5, 0.9 }
local WOBBLE_DEG, WOBBLE_HZ, WOBBLE_DECAY = 4, 1.4, 1.1
local GLOW_SECONDS = 0.9

local POP_IN = TweenInfo.new(0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FADE_OUT = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

type WatchedPlot = {
	plot: Instance,
	trove: any,
	lastSeq: number,
	launchTrove: any?,
	hiddenByLaunch: boolean,
	padDisplay: Model?,
	shownTierModel: string?,
	shownStage: number?,
	pendingPadSync: boolean,
}

local lifecycleTrove = Trove.new()
local plotsFolderTrove = Trove.new()
local ownerConns: { [Instance]: RBXScriptConnection } = {}
local watchedPlots: { [Instance]: WatchedPlot } = {}
local lastToastAt: { [number]: number } = {}
local toastHolder: Frame? = nil
local activeLaunches = 0

----------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------
local function isLocalFlying(): boolean
	return FlightController.state.active or CloudTransition.isActive()
end

local function isOtherPlot(plot: Instance): boolean
	if PlotLocator.owns(plot) then
		return false
	end
	local owner = plot:GetAttribute("OwnerUserId")
	return typeof(owner) == "number" and owner ~= localPlayer.UserId
end

local function engineLevelOf(plot: Instance): number
	local raw = plot:GetAttribute("LaunchEngine")
	return if typeof(raw) == "number" and raw >= 1 then math.floor(raw) else 1
end

-- Propulsion Tech (#337): a tech with its own rocket tier (Orbital Booster = T3) shows that model
local function techOf(plot: Instance): string?
	local raw = plot:GetAttribute("LaunchTech")
	return if typeof(raw) == "string" and raw ~= "" then raw else nil
end

local function gradeOf(plot: Instance): string
	local raw = plot:GetAttribute("LaunchGrade")
	if typeof(raw) == "string" and GRADE_LOOK[raw] then
		return raw
	end
	return "Good"
end

local function rocketTemplate(modelName: string): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local rockets = assets and assets:FindFirstChild("Rockets")
	if not rockets then
		return nil
	end
	local found = rockets:FindFirstChild(modelName) or rockets:FindFirstChild("T1")
	return if found and found:IsA("Model") and found.PrimaryPart then found else nil
end

local function buildFallbackRocket(): Model
	local m = Instance.new("Model")
	m.Name = "OtherRocketFallback"
	local up = CFrame.Angles(0, 0, math.rad(90))
	local body = Instance.new("Part")
	body.Name = "Body"
	body.Shape = Enum.PartType.Cylinder
	body.Material = Enum.Material.SmoothPlastic
	body.Color = FALLBACK_WHITE
	body.Size = Vector3.new(14, 5, 5)
	body.CFrame = CFrame.new(0, 7, 0) * up
	body.Anchored = true
	body.CanCollide = false
	body.CanQuery = false
	body.CanTouch = false
	body.CastShadow = false
	body.Parent = m

	local nose = Instance.new("Part")
	nose.Name = "Nose"
	nose.Shape = Enum.PartType.Cylinder
	nose.Material = Enum.Material.SmoothPlastic
	nose.Color = FALLBACK_ACCENT
	nose.Size = Vector3.new(3.6, 4.2, 4.2)
	nose.CFrame = CFrame.new(0, 15.8, 0) * up
	nose.Anchored = true
	nose.CanCollide = false
	nose.CanQuery = false
	nose.CanTouch = false
	nose.CastShadow = false
	nose.Parent = m

	m.PrimaryPart = body
	body.PivotOffset = body.CFrame:ToObjectSpace(CFrame.new(0, -1, 0))

	local ex = Instance.new("Attachment")
	ex.Name = "Exhaust1"
	ex.Parent = body
	ex.WorldCFrame = CFrame.new(0, -1, 0)
	return m
end

local function prepareModel(m: Model)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
		end
	end
end

-- Matches PadRocketController / AscentController Stage1..N visibility
local function applyEngineVisuals(m: Model, shownStage: number)
	local maxStages = math.max(4, #Rocket.engineVisuals)
	for i = 1, maxStages do
		local f = m:FindFirstChild("Stage" .. i)
		if f then
			local visible = i <= shownStage
			for _, d in f:GetDescendants() do
				if d:IsA("BasePart") then
					d.LocalTransparencyModifier = if visible then 0 else 1
					if not visible then
						d.Transparency = 1
					end
				elseif d:IsA("Decal") then
					if not visible then
						d.Transparency = 1
					end
				elseif d:IsA("ParticleEmitter") or d:IsA("Light") or d:IsA("Beam") then
					(d :: any).Enabled = visible
				end
			end
		end
	end
end

local function setModelHidden(display: Instance, shownStage: number, hidden: boolean)
	if hidden then
		for _, d in display:GetDescendants() do
			if d:IsA("BasePart") then
				d.LocalTransparencyModifier = 1
			elseif d:IsA("ParticleEmitter") or d:IsA("Light") or d:IsA("Beam") then
				if d:GetAttribute(BASE_ENABLED_ATTR) == nil then
					d:SetAttribute(BASE_ENABLED_ATTR, (d :: any).Enabled)
				end
				(d :: any).Enabled = false
			end
		end
		return
	end

	for _, d in display:GetDescendants() do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = 0
		elseif d:IsA("ParticleEmitter") or d:IsA("Light") or d:IsA("Beam") then
			local saved = d:GetAttribute(BASE_ENABLED_ATTR)
			if typeof(saved) == "boolean" then
				(d :: any).Enabled = saved
			end
		end
	end
	if display:IsA("Model") then
		applyEngineVisuals(display, shownStage)
	end
end

local function setPadDisplayHidden(plot: Instance, shownStage: number, hidden: boolean)
	if not plot.Parent then
		return
	end
	local pad = plot:FindFirstChild("LaunchPad")
	if not pad then
		return
	end
	for _, child in pad:GetChildren() do
		if child.Name == DISPLAY_NAME then
			setModelHidden(child, shownStage, hidden)
		end
	end
end

local function isPlotInFlight(plot: Instance): boolean
	return plot:GetAttribute("InFlight") == true
end

local function shouldHidePad(entry: WatchedPlot): boolean
	return entry.hiddenByLaunch or isPlotInFlight(entry.plot)
end

local function updatePadVisibility(entry: WatchedPlot)
	local stage = entry.shownStage or Rocket.visualStage(engineLevelOf(entry.plot))
	setPadDisplayHidden(entry.plot, stage, shouldHidePad(entry))
end

local function padCFrameOf(plot: Instance): CFrame?
	local pad = plot:FindFirstChild("LaunchPad")
	if not pad then
		return nil
	end
	local mount = pad:FindFirstChild("RocketMount", true)
	if mount and mount:IsA("Attachment") then
		return mount.WorldCFrame
	end
	if pad:IsA("BasePart") then
		return CFrame.new(pad.Position + Vector3.new(0, pad.Size.Y / 2, 0))
	elseif pad:IsA("Model") then
		local cf, size = pad:GetBoundingBox()
		return CFrame.new(cf.Position + Vector3.new(0, size.Y / 2, 0))
	end
	return nil
end

----------------------------------------------------------------------------
-- Other plots' pad rocket tier sync
----------------------------------------------------------------------------
local function syncPadRocket(entry: WatchedPlot)
	local plot = entry.plot
	if not plot.Parent or not isOtherPlot(plot) then
		return
	end
	local pad = plot:FindFirstChild("LaunchPad")
	local mount = pad and pad:FindFirstChild("RocketMount", true)
	if not (pad and mount and mount:IsA("Attachment")) then
		return
	end

	local level = engineLevelOf(plot)
	local tier = Rocket.tierFor(level, techOf(plot))
	local stage = Rocket.visualStage(level)

	local oldDisplays: { Instance } = {}
	local hasExtra = false
	for _, child in pad:GetChildren() do
		if child.Name == DISPLAY_NAME then
			table.insert(oldDisplays, child)
			if child ~= entry.padDisplay then
				hasExtra = true
			end
		end
	end

	local hasCurrent = entry.padDisplay ~= nil and entry.padDisplay.Parent == pad and not hasExtra
	if hasCurrent and entry.shownTierModel == tier.model and entry.shownStage == stage then
		updatePadVisibility(entry)
		return
	end

	local tpl = rocketTemplate(tier.model)
	if not tpl then
		return
	end

	local clone = tpl:Clone()
	clone.Name = DISPLAY_NAME
	prepareModel(clone)
	applyEngineVisuals(clone, stage)
	if shouldHidePad(entry) then
		setModelHidden(clone, stage, true)
	end
	clone:PivotTo(mount.WorldCFrame)
	clone.Parent = pad

	for _, old in oldDisplays do
		old:Destroy()
	end

	entry.padDisplay = clone
	entry.shownTierModel = tier.model
	entry.shownStage = stage
end

local function schedulePadSync(entry: WatchedPlot)
	if entry.pendingPadSync then
		return
	end
	entry.pendingPadSync = true
	task.defer(function()
		entry.pendingPadSync = false
		if watchedPlots[entry.plot] == entry then
			syncPadRocket(entry)
		end
	end)
end

----------------------------------------------------------------------------
-- Top-centre Mission Control toast
----------------------------------------------------------------------------
local function updateToastHolderPosition()
	local holder = toastHolder
	if not holder then
		return
	end
	-- Sit cleanly below SocialController's VisitingBar (y = 12..96) while visiting another base
	local yOffset = if localPlayer:GetAttribute("VisitingPlot") ~= nil then 104 else 14
	holder.Position = UDim2.new(0.5, 0, 0, yOffset)
end

local function buildToastGui()
	local gui = Instance.new("ScreenGui")
	gui.Name = "OtherLaunchToasts"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = UiLayers.HudFeed
	lifecycleTrove:Add(gui)

	local uiScale = Instance.new("UIScale")
	uiScale.Parent = gui

	local camConn: RBXScriptConnection? = nil
	local function rescale()
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local vp = cam.ViewportSize
		uiScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.65, 1.25)
	end
	local function bindCamera()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		local cam = workspace.CurrentCamera
		if cam then
			camConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
		end
		rescale()
	end
	lifecycleTrove:Add(function()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
	end)
	lifecycleTrove:Connect(workspace:GetPropertyChangedSignal("CurrentCamera"), bindCamera)
	bindCamera()

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0)
	holder.Position = UDim2.new(0.5, 0, 0, 14)
	holder.Size = UDim2.fromOffset(480, 130)
	holder.Parent = gui

	local layout = Instance.new("UIListLayout")
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Top
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = holder

	toastHolder = holder
	updateToastHolderPosition()
	lifecycleTrove:Connect(localPlayer:GetAttributeChangedSignal("VisitingPlot"), updateToastHolderPosition)

	gui.Parent = localPlayer:WaitForChild("PlayerGui")
end

local function showLaunchToast(displayName: string, grade: string)
	local holder = toastHolder
	if not holder or not holder.Parent then
		return
	end
	updateToastHolderPosition()

	local accent = if grade == "Perfect" then C.gold elseif grade == "Bad" then C.amber else C.cyan

	local card = Instance.new("Frame")
	card.Name = "LaunchToast"
	card.BackgroundColor3 = C.panel
	card.BackgroundTransparency = 0.14
	card.BorderSizePixel = 0
	card.Size = UDim2.fromOffset(0, 34)
	card.AutomaticSize = Enum.AutomaticSize.X

	local cCorner = Instance.new("UICorner")
	cCorner.CornerRadius = UDim.new(0, 8)
	cCorner.Parent = card

	local cStroke = Instance.new("UIStroke")
	cStroke.Color = accent
	cStroke.Transparency = 0.45
	cStroke.Thickness = 1.3
	cStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	cStroke.Parent = card

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 10)
	padding.PaddingRight = UDim.new(0, 14)
	padding.Parent = card

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Padding = UDim.new(0, 8)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = card

	local bar = Instance.new("Frame")
	bar.BackgroundColor3 = accent
	bar.BorderSizePixel = 0
	bar.Size = UDim2.fromOffset(3, 18)
	bar.LayoutOrder = 1
	bar.Parent = card
	local bCorner = Instance.new("UICorner")
	bCorner.CornerRadius = UDim.new(0, 2)
	bCorner.Parent = bar

	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.GothamBold
	lbl.TextSize = 15
	lbl.TextColor3 = accent:Lerp(C.fg, 0.25)
	lbl.Text = string.format("%s launched!", displayName)
	lbl.AutomaticSize = Enum.AutomaticSize.X
	lbl.Size = UDim2.fromScale(0, 1)
	lbl.TextXAlignment = Enum.TextXAlignment.Center
	lbl.LayoutOrder = 2
	lbl.Parent = card

	local scale = Instance.new("UIScale")
	scale.Scale = 0.65
	scale.Parent = card

	card.Parent = holder
	TweenService:Create(scale, POP_IN, { Scale = 1 }):Play()

	-- Cap stacked toasts
	local cards: { Frame } = {}
	for _, child in holder:GetChildren() do
		if child:IsA("Frame") then
			table.insert(cards, child)
		end
	end
	if #cards > MAX_TOASTS then
		cards[1]:Destroy()
	end

	task.delay(TOAST_DURATION, function()
		if not card.Parent then
			return
		end
		local outTween = TweenService:Create(scale, FADE_OUT, { Scale = 0 })
		outTween:Play()
		outTween.Completed:Once(function()
			if card.Parent then
				card:Destroy()
			end
		end)
	end)
end

local function maybeShowToast(plot: Instance, grade: string)
	if isLocalFlying() or not SettingsController.launchAlertsEnabled() then
		return
	end
	local ownerId = plot:GetAttribute("OwnerUserId")
	if typeof(ownerId) ~= "number" or ownerId == localPlayer.UserId then
		return
	end
	local owner = Players:GetPlayerByUserId(ownerId)
	if not owner then
		return
	end
	local now = os.clock()
	local prev = lastToastAt[ownerId]
	if prev and now - prev < TOAST_COOLDOWN then
		return
	end
	lastToastAt[ownerId] = now
	showLaunchToast(owner.DisplayName, grade)
end

----------------------------------------------------------------------------
-- Cosmetic rocket launch FX
----------------------------------------------------------------------------
local function attachExhaustAndContrail(
	m: Model,
	grade: string,
	look: GradeLook,
	skin: { [string]: any }
): (ParticleEmitter?, PointLight?)
	local kp = NumberSequenceKeypoint.new

	local exhausts: { Attachment } = {}
	local mainExhaust: Attachment? = nil
	for _, d in m:GetDescendants() do
		local holder = d.Parent
		local hidden = holder ~= nil and holder:IsA("BasePart") and holder.LocalTransparencyModifier >= 1
		if d:IsA("Attachment") and string.sub(d.Name, 1, 7) == "Exhaust" and not hidden then
			table.insert(exhausts, d)
			if d.Name == "Exhaust1" then
				mainExhaust = d
			end
		end
	end

	local primary = m.PrimaryPart :: BasePart
	if #exhausts == 0 then
		local ex = Instance.new("Attachment")
		ex.Name = "Exhaust1"
		-- Parent first so WorldCFrame sets the local offset cleanly even on rotated cylinder bodies
		ex.Parent = primary
		local pivot = m:GetPivot()
		ex.WorldCFrame = CFrame.new(pivot.Position) * pivot.Rotation
		table.insert(exhausts, ex)
		mainExhaust = ex
	end
	local main: Attachment = mainExhaust or exhausts[1]

	local flameScale = look.flame
	-- Skin Bay (#622): the owner's rocket skin (Player attribute SkinRocket); Default keeps the grade look
	local skinFlame, skinTrail = skin.flame, skin.trail
	local flameSkinned = not SkinFx.isDefault("flame", skinFlame)
	local trailSkinned = not SkinFx.isDefault("trail", skinTrail)
	for _, ex in exhausts do
		local fire = Instance.new("ParticleEmitter")
		fire.Name = "OtherLaunchFlame"
		if flameSkinned then
			fire.Color = ColorSequence.new(skinFlame.accent, skinFlame.color)
			fire.LightEmission = 0.8
		elseif grade == "Perfect" then
			fire.Color = ColorSequence.new(GOLD_CORE, GOLD_TAIL)
			fire.LightEmission = 0.5
		else
			fire.Color = ColorSequence.new(Color3.new(1, 1, 0.9), FLAME_COLOR)
			fire.LightEmission = 1
		end
		fire.LightInfluence = 0
		fire.EmissionDirection = Enum.NormalId.Bottom
		fire.Speed = NumberRange.new(15, 24)
		fire.SpreadAngle = Vector2.new(10, 10)
		fire.Lifetime = NumberRange.new(0.28, 0.48)
		fire.Size = NumberSequence.new({ kp(0, 3.0 * flameScale), kp(1, 0.6 * flameScale) })
		fire.Transparency = NumberSequence.new({ kp(0, 0.1), kp(1, 1) })
		fire.Rate = Quality.particleRate(85 * flameScale)
		fire.Parent = ex
	end

	-- Chunky contrail puffs sized to read clearly from neighbouring plots (~400 studs away)
	local contrailSmoke = Instance.new("ParticleEmitter")
	contrailSmoke.Name = "OtherLaunchContrail"
	contrailSmoke.Texture = SMOKE_TEX
	contrailSmoke.Color = ColorSequence.new(if trailSkinned then skinTrail.color else CONTRAIL_WHITE)
	contrailSmoke.LightInfluence = 0.65
	contrailSmoke.EmissionDirection = Enum.NormalId.Bottom
	contrailSmoke.Speed = NumberRange.new(4, 8)
	contrailSmoke.SpreadAngle = Vector2.new(24, 24)
	contrailSmoke.Drag = 2.5
	contrailSmoke.Lifetime = NumberRange.new(2.2, 3.0)
	contrailSmoke.Size = NumberSequence.new({ kp(0, 3.6), kp(0.45, 7.8), kp(1, 13.0) })
	contrailSmoke.Transparency = NumberSequence.new({ kp(0, 0.25), kp(0.55, 0.52), kp(1, 1) })
	contrailSmoke.Rotation = NumberRange.new(0, 360)
	contrailSmoke.RotSpeed = NumberRange.new(-24, 24)
	contrailSmoke.Rate = Quality.particleRate(30)
	contrailSmoke.Parent = main

	-- Thick, long ribbon Trail behind the main nozzle
	local attA = Instance.new("Attachment")
	attA.Name = "ContrailA"
	attA.Parent = primary
	attA.WorldCFrame = main.WorldCFrame * CFrame.new(-3.2, 0, 0)

	local attB = Instance.new("Attachment")
	attB.Name = "ContrailB"
	attB.Parent = primary
	attB.WorldCFrame = main.WorldCFrame * CFrame.new(3.2, 0, 0)

	local trail = Instance.new("Trail")
	trail.Name = "OtherLaunchTrail"
	trail.Attachment0 = attA
	trail.Attachment1 = attB
	trail.FaceCamera = true
	trail.Lifetime = 3.0
	trail.MinLength = 0.6
	trail.LightEmission = if grade == "Perfect" then 0.45 else 0.2
	trail.LightInfluence = 0.6
	trail.Color = if trailSkinned
		then ColorSequence.new(skinTrail.color, skinTrail.accent)
		elseif grade == "Perfect" then ColorSequence.new(GOLD_CORE, CONTRAIL_WHITE)
		else ColorSequence.new(CONTRAIL_WHITE)
	trail.Transparency = NumberSequence.new({ kp(0, 0.18), kp(0.45, 0.42), kp(1, 1) })
	trail.WidthScale = NumberSequence.new({ kp(0, 1.0), kp(0.45, 2.0), kp(1, 3.4) })
	trail.Parent = primary

	local allowLights = Quality.allowOptionalLights()
	if allowLights then
		local baseLight = Instance.new("PointLight")
		baseLight.Name = "OtherLaunchLight"
		baseLight.Color = if flameSkinned then skinFlame.color elseif grade == "Perfect" then C.gold else FLAME_COLOR
		baseLight.Range = 20
		baseLight.Brightness = 1.6
		baseLight.Shadows = false
		baseLight.Parent = main
	end

	local coughEmitter: ParticleEmitter? = nil
	local glowLight: PointLight? = nil

	if grade == "Perfect" then
		local sparks = Instance.new("ParticleEmitter")
		sparks.Name = "OtherPerfectSparks"
		sparks.Texture = SPARK_TEX
		sparks.Color = ColorSequence.new(C.gold, GOLD_CORE)
		sparks.LightEmission = 1
		sparks.LightInfluence = 0
		sparks.EmissionDirection = Enum.NormalId.Bottom
		sparks.Speed = NumberRange.new(8, 14)
		sparks.SpreadAngle = Vector2.new(18, 18)
		sparks.Lifetime = NumberRange.new(0.55, 0.95)
		sparks.Size = NumberSequence.new({ kp(0, 1.8), kp(1, 0) })
		sparks.Rate = Quality.particleRate(55)
		sparks.Parent = main

		if allowLights then
			local glow = Instance.new("PointLight")
			glow.Name = "OtherPerfectGlow"
			glow.Color = C.gold
			glow.Range = 26
			glow.Brightness = 0
			glow.Shadows = false
			glow.Parent = main
			glowLight = glow
		end
	elseif grade == "Bad" then
		local cough = Instance.new("ParticleEmitter")
		cough.Name = "OtherBadCough"
		cough.Texture = SMOKE_TEX
		cough.Color = ColorSequence.new(COUGH_GREY)
		cough.LightInfluence = 0.55
		cough.EmissionDirection = Enum.NormalId.Bottom
		cough.Speed = NumberRange.new(6, 11)
		cough.SpreadAngle = Vector2.new(80, 80)
		cough.Lifetime = NumberRange.new(0.85, 1.3)
		cough.Size = NumberSequence.new({ kp(0, 3.2), kp(1, 7.5) })
		cough.Transparency = NumberSequence.new({ kp(0, 0.25), kp(1, 1) })
		cough.Rate = 0
		cough.Enabled = false
		cough.Parent = main
		coughEmitter = cough
	end

	return coughEmitter, glowLight
end

local function attachDistantRumble(parent: BasePart)
	local def = Audio.sfx.LaunchRumble
	if not def or def.id == "" then
		def = Audio.sfx.LaunchIgnition
	end
	if not def or def.id == "" then
		return
	end
	local sound = Instance.new("Sound")
	sound.Name = "OtherLaunchRumble"
	sound.SoundId = def.id
	sound.Volume = (def.volume or 1) * 0.18
	sound.PlaybackSpeed = 0.72
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMinDistance = 20
	sound.RollOffMaxDistance = 240
	local sfxGroup = SoundService:FindFirstChild("SFX")
	if sfxGroup and sfxGroup:IsA("SoundGroup") then
		sound.SoundGroup = sfxGroup
	end
	sound.Parent = parent
	sound:Play()
	-- a one-shot never runs past its maxDuration (audio rules): fade, then stop
	local fade = math.min(def.fadeOut, def.maxDuration * 0.5)
	task.delay(math.max(0, def.maxDuration - fade), function()
		if sound.Parent then
			local tween = TweenService:Create(sound, TweenInfo.new(fade), { Volume = 0 })
			tween.Completed:Once(function()
				sound:Destroy()
			end)
			tween:Play()
		end
	end)
end

local function rocketCFrame(startCF: CFrame, a: number, grade: string, look: GradeLook): CFrame
	local eased = math.max(a, 0) ^ look.power
	local lean = math.rad(look.lean) * math.max(0, (a - 0.5) / 0.5) ^ 2
	local pose = startCF * CFrame.new(0, BASE_CLIMB * look.climb * eased, 0) * CFrame.Angles(0, 0, -lean)
	if grade == "Bad" then
		local tt = a * ASCENT_SECONDS
		local amp = math.rad(WOBBLE_DEG) * math.exp(-tt * WOBBLE_DECAY)
		local w = tt * WOBBLE_HZ * 2 * math.pi
		pose *= CFrame.Angles(amp * 0.4 * math.sin(w * 1.3), 0, amp * math.sin(w))
	end
	return pose
end

-- Should this launch animate? Low tier: pad within LOW_MAX_LAUNCH_DIST horizontally of the camera.
-- Every tier: the pad or the top of the climb is on screen.
local function shouldShowLaunch(padPos: Vector3): boolean
	local cam = workspace.CurrentCamera
	if not cam then
		return false
	end
	local camPos = cam.CFrame.Position
	if Quality.isLow() then
		local dx, dz = padPos.X - camPos.X, padPos.Z - camPos.Z
		if dx * dx + dz * dz > LOW_MAX_LAUNCH_DIST * LOW_MAX_LAUNCH_DIST then
			return false
		end
	end
	local _, padOnScreen = cam:WorldToViewportPoint(padPos)
	if padOnScreen then
		return true
	end
	local _, topOnScreen = cam:WorldToViewportPoint(padPos + Vector3.new(0, BASE_CLIMB, 0))
	return topOnScreen
end

local function playCosmeticLaunch(entry: WatchedPlot, grade: string, engineLevel: number, tech: string?)
	local plot = entry.plot
	if not plot.Parent or not isOtherPlot(plot) or isLocalFlying() then
		return
	end

	local startCF = padCFrameOf(plot)
	if not startCF then
		return
	end

	-- Clean up any prior cosmetic launch on this plot before starting a fresh one
	local prevLaunch = entry.launchTrove
	if prevLaunch then
		prevLaunch:Clean()
	end

	local show = activeLaunches < MAX_CONCURRENT_LAUNCHES and shouldShowLaunch(startCF.Position)

	-- The pad rocket hides for the launch's length whether or not the launch animates,
	-- so a skipped launch doesn't leave a rocket sitting on the pad that then vanishes.
	local launchTrove = Trove.new()
	entry.launchTrove = launchTrove
	entry.hiddenByLaunch = true
	if show then
		activeLaunches += 1
	end
	updatePadVisibility(entry)

	launchTrove:Add(function()
		if show then
			activeLaunches = math.max(0, activeLaunches - 1)
		end
		if entry.launchTrove == launchTrove then
			entry.launchTrove = nil
			entry.hiddenByLaunch = false
			updatePadVisibility(entry)
		end
	end)

	local t0 = os.clock()
	local totalSeconds = ASCENT_SECONDS + TRAIL_FADE_SECONDS

	if not show then
		launchTrove:Connect(RunService.Heartbeat, function()
			if isLocalFlying() or os.clock() - t0 >= totalSeconds then
				launchTrove:Clean()
			end
		end)
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = "OtherLaunchRocket"
	launchTrove:Add(folder)

	local tier = Rocket.tierFor(engineLevel, tech)
	local tpl = rocketTemplate(tier.model)
	local clone = if tpl then tpl:Clone() else buildFallbackRocket()
	clone.Name = "RocketCopy"
	prepareModel(clone)
	applyEngineVisuals(clone, Rocket.visualStage(engineLevel))
	clone:PivotTo(startCF)

	local look = GRADE_LOOK[grade] or GRADE_LOOK.Good
	local coughEmitter, glowLight = attachExhaustAndContrail(
		clone,
		grade,
		look,
		SkinFx.presetsForUserId(plot:GetAttribute("OwnerUserId"), "rocket")
	)

	clone.Parent = folder
	folder.Parent = workspace

	if clone.PrimaryPart then
		attachDistantRumble(clone.PrimaryPart)
	end

	local fading = false
	local coughsDone = 0

	launchTrove:Connect(RunService.Heartbeat, function()
		if isLocalFlying() then
			launchTrove:Clean()
			return
		end
		local elapsed = os.clock() - t0
		if elapsed >= totalSeconds then
			launchTrove:Clean()
			return
		end
		if elapsed < ASCENT_SECONDS then
			local a = math.clamp(elapsed / ASCENT_SECONDS, 0, 1)
			clone:PivotTo(rocketCFrame(startCF, a, grade, look))
			if coughEmitter and coughsDone < #BAD_COUGHS and elapsed >= BAD_COUGHS[coughsDone + 1] then
				coughsDone += 1
				coughEmitter:Emit(Quality.particleBurst(14))
			end
			if glowLight then
				local g = math.clamp(elapsed / GLOW_SECONDS, 0, 1)
				glowLight.Brightness = 3.5 * math.sin(g * math.pi)
			end
		elseif not fading then
			fading = true
			for _, d in clone:GetDescendants() do
				if d:IsA("BasePart") then
					d.LocalTransparencyModifier = 1
				elseif d:IsA("Decal") then
					d.Transparency = 1
				elseif d:IsA("ParticleEmitter") or d:IsA("Light") or d:IsA("Beam") or d:IsA("Trail") then
					(d :: any).Enabled = false
				end
			end
		end
	end)
end

----------------------------------------------------------------------------
-- Plot watching
----------------------------------------------------------------------------
local function unwatchPlot(plot: Instance)
	local entry = watchedPlots[plot]
	if not entry then
		return
	end
	watchedPlots[plot] = nil
	entry.trove:Clean()
end

local function watchPlot(plot: Instance)
	if not isOtherPlot(plot) then
		unwatchPlot(plot)
		return
	end
	if watchedPlots[plot] then
		return
	end

	local plotTrove = Trove.new()
	local rawSeq = plot:GetAttribute("LaunchSeq")
	local entry: WatchedPlot = {
		plot = plot,
		trove = plotTrove,
		lastSeq = if typeof(rawSeq) == "number" then rawSeq else 0,
		launchTrove = nil,
		hiddenByLaunch = false,
		padDisplay = nil,
		shownTierModel = nil,
		shownStage = nil,
		pendingPadSync = false,
	}
	watchedPlots[plot] = entry

	plotTrove:Add(function()
		local activeLaunch = entry.launchTrove
		if activeLaunch then
			activeLaunch:Clean()
		end
	end)

	plotTrove:Connect(plot:GetAttributeChangedSignal("LaunchSeq"), function()
		if not isOtherPlot(plot) then
			unwatchPlot(plot)
			return
		end
		local nextSeq = plot:GetAttribute("LaunchSeq")
		if typeof(nextSeq) ~= "number" or nextSeq <= entry.lastSeq then
			return
		end
		entry.lastSeq = nextSeq

		local grade = gradeOf(plot)
		local engineLevel = engineLevelOf(plot)
		local tech = techOf(plot)
		maybeShowToast(plot, grade)
		if not isLocalFlying() then
			playCosmeticLaunch(entry, grade, engineLevel, tech)
		end
	end)

	plotTrove:Connect(plot:GetAttributeChangedSignal("LaunchEngine"), function()
		schedulePadSync(entry)
	end)
	plotTrove:Connect(plot:GetAttributeChangedSignal("LaunchTech"), function()
		schedulePadSync(entry)
	end)

	plotTrove:Connect(plot:GetAttributeChangedSignal("InFlight"), function()
		if not isOtherPlot(plot) then
			unwatchPlot(plot)
			return
		end
		updatePadVisibility(entry)
	end)

	plotTrove:Connect(plot.DescendantAdded, function(inst: Instance)
		if inst.Name == "LaunchPad" or (inst.Name == "RocketMount" and inst:IsA("Attachment")) then
			schedulePadSync(entry)
		end
	end)

	syncPadRocket(entry)
	updatePadVisibility(entry)
end

local function refreshAllPlots()
	local folder = workspace:FindFirstChild("Plots")
	if not folder then
		return
	end
	for _, plot in folder:GetChildren() do
		if isOtherPlot(plot) then
			watchPlot(plot)
		else
			unwatchPlot(plot)
		end
	end
end

local function unhookPlotChild(plot: Instance)
	local conn = ownerConns[plot]
	ownerConns[plot] = nil
	if conn then
		conn:Disconnect()
	end
	unwatchPlot(plot)
end

local function hookPlotChild(plot: Instance)
	if ownerConns[plot] then
		ownerConns[plot]:Disconnect()
	end
	ownerConns[plot] = plot:GetAttributeChangedSignal("OwnerUserId"):Connect(function()
		if isOtherPlot(plot) then
			watchPlot(plot)
		else
			unwatchPlot(plot)
		end
	end)
	watchPlot(plot)
end

local function watchPlotsFolder(folder: Instance?)
	plotsFolderTrove:Clean()
	for _, conn in ownerConns do
		conn:Disconnect()
	end
	table.clear(ownerConns)
	for plot in table.clone(watchedPlots) do
		unwatchPlot(plot)
	end
	if not folder then
		return
	end
	for _, plot in folder:GetChildren() do
		hookPlotChild(plot)
	end
	plotsFolderTrove:Connect(folder.ChildAdded, hookPlotChild)
	plotsFolderTrove:Connect(folder.ChildRemoved, unhookPlotChild)
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------
function OtherLaunchesController.init()
	buildToastGui()

	lifecycleTrove:Connect(PlotLocator.Changed, refreshAllPlots)
	lifecycleTrove:Connect(Players.PlayerRemoving, function(leaving: Player)
		lastToastAt[leaving.UserId] = nil
	end)
	lifecycleTrove:Connect(workspace.ChildAdded, function(child: Instance)
		if child.Name == "Plots" then
			watchPlotsFolder(child)
		end
	end)
	lifecycleTrove:Connect(workspace.ChildRemoved, function(child: Instance)
		if child.Name == "Plots" then
			watchPlotsFolder(workspace:FindFirstChild("Plots"))
		end
	end)
	watchPlotsFolder(workspace:FindFirstChild("Plots"))
end

return OtherLaunchesController
