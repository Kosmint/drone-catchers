--!strict
-- EvolutionLabController (Stage 7 #257): Mission Control UI and 3D Chamber visuals for
-- Stage Evolution in the Evolution Lab (plan/00_GAME_DESIGN.md §6).
--   * Discovers the player's own EvolutionLab model (`PlotLocator.root().EvolutionLab`) with
--     `Prompt` (ProximityPrompt) and optional `Chamber` glass BasePart.
--   * Mission Control panel (matches WorkshopController / AquariumSlotsController):
--       - Picker mode: choose an owned creature, see duplicates owned/needed, coin cost,
--         time (with active `evolveTime` boost), kept highest modifier, boost & income deltas,
--         and a spinning 3D ViewportFrame preview (`CreatureLook.apply(model, nextStage)` +
--         `ModifierFx`).
--       - Active job mode: live countdown timer (server clock, survives rejoin), progress bar,
--         next-stage preview, and Claim button when ready.
--   * 3D Chamber: displays the evolving creature inside `Chamber` with gentle hover/spin, energy
--     particles, light, and overhead timer billboard. On Claim, plays a glow burst + sparkle
--     explosion and pops the evolved creature to its new stage look & size.
--   * Fusion in the same Chamber (when no evolution runs): one orb per input creature, in the input
--     rarity's colour, orbits the centre and closes in as the job runs (the result stays hidden).
--     On a Fusion claim the orbs merge into the centre, then the same glow burst pops the new creature.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Boosts = require(Shared.Config.Boosts)
local EvolutionGroups = require(Shared.EvolutionGroups)
local BoostRules = require(Shared.BoostRules)
local CreatureLook = require(Shared.CreatureLook)
local Creatures = require(Shared.Config.Creatures)
local EconomyRules = require(Shared.EconomyRules)
local Evolution = require(Shared.Config.Evolution)
local EvolutionRules = require(Shared.EvolutionRules)
local FusionRules = require(Shared.FusionRules)
local Modifiers = require(Shared.Config.Modifiers)
local Net = require(Shared.Net)
local NumberFormat = require(Shared.Util.NumberFormat)
local Rarities = require(Shared.Config.Rarities)
local RarityText = require(Shared.RarityText)
local Trove = require(Shared.Util.Trove)
local Types = require(Shared.Types)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FusionLabController = require(Controllers.FusionLabController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local ModifierFx = require(Controllers.ModifierFx)
local PlotLocator = require(Controllers.PlotLocator)
local StationBillboard = require(Controllers.StationBillboard)
local VirtualGrid = require(Controllers.VirtualGrid)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local EvolutionLabController = {}

local STATION_ID = "EvolutionLab"
local DEFAULT_STATUS = "Combine duplicates + coins to evolve creatures to Stage 2 and Stage 3"
local SPARKLE_TEX = "rbxasset://textures/particles/sparkles_main.dds"

-- Mission Control palette (matches WorkshopController / HangarController / AquariumSlotsController)
local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	violet = Color3.fromRGB(172, 128, 255),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local REVEAL_HOLD = 3.0
local FUSION_MERGE_TIME = 0.5
local FUSION_MAX_ORBS = 10
local CHAMBER_ANIM_RANGE = 65
local SPIN_SPEED = 0.72
local FILL_HEIGHT = 0.74
local FILL_WIDTH = 0.82

local TINT_PARTS: { [string]: boolean } = {
	Body = true,
	Rear = true,
	Tuft1 = true,
	Tuft2 = true,
	Tuft3 = true,
	Tuft4 = true,
}
local FIN_PARTS: { [string]: boolean } = {
	Fin = true,
	TailTop = true,
	TailBot = true,
}

type StartResult = {
	ok: boolean,
	job: Types.EvolutionJob?,
	cost: number?,
	duration: number?,
	reason: string?,
}

type ClaimResult = {
	ok: boolean,
	uid: string?,
	creatureId: string?,
	stage: number?,
	modifiers: { string }?,
	remaining: number?,
	reason: string?,
}

type PickerEntry = {
	uid: string,
	owned: Types.OwnedCreature,
	def: Creatures.Creature,
	rarity: Rarities.Rarity,
	stage: number,
	isMax: boolean,
	eligibleCount: number,
	neededCount: number,
	ready: boolean,
	skippedCompanions: number,
	buddy: boolean,
	habitat: boolean,
	evolving: boolean,
	count: number, -- identical creatures this row stands for (#909)
	uids: { string }, -- every member uid, ascending; `uid` is the lowest
}

type PickerCardSlot = {
	root: TextButton,
	stroke: UIStroke,
	bar: Frame,
	nameLabel: TextLabel,
	metaLabel: TextLabel,
	badgeLabel: TextLabel,
	uid: string?,
}

type StationHook = {
	model: Model,
	part: BasePart,
	prompt: ProximityPrompt,
}

-- Panel state
local gui: ScreenGui? = nil
local guiTrove: any = nil
local viewportTrove: any = nil
local cardScale: UIScale? = nil
local coinsLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil
local pickerRoot: Frame? = nil
local activeRoot: Frame? = nil
local emptyListLabel: TextLabel? = nil
local pickerGrid: VirtualGrid.Handle<PickerEntry>? = nil

-- Picker detail widgets
local detailVp: ViewportFrame? = nil
local detailCam: Camera? = nil
local detailVpBadge: TextLabel? = nil
local detailVpBadgeFrame: Frame? = nil
local detailFallback: TextLabel? = nil
local detailName: TextLabel? = nil
local detailRarity: TextLabel? = nil
local detailStageLine: TextLabel? = nil
local detailBoostLine: TextLabel? = nil
local detailIncomeLine: TextLabel? = nil
local detailModLine: TextLabel? = nil
local detailDupsVal: TextLabel? = nil
local detailDupsHint: TextLabel? = nil
local detailCoinsVal: TextLabel? = nil
local detailTimeVal: TextLabel? = nil
local startBtn: TextButton? = nil

-- Active job widgets
local activeVp: ViewportFrame? = nil
local activeCam: Camera? = nil
local activeVpBadge: TextLabel? = nil
local activeFallback: TextLabel? = nil
local activeName: TextLabel? = nil
local activeStageLine: TextLabel? = nil
local activeModLine: TextLabel? = nil
local activeStatsLine: TextLabel? = nil
local activeTimerLabel: TextLabel? = nil
local activeBarFill: Frame? = nil
local claimBtn: TextButton? = nil

-- Runtime state
local cachedEntries: { PickerEntry } = {}
local entryByUid: { [string]: PickerEntry } = {}
local entryByMemberUid: { [string]: PickerEntry } = {}
local lastDetailQuote: EvolutionRules.Quote? = nil
local lastDetailEligCount = 0
local lastDetailIsMax = false
local lastDetailHasEntry = false
local stationHooks: { StationHook } = {}
local hookedPrompts: { [BasePart]: boolean } = {}
local isOpen = false
local busy = false
local statusGen = 0
local selectedUid: string? = nil
local shownVpKey: string? = nil

-- 3D Chamber state
local activeChamberPart: BasePart? = nil
local chamberTrove: any = nil
local chamberAnimConn: RBXScriptConnection? = nil
local chamberModel: Model? = nil
local chamberCenterOffset = Vector3.zero
local chamberAnimT0 = 0
local chamberJobKey: string? = nil
local chamberTimerText: TextLabel? = nil
local chamberLight: PointLight? = nil
local chamberParticles: ParticleEmitter? = nil
local revealUntil = 0
local fusionOrbs: { BasePart } = {}
-- Last fusion orbs seen before clearChamber removed them. The server sends the "lab" change before the
-- ClaimFusion reply, so the job's Chamber is usually cleared just before the reveal starts.
type OrbSnapshot = { at: number, positions: { Vector3 }, color: Color3, size: number }
local fusionSnapshot: OrbSnapshot? = nil
local FUSION_SNAPSHOT_MAX_AGE = 2

----------------------------------------------------------------------------
-- UI & formatting helpers
----------------------------------------------------------------------------
local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	VirtualGrid.countInstances(1)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	if children then
		for _, c in children do
			c.Parent = inst
		end
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

local function corner(r: number): Instance
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function stroke(color: Color3, transp: number, thickness: number?): UIStroke
	return make("UIStroke", {
		Color = color,
		Transparency = transp,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function makeLabel(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

local function lighten(c: Color3, t: number): Color3
	return c:Lerp(Color3.new(1, 1, 1), t)
end

local function addTopSheen(parent: Instance, color: Color3, zIndex: number)
	local bar = make("Frame", {
		Name = "AccentLine",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 0, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.15, 0.15),
			NumberSequenceKeypoint.new(0.85, 0.15),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = bar,
	})
end

local function addCornerTicks(parent: Instance, color: Color3, zIndex: number)
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = zIndex,
		Parent = parent,
	})
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function activeJobOf(data: any): Types.EvolutionJob?
	local lab = if typeof(data) == "table" then data.lab else nil
	local evos = if typeof(lab) == "table" then lab.evolutions else nil
	if typeof(evos) == "table" and typeof(evos[1]) == "table" and typeof(evos[1].uid) == "string" then
		return evos[1] :: Types.EvolutionJob
	end
	return nil
end

-- The running Fusion job (lab.fusions[1]) with the fields the Chamber needs, or nil.
local function activeFusionOf(data: any): any
	local lab = if typeof(data) == "table" then data.lab else nil
	local f = if typeof(lab) == "table" then lab.fusions else nil
	local job = if typeof(f) == "table" then f[1] else nil
	if
		typeof(job) == "table"
		and typeof(job.id) == "string"
		and typeof(job.inputRarity) == "string"
		and typeof(job.count) == "number"
		and typeof(job.startedAt) == "number"
		and typeof(job.endsAt) == "number"
	then
		return job
	end
	return nil
end

local function formatBoostValue(creatureId: string, stage: number): string
	local stat, amount = BoostRules.boostOf({ id = creatureId, stage = stage })
	if not stat or amount <= 0 then
		return "None"
	end
	local def = Boosts.stats[stat]
	local label = if def then def.label else stat
	local sign = if def and def.mode == "less" then "-" else "+"
	return string.format("%s%d%% %s", sign, math.floor(amount * 100 + 0.5), label)
end

local function formatRate(perSec: number): string
	if perSec < 10 then
		local s = string.format("%.2f", perSec)
		s = s:gsub("0+$", ""):gsub("%.$", "")
		return s .. "/s"
	end
	return NumberFormat.short(perSec) .. "/s"
end

local function formatModifierText(mods: { string }?): (string, Color3)
	if not mods or #mods == 0 then
		return "None", C.muted
	end
	local topId = mods[1]
	local m = Modifiers.byId[topId]
	if not m then
		return topId, C.fg
	end
	return string.format("%s (x%g)", m.name, m.mult), m.color
end

local function friendlyReason(reason: string?): string
	if reason == "not_on_plot" then
		return "Go back to your base to do this!"
	elseif reason == "coins" then
		return "Not enough coins"
	elseif reason == "not_enough_duplicates" then
		return "Not enough duplicates of this species"
	elseif reason == "companion_equipped" then
		return "Unequip companion duplicates first"
	elseif reason == "job_running" then
		return "An evolution is already running"
	elseif reason == "max_stage" then
		return "Already at max Stage 3"
	elseif reason == "busy" then
		return "Return to base first"
	elseif reason == "not_ready" then
		return "Evolution is still running"
	elseif reason == "not_owned" or reason == "duplicate_not_owned" then
		return "Creature is no longer in storage"
	elseif reason == "no_job" then
		return "No evolution to claim"
	elseif reason == "in_aquarium" then
		return "Take duplicates out of the aquarium first"
	elseif reason == "duplicate_evolved" then
		return "Evolved creatures can't be used as duplicates"
	elseif reason == "already_evolving" then
		return "This creature is already evolving"
	end
	return "Could not complete evolution"
end

local function setStatus(text: string, color: Color3, resetAfter: number?)
	local lbl = statusLabel
	if not lbl then
		return
	end
	statusGen += 1
	local gen = statusGen
	lbl.Text = text
	lbl.TextColor3 = color
	if resetAfter and resetAfter > 0 then
		task.delay(resetAfter, function()
			if statusGen == gen and statusLabel then
				statusLabel.Text = DEFAULT_STATUS
				statusLabel.TextColor3 = C.muted
			end
		end)
	end
end

----------------------------------------------------------------------------
-- Creature model cloning (shared by ViewportFrame preview and 3D Chamber)
----------------------------------------------------------------------------
local function cloneCreatureVisual(
	creature: Creatures.Creature,
	stage: number,
	modifierId: string?,
	forViewport: boolean
): (Model?, (() -> ())?)
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Creatures")
	if not folder then
		return nil, nil
	end
	local tpl = folder:FindFirstChild(creature.id) or folder:FindFirstChild("Placeholder")
	if not (tpl and tpl:IsA("Model")) then
		return nil, nil
	end
	local model = tpl:Clone()
	model.Name = creature.id
	CreatureLook.apply(model, stage)

	for _, d in model:GetDescendants() do
		if
			d:IsA("LuaSourceContainer")
			or d:IsA("Sound")
			or (forViewport and (d:IsA("ParticleEmitter") or d:IsA("Beam") or d:IsA("Light")))
		then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end

	if tpl.Name == "Placeholder" then
		local col = creature.color
		local fin = col:Lerp(Color3.new(0, 0, 0), 0.25)
		for _, p in model:GetDescendants() do
			if p:IsA("BasePart") then
				if TINT_PARTS[p.Name] then
					p.Color = col
				elseif FIN_PARTS[p.Name] then
					p.Color = fin
					p.Transparency = 0.1
				elseif p.Name == "Belly" then
					p.Color = lighten(col, 0.5)
				end
			end
		end
	end

	local modCleanup: (() -> ())? = nil
	if modifierId and modifierId ~= "" then
		modCleanup = ModifierFx.apply(model, modifierId)
		if forViewport then
			-- ViewportFrames don't render particles/lights; strip them while keeping material/color
			for _, d in model:GetDescendants() do
				if d:IsA("ParticleEmitter") or d:IsA("Light") then
					d:Destroy()
				end
			end
		end
	end

	return model, modCleanup
end

----------------------------------------------------------------------------
-- ViewportFrame 3D preview (cached per creatureId + stage; spins only while open)
----------------------------------------------------------------------------
local function stopViewportPreview()
	if viewportTrove then
		viewportTrove:Clean()
		viewportTrove = nil
	end
	shownVpKey = nil
end

local function updateViewportPreview(
	vp: ViewportFrame?,
	cam: Camera?,
	fallback: TextLabel?,
	creature: Creatures.Creature?,
	stage: number,
	modifierId: string?
)
	if not vp or not cam or not isOpen then
		return
	end
	local key = if creature then string.format("%s|%s|%d|%s", vp.Name, creature.id, stage, modifierId or "") else "none"
	if shownVpKey == key and viewportTrove ~= nil then
		return
	end
	stopViewportPreview()

	if not creature then
		if fallback then
			fallback.Visible = true
			fallback.Text = "SELECT A\nCREATURE"
		end
		return
	end

	local model, baseCenter, baseSize = VirtualGrid.clonePreviewModel(creature, stage)
	if fallback then
		fallback.Visible = model == nil
		if not model then
			fallback.Text = string.format("%s\nSTAGE %d", creature.name, stage)
		end
	end
	if not model then
		return
	end

	local modCleanup: (() -> ())? = nil
	if modifierId and modifierId ~= "" then
		modCleanup = ModifierFx.apply(model, modifierId)
		-- ViewportFrames don't render particles/lights; strip them while keeping material/color
		for _, d in model:GetDescendants() do
			if d:IsA("ParticleEmitter") or d:IsA("Light") then
				d:Destroy()
			end
		end
	end

	local trove = Trove.new()
	viewportTrove = trove
	shownVpKey = key
	trove:Add(model)
	if modCleanup then
		trove:Add(modCleanup)
	end

	vp.CurrentCamera = cam

	-- Scale slightly by stage so Stage 2/3 visibly look grander in the preview frame
	local stageScale = CreatureLook.scaleFor(stage)
	model:ScaleTo(stageScale)
	local centre = baseCenter * stageScale
	local size = baseSize * stageScale
	local radius = math.max(size.Magnitude / 2, 0.5)
	local tanHalf = math.tan(math.rad(cam.FieldOfView / 2))
	-- Keep camera framed against a reference size so higher stages feel bigger
	local refSize = size / math.max(1, stageScale * 0.92)
	local halfY = math.max(refSize.Y / 2, 0.4)
	local halfXZ = math.max(math.sqrt(refSize.X * refSize.X + refSize.Z * refSize.Z) / 2, 0.4)
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfXZ / (FILL_WIDTH * tanHalf)) + halfXZ * 0.35
	cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.12, dist), Vector3.zero)
	model.Parent = vp

	local t0 = os.clock()
	trove:Connect(RunService.RenderStepped, function()
		local t = os.clock() - t0
		local spin = CFrame.Angles(math.sin(t * 1.1) * 0.05, t * SPIN_SPEED + 0.55, 0)
		local bob = CFrame.new(0, math.sin(t * 1.9) * radius * 0.03, 0)
		model:PivotTo(bob * spin * CFrame.new(-centre))
	end)
end

----------------------------------------------------------------------------
-- 3D Chamber display (evolving creature + Claim glow burst & pop reveal)
----------------------------------------------------------------------------
local function isInChamberRange(chamber: BasePart): boolean
	if not chamber.Parent then
		return false
	end
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if hrp and hrp:IsA("BasePart") then
		return (hrp.Position - chamber.Position).Magnitude <= CHAMBER_ANIM_RANGE
	end
	local cam = workspace.CurrentCamera
	if cam then
		return (cam.CFrame.Position - chamber.Position).Magnitude <= CHAMBER_ANIM_RANGE
	end
	return false
end

local function findChamberPart(): BasePart?
	local container = PlotLocator.root()
	if not container then
		return nil
	end
	local labModel = container:FindFirstChild(STATION_ID)
	if not (labModel and labModel:IsA("Model")) then
		return nil
	end
	local ch = labModel:FindFirstChild("Chamber", true)
	return if ch and ch:IsA("BasePart") then ch else nil
end

local function stopChamberAnim()
	if chamberAnimConn then
		chamberAnimConn:Disconnect()
		chamberAnimConn = nil
	end
end

local function syncChamberAnim()
	if chamberJobKey == "reveal" then
		return
	end
	local chamber = activeChamberPart
	local model = chamberModel
	local light = chamberLight
	local shouldRun = isAtBase()
		and chamber ~= nil
		and model ~= nil
		and chamber.Parent ~= nil
		and model.Parent ~= nil
		and isInChamberRange(chamber)

	if shouldRun and not chamberAnimConn and chamber and model then
		local c = chamber
		local m = model
		local l = light
		chamberAnimConn = RunService.Heartbeat:Connect(function()
			if not isAtBase() or not c.Parent or not m.Parent then
				stopChamberAnim()
				return
			end
			local t = os.clock() - chamberAnimT0
			local pos = c.Position + Vector3.new(0, math.sin(t * 2.1) * 0.28, 0)
			local spin = CFrame.Angles(0, t * 0.9, 0)
			m:PivotTo(CFrame.new(pos) * spin * CFrame.new(-chamberCenterOffset))
			if l then
				l.Brightness = 1.25 + math.sin(t * 2.6) * 0.35
			end
		end)
	elseif not shouldRun and chamberAnimConn then
		stopChamberAnim()
	end
end

local function clearChamber()
	stopChamberAnim()
	local positions: { Vector3 } = {}
	local color, size = Color3.new(1, 1, 1), 0.45
	for _, orb in fusionOrbs do
		if orb.Parent then
			table.insert(positions, orb.Position)
			color, size = orb.Color, orb.Size.X
		end
	end
	if #positions > 0 then
		fusionSnapshot = { at = os.clock(), positions = positions, color = color, size = size }
	end
	if chamberTrove then
		chamberTrove:Clean()
		chamberTrove = nil
	end
	chamberModel = nil
	chamberJobKey = nil
	chamberTimerText = nil
	chamberLight = nil
	chamberParticles = nil
	fusionOrbs = {}
end

local function fitScaleForChamber(model: Model, chamber: BasePart, stage: number): number
	model:ScaleTo(1)
	local _, size = model:GetBoundingBox()
	local maxDim = math.max(size.X, size.Y, size.Z, 0.5)
	local chamberSpan = math.min(chamber.Size.X, chamber.Size.Y, chamber.Size.Z)
	local targetBase = math.clamp(chamberSpan * 0.42, 1.4, 5.0)
	local stageFactor = CreatureLook.scaleFor(stage)
	return math.clamp((targetBase / maxDim) * stageFactor, 0.25, 3.0)
end

local function buildChamberTimerBillboard(anchor: BasePart, title: string, parent: Instance): TextLabel
	local bb: BillboardGui = make("BillboardGui", {
		Name = "EvolutionChamberTimer",
		Size = UDim2.fromOffset(220, 56),
		AlwaysOnTop = false,
		ResetOnSpawn = false,
		Parent = parent,
	})
	-- above the lab's sign, not over the chamber: the chamber cap hid it (humans 2026-12-01)
	StationBillboard.place(bb, anchor, anchor:FindFirstAncestor(STATION_ID) or parent)
	local card: Frame = make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Parent = bb,
	}, {
		corner(10),
		stroke(C.cyan, 0.25, 1.6),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 4),
			PaddingBottom = UDim.new(0, 4),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
		}),
	})
	makeLabel({
		Name = "Title",
		Text = string.upper(title),
		Font = FONT_HEAVY,
		TextSize = 11,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 18),
		Parent = card,
	})
	local timerLbl = makeLabel({
		Name = "Timer",
		Text = "EVOLVING...",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(1, 0, 0, 26),
		Parent = card,
	})
	return timerLbl
end

local function updateChamberTimerVisual(endsAt: number)
	local remaining = math.max(0, math.ceil(endsAt - serverNow()))
	local ready = remaining <= 0
	if chamberTimerText then
		chamberTimerText.Text = if ready then "READY TO CLAIM!" else NumberFormat.duration(remaining)
		chamberTimerText.TextColor3 = if ready then C.success else C.fg
	end
	if chamberLight then
		chamberLight.Color = if ready then C.success else C.cyan
	end
	if chamberParticles then
		chamberParticles.Color = if ready
			then ColorSequence.new(C.success, C.amber)
			else ColorSequence.new(C.cyan, C.violet)
	end
end

-- Fusion job in the Chamber: orbs of the input rarity orbit the centre and close in with progress.
local function syncFusionChamber(chamber: BasePart, job: any)
	local key = string.format("fusion|%s|%s", chamber:GetFullName(), job.id)
	if chamberJobKey == key and chamberTrove ~= nil then
		updateChamberTimerVisual(job.endsAt)
		return
	end
	clearChamber()

	local inRarity = Rarities.byId[job.inputRarity]
	if not inRarity then
		clearChamber()
		return
	end
	local outId = FusionRules.outputRarity(job.inputRarity)
	local outRarity = if outId then Rarities.get(outId) else nil
	local outName = if outRarity then outRarity.name else "?"
	-- Neon in a near-black rarity colour reads as a hole: use its second colour then
	local function glowColor(r: Rarities.Rarity): Color3
		local c = r.color
		local lum = 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
		return if lum < 0.3 and r.color2 then r.color2 else c
	end
	local orbColor = glowColor(inRarity)
	local trailEnd = if outRarity then glowColor(outRarity) else orbColor

	local trove = Trove.new()
	chamberTrove = trove
	chamberJobKey = key
	local parentTarget = chamber.Parent or workspace

	local anchor: Part = trove:Add(make("Part", {
		Name = "ChamberFxAnchor",
		Size = Vector3.new(0.4, 0.4, 0.4),
		CFrame = CFrame.new(chamber.Position),
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Transparency = 1,
		Parent = parentTarget,
	}))
	chamberLight = trove:Add(make("PointLight", {
		Color = C.cyan,
		Brightness = 1.4,
		Range = math.max(12, chamber.Size.Magnitude * 1.4),
		Parent = anchor,
	}))
	chamberParticles = trove:Add(make("ParticleEmitter", {
		Name = "FusionEnergy",
		Texture = SPARKLE_TEX,
		Rate = 8,
		Lifetime = NumberRange.new(0.8, 1.3),
		Speed = NumberRange.new(0.6, 1.6),
		SpreadAngle = Vector2.new(180, 180),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.1),
			NumberSequenceKeypoint.new(0.5, 0.28),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(1, 1),
		}),
		LightEmission = 1,
		Color = ColorSequence.new(C.cyan, C.violet),
		Parent = anchor,
	}))
	chamberTimerText = buildChamberTimerBillboard(
		anchor,
		string.format("Fusing %d %s -> %s", job.count, inRarity.name, outName),
		anchor
	)
	updateChamberTimerVisual(job.endsAt)

	local span = math.min(chamber.Size.X, chamber.Size.Y, chamber.Size.Z)
	local rMax = math.clamp(span * 0.36, 1.0, 3.2)
	local rMin = math.clamp(span * 0.12, 0.35, 1.0)
	local orbSize = math.clamp(span * 0.09, 0.3, 0.7)
	local n = math.clamp(math.floor(job.count), 1, FUSION_MAX_ORBS)
	local orbs: { BasePart } = {}
	for i = 1, n do
		local orb: Part = trove:Add(make("Part", {
			Name = "FusionOrb",
			Shape = Enum.PartType.Ball,
			Material = Enum.Material.Neon,
			Color = orbColor,
			Size = Vector3.one * orbSize,
			CFrame = CFrame.new(chamber.Position),
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
			Parent = parentTarget,
		}))
		-- a short trail that fades from the input colour to the output rarity's colour
		local a0 = make("Attachment", { Position = Vector3.new(0, orbSize * 0.3, 0), Parent = orb })
		local a1 = make("Attachment", { Position = Vector3.new(0, -orbSize * 0.3, 0), Parent = orb })
		make("Trail", {
			Attachment0 = a0,
			Attachment1 = a1,
			Lifetime = 0.35,
			LightEmission = 1,
			FaceCamera = true,
			Color = ColorSequence.new(orbColor, trailEnd),
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.25),
				NumberSequenceKeypoint.new(1, 1),
			}),
			Parent = orb,
		})
		orbs[i] = orb
	end
	fusionOrbs = orbs

	local t0 = os.clock()
	local startedAt: number = job.startedAt
	local length = math.max(1, (job.endsAt :: number) - startedAt)
	trove:Connect(RunService.Heartbeat, function()
		if not chamber.Parent or not isInChamberRange(chamber) then
			return
		end
		local t = os.clock() - t0
		local progress = math.clamp((serverNow() - startedAt) / length, 0, 1)
		local ready = progress >= 1
		local r = rMax + (rMin - rMax) * progress
		local speed = if ready then 2.6 else 0.9 + progress * 1.1
		local centre = chamber.Position
		for i, orb in orbs do
			local a = t * speed + (i - 1) * (2 * math.pi / n)
			local y = math.sin(t * 1.7 + i * 1.3) * r * 0.35
			orb.CFrame = CFrame.new(centre + Vector3.new(math.cos(a) * r, y, math.sin(a) * r))
			if ready then
				orb.Size = Vector3.one * orbSize * (1 + 0.18 * math.sin(t * 6 + i))
			end
		end
	end)
end

local function syncChamber()
	if not isAtBase() then
		clearChamber()
		return
	end
	-- Keep the post-claim reveal intact until its short hold ends
	if os.clock() < revealUntil then
		return
	end

	local chamber = findChamberPart()
	activeChamberPart = chamber
	local data = DataController.get()
	local job = activeJobOf(data)

	if chamber and not job then
		local fusion = activeFusionOf(data)
		if fusion then
			syncFusionChamber(chamber, fusion)
			return
		end
	end
	if not chamber or not job then
		clearChamber()
		return
	end

	local def = Creatures.byId[job.creatureId]
	if not def then
		clearChamber()
		return
	end

	local topMod = if job.keepModifiers and #job.keepModifiers > 0 then job.keepModifiers[1] else ""
	local key = string.format("%s|%s|%d|%s", chamber:GetFullName(), job.uid, job.fromStage, topMod)
	if chamberJobKey == key and chamberTrove ~= nil then
		updateChamberTimerVisual(job.endsAt)
		syncChamberAnim()
		return
	end

	clearChamber()

	local model, modCleanup = cloneCreatureVisual(def, job.fromStage, if topMod ~= "" then topMod else nil, false)
	if not model then
		if modCleanup then
			modCleanup()
		end
		return
	end

	local trove = Trove.new()
	chamberTrove = trove
	chamberJobKey = key
	trove:Add(model)
	if modCleanup then
		trove:Add(modCleanup)
	end

	local scale = fitScaleForChamber(model, chamber, job.fromStage)
	model:ScaleTo(scale)
	local box = model:GetBoundingBox()
	local centerOffset = box.Position - model:GetPivot().Position

	local anchor: Part = trove:Add(make("Part", {
		Name = "ChamberFxAnchor",
		Size = Vector3.new(0.4, 0.4, 0.4),
		CFrame = CFrame.new(chamber.Position),
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Transparency = 1,
		Parent = chamber.Parent or workspace,
	}))

	local light: PointLight = trove:Add(make("PointLight", {
		Color = C.cyan,
		Brightness = 1.4,
		Range = math.max(12, chamber.Size.Magnitude * 1.4),
		Parent = anchor,
	}))
	chamberLight = light

	local particles: ParticleEmitter = trove:Add(make("ParticleEmitter", {
		Name = "EvolveEnergy",
		Texture = SPARKLE_TEX,
		Rate = 10,
		Lifetime = NumberRange.new(0.9, 1.5),
		Speed = NumberRange.new(0.8, 2.0),
		SpreadAngle = Vector2.new(35, 35),
		Acceleration = Vector3.new(0, 1.8, 0),
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.12),
			NumberSequenceKeypoint.new(0.5, 0.34),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.2),
			NumberSequenceKeypoint.new(1, 1),
		}),
		LightEmission = 1,
		Color = ColorSequence.new(C.cyan, C.violet),
		Parent = anchor,
	}))
	chamberParticles = particles

	chamberTimerText = buildChamberTimerBillboard(
		anchor,
		string.format("%s  S%d -> S%d", def.name, job.fromStage, job.toStage),
		anchor
	)
	updateChamberTimerVisual(job.endsAt)

	model:PivotTo(CFrame.new(chamber.Position) * CFrame.new(-centerOffset))
	model.Parent = chamber.Parent or workspace
	chamberModel = model
	chamberCenterOffset = centerOffset
	chamberAnimT0 = os.clock()
	syncChamberAnim()
end

-- Plays a glow burst + sparkle explosion inside `Chamber` and pops the evolved creature to its new size.
local function playClaimReveal(creatureId: string, newStage: number, modifiers: { string }?, soundKey: string?)
	if soundKey then
		AudioController.play(soundKey)
	end
	local chamber = findChamberPart() or activeChamberPart
	if not chamber or not chamber.Parent or not isAtBase() then
		return
	end
	local def = Creatures.byId[creatureId]
	if not def then
		return
	end

	clearChamber()
	revealUntil = os.clock() + REVEAL_HOLD

	local topMod = if modifiers and #modifiers > 0 then modifiers[1] else nil
	local model, modCleanup = cloneCreatureVisual(def, newStage, topMod, false)
	local trove = Trove.new()
	chamberTrove = trove
	chamberJobKey = "reveal"

	local parentTarget = chamber.Parent or workspace
	local rarity = Rarities.get(def.rarity)
	local burstColor = rarity.color:Lerp(C.amber, 0.35)

	-- 1. Expanding neon glow burst sphere
	local chamberSpan = math.min(chamber.Size.X, chamber.Size.Y, chamber.Size.Z)
	local endDiameter = math.clamp(chamberSpan * 1.45, 4, 14)
	local sphere: Part = trove:Add(make("Part", {
		Name = "EvolveGlowBurst",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.Neon,
		Color = burstColor,
		Transparency = 0.25,
		Size = Vector3.new(1, 1, 1),
		CFrame = CFrame.new(chamber.Position),
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Parent = parentTarget,
	}))
	TweenService:Create(sphere, TweenInfo.new(0.65, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(endDiameter, endDiameter, endDiameter),
		Transparency = 1,
	}):Play()

	-- 2. Bright flash PointLight + one-shot sparkle burst
	local anchor: Part = trove:Add(make("Part", {
		Name = "RevealFxAnchor",
		Size = Vector3.new(0.4, 0.4, 0.4),
		CFrame = CFrame.new(chamber.Position),
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		Transparency = 1,
		Parent = parentTarget,
	}))
	local flash: PointLight = trove:Add(make("PointLight", {
		Color = burstColor,
		Brightness = 4.2,
		Range = math.max(18, chamberSpan * 2.5),
		Parent = anchor,
	}))
	TweenService:Create(flash, TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Brightness = 1.4,
	}):Play()

	local burst: ParticleEmitter = trove:Add(make("ParticleEmitter", {
		Name = "ClaimSparkles",
		Texture = SPARKLE_TEX,
		Rate = 0,
		Lifetime = NumberRange.new(0.6, 1.25),
		Speed = NumberRange.new(4, 10),
		SpreadAngle = Vector2.new(180, 180),
		Drag = 2.5,
		Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.55),
			NumberSequenceKeypoint.new(1, 0),
		}),
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(1, 1),
		}),
		LightEmission = 1,
		Color = ColorSequence.new(Color3.new(1, 1, 1), burstColor),
		Parent = anchor,
	}))
	burst:Emit(28)

	-- 3. Evolved creature popping to its new stage scale
	if model then
		trove:Add(model)
		if modCleanup then
			trove:Add(modCleanup)
		end

		local targetScale = fitScaleForChamber(model, chamber, newStage)
		local startScale = math.max(0.15, targetScale * 0.55)
		model:ScaleTo(startScale)
		model.Parent = parentTarget

		local popDuration = 0.52
		local popDone = false
		local finalCenterOffset = Vector3.zero
		local t0 = os.clock()
		local revealConn: RBXScriptConnection? = nil
		revealConn = trove:Connect(RunService.Heartbeat, function()
			if not isAtBase() or not chamber.Parent or not model.Parent then
				if revealConn then
					revealConn:Disconnect()
					revealConn = nil
				end
				return
			end
			if not isInChamberRange(chamber) then
				return
			end
			local t = os.clock() - t0
			local centerOffset: Vector3
			if not popDone then
				if t >= popDuration then
					popDone = true
					model:ScaleTo(targetScale)
					local box = model:GetBoundingBox()
					finalCenterOffset = box.Position - model:GetPivot().Position
					centerOffset = finalCenterOffset
				else
					local alpha = math.clamp(t / popDuration, 0, 1)
					local eased = TweenService:GetValue(alpha, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
					local curScale = math.max(0.1, startScale + (targetScale - startScale) * eased)
					model:ScaleTo(curScale)
					local box = model:GetBoundingBox()
					centerOffset = box.Position - model:GetPivot().Position
				end
			else
				centerOffset = finalCenterOffset
			end
			local pos = chamber.Position + Vector3.new(0, math.sin(t * 2.8) * 0.22, 0)
			local spin = CFrame.Angles(0, t * 1.4, 0)
			model:PivotTo(CFrame.new(pos) * spin * CFrame.new(-centerOffset))
		end)
	elseif modCleanup then
		modCleanup()
	end

	task.delay(REVEAL_HOLD, function()
		if chamberTrove == trove then
			revealUntil = 0
			syncChamber()
		end
	end)
end

-- Fusion claim: the orbs merge into the Chamber's centre, then the glow burst pops the new creature.
-- FusionLabController already played the FusionClaim sound. The orbs are rebuilt from the current ones
-- (or a fresh small ring), because the lab data change may clear the job's Chamber first.
local closePanel: () -> () = function() end -- set to `close` once it is defined below

local function playFusionReveal(reply: FusionLabController.ClaimReply)
	local chamber = findChamberPart() or activeChamberPart
	local def = Creatures.byId[reply.creatureId]
	if not chamber or not chamber.Parent or not isAtBase() or not def then
		return
	end
	-- the panels' backdrop would hide the Chamber: close them so the reveal is seen
	FusionLabController.close()
	closePanel()
	local starts: { Vector3 } = {}
	local orbSize = 0.45
	local orbColor = C.cyan
	for _, orb in fusionOrbs do
		if orb.Parent then
			table.insert(starts, orb.Position)
			orbSize = orb.Size.X
			orbColor = orb.Color
		end
	end
	local snap = fusionSnapshot
	if #starts == 0 and snap and os.clock() - snap.at <= FUSION_SNAPSHOT_MAX_AGE then
		starts = table.clone(snap.positions)
		orbSize = snap.size
		orbColor = snap.color
	end
	fusionSnapshot = nil
	if #starts == 0 then
		local r = math.clamp(math.min(chamber.Size.X, chamber.Size.Y, chamber.Size.Z) * 0.2, 0.5, 1.4)
		for i = 1, 5 do
			local a = (i - 1) * (2 * math.pi / 5)
			table.insert(starts, chamber.Position + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r))
		end
	end

	clearChamber()
	revealUntil = os.clock() + FUSION_MERGE_TIME + REVEAL_HOLD
	local trove = Trove.new()
	chamberTrove = trove
	chamberJobKey = "reveal"
	local merge = TweenInfo.new(FUSION_MERGE_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	for _, pos in starts do
		local orb: Part = trove:Add(make("Part", {
			Name = "FusionOrb",
			Shape = Enum.PartType.Ball,
			Material = Enum.Material.Neon,
			Color = orbColor,
			Size = Vector3.one * orbSize,
			CFrame = CFrame.new(pos),
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
			Parent = chamber.Parent or workspace,
		}))
		TweenService:Create(orb, merge, {
			CFrame = CFrame.new(chamber.Position),
			Size = Vector3.one * (orbSize * 0.4),
			Color = Color3.new(1, 1, 1),
		}):Play()
	end
	task.delay(FUSION_MERGE_TIME, function()
		if chamberTrove ~= trove then
			return
		end
		playClaimReveal(reply.creatureId, 1, reply.modifiers, nil)
		local revealTrove = chamberTrove
		if not revealTrove or revealTrove == trove or chamberJobKey ~= "reveal" then
			return
		end
		-- name card above the sign while the new creature shows
		local mod = if reply.modifiers and reply.modifiers[1] then Modifiers.byId[reply.modifiers[1]] else nil
		local size = if typeof(reply.size) == "string" and reply.size ~= "Normal" then reply.size else nil
		local anchor: Part = revealTrove:Add(make("Part", {
			Name = "RevealCardAnchor",
			Size = Vector3.new(0.4, 0.4, 0.4),
			CFrame = CFrame.new(chamber.Position),
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Transparency = 1,
			Parent = chamber.Parent or workspace,
		}))
		local nameLbl =
			buildChamberTimerBillboard(anchor, if size then "New creature · " .. size else "New creature!", anchor)
		nameLbl.Text = if mod then mod.name .. " " .. def.name else def.name
		nameLbl.TextColor3 = if mod then mod.color else C.success
	end)
end

----------------------------------------------------------------------------
-- Creature list & UI refresh
----------------------------------------------------------------------------
local function collectPickerEntries(data: any): { PickerEntry }
	local out: { PickerEntry } = {}
	if typeof(data) ~= "table" or typeof(data.creatures) ~= "table" then
		return out
	end

	-- Pre-compute per-species eligible duplicate counts in O(N) instead of calling
	-- EvolutionRules.eligibleDuplicates (O(N log N)) inside the loop.
	local companions = EvolutionRules.equippedCompanionSet(data)
	local habitat = EvolutionRules.habitatSet(data)
	local evolving = EvolutionRules.evolvingUidSet(data)
	local speciesEligTotal: { [string]: number } = {}
	local speciesSkippedComp: { [string]: number } = {}
	local isSelfElig: { [string]: boolean } = {}
	local isSelfSkippedComp: { [string]: boolean } = {}

	for uid, owned in data.creatures do
		if
			typeof(uid) == "string"
			and typeof(owned) == "table"
			and typeof(owned.id) == "string"
			and not (owned :: any).inCargo
			and not evolving[uid]
			and not habitat[uid]
			and EvolutionRules.stageOf(owned) == 1
		then
			if companions[uid] then
				speciesSkippedComp[owned.id] = (speciesSkippedComp[owned.id] or 0) + 1
				isSelfSkippedComp[uid] = true
			else
				speciesEligTotal[owned.id] = (speciesEligTotal[owned.id] or 0) + 1
				isSelfElig[uid] = true
			end
		end
	end

	for uid, owned in data.creatures do
		if typeof(uid) == "string" and typeof(owned) == "table" and typeof(owned.id) == "string" then
			local def = Creatures.byId[owned.id]
			if def then
				local rarity = Rarities.get(def.rarity)
				local stage = EvolutionRules.stageOf(owned)
				local isMax = stage >= Evolution.maxStage
				local step = EvolutionRules.stepFor(stage)
				local needed = if step then step.duplicates else 0
				local eligCount = (speciesEligTotal[owned.id] or 0) - (if isSelfElig[uid] then 1 else 0)
				local skippedComp = (speciesSkippedComp[owned.id] or 0) - (if isSelfSkippedComp[uid] then 1 else 0)
				local ready = not isMax and eligCount >= needed
				table.insert(out, {
					uid = uid,
					owned = owned,
					def = def,
					rarity = rarity,
					stage = stage,
					isMax = isMax,
					eligibleCount = eligCount,
					neededCount = needed,
					ready = ready,
					skippedCompanions = skippedComp,
					buddy = companions[uid] == true,
					habitat = habitat[uid] == true,
					evolving = evolving[uid] == true,
					count = 1,
					uids = { uid },
				})
			end
		end
	end

	table.sort(out, function(a: PickerEntry, b: PickerEntry): boolean
		if a.isMax ~= b.isMax then
			return not a.isMax
		end
		if a.ready ~= b.ready then
			return a.ready
		end
		if a.rarity.rank ~= b.rarity.rank then
			return a.rarity.rank > b.rarity.rank
		end
		if a.stage ~= b.stage then
			return a.stage > b.stage
		end
		if a.eligibleCount ~= b.eligibleCount then
			return a.eligibleCount > b.eligibleCount
		end
		if a.def.name ~= b.def.name then
			return a.def.name < b.def.name
		end
		return a.uid < b.uid
	end)

	-- One row per set of identical creatures (#909); the row stands for the lowest uid.
	local items: { any } = {}
	for _, e in out do
		table.insert(items, {
			uid = e.uid,
			id = e.owned.id,
			stage = e.stage,
			size = e.owned.size,
			modifiers = e.owned.modifiers,
			buddy = e.buddy,
			habitat = e.habitat,
			evolving = e.evolving,
			entry = e,
		})
	end
	local grouped: { PickerEntry } = {}
	for _, g in EvolutionGroups.group(items) do
		local entry: PickerEntry = (g.rep :: any).entry
		entry.count = g.count
		entry.uids = g.uids
		table.insert(grouped, entry)
	end

	return grouped
end

local refresh: () -> ()

local function refreshActiveJobTimer(job: Types.EvolutionJob)
	local now = serverNow()
	local total = math.max(1, job.endsAt - job.startedAt)
	local remaining = math.max(0, math.ceil(job.endsAt - now))
	local ready = remaining <= 0
	local progress = math.clamp((now - job.startedAt) / total, 0, 1)

	if activeTimerLabel then
		if ready then
			activeTimerLabel.Text = "READY TO CLAIM!"
			activeTimerLabel.TextColor3 = C.success
		else
			activeTimerLabel.Text = string.format("%s remaining  (continues offline)", NumberFormat.duration(remaining))
			activeTimerLabel.TextColor3 = C.cyan
		end
	end
	if activeBarFill then
		activeBarFill.Size = UDim2.fromScale(if ready then 1 else progress, 1)
		activeBarFill.BackgroundColor3 = if ready then C.success else C.cyan
	end
	if claimBtn then
		local atBase = isAtBase()
		if busy then
			claimBtn.Text = "..."
			claimBtn.BackgroundColor3 = C.disabled
			claimBtn.TextColor3 = C.muted
			claimBtn.AutoButtonColor = false
		elseif not atBase then
			claimBtn.Text = "RETURN TO BASE"
			claimBtn.BackgroundColor3 = C.disabled
			claimBtn.TextColor3 = C.amber
			claimBtn.AutoButtonColor = false
		elseif ready then
			claimBtn.Text = string.format("CLAIM STAGE %d!", job.toStage)
			claimBtn.BackgroundColor3 = C.success
			claimBtn.TextColor3 = C.cyanDark
			claimBtn.AutoButtonColor = true
		else
			claimBtn.Text = "EVOLVING..."
			claimBtn.BackgroundColor3 = C.disabled
			claimBtn.TextColor3 = C.muted
			claimBtn.AutoButtonColor = false
		end
	end
end

local function refreshActiveView(job: Types.EvolutionJob)
	local def = Creatures.byId[job.creatureId]
	local rarity = if def then Rarities.get(def.rarity) else nil

	if activeName then
		activeName.Text = if def then def.name else job.creatureId
	end
	if activeStageLine then
		local rarityName = if rarity then string.upper(rarity.name) .. "  |  " else ""
		activeStageLine.Text = string.format("%sSTAGE %d  ->  STAGE %d", rarityName, job.fromStage, job.toStage)
		activeStageLine.TextColor3 = if rarity then RarityText.color(rarity) else C.cyan
	end
	if activeModLine then
		local modText, modCol = formatModifierText(job.keepModifiers)
		activeModLine.Text = "Kept modifier: " .. modText
		activeModLine.TextColor3 = modCol
	end
	if activeStatsLine and def then
		local boostFrom = formatBoostValue(def.id, job.fromStage)
		local boostTo = formatBoostValue(def.id, job.toStage)
		local incMultFrom = EconomyRules.stageIncomeMult(job.fromStage)
		local incMultTo = EconomyRules.stageIncomeMult(job.toStage)
		activeStatsLine.Text =
			string.format("Boost: %s -> %s   |   Income: x%g -> x%g", boostFrom, boostTo, incMultFrom, incMultTo)
	end
	if activeVpBadge then
		activeVpBadge.Text = string.format("STAGE %d PREVIEW", job.toStage)
	end

	local topMod = if job.keepModifiers and #job.keepModifiers > 0 then job.keepModifiers[1] else nil
	updateViewportPreview(activeVp, activeCam, activeFallback, def, job.toStage, topMod)
	refreshActiveJobTimer(job)
end

local function refreshCoinsAndCost()
	local data = DataController.get()
	local coins = if data and typeof(data.coins) == "number" then data.coins else 0
	if coinsLabel then
		coinsLabel.Text = NumberFormat.coins(coins, true)
	end
	if not data or activeJobOf(data) ~= nil then
		return
	end
	if not lastDetailHasEntry then
		if startBtn then
			startBtn.Text = "SELECT A CREATURE"
			startBtn.BackgroundColor3 = C.disabled
			startBtn.TextColor3 = C.muted
			startBtn.AutoButtonColor = false
		end
		return
	end
	local quote = lastDetailQuote
	if lastDetailIsMax or not quote then
		if startBtn then
			startBtn.Text = "MAX STAGE"
			startBtn.BackgroundColor3 = C.disabled
			startBtn.TextColor3 = C.amber
			startBtn.AutoButtonColor = false
		end
		return
	end
	local enoughDups = lastDetailEligCount >= quote.duplicates
	local enoughCoins = coins >= quote.coins
	if detailCoinsVal then
		detailCoinsVal.Text = NumberFormat.coins(quote.coins, true)
		detailCoinsVal.TextColor3 = if enoughCoins then C.amber else C.danger
	end
	if startBtn then
		local atBase = isAtBase()
		if busy then
			startBtn.Text = "..."
			startBtn.BackgroundColor3 = C.disabled
			startBtn.TextColor3 = C.muted
			startBtn.AutoButtonColor = false
		elseif not atBase then
			startBtn.Text = "RETURN TO BASE"
			startBtn.BackgroundColor3 = C.disabled
			startBtn.TextColor3 = C.amber
			startBtn.AutoButtonColor = false
		elseif not enoughDups then
			local need = quote.duplicates - lastDetailEligCount
			startBtn.Text = string.format("NEED %d MORE DUPLICATE%s", need, if need == 1 then "" else "S")
			startBtn.BackgroundColor3 = C.disabled
			startBtn.TextColor3 = C.danger
			startBtn.AutoButtonColor = false
		elseif not enoughCoins then
			startBtn.Text = "NOT ENOUGH COINS"
			startBtn.BackgroundColor3 = C.disabled
			startBtn.TextColor3 = C.danger
			startBtn.AutoButtonColor = false
		else
			startBtn.Text = string.format("EVOLVE TO STAGE %d", quote.toStage)
			startBtn.BackgroundColor3 = C.cyan
			startBtn.TextColor3 = C.cyanDark
			startBtn.AutoButtonColor = true
		end
	end
end

local function refreshPickerDetail(data: any, entry: PickerEntry?)
	if not entry then
		lastDetailHasEntry = false
		lastDetailIsMax = false
		lastDetailQuote = nil
		lastDetailEligCount = 0
		updateViewportPreview(detailVp, detailCam, detailFallback, nil, 1, nil)
		if detailName then
			detailName.Text = "No creatures yet"
		end
		if detailRarity then
			detailRarity.Text = "Catch creatures in flight to evolve them here"
			detailRarity.TextColor3 = C.muted
		end
		if detailStageLine then
			detailStageLine.Text = ""
		end
		if detailBoostLine then
			detailBoostLine.Text = ""
		end
		if detailIncomeLine then
			detailIncomeLine.Text = ""
		end
		if detailModLine then
			detailModLine.Text = ""
		end
		if detailDupsVal then
			detailDupsVal.Text = "-"
			detailDupsVal.TextColor3 = C.muted
		end
		if detailDupsHint then
			detailDupsHint.Text = ""
		end
		if detailCoinsVal then
			detailCoinsVal.Text = "-"
			detailCoinsVal.TextColor3 = C.muted
		end
		if detailTimeVal then
			detailTimeVal.Text = "-"
			detailTimeVal.TextColor3 = C.muted
		end
		refreshCoinsAndCost()
		return
	end

	local def = entry.def
	local rarity = entry.rarity
	local curStage = entry.stage
	local nextStage = if entry.isMax then curStage else curStage + 1

	local eligUids, skippedComp = EvolutionRules.eligibleDuplicates(data, entry.uid)
	local pickedDups: { string } = {}
	local dupModLists: { { string }? } = {}
	local habitatSet = EvolutionRules.habitatSet(data)
	for i = 1, math.min(entry.neededCount, #eligUids) do
		local dUid = eligUids[i]
		table.insert(pickedDups, dUid)
		local dOwned = data.creatures[dUid]
		if dOwned then
			table.insert(dupModLists, dOwned.modifiers)
		end
	end

	local keepMods = if entry.isMax
		then EvolutionRules.bestModifiers(entry.owned.modifiers, nil)
		else EvolutionRules.bestModifiers(entry.owned.modifiers, dupModLists)
	local topMod = if #keepMods > 0 then keepMods[1] else nil
	local totals = EvolutionRules.boostTotalsExcluding(data, pickedDups)
	local quote = if entry.isMax then nil else EvolutionRules.quoteFor(def.id, curStage, totals)

	lastDetailHasEntry = true
	lastDetailIsMax = entry.isMax
	lastDetailQuote = quote
	lastDetailEligCount = #eligUids

	if detailName then
		detailName.Text = def.name
	end
	if detailRarity then
		detailRarity.Text = string.upper(rarity.name)
		detailRarity.TextColor3 = RarityText.color(rarity)
	end
	if detailStageLine then
		detailStageLine.Text = if entry.isMax
			then string.format("STAGE %d / %d  (MAX)", curStage, Evolution.maxStage)
			else string.format("STAGE %d  ->  STAGE %d", curStage, nextStage)
		detailStageLine.TextColor3 = if entry.isMax then C.amber else C.cyan
	end
	if detailVpBadge and detailVpBadgeFrame then
		if entry.isMax then
			detailVpBadge.Text = "MAX STAGE 3"
			detailVpBadgeFrame.BackgroundColor3 = C.amber
		else
			detailVpBadge.Text = string.format("STAGE %d LOOK", nextStage)
			detailVpBadgeFrame.BackgroundColor3 = C.violet
		end
	end

	-- Boost & income preview
	local curBoost = formatBoostValue(def.id, curStage)
	local nextBoost = formatBoostValue(def.id, nextStage)
	if detailBoostLine then
		detailBoostLine.Text = if entry.isMax
			then "Boost: " .. curBoost
			else string.format("Boost: %s  ->  %s", curBoost, nextBoost)
		detailBoostLine.TextColor3 = C.success
	end

	local inHab = habitatSet[entry.uid] == true
	local curRate = EconomyRules.creatureIncomePerSecond(entry.owned, inHab)
	local nextOwned: EconomyRules.Owned = {
		id = def.id,
		stage = nextStage,
		modifiers = keepMods,
		size = entry.owned.size,
	}
	local nextRate = EconomyRules.creatureIncomePerSecond(nextOwned, inHab)
	if detailIncomeLine then
		detailIncomeLine.Text = if entry.isMax
			then string.format("Income: %s  (x%g)", formatRate(curRate), EconomyRules.stageIncomeMult(curStage))
			else string.format(
				"Income: %s -> %s  (x%g)",
				formatRate(curRate),
				formatRate(nextRate),
				EconomyRules.stageIncomeMult(nextStage)
			)
		detailIncomeLine.TextColor3 = C.amber
	end

	if detailModLine then
		local modText, modCol = formatModifierText(keepMods)
		detailModLine.Text = (if entry.isMax then "Modifier: " else "Keeps highest modifier: ") .. modText
		detailModLine.TextColor3 = modCol
	end

	updateViewportPreview(detailVp, detailCam, detailFallback, def, nextStage, topMod)

	-- Requirements
	if entry.isMax or not quote then
		if detailDupsVal then
			detailDupsVal.Text = "MAX"
			detailDupsVal.TextColor3 = C.amber
		end
		if detailDupsHint then
			detailDupsHint.Text = "This creature has reached Stage 3"
			detailDupsHint.TextColor3 = C.muted
		end
		if detailCoinsVal then
			detailCoinsVal.Text = "MAX"
			detailCoinsVal.TextColor3 = C.muted
		end
		if detailTimeVal then
			detailTimeVal.Text = "-"
			detailTimeVal.TextColor3 = C.muted
		end
		refreshCoinsAndCost()
		return
	end

	local enoughDups = #eligUids >= quote.duplicates
	if detailDupsVal then
		detailDupsVal.Text = string.format("%d / %d", #eligUids, quote.duplicates)
		detailDupsVal.TextColor3 = if enoughDups then C.success else C.danger
	end
	if detailDupsHint then
		local hints: { string } = {}
		if skippedComp > 0 then
			table.insert(hints, string.format("%d companion excluded", skippedComp))
		end
		detailDupsHint.Text = table.concat(hints, " · ")
		detailDupsHint.TextColor3 = if skippedComp > 0 then C.amber else C.muted
	end
	if detailTimeVal then
		if quote.duration < quote.baseDuration then
			local pct = math.floor((1 - quote.duration / quote.baseDuration) * 100 + 0.5)
			detailTimeVal.Text = string.format("%s (-%d%%)", NumberFormat.duration(quote.duration), pct)
			detailTimeVal.TextColor3 = C.violet
		else
			detailTimeVal.Text = NumberFormat.duration(quote.duration)
			detailTimeVal.TextColor3 = C.fg
		end
	end

	refreshCoinsAndCost()
end

local function createPickerSlot(parent: Frame): PickerCardSlot
	local card: TextButton = make("TextButton", {
		Name = "CreatureSlot",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = true,
		Visible = false,
		ZIndex = 5,
		Parent = parent,
	}, {
		corner(9),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 10),
		}),
	})
	local cardStroke = stroke(C.muted, 0.55, 1.2)
	cardStroke.Parent = card

	local bar: Frame = make("Frame", {
		Name = "RarityBar",
		BackgroundColor3 = C.muted,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(-6, 2),
		Size = UDim2.new(0, 4, 1, -4),
		ZIndex = 6,
		Parent = card,
	}, { corner(2) })

	local nameLabel = makeLabel({
		Name = "Name",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.fg,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(4, 2),
		Size = UDim2.new(0.66, 0, 0, 22),
		ZIndex = 6,
		Parent = card,
	})

	local metaLabel = makeLabel({
		Name = "Meta",
		Text = "",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(4, 28),
		Size = UDim2.new(0.64, 0, 0, 20),
		ZIndex = 6,
		Parent = card,
	})

	local badgeLabel = makeLabel({
		Name = "StatusBadge",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 13,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.new(0.36, 0, 0, 24),
		ZIndex = 6,
		Parent = card,
	})

	local slot: PickerCardSlot = {
		root = card,
		stroke = cardStroke,
		bar = bar,
		nameLabel = nameLabel,
		metaLabel = metaLabel,
		badgeLabel = badgeLabel,
		uid = nil,
	}

	if guiTrove then
		guiTrove:Connect(card.Activated, function()
			local uid = slot.uid
			if uid and selectedUid ~= uid then
				AudioController.play("Click")
				selectedUid = uid
				if pickerGrid then
					pickerGrid:refreshVisible()
				end
				refreshPickerDetail(DataController.get(), entryByUid[uid])
			end
		end)
	end

	return slot
end

local function bindPickerSlot(slot: PickerCardSlot, entry: PickerEntry, _index: number)
	slot.uid = entry.uid
	local isSelected = entry.uid == selectedUid

	slot.root.BackgroundColor3 = if isSelected then Color3.fromRGB(24, 42, 72) else C.inset
	slot.stroke.Color = if isSelected then C.cyan else entry.rarity.color
	slot.stroke.Transparency = if isSelected then 0.05 else 0.55
	slot.stroke.Thickness = if isSelected then 2 else 1.2
	slot.bar.BackgroundColor3 = entry.rarity.color
	slot.nameLabel.Text = if entry.count > 1
		then string.format("%s x%d", entry.def.name, entry.count)
		else entry.def.name

	local parts = { string.format("Stage %d", entry.stage) }
	if entry.owned.size and entry.owned.size ~= "" and entry.owned.size ~= "Normal" then
		table.insert(parts, entry.owned.size)
	end
	if entry.owned.modifiers then
		for _, modId in entry.owned.modifiers do
			local m = Modifiers.byId[modId]
			table.insert(parts, if m then m.name else modId)
		end
	end
	if entry.buddy then
		table.insert(parts, "Buddy")
	end
	if entry.habitat then
		table.insert(parts, "In aquarium")
	end
	slot.metaLabel.Text = table.concat(parts, " · ")

	if entry.isMax then
		slot.badgeLabel.Text = "MAX S3"
		slot.badgeLabel.TextColor3 = C.amber
	elseif entry.ready then
		slot.badgeLabel.Text = string.format("%d/%d READY", entry.eligibleCount, entry.neededCount)
		slot.badgeLabel.TextColor3 = C.success
	else
		slot.badgeLabel.Text = string.format("%d/%d dups", entry.eligibleCount, entry.neededCount)
		slot.badgeLabel.TextColor3 = C.muted
	end
end

local function unbindPickerSlot(slot: PickerCardSlot)
	slot.uid = nil
end

local function refreshPickerList(data: any)
	cachedEntries = collectPickerEntries(data)
	table.clear(entryByUid)
	table.clear(entryByMemberUid)
	for _, e in cachedEntries do
		entryByUid[e.uid] = e
		for _, u in e.uids do
			entryByMemberUid[u] = e
		end
	end

	if emptyListLabel then
		emptyListLabel.Visible = #cachedEntries == 0
	end

	-- Keep selection if still owned; otherwise auto-select the first entry
	local chosen: PickerEntry? = if selectedUid then entryByMemberUid[selectedUid] else nil
	if chosen then
		selectedUid = chosen.uid
	end
	if not chosen and #cachedEntries > 0 then
		local first = cachedEntries[1]
		chosen = first
		selectedUid = first.uid
	elseif not chosen then
		selectedUid = nil
	end

	if pickerGrid then
		pickerGrid:setItems(cachedEntries)
	end

	refreshPickerDetail(data, chosen)
end

refresh = function()
	local data = DataController.get()
	local coins = if data and typeof(data.coins) == "number" then data.coins else 0
	if coinsLabel then
		coinsLabel.Text = NumberFormat.coins(coins, true)
	end
	if not data then
		return
	end

	local job = activeJobOf(data)
	if pickerRoot then
		pickerRoot.Visible = job == nil
	end
	if activeRoot then
		activeRoot.Visible = job ~= nil
	end

	if job then
		refreshActiveView(job)
	else
		refreshPickerList(data)
	end
end

----------------------------------------------------------------------------
-- Remote actions (StartEvolution / ClaimEvolution)
----------------------------------------------------------------------------
local function onStartClicked()
	if busy or not isOpen then
		return
	end
	local data = DataController.get()
	if not data or not selectedUid then
		return
	end
	if not isAtBase() then
		setStatus(friendlyReason("busy"), C.amber, 2.5)
		refresh()
		return
	end
	local owned = data.creatures and data.creatures[selectedUid]
	if not owned then
		refresh()
		return
	end
	local stage = EvolutionRules.stageOf(owned)
	local step = EvolutionRules.stepFor(stage)
	if not step then
		setStatus(friendlyReason("max_stage"), C.amber, 2.5)
		return
	end
	local elig = EvolutionRules.eligibleDuplicates(data, selectedUid)
	if #elig < step.duplicates then
		setStatus(friendlyReason("not_enough_duplicates"), C.danger, 2.5)
		return
	end
	local pickedDups: { string } = {}
	for i = 1, step.duplicates do
		pickedDups[i] = elig[i]
	end
	local totals = EvolutionRules.boostTotalsExcluding(data, pickedDups)
	local precheck = EvolutionRules.validateStart(data, selectedUid, pickedDups, totals, false)
	if not precheck.ok then
		setStatus(friendlyReason(precheck.reason), C.danger, 2.5)
		refresh()
		return
	end

	local targetUid = selectedUid
	local def = Creatures.byId[owned.id]
	local name = if def then def.name else owned.id

	busy = true
	AudioController.play("Click")
	refreshCoinsAndCost()

	task.spawn(function()
		local ok, res = pcall(Net.invoke, "StartEvolution", targetUid, pickedDups)
		busy = false
		local reply: StartResult? = if ok and typeof(res) == "table" then res else nil
		if reply and reply.ok then
			setStatus(string.format("Started evolving %s to Stage %d!", name, step.toStage), C.success, 3.5)
			syncChamber()
		else
			setStatus(friendlyReason(if reply then reply.reason else nil), C.danger, 3)
		end
		if isOpen then
			refresh()
		end
	end)
end

local function onClaimClicked()
	if busy or not isOpen then
		return
	end
	local data = DataController.get()
	local job = activeJobOf(data)
	if not data or not job then
		refresh()
		return
	end
	if not isAtBase() then
		setStatus(friendlyReason("busy"), C.amber, 2.5)
		refresh()
		return
	end
	if serverNow() < job.endsAt then
		setStatus(friendlyReason("not_ready"), C.amber, 2)
		refreshActiveJobTimer(job)
		return
	end

	busy = true
	AudioController.play("Click")
	refreshActiveJobTimer(job)

	task.spawn(function()
		local ok, res = pcall(Net.invoke, "ClaimEvolution")
		busy = false
		local reply: ClaimResult? = if ok and typeof(res) == "table" then res else nil
		if reply and reply.ok and reply.creatureId and reply.stage then
			local def = Creatures.byId[reply.creatureId]
			local name = if def then def.name else reply.creatureId
			selectedUid = reply.uid
			setStatus(string.format("%s evolved to Stage %d!", name, reply.stage), C.success, 4)
			playClaimReveal(reply.creatureId, reply.stage, reply.modifiers, "EvolutionClaim")
		else
			setStatus(friendlyReason(if reply then reply.reason else nil), C.danger, 3)
		end
		if isOpen then
			refresh()
		end
	end)
end

----------------------------------------------------------------------------
-- Open / Close & Mission Control GUI builder
----------------------------------------------------------------------------
local function close()
	stopViewportPreview()
	if gui then
		gui.Enabled = false
	end
	if not isOpen then
		return
	end
	isOpen = false
	BaseEvents.StationClosed:Fire(STATION_ID)
end
closePanel = close

local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	pickerGrid = nil
	detailCam = nil
	activeCam = nil

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "EvolutionLabUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)
	gui = sg

	-- the panel scale rule + safe area (PanelLayout, phone test K3)
	PanelLayout.bindScale(sg, trove)

	-- Dimmed backdrop (PanelClose closes via X, Esc or B; never clicking the backdrop)
	make("TextButton", {
		Name = "Backdrop",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 1,
		Parent = sg,
	})
	-- Esc/B while Fusion is on top closes only Fusion: this panel is hidden then, so ignore it
	PanelClose.bind(trove, function()
		if sg.Enabled then
			close()
		end
	end)

	-- Main panel (820x540 logical px -> fits 750x381 phone at 0.65 scale)
	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.94, 0.92),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 2,
		Parent = sg,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(460, 340), MaxSize = Vector2.new(820, 540) }),
		corner(12),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.violet, 0.3, 1.8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 14),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(460, 340), Vector2.new(820, 540)) -- always inside the safe area (phone test K3)
	addTopSheen(panel, C.violet, 3)
	addCornerTicks(panel, C.cyan, 3)
	cardScale = make("UIScale", { Scale = 1, Parent = panel })

	-- Header (68 px tall so Close button is 68x68 >= 44 physical px on phone)
	local header: Frame = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 68),
		ZIndex = 3,
		Parent = panel,
	})
	makeLabel({
		Name = "Subtitle",
		Text = "STATION // STAGE EVOLUTION",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.violet,
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(0.52, 0, 0, 16),
		ZIndex = 4,
		Parent = header,
	})
	makeLabel({
		Name = "Title",
		Text = "EVOLUTION LAB",
		Font = FONT_HEAVY,
		TextSize = 26,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(0.52, 0, 0, 34),
		ZIndex = 4,
		Parent = header,
	})

	local coinsPill: Frame = make("Frame", {
		Name = "CoinsPill",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -80, 0.5, 0),
		Size = UDim2.fromOffset(180, 42),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = header,
	}, {
		corner(8),
		stroke(C.amber, 0.5, 1.2),
		make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
	})
	coinsLabel = makeLabel({
		Name = "Coins",
		Text = "0 COINS",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = coinsPill,
	})

	local fusionBtn: TextButton = make("TextButton", {
		Name = "FusionButton",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -270, 0.5, 0),
		Size = UDim2.fromOffset(110, 42),
		BackgroundColor3 = C.violet,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "FUSION",
		TextColor3 = Color3.fromRGB(8, 12, 22),
		TextSize = 16,
		ZIndex = 4,
		Parent = header,
	}, { corner(8) })
	trove:Connect(fusionBtn.Activated, function()
		AudioController.play("Click")
		-- Fusion shows alone: hide this panel while it is open, bring it back when Fusion closes
		if FusionLabController.open() and gui then
			gui.Enabled = false
		end
	end)

	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(68, 68),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 24,
		Active = true,
		ZIndex = 10,
		Parent = header,
	}, {
		corner(10),
		stroke(C.cyan, 0.6, 1.2),
	})
	trove:Connect(closeBtn.Activated, close)
	trove:Connect(closeBtn.MouseButton1Click, close)

	-- Body container (sits between header and status footer)
	local body: Frame = make("Frame", {
		Name = "Body",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 76),
		Size = UDim2.new(1, 0, 1, -104),
		ZIndex = 3,
		Parent = panel,
	})

	------------------------------------------------------------------------
	-- Mode A: Picker & Evolution Setup
	------------------------------------------------------------------------
	local picker: Frame = make("Frame", {
		Name = "PickerMode",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 3,
		Parent = body,
	})
	pickerRoot = picker

	-- Left column: owned creature list
	local leftPane: Frame = make("Frame", {
		Name = "CreatureListPane",
		Size = UDim2.new(0.41, -6, 1, 0),
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = picker,
	}, {
		corner(10),
		stroke(C.disabled, 0.25, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
		}),
	})
	makeLabel({
		Name = "ListHeader",
		Text = "PICK A CREATURE",
		Font = FONT_HEAVY,
		TextSize = 13,
		TextColor3 = C.cyan,
		Size = UDim2.new(1, 0, 0, 20),
		ZIndex = 5,
		Parent = leftPane,
	})
	local scroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "CreatureScroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 1, -26),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.None,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 5,
		Parent = leftPane,
	})
	pickerGrid = VirtualGrid.new({
		scroll = scroll,
		trove = trove,
		rowHeight = 68,
		rowGap = 6,
		colGap = 0,
		minCols = 1,
		maxCols = 1,
		defaultCols = 1,
		scrollBarPad = 8,
		slackRows = 1,
		createSlot = createPickerSlot,
		getRoot = function(slot: PickerCardSlot): GuiObject
			return slot.root
		end,
		bindSlot = bindPickerSlot,
		unbindSlot = unbindPickerSlot,
	})

	emptyListLabel = makeLabel({
		Name = "Empty",
		Text = "No creatures in storage yet.\nLaunch a flight to catch some!",
		Font = FONT_BODY,
		TextSize = 14,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 1, -26),
		Visible = false,
		ZIndex = 6,
		Parent = leftPane,
	})

	-- Right column: Stage 2/3 preview + costs + Start button
	local rightPane: Frame = make("Frame", {
		Name = "DetailPane",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.59, -6, 1, 0),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = picker,
	}, {
		corner(10),
		stroke(C.violet, 0.55, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
		}),
	})

	-- Top preview row
	local previewRow: Frame = make("Frame", {
		Name = "PreviewRow",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 152),
		ZIndex = 5,
		Parent = rightPane,
	})

	local vpHolder: Frame = make("Frame", {
		Name = "ViewportHolder",
		Size = UDim2.fromOffset(136, 148),
		BackgroundColor3 = C.panelBot,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 5,
		Parent = previewRow,
	}, {
		corner(10),
		stroke(C.violet, 0.45, 1.2),
	})
	local dVp: ViewportFrame = make("ViewportFrame", {
		Name = "DetailViewport",
		Size = UDim2.new(1, 0, 1, -26),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Ambient = Color3.fromRGB(190, 200, 225),
		LightColor = Color3.fromRGB(255, 252, 245),
		LightDirection = Vector3.new(-1, -1.2, -1),
		ZIndex = 6,
		Parent = vpHolder,
	})
	local dCam: Camera = make("Camera", { FieldOfView = 34, Parent = dVp })
	dVp.CurrentCamera = dCam
	detailVp = dVp
	detailCam = dCam
	detailFallback = makeLabel({
		Name = "Fallback",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 13,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Size = UDim2.new(1, 0, 1, -26),
		Visible = false,
		ZIndex = 7,
		Parent = vpHolder,
	})
	local dBadge: Frame = make("Frame", {
		Name = "StageBadge",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -4),
		Size = UDim2.new(1, -10, 0, 22),
		BackgroundColor3 = C.violet,
		BorderSizePixel = 0,
		ZIndex = 7,
		Parent = vpHolder,
	}, { corner(6) })
	detailVpBadgeFrame = dBadge
	detailVpBadge = makeLabel({
		Name = "Text",
		Text = "STAGE 2 LOOK",
		Font = FONT_HEAVY,
		TextSize = 12,
		TextColor3 = C.cyanDark,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 8,
		Parent = dBadge,
	})

	local infoCol: Frame = make("Frame", {
		Name = "Info",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(148, 0),
		Size = UDim2.new(1, -148, 1, 0),
		ZIndex = 5,
		Parent = previewRow,
	})
	detailName = makeLabel({
		Name = "Name",
		Text = "Cloud Puff",
		Font = FONT_HEAVY,
		TextSize = 21,
		TextColor3 = C.fg,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 26),
		ZIndex = 6,
		Parent = infoCol,
	})
	detailRarity = makeLabel({
		Name = "Rarity",
		Text = "COMMON",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 0, 18),
		ZIndex = 6,
		Parent = infoCol,
	})
	detailStageLine = makeLabel({
		Name = "StageLine",
		Text = "STAGE 1 -> STAGE 2",
		Font = FONT_HEAVY,
		TextSize = 15,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 46),
		Size = UDim2.new(1, 0, 0, 22),
		ZIndex = 6,
		Parent = infoCol,
	})
	detailBoostLine = makeLabel({
		Name = "BoostLine",
		Text = "",
		Font = FONT,
		TextSize = 14,
		TextColor3 = C.success,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(0, 74),
		Size = UDim2.new(1, 0, 0, 20),
		ZIndex = 6,
		Parent = infoCol,
	})
	detailIncomeLine = makeLabel({
		Name = "IncomeLine",
		Text = "",
		Font = FONT,
		TextSize = 14,
		TextColor3 = C.amber,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(0, 96),
		Size = UDim2.new(1, 0, 0, 20),
		ZIndex = 6,
		Parent = infoCol,
	})
	detailModLine = makeLabel({
		Name = "ModLine",
		Text = "",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(0, 120),
		Size = UDim2.new(1, 0, 0, 20),
		ZIndex = 6,
		Parent = infoCol,
	})

	-- Cost & requirements cards (3 columns: Duplicates / Coins / Time)
	local reqRow: Frame = make("Frame", {
		Name = "Requirements",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 160),
		Size = UDim2.new(1, 0, 1, -236), -- 160 top + 68 button + 8 gap: the button keeps its own row
		ZIndex = 5,
		Parent = rightPane,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(0, 64), MaxSize = Vector2.new(math.huge, 118) }),
	})

	local function makeReqBox(name: string, title: string, xScale: number, widthScale: number, widthOff: number): Frame
		local box: Frame = make("Frame", {
			Name = name,
			Position = UDim2.fromScale(xScale, 0),
			Size = UDim2.new(widthScale, widthOff, 1, 0),
			BackgroundColor3 = C.panelBot,
			BorderSizePixel = 0,
			ClipsDescendants = true,
			ZIndex = 5,
			Parent = reqRow,
		}, {
			corner(9),
			stroke(C.disabled, 0.25, 1.2),
			make("UIPadding", {
				PaddingTop = UDim.new(0, 8),
				PaddingBottom = UDim.new(0, 6),
				PaddingLeft = UDim.new(0, 8),
				PaddingRight = UDim.new(0, 8),
			}),
		})
		makeLabel({
			Name = "Label",
			Text = title,
			Font = FONT,
			TextSize = 12,
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.new(1, 0, 0, 18),
			ZIndex = 6,
			Parent = box,
		})
		return box
	end

	local dupsBox = makeReqBox("Duplicates", "DUPLICATES", 0, 0.34, -4)
	detailDupsVal = makeLabel({
		Name = "Value",
		Text = "0 / 3",
		Font = FONT_HEAVY,
		TextSize = 22,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 0, 32),
		ZIndex = 6,
		Parent = dupsBox,
	})
	detailDupsHint = makeLabel({
		Name = "Hint",
		Text = "",
		Font = FONT_BODY,
		TextSize = 11,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 62),
		Size = UDim2.new(1, 0, 0, 38),
		ZIndex = 6,
		Parent = dupsBox,
	})

	local coinsBox = makeReqBox("Coins", "COST", 0.34, 0.33, -4)
	coinsBox.Position = UDim2.new(0.34, 2, 0, 0)
	detailCoinsVal = makeLabel({
		Name = "Value",
		Text = "150 COINS",
		Font = FONT_HEAVY,
		TextSize = 18,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 48),
		ZIndex = 6,
		Parent = coinsBox,
	})

	local timeBox = makeReqBox("Time", "TIME", 0.67, 0.33, 0)
	timeBox.Position = UDim2.new(0.67, 4, 0, 0)
	detailTimeVal = makeLabel({
		Name = "Value",
		Text = "5m 0s",
		Font = FONT_HEAVY,
		TextSize = 18,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 36),
		ZIndex = 6,
		Parent = timeBox,
	})
	makeLabel({
		Name = "OfflineHint",
		Text = "Continues offline",
		Font = FONT_BODY,
		TextSize = 11,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 72),
		Size = UDim2.new(1, 0, 0, 22),
		ZIndex = 6,
		Parent = timeBox,
	})

	-- Start Evolution button (68 px tall -> 44.2 physical px at 0.65 phone UIScale)
	local sBtn: TextButton = make("TextButton", {
		Name = "StartButton",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 68),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "EVOLVE TO STAGE 2",
		TextColor3 = C.cyanDark,
		TextSize = 18,
		ZIndex = 6,
		Parent = rightPane,
	}, { corner(10) })
	startBtn = sBtn
	trove:Connect(sBtn.Activated, onStartClicked)

	------------------------------------------------------------------------
	-- Mode B: Active Evolution Job (running timer / Claim)
	------------------------------------------------------------------------
	local active: Frame = make("Frame", {
		Name = "ActiveMode",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 4,
		Parent = body,
	}, {
		corner(10),
		stroke(C.cyan, 0.35, 1.5),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 16),
			PaddingBottom = UDim.new(0, 16),
			PaddingLeft = UDim.new(0, 18),
			PaddingRight = UDim.new(0, 18),
		}),
	})
	activeRoot = active

	local activeVpHolder: Frame = make("Frame", {
		Name = "ActiveViewportHolder",
		Size = UDim2.fromOffset(220, 240),
		BackgroundColor3 = C.panelBot,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 5,
		Parent = active,
	}, {
		corner(12),
		stroke(C.violet, 0.3, 1.6),
	})
	local aVp: ViewportFrame = make("ViewportFrame", {
		Name = "ActiveViewport",
		Size = UDim2.new(1, 0, 1, -30),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Ambient = Color3.fromRGB(190, 200, 225),
		LightColor = Color3.fromRGB(255, 252, 245),
		LightDirection = Vector3.new(-1, -1.2, -1),
		ZIndex = 6,
		Parent = activeVpHolder,
	})
	local aCam: Camera = make("Camera", { FieldOfView = 34, Parent = aVp })
	aVp.CurrentCamera = aCam
	activeVp = aVp
	activeCam = aCam
	activeFallback = makeLabel({
		Name = "Fallback",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 15,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Size = UDim2.new(1, 0, 1, -30),
		Visible = false,
		ZIndex = 7,
		Parent = activeVpHolder,
	})
	local aBadge: Frame = make("Frame", {
		Name = "Badge",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -5),
		Size = UDim2.new(1, -12, 0, 24),
		BackgroundColor3 = C.violet,
		BorderSizePixel = 0,
		ZIndex = 7,
		Parent = activeVpHolder,
	}, { corner(6) })
	activeVpBadge = makeLabel({
		Name = "Text",
		Text = "STAGE 2 PREVIEW",
		Font = FONT_HEAVY,
		TextSize = 12,
		TextColor3 = C.cyanDark,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 8,
		Parent = aBadge,
	})

	local activeInfo: Frame = make("Frame", {
		Name = "ActiveInfo",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(238, 0),
		Size = UDim2.new(1, -238, 1, 0),
		ZIndex = 5,
		Parent = active,
	})
	makeLabel({
		Name = "Banner",
		Text = "CHAMBER ACTIVE  //  1 / 1 SLOT IN USE",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.cyan,
		Size = UDim2.new(1, 0, 0, 20),
		ZIndex = 6,
		Parent = activeInfo,
	})
	activeName = makeLabel({
		Name = "Name",
		Text = "Cloud Puff",
		Font = FONT_HEAVY,
		TextSize = 26,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, 0, 0, 34),
		ZIndex = 6,
		Parent = activeInfo,
	})
	activeStageLine = makeLabel({
		Name = "Stage",
		Text = "STAGE 1 -> STAGE 2",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(0, 58),
		Size = UDim2.new(1, 0, 0, 24),
		ZIndex = 6,
		Parent = activeInfo,
	})
	activeModLine = makeLabel({
		Name = "Modifier",
		Text = "Kept modifier: None",
		Font = FONT_BODY,
		TextSize = 14,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 86),
		Size = UDim2.new(1, 0, 0, 22),
		ZIndex = 6,
		Parent = activeInfo,
	})
	activeStatsLine = makeLabel({
		Name = "Stats",
		Text = "",
		Font = FONT,
		TextSize = 14,
		TextColor3 = C.success,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 112),
		Size = UDim2.new(1, 0, 0, 36),
		ZIndex = 6,
		Parent = activeInfo,
	})

	-- Timer + progress bar
	local barTrack: Frame = make("Frame", {
		Name = "ProgressTrack",
		Position = UDim2.fromOffset(0, 162),
		Size = UDim2.new(1, 0, 0, 18),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 6,
		Parent = activeInfo,
	}, {
		corner(9),
		stroke(C.cyan, 0.55, 1),
	})
	activeBarFill = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		ZIndex = 7,
		Parent = barTrack,
	}, { corner(9) })

	activeTimerLabel = makeLabel({
		Name = "Timer",
		Text = "5m 0s remaining",
		Font = FONT_HEAVY,
		TextSize = 18,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 188),
		Size = UDim2.new(1, 0, 0, 28),
		ZIndex = 6,
		Parent = activeInfo,
	})

	-- Claim button (68 px tall)
	local cBtn: TextButton = make("TextButton", {
		Name = "ClaimButton",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 68),
		BackgroundColor3 = C.disabled,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "EVOLVING...",
		TextColor3 = C.muted,
		TextSize = 19,
		ZIndex = 6,
		Parent = activeInfo,
	}, { corner(10) })
	claimBtn = cBtn
	trove:Connect(cBtn.Activated, onClaimClicked)

	-- Status footer
	statusLabel = makeLabel({
		Name = "Status",
		Text = DEFAULT_STATUS,
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 20),
		ZIndex = 4,
		Parent = panel,
	})

	sg.Parent = pg
	return sg
end

function EvolutionLabController.open()
	if not isAtBase() then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		refresh()
		if cardScale then
			cardScale.Scale = 0.92
			TweenService:Create(cardScale, POP, { Scale = 1 }):Play()
		end
		BaseEvents.StationOpened:Fire(STATION_ID)
	else
		sg.Enabled = not FusionLabController.isOpen()
		refresh()
	end
end

function EvolutionLabController.close()
	close()
end

function EvolutionLabController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- Station discovery & ProximityPrompt
----------------------------------------------------------------------------
local function isLabPromptPart(inst: Instance): boolean
	if not (inst:IsA("BasePart") and inst.Name == "Prompt") then
		return false
	end
	local model = inst.Parent
	if not (model and model:IsA("Model") and model.Name == STATION_ID) then
		return false
	end
	return PlotLocator.owns(inst)
end

local function syncPrompts()
	local atBase = isAtBase()
	local loaded = DataController.get() ~= nil
	for i = #stationHooks, 1, -1 do
		local h = stationHooks[i]
		if not h.part.Parent or not h.model.Parent or not h.prompt.Parent then
			hookedPrompts[h.part] = nil
			table.remove(stationHooks, i)
		else
			local on = atBase and loaded and PlotLocator.owns(h.part)
			if h.prompt.Enabled ~= on then
				h.prompt.Enabled = on
			end
		end
	end
	if not atBase and isOpen then
		close()
	end
end

local function hookPrompt(part: BasePart)
	if hookedPrompts[part] then
		return
	end
	local model = part.Parent
	if not (model and model:IsA("Model")) then
		return
	end
	hookedPrompts[part] = true

	local existing = part:FindFirstChild("EvolutionLabPrompt")
	local prompt: ProximityPrompt
	if existing and existing:IsA("ProximityPrompt") then
		prompt = existing
	else
		prompt = Instance.new("ProximityPrompt")
		prompt.Name = "EvolutionLabPrompt"
		prompt.ActionText = "Evolve"
		prompt.ObjectText = "Evolution Lab"
		prompt.HoldDuration = 0.2
		prompt.MaxActivationDistance = 12
		prompt.RequiresLineOfSight = false
		prompt.Enabled = false
		prompt.Parent = part
		prompt.Triggered:Connect(EvolutionLabController.open)
	end

	table.insert(stationHooks, { model = model, part = part, prompt = prompt })
	syncPrompts()
end

local function scanStation()
	local container = PlotLocator.root()
	if container then
		for _, d in container:GetDescendants() do
			if isLabPromptPart(d) then
				hookPrompt(d :: BasePart)
			end
		end
	end
	syncPrompts()
	syncChamber()
end

function EvolutionLabController.start()
	scanStation()
	FusionLabController.setClaimHandler(playFusionReveal)
	FusionLabController.setClosedHandler(function()
		-- deferred: the same Esc press must not also close this panel
		task.defer(function()
			if isOpen and gui and not FusionLabController.isOpen() then
				gui.Enabled = true
			end
		end)
	end)

	workspace.DescendantAdded:Connect(function(d: Instance)
		if isLabPromptPart(d) then
			hookPrompt(d :: BasePart)
		elseif d:IsA("BasePart") and d.Name == "Chamber" and PlotLocator.owns(d) then
			syncChamber()
		end
	end)

	PlotLocator.Changed:Connect(scanStation)

	-- Periodic tick: keep prompts, live countdown timer, and 3D chamber synced
	task.spawn(function()
		while true do
			task.wait(0.25)
			syncPrompts()
			local data = DataController.get()
			local job = activeJobOf(data)
			if job then
				if isOpen then
					refreshActiveJobTimer(job)
				end
				syncChamber()
			elseif activeFusionOf(data) or (chamberJobKey ~= nil and os.clock() >= revealUntil) then
				syncChamber()
			end
		end
	end)

	LaunchEvents.ChapterChosen:Connect(function()
		close()
		clearChamber()
	end)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
	DataController.Loaded:Connect(function()
		syncPrompts()
		syncChamber()
		if isOpen then
			refresh()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "coins" then
			if isOpen then
				refreshCoinsAndCost()
			end
		elseif key == "lab" or key == "creatures" or key == "habitat" or key == "companions" then
			if key == "lab" then
				syncChamber()
			end
			if isOpen then
				refresh()
			end
		end
	end)
end

return EvolutionLabController
