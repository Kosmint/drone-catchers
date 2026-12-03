--!strict
-- BaseAmbienceController (Stage 5, #179): calm idle motion for your own base (PlotLocator) so it feels like a
-- living launch site (plan/00_GAME_DESIGN.md §5).
--   - Pad steam: soft white puffs every 4-7 s around LaunchPad's rocket base (pooled emitters).
--   - Beacon: LaunchPad.Beacon blinks on 0.6 s / off 1.4 s with a matching PointLight.
--   - Station glow: each station's Glow strip breathes smoothly (3-4 s, out of phase).
--   - Terminal screens: Screen parts (stations + launch Console) get a low-contrast Mission
--     Control SurfaceGui with slowly scrolling faint scanlines and station text.
--   - Little life per station: Market Coin spins, Hangar StandRing pulses, Storage VaultHub
--     turns a few degrees now and then, Workshop Wrench/Hammer swing gently.
-- One Heartbeat loop, zero per-frame allocations, pauses while flying (FlightController.state.active),
-- and hooks workspace.DescendantAdded so missing or streamed stations never error.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Quality = require(ReplicatedStorage.Shared.Quality)

local Controllers = script.Parent
local FlightController = require(Controllers.FlightController)
local PlotLocator = require(Controllers.PlotLocator)

local BaseAmbienceController = {}

local TWO_PI = math.pi * 2
local STEAM_TEX = "rbxasset://textures/particles/smoke_main.dds"
local STEAM_COLOR = Color3.fromRGB(244, 248, 255)
local STEAM_MIN_INTERVAL = 4.0
local STEAM_MAX_INTERVAL = 7.0
local STEAM_VENT_COUNT = 3
local STEAM_VENT_RADIUS = 4.2
local STEAM_EMIT_MIN = 3
local STEAM_EMIT_MAX = 4

local BEACON_ON = 0.6
local BEACON_OFF = 1.4
local BEACON_PERIOD = BEACON_ON + BEACON_OFF
local BEACON_DIM_TARGET = Color3.fromRGB(26, 30, 42)
local GLOW_DIM_TARGET = Color3.fromRGB(16, 22, 36)

local SCREEN_BG = Color3.fromRGB(10, 18, 34)
local SCREEN_TEXT_WHITE = Color3.fromRGB(228, 240, 255)
local SCREEN_STRIPE_COUNT = 10

local COIN_SPIN_SPEED = 0.85 -- rad/s
local RING_PULSE_PERIOD = 2.8
local RING_BRIGHT_TARGET = Color3.fromRGB(220, 248, 255)
local VAULT_WAIT_MIN = 3.2
local VAULT_WAIT_MAX = 6.2
local VAULT_TURN_DURATION = 0.7
local VAULT_STEP_MIN = math.rad(18)
local VAULT_STEP_MAX = math.rad(32)
local VAULT_MAX_ANGLE = math.rad(50)
local TOOL_SWING_ANGLE = math.rad(5)

type StationSpec = {
	label: string,
	tag: string,
	accent: Color3,
	glowPeriod: number,
	glowPhase: number,
	screenSpeed: number,
	screenPhase: number,
}

local STATIONS: { [string]: StationSpec } = {
	LaunchPad = {
		label = "LAUNCH",
		tag = "PAD STATUS",
		accent = Color3.fromRGB(72, 214, 255),
		glowPeriod = 3.5,
		glowPhase = 0.6,
		screenSpeed = 0.06,
		screenPhase = 0.1,
	},
	Hangar = {
		label = "HANGAR",
		tag = "DRONE BAY",
		accent = Color3.fromRGB(80, 210, 250),
		glowPeriod = 3.2,
		glowPhase = 0.0,
		screenSpeed = 0.055,
		screenPhase = 0.35,
	},
	Workshop = {
		label = "WORKSHOP",
		tag = "ROCKET LAB",
		accent = Color3.fromRGB(250, 178, 92),
		glowPeriod = 3.6,
		glowPhase = 1.57,
		screenSpeed = 0.05,
		screenPhase = 0.6,
	},
	Market = {
		label = "MARKET",
		tag = "TRADE HUB",
		accent = Color3.fromRGB(248, 214, 102),
		glowPeriod = 3.4,
		glowPhase = 3.14,
		screenSpeed = 0.062,
		screenPhase = 0.85,
	},
	Storage = {
		label = "STORAGE",
		tag = "CREATURE VAULT",
		accent = Color3.fromRGB(108, 226, 186),
		glowPeriod = 3.9,
		glowPhase = 4.71,
		screenSpeed = 0.048,
		screenPhase = 1.1,
	},
}

local WATCHED_NAMES: { [string]: boolean } = {
	LaunchPad = true,
	RocketMount = true,
	Platform = true,
	Beacon = true,
	Glow = true,
	Screen = true,
	Console = true,
	Coin = true,
	StandRing = true,
	VaultHub = true,
	Wrench = true,
	Hammer = true,
}

local PROP_NAMES: { [string]: string } = {
	Coin = "Market",
	StandRing = "Hangar",
	VaultHub = "Storage",
	Wrench = "Workshop",
	Hammer = "Workshop",
}

type PadSteamEntry = {
	station: Instance,
	host: BasePart,
	fromMount: boolean,
	attachments: { Attachment },
	emitters: { ParticleEmitter },
	nextPuff: number,
	ventIndex: number,
}

type BeaconEntry = {
	part: BasePart,
	light: PointLight,
	baseColor: Color3,
	dimColor: Color3,
	baseTransparency: number,
	dimTransparency: number,
	lit: boolean?,
}

type LightTrack = {
	light: Light,
	baseBrightness: number,
	baseEnabled: boolean, -- the Light's Enabled as set in Studio; a light turned off there stays off
}

type GlowEntry = {
	part: BasePart,
	baseColor: Color3,
	dimColor: Color3,
	baseTransparency: number,
	period: number,
	phase: number,
	lights: { LightTrack },
}

type ScreenEntry = {
	station: Instance,
	part: BasePart,
	gui: SurfaceGui,
	scanStrip: Frame,
	sweepBar: Frame,
	titleLabel: TextLabel,
	statusDot: Frame,
	speed: number,
	phase: number,
	isFallback: boolean,
}

type TrackedPart = {
	part: BasePart,
	restCF: CFrame,
	offset: CFrame,
}

type Movable = {
	root: Instance,
	part: BasePart?,
	model: Model?,
	baseCF: CFrame,
	hasAuthoredPivot: boolean,
	parts: { TrackedPart },
	trackedSet: { [BasePart]: boolean },
}

type CoinEntry = {
	movable: Movable,
	phase: number,
}

type RingPartTrack = {
	part: BasePart,
	baseColor: Color3,
	brightColor: Color3,
	dimColor: Color3,
	baseTransparency: number,
}

type StandRingEntry = {
	root: Instance,
	parts: { RingPartTrack },
	trackedSet: { [BasePart]: boolean },
	light: PointLight?,
	phase: number,
}

type VaultHubEntry = {
	movable: Movable,
	axis: Vector3,
	angle: number,
	fromAngle: number,
	toAngle: number,
	moving: boolean,
	moveT: number,
	waitLeft: number,
	dir: number,
}

type ToolEntry = {
	movable: Movable,
	axis: Vector3,
	period: number,
	phase: number,
}

local rng = Random.new()
local padSteams: { PadSteamEntry } = {}
local padByStation: { [Instance]: PadSteamEntry } = {}
local beacons: { BeaconEntry } = {}
local glows: { GlowEntry } = {}
local screens: { ScreenEntry } = {}
local coins: { CoinEntry } = {}
local standRings: { StandRingEntry } = {}
local vaultHubs: { VaultHubEntry } = {}
local tools: { ToolEntry } = {}

local hookedParts: { [Instance]: boolean } = {}
local hookedProps: { [Instance]: boolean } = {}
local movableByRoot: { [Instance]: Movable } = {}
local standRingByRoot: { [Instance]: StandRingEntry } = {}
local vaultHubByRoot: { [Instance]: VaultHubEntry } = {}
local toolByRoot: { [Instance]: ToolEntry } = {}

local clock = 0
local paused = false
local activeTicks = 0
local started = false

----------------------------------------------------------------------------
-- Base / geometry helpers
----------------------------------------------------------------------------
-- only the player's own plot (PlotLocator) is animated: other islands stay still, which keeps
-- the loop cheap with 8 plots
local function isBaseRoot(inst: Instance): boolean
	return inst == PlotLocator.root()
end

local function findStation(inst: Instance): (string?, Instance?)
	local cur: Instance? = inst
	local underRocketDisplay = false
	while cur and cur ~= workspace do
		if cur.Name == "RocketDisplay" then
			underRocketDisplay = true
		end
		local parent = cur.Parent
		if parent and isBaseRoot(parent) and STATIONS[cur.Name] then
			if cur.Name == "LaunchPad" and underRocketDisplay then
				return nil, nil
			end
			return cur.Name, cur
		end
		cur = parent
	end
	return nil, nil
end

local function findPropAncestor(inst: Instance, stopAt: Instance, stationName: string): Instance?
	local found: Instance? = nil
	local cur = inst.Parent
	while cur and cur ~= stopAt and cur ~= workspace do
		if PROP_NAMES[cur.Name] == stationName then
			found = cur
		end
		cur = cur.Parent
	end
	return found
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

local function thinnestLocalAxis(size: Vector3): Vector3
	if size.Z <= size.X and size.Z <= size.Y then
		return Vector3.zAxis
	elseif size.X <= size.Y and size.X <= size.Z then
		return Vector3.xAxis
	end
	return Vector3.yAxis
end

local function outwardLocalAxis(cf: CFrame, center: Vector3, fallback: Vector3): Vector3
	local delta = cf.Position - center
	local horiz = Vector3.new(delta.X, 0, delta.Z)
	if horiz.Magnitude < 0.15 then
		return fallback
	end
	local dir = horiz.Unit
	local dx = math.abs(cf.RightVector:Dot(dir))
	local dy = math.abs(cf.UpVector:Dot(dir))
	local dz = math.abs(cf.LookVector:Dot(dir))
	if dx >= dy and dx >= dz then
		return Vector3.xAxis
	elseif dy >= dz then
		return Vector3.yAxis
	end
	return Vector3.zAxis
end

local function chooseScreenFace(part: BasePart, station: Instance): Enum.NormalId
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

	-- your plot's PlotSpawn (BaseService), else the Studio SpawnLocation
	local root = PlotLocator.root()
	local plotSpawn = root and root:FindFirstChild("PlotSpawn")
	local spawnLoc = if plotSpawn and plotSpawn:IsA("BasePart")
		then plotSpawn
		else workspace:FindFirstChildOfClass("SpawnLocation")
	if spawnLoc then
		local toSpawn = spawnLoc.Position - part.Position
		return if toSpawn:Dot(normalA) >= toSpawn:Dot(normalB) then faceA else faceB
	end
	return faceA
end

local function buildMovable(inst: Instance): Movable?
	if inst:IsA("Model") then
		local parts: { TrackedPart } = {}
		local trackedSet: { [BasePart]: boolean } = {}
		for _, d in inst:GetDescendants() do
			if d:IsA("BasePart") then
				trackedSet[d] = true
				table.insert(parts, { part = d, restCF = d.CFrame, offset = CFrame.identity })
			end
		end
		if #parts == 0 then
			return nil
		end
		local hasAuthoredPivot = inst.PrimaryPart == nil and inst.WorldPivot ~= CFrame.identity
		local out: Movable = {
			root = inst :: Instance,
			part = nil,
			model = inst,
			baseCF = inst:GetPivot(),
			hasAuthoredPivot = hasAuthoredPivot,
			parts = parts,
			trackedSet = trackedSet,
		}
		return out
	elseif inst:IsA("BasePart") then
		local baseCF = inst.CFrame
		local parts: { TrackedPart } = {}
		local trackedSet: { [BasePart]: boolean } = {}
		trackedSet[inst] = true
		for _, d in inst:GetDescendants() do
			if d:IsA("BasePart") and d.Anchored then
				trackedSet[d] = true
				table.insert(parts, { part = d, restCF = d.CFrame, offset = baseCF:ToObjectSpace(d.CFrame) })
			end
		end
		local out: Movable = {
			root = inst :: Instance,
			part = inst,
			model = nil,
			baseCF = baseCF,
			hasAuthoredPivot = false,
			parts = parts,
			trackedSet = trackedSet,
		}
		return out
	end
	return nil
end

local function syncMovablePart(m: Movable, part: BasePart): boolean
	if m.trackedSet[part] then
		return false
	end
	local model = m.model
	if model then
		local newRestCF = part.CFrame
		m.trackedSet[part] = true
		for i = #m.parts, 1, -1 do
			local tp = m.parts[i]
			if tp.part.Parent then
				tp.part.CFrame = tp.restCF
			else
				m.trackedSet[tp.part] = nil
				table.remove(m.parts, i)
			end
		end
		table.insert(m.parts, { part = part, restCF = newRestCF, offset = CFrame.identity })
		if model.PrimaryPart then
			m.baseCF = model:GetPivot()
		elseif m.hasAuthoredPivot then
			model.WorldPivot = m.baseCF
		else
			local bbCF = model:GetBoundingBox()
			model.WorldPivot = bbCF
			m.baseCF = bbCF
		end
		return true
	elseif m.part then
		if not part.Anchored then
			return false
		end
		m.trackedSet[part] = true
		table.insert(m.parts, { part = part, restCF = part.CFrame, offset = m.baseCF:ToObjectSpace(part.CFrame) })
		return true
	end
	return false
end

local function applyMovable(m: Movable, cf: CFrame)
	if m.model then
		m.model:PivotTo(cf)
	elseif m.part then
		m.part.CFrame = cf
		for _, ch in m.parts do
			if ch.part.Parent then
				ch.part.CFrame = cf * ch.offset
			end
		end
	end
end

----------------------------------------------------------------------------
-- Builders (called once per discovered part, never per frame)
----------------------------------------------------------------------------
local function destroyPadSteam(entry: PadSteamEntry)
	for _, att in entry.attachments do
		if att.Parent then
			att:Destroy()
		end
	end
	table.clear(entry.attachments)
	table.clear(entry.emitters)
	if padByStation[entry.station] == entry then
		padByStation[entry.station] = nil
	end
end

local function createSteamEmitter(parent: Attachment): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = "AmbiencePadSteam"
	e.Texture = STEAM_TEX
	e.Color = ColorSequence.new(STEAM_COLOR)
	e.LightInfluence = 0.7
	e.EmissionDirection = Enum.NormalId.Top
	e.Lifetime = NumberRange.new(0.7, 1.0)
	e.Speed = NumberRange.new(2.4, 4.4)
	e.SpreadAngle = Vector2.new(40, 40)
	e.Acceleration = Vector3.new(1.4, 2.0, 0.7)
	e.Drag = 1.6
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.0),
		NumberSequenceKeypoint.new(0.5, 2.3),
		NumberSequenceKeypoint.new(1, 3.4),
	})
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.88),
		NumberSequenceKeypoint.new(0.22, 0.56),
		NumberSequenceKeypoint.new(0.72, 0.8),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-28, 28)
	e.Enabled = false
	e.Rate = 0
	e.Parent = parent
	return e
end

local function hookPadSteam(station: Instance, host: BasePart, centerWorld: Vector3, fromMount: boolean)
	local existing = padByStation[station]
	if existing then
		if existing.fromMount or not fromMount then
			return
		end
		-- Upgrade fallback Platform vents to exact RocketMount-centered vents.
		for i = #padSteams, 1, -1 do
			if padSteams[i] == existing then
				table.remove(padSteams, i)
				break
			end
		end
		destroyPadSteam(existing)
	end

	local attachments: { Attachment } = {}
	local emitters: { ParticleEmitter } = {}
	for i = 1, STEAM_VENT_COUNT do
		local a = ((i - 1) / STEAM_VENT_COUNT) * TWO_PI + 0.4
		local dx = math.cos(a)
		local dz = math.sin(a)
		local worldPos = centerWorld + Vector3.new(dx * STEAM_VENT_RADIUS, 0.35, dz * STEAM_VENT_RADIUS)
		local upDir = Vector3.new(dx * 0.38, 1, dz * 0.38).Unit
		local rightDir = Vector3.new(-dz, 0, dx).Unit

		local att = Instance.new("Attachment")
		att.Name = "AmbienceSteamVent" .. i
		att.Parent = host
		att.WorldCFrame = CFrame.fromMatrix(worldPos, rightDir, upDir)

		table.insert(attachments, att)
		table.insert(emitters, createSteamEmitter(att))
	end

	local entry: PadSteamEntry = {
		station = station,
		host = host,
		fromMount = fromMount,
		attachments = attachments,
		emitters = emitters,
		nextPuff = rng:NextNumber(0.8, 2.2),
		ventIndex = 0,
	}
	padByStation[station] = entry
	table.insert(padSteams, entry)
end

local function hookBeacon(part: BasePart)
	if hookedParts[part] then
		return
	end
	hookedParts[part] = true

	local existingLight = part:FindFirstChild("AmbienceBeaconLight")
	local light: PointLight
	if existingLight and existingLight:IsA("PointLight") then
		light = existingLight
	else
		local pl = Instance.new("PointLight")
		pl.Name = "AmbienceBeaconLight"
		pl.Color = part.Color
		pl.Range = 14
		pl.Brightness = 1.8
		pl.Shadows = false
		pl.Enabled = false
		pl.Parent = part
		light = pl
	end

	local baseColor = part.Color
	local baseTransparency = part.Transparency
	table.insert(beacons, {
		part = part,
		light = light,
		baseColor = baseColor,
		dimColor = baseColor:Lerp(BEACON_DIM_TARGET, 0.74),
		baseTransparency = baseTransparency,
		dimTransparency = math.max(baseTransparency, math.min(1, baseTransparency + 0.3)),
		lit = nil,
	})
end

local function hookGlow(part: BasePart, spec: StationSpec)
	if hookedParts[part] then
		return
	end

	local lights: { LightTrack } = {}
	local allowLights = Quality.allowOptionalLights()
	for _, child in part:GetChildren() do
		if child:IsA("Light") then
			-- Remember the Studio value once per light: a re-hooked part may come back while we
			-- have its lights off (low tier / paused), and must not lose them for good.
			local stored = child:GetAttribute("QualityBaseEnabled")
			local baseEnabled = if type(stored) == "boolean" then stored else child.Enabled
			child:SetAttribute("QualityBaseEnabled", baseEnabled)
			if not allowLights then
				child.Enabled = false
			end
			table.insert(lights, { light = child, baseBrightness = child.Brightness, baseEnabled = baseEnabled })
		end
	end

	if part.Transparency >= 1 and #lights == 0 then
		return
	end
	hookedParts[part] = true

	local baseColor = part.Color
	table.insert(glows, {
		part = part,
		baseColor = baseColor,
		dimColor = baseColor:Lerp(GLOW_DIM_TARGET, 0.45),
		baseTransparency = part.Transparency,
		period = spec.glowPeriod,
		phase = spec.glowPhase,
		lights = lights,
	})
end

local function destroyScreen(entry: ScreenEntry)
	if entry.gui.Parent then
		entry.gui:Destroy()
	end
	hookedParts[entry.part] = nil
end

local function hookScreen(part: BasePart, station: Instance, spec: StationSpec, isFallback: boolean)
	if hookedParts[part] then
		return
	end

	if isFallback then
		for _, s in screens do
			if s.station == station then
				return
			end
		end
	else
		-- Real Screen supersedes any Console fallback on the same station.
		for i = #screens, 1, -1 do
			local s = screens[i]
			if s.station == station and s.isFallback then
				destroyScreen(s)
				table.remove(screens, i)
			end
		end
	end

	hookedParts[part] = true

	local oldGui = part:FindFirstChild("AmbienceScreenGui")
	if oldGui then
		oldGui:Destroy()
	end

	local gui = Instance.new("SurfaceGui")
	gui.Name = "AmbienceScreenGui"
	gui.Face = chooseScreenFace(part, station)
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.CanvasSize = Vector2.new(320, 200)
	gui.LightInfluence = 0.25
	gui.Brightness = 1.05
	gui.ClipsDescendants = true
	gui.ResetOnSpawn = false
	gui.Enabled = not paused
	gui.Adornee = part

	local bg = Instance.new("Frame")
	bg.Name = "Backdrop"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = SCREEN_BG
	bg.BackgroundTransparency = 0.22
	bg.BorderSizePixel = 0
	bg.Parent = gui

	local border = Instance.new("UIStroke")
	border.Color = spec.accent
	border.Thickness = 3
	border.Transparency = 0.65
	border.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	border.Parent = bg

	local headerBar = Instance.new("Frame")
	headerBar.Name = "AccentBar"
	headerBar.Size = UDim2.new(1, -24, 0, 3)
	headerBar.Position = UDim2.fromOffset(12, 14)
	headerBar.BackgroundColor3 = spec.accent
	headerBar.BackgroundTransparency = 0.58
	headerBar.BorderSizePixel = 0
	headerBar.Parent = bg

	local dot = Instance.new("Frame")
	dot.Name = "StatusDot"
	dot.Size = UDim2.fromOffset(10, 10)
	dot.Position = UDim2.fromOffset(14, 24)
	dot.BackgroundColor3 = spec.accent
	dot.BackgroundTransparency = 0.25
	dot.BorderSizePixel = 0
	dot.Parent = bg
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(0.5, 0)
	dotCorner.Parent = dot

	local scanClip = Instance.new("Frame")
	scanClip.Name = "ScanClip"
	scanClip.Size = UDim2.fromScale(1, 1)
	scanClip.BackgroundTransparency = 1
	scanClip.BorderSizePixel = 0
	scanClip.ClipsDescendants = true
	scanClip.ZIndex = 2
	scanClip.Parent = bg

	local scanStrip = Instance.new("Frame")
	scanStrip.Name = "ScanStrip"
	scanStrip.Size = UDim2.fromScale(1, 1.25)
	scanStrip.Position = UDim2.fromScale(0, -0.125)
	scanStrip.BackgroundTransparency = 1
	scanStrip.BorderSizePixel = 0
	scanStrip.Parent = scanClip

	for i = 0, SCREEN_STRIPE_COUNT - 1 do
		local stripe = Instance.new("Frame")
		stripe.Name = "Stripe" .. i
		stripe.Size = UDim2.fromScale(1, 0.036)
		stripe.Position = UDim2.fromScale(0, i / SCREEN_STRIPE_COUNT)
		stripe.BackgroundColor3 = spec.accent
		stripe.BackgroundTransparency = 0.9
		stripe.BorderSizePixel = 0
		stripe.Parent = scanStrip
	end

	local sweepBar = Instance.new("Frame")
	sweepBar.Name = "SweepBar"
	sweepBar.Size = UDim2.fromScale(1, 0.24)
	sweepBar.Position = UDim2.fromScale(0, -0.24)
	sweepBar.BackgroundColor3 = spec.accent
	sweepBar.BackgroundTransparency = 0.84
	sweepBar.BorderSizePixel = 0
	sweepBar.ZIndex = 3
	sweepBar.Parent = scanClip

	local sweepGrad = Instance.new("UIGradient")
	sweepGrad.Rotation = 90
	sweepGrad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	sweepGrad.Parent = sweepBar

	local tag = Instance.new("TextLabel")
	tag.Name = "Tag"
	tag.Size = UDim2.new(1, -48, 0, 22)
	tag.Position = UDim2.fromOffset(32, 20)
	tag.BackgroundTransparency = 1
	tag.Font = Enum.Font.GothamBold
	tag.Text = spec.tag
	tag.TextColor3 = spec.accent
	tag.TextTransparency = 0.44
	tag.TextScaled = true
	tag.TextXAlignment = Enum.TextXAlignment.Left
	tag.ZIndex = 4
	tag.Parent = bg

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	title.Position = UDim2.fromScale(0.5, 0.58)
	title.Size = UDim2.new(1, -36, 0, 62)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBlack
	title.Text = spec.label
	title.TextColor3 = spec.accent:Lerp(SCREEN_TEXT_WHITE, 0.55)
	title.TextTransparency = 0.22
	title.TextScaled = true
	title.ZIndex = 4
	title.Parent = bg

	gui.Parent = part

	table.insert(screens, {
		station = station,
		part = part,
		gui = gui,
		scanStrip = scanStrip,
		sweepBar = sweepBar,
		titleLabel = title,
		statusDot = dot,
		speed = spec.screenSpeed,
		phase = spec.screenPhase,
		isFallback = isFallback,
	})
end

local function hookCoin(inst: Instance, station: Instance)
	if hookedProps[inst] or findPropAncestor(inst, station, "Market") then
		return
	end
	local m = buildMovable(inst)
	if not m then
		return
	end
	hookedProps[inst] = true
	movableByRoot[inst] = m
	table.insert(coins, {
		movable = m,
		phase = rng:NextNumber(0, TWO_PI),
	})
end

local function makeRingTrack(part: BasePart): RingPartTrack
	local c = part.Color
	return {
		part = part,
		baseColor = c,
		brightColor = c:Lerp(RING_BRIGHT_TARGET, 0.35),
		dimColor = c:Lerp(GLOW_DIM_TARGET, 0.4),
		baseTransparency = part.Transparency,
	}
end

local function attachStandLight(anchor: BasePart, color: Color3): PointLight
	local existing = anchor:FindFirstChild("AmbienceStandLight")
	if existing and existing:IsA("PointLight") then
		return existing
	end
	local pl = Instance.new("PointLight")
	pl.Name = "AmbienceStandLight"
	pl.Color = color
	pl.Range = 9
	pl.Brightness = 0.6
	pl.Shadows = false
	pl.Enabled = not paused and Quality.allowOptionalLights()
	pl.Parent = anchor
	return pl
end

local function hookStandRing(inst: Instance, station: Instance)
	if standRingByRoot[inst] or hookedProps[inst] or findPropAncestor(inst, station, "Hangar") then
		return
	end
	local tracks: { RingPartTrack } = {}
	local trackedSet: { [BasePart]: boolean } = {}
	local anchor: BasePart? = nil
	if inst:IsA("BasePart") then
		if inst.Transparency < 1 then
			anchor = inst
			trackedSet[inst] = true
			table.insert(tracks, makeRingTrack(inst))
		end
	elseif inst:IsA("Model") then
		anchor = inst.PrimaryPart
		for _, d in inst:GetDescendants() do
			if d:IsA("BasePart") and d.Transparency < 1 then
				if not anchor then
					anchor = d
				end
				trackedSet[d] = true
				table.insert(tracks, makeRingTrack(d))
			end
		end
	end
	if #tracks == 0 then
		return
	end
	hookedProps[inst] = true

	local light: PointLight? = nil
	if anchor then
		light = attachStandLight(anchor, tracks[1].baseColor)
	end

	local entry: StandRingEntry = {
		root = inst,
		parts = tracks,
		trackedSet = trackedSet,
		light = light,
		phase = 0.5,
	}
	standRingByRoot[inst] = entry
	table.insert(standRings, entry)
end

local function addStandRingPart(entry: StandRingEntry, part: BasePart)
	if entry.trackedSet[part] or part.Transparency >= 1 then
		return
	end
	entry.trackedSet[part] = true
	local track = makeRingTrack(part)
	table.insert(entry.parts, track)
	if not entry.light then
		entry.light = attachStandLight(part, track.baseColor)
	end
end

local function hookVaultHub(inst: Instance, station: Instance)
	if hookedProps[inst] or findPropAncestor(inst, station, "Storage") then
		return
	end
	local m = buildMovable(inst)
	if not m then
		return
	end
	hookedProps[inst] = true
	movableByRoot[inst] = m

	local axis = Vector3.zAxis
	if inst:IsA("Part") and inst.Shape == Enum.PartType.Cylinder then
		axis = Vector3.xAxis
	elseif inst:IsA("BasePart") then
		axis = outwardLocalAxis(inst.CFrame, stationCenter(station, inst.Position), thinnestLocalAxis(inst.Size))
	else
		axis = outwardLocalAxis(m.baseCF, stationCenter(station, m.baseCF.Position), Vector3.zAxis)
	end

	local entry: VaultHubEntry = {
		movable = m,
		axis = axis,
		angle = 0,
		fromAngle = 0,
		toAngle = 0,
		moving = false,
		moveT = 0,
		waitLeft = rng:NextNumber(1.2, 2.8),
		dir = 1,
	}
	vaultHubByRoot[inst] = entry
	table.insert(vaultHubs, entry)
end

local function hookTool(inst: Instance, station: Instance, isHammer: boolean)
	if hookedProps[inst] or findPropAncestor(inst, station, "Workshop") then
		return
	end
	local m = buildMovable(inst)
	if not m then
		return
	end
	hookedProps[inst] = true
	movableByRoot[inst] = m

	local axis = Vector3.zAxis
	if inst:IsA("BasePart") then
		axis = thinnestLocalAxis(inst.Size)
	else
		axis = outwardLocalAxis(m.baseCF, stationCenter(station, m.baseCF.Position), Vector3.zAxis)
	end

	local entry: ToolEntry = {
		movable = m,
		axis = axis,
		period = if isHammer then 3.7 else 3.1,
		phase = if isHammer then 2.1 else 0.0,
	}
	toolByRoot[inst] = entry
	table.insert(tools, entry)
end

----------------------------------------------------------------------------
-- Discovery (startup scan + streaming-safe DescendantAdded)
----------------------------------------------------------------------------
local function syncPropDescendant(propRoot: Instance, part: BasePart, stationName: string, station: Instance)
	local propName = propRoot.Name
	if propName == "StandRing" and stationName == "Hangar" then
		local existing = standRingByRoot[propRoot]
		if existing then
			addStandRingPart(existing, part)
		else
			hookStandRing(propRoot, station)
		end
		return
	end

	local m = movableByRoot[propRoot]
	if m then
		if syncMovablePart(m, part) then
			local vh = vaultHubByRoot[propRoot]
			if vh then
				if m.model then
					vh.axis = outwardLocalAxis(m.baseCF, stationCenter(station, m.baseCF.Position), Vector3.zAxis)
				end
				if paused then
					vh.angle = 0
				elseif vh.angle ~= 0 then
					applyMovable(m, m.baseCF * CFrame.fromAxisAngle(vh.axis, vh.angle))
				end
			else
				local tool = toolByRoot[propRoot]
				if tool and m.model then
					tool.axis = outwardLocalAxis(m.baseCF, stationCenter(station, m.baseCF.Position), Vector3.zAxis)
				end
			end
		end
		return
	end

	if propName == "Coin" and stationName == "Market" then
		hookCoin(propRoot, station)
	elseif propName == "VaultHub" and stationName == "Storage" then
		hookVaultHub(propRoot, station)
	elseif (propName == "Wrench" or propName == "Hammer") and stationName == "Workshop" then
		hookTool(propRoot, station, propName == "Hammer")
	end
end

local function inspectInstance(inst: Instance)
	local name = inst.Name
	local isWatched = WATCHED_NAMES[name] == true
	if not isWatched and not inst:IsA("BasePart") then
		return
	end

	local stationName, station = findStation(inst)
	if not stationName or not station then
		return
	end
	local spec = STATIONS[stationName]
	if not spec then
		return
	end

	if inst:IsA("BasePart") then
		local propAncestor = findPropAncestor(inst, station, stationName)
		if propAncestor then
			syncPropDescendant(propAncestor, inst, stationName, station)
			return
		end
	end

	if not isWatched then
		return
	end

	if stationName == "LaunchPad" then
		if name == "RocketMount" and inst:IsA("Attachment") then
			local parent = inst.Parent
			if parent and parent:IsA("BasePart") then
				hookPadSteam(station, parent, inst.WorldPosition, true)
			end
			return
		elseif (name == "Platform" or name == "LaunchPad") and inst:IsA("BasePart") then
			local topCenter = inst.Position + Vector3.new(0, inst.Size.Y * 0.5, 0)
			hookPadSteam(station, inst, topCenter, false)
			return
		elseif name == "Beacon" and inst:IsA("BasePart") then
			hookBeacon(inst)
			return
		elseif name == "Console" and inst:IsA("BasePart") then
			hookScreen(inst, station, spec, true)
			return
		end
	end

	if name == "Glow" and inst:IsA("BasePart") then
		hookGlow(inst, spec)
	elseif name == "Screen" and inst:IsA("BasePart") then
		hookScreen(inst, station, spec, false)
	elseif name == "Coin" and stationName == "Market" then
		hookCoin(inst, station)
	elseif name == "StandRing" and stationName == "Hangar" then
		hookStandRing(inst, station)
	elseif name == "VaultHub" and stationName == "Storage" then
		hookVaultHub(inst, station)
	elseif (name == "Wrench" or name == "Hammer") and stationName == "Workshop" then
		hookTool(inst, station, name == "Hammer")
	end
end

local function scanRoot(root: Instance?)
	if not root then
		return
	end
	for _, d in root:GetDescendants() do
		inspectInstance(d)
	end
end

----------------------------------------------------------------------------
-- Pause / resume + Heartbeat loop
----------------------------------------------------------------------------
local function setEffectsActive(active: boolean)
	if not active then
		for _, pad in padSteams do
			for _, e in pad.emitters do
				if e.Parent then
					e:Clear()
				end
			end
		end
	end
	local allowLights = Quality.allowOptionalLights()
	for _, b in beacons do
		if (not active or not allowLights) and b.light.Parent then
			b.light.Enabled = false
		end
		b.lit = nil
	end
	for _, g in glows do
		for _, lt in g.lights do
			if lt.light.Parent then
				lt.light.Enabled = active and allowLights and lt.baseEnabled
			end
		end
	end
	for _, s in screens do
		if s.gui.Parent then
			s.gui.Enabled = active
		end
	end
	for _, r in standRings do
		if r.light and r.light.Parent then
			r.light.Enabled = active and allowLights
		end
	end
end

local function step(rawDt: number)
	if FlightController.state.active then
		if not paused then
			paused = true
			setEffectsActive(false)
		end
		return
	end

	if paused then
		paused = false
		setEffectsActive(true)
	end

	debug.profilebegin("BaseAmbience")
	local dt = math.min(rawDt, 0.1)
	clock += dt
	activeTicks += 1

	-- 1. Pad steam puffs (every 4-7 s around the rocket base)
	local allowLights = Quality.allowOptionalLights()
	for i = #padSteams, 1, -1 do
		local pad = padSteams[i]
		if not pad.host:IsDescendantOf(workspace) then
			destroyPadSteam(pad)
			table.remove(padSteams, i)
		else
			pad.nextPuff -= dt
			if pad.nextPuff <= 0 then
				pad.nextPuff = rng:NextNumber(STEAM_MIN_INTERVAL, STEAM_MAX_INTERVAL)
				local count = #pad.emitters
				if count > 0 then
					pad.ventIndex = (pad.ventIndex % count) + 1
					local em = pad.emitters[pad.ventIndex]
					if em.Parent then
						em:Emit(Quality.particleBurst(rng:NextInteger(STEAM_EMIT_MIN, STEAM_EMIT_MAX)))
					end
				end
			end
		end
	end

	-- 2. LaunchPad Beacon blink (0.6 s on / 1.4 s off)
	local beaconLit = (clock % BEACON_PERIOD) < BEACON_ON
	for i = #beacons, 1, -1 do
		local b = beacons[i]
		if not b.part:IsDescendantOf(workspace) then
			hookedParts[b.part] = nil
			table.remove(beacons, i)
		elseif b.lit ~= beaconLit then
			b.lit = beaconLit
			b.part.Color = if beaconLit then b.baseColor else b.dimColor
			b.part.Transparency = if beaconLit then b.baseTransparency else b.dimTransparency
			if b.light.Parent then
				b.light.Enabled = beaconLit and allowLights
			end
		end
	end

	-- 3. Station Glow strips breathing out of phase
	for i = #glows, 1, -1 do
		local g = glows[i]
		if not g.part:IsDescendantOf(workspace) then
			hookedParts[g.part] = nil
			table.remove(glows, i)
		else
			local wave = 0.5 + 0.5 * math.sin((clock / g.period) * TWO_PI + g.phase)
			if g.baseTransparency < 1 then
				g.part.Color = g.dimColor:Lerp(g.baseColor, wave)
				local maxT = math.max(g.baseTransparency, 0.85)
				g.part.Transparency = math.clamp(g.baseTransparency + (1 - wave) * 0.25, 0, maxT)
			end
			for _, lt in g.lights do
				if lt.light.Parent then
					local want = allowLights and lt.baseEnabled
					if lt.light.Enabled ~= want then
						lt.light.Enabled = want
					end
					if want then
						lt.light.Brightness = lt.baseBrightness * (0.55 + 0.45 * wave)
					end
				end
			end
		end
	end

	-- 4. Terminal screens: scrolling scanlines + gentle flicker
	for i = #screens, 1, -1 do
		local s = screens[i]
		if not s.part:IsDescendantOf(workspace) or not s.gui.Parent then
			destroyScreen(s)
			table.remove(screens, i)
		else
			local scrollU = (clock * s.speed + s.phase) % 1
			s.scanStrip.Position = UDim2.fromScale(0, -0.125 + scrollU * 0.125)
			local sweepU = (clock * s.speed * 0.7 + s.phase * 1.7) % 1
			s.sweepBar.Position = UDim2.fromScale(0, -0.24 + sweepU * 1.48)
			local flicker = 0.5 + 0.35 * math.sin(clock * 2.1 + s.phase) + 0.15 * math.sin(clock * 8.7 + s.phase * 2.7)
			s.titleLabel.TextTransparency = 0.18 + (1 - flicker) * 0.08
			s.statusDot.BackgroundTransparency = 0.2 + (1 - flicker) * 0.42
		end
	end

	-- 5a. Market Coin: slow spin on vertical axis
	for i = #coins, 1, -1 do
		local c = coins[i]
		if not c.movable.root:IsDescendantOf(workspace) then
			hookedProps[c.movable.root] = nil
			movableByRoot[c.movable.root] = nil
			table.remove(coins, i)
		else
			local angle = (clock * COIN_SPIN_SPEED + c.phase) % TWO_PI
			local baseCF = c.movable.baseCF
			applyMovable(c.movable, CFrame.new(baseCF.Position) * CFrame.Angles(0, angle, 0) * baseCF.Rotation)
		end
	end

	-- 5b. Hangar StandRing: soft pulse
	for i = #standRings, 1, -1 do
		local r = standRings[i]
		if not r.root:IsDescendantOf(workspace) then
			hookedProps[r.root] = nil
			standRingByRoot[r.root] = nil
			table.remove(standRings, i)
		else
			local wave = 0.5 + 0.5 * math.sin((clock / RING_PULSE_PERIOD) * TWO_PI + r.phase)
			for _, pt in r.parts do
				if pt.part.Parent and pt.baseTransparency < 1 then
					pt.part.Color = pt.dimColor:Lerp(pt.brightColor, wave)
					local maxT = math.max(pt.baseTransparency, 0.85)
					pt.part.Transparency = math.clamp(pt.baseTransparency + (1 - wave) * 0.22, 0, maxT)
				end
			end
			if r.light and r.light.Parent then
				if r.light.Enabled ~= allowLights then
					r.light.Enabled = allowLights
				end
				if allowLights then
					r.light.Brightness = 0.3 + 0.9 * wave
				end
			end
		end
	end

	-- 5c. Storage VaultHub: occasional small mechanical turn
	for i = #vaultHubs, 1, -1 do
		local v = vaultHubs[i]
		if not v.movable.root:IsDescendantOf(workspace) then
			hookedProps[v.movable.root] = nil
			movableByRoot[v.movable.root] = nil
			vaultHubByRoot[v.movable.root] = nil
			table.remove(vaultHubs, i)
		elseif v.moving then
			v.moveT += dt / VAULT_TURN_DURATION
			if v.moveT >= 1 then
				v.angle = v.toAngle
				v.moving = false
				v.waitLeft = rng:NextNumber(VAULT_WAIT_MIN, VAULT_WAIT_MAX)
			else
				local u = v.moveT * v.moveT * (3 - 2 * v.moveT)
				v.angle = v.fromAngle + (v.toAngle - v.fromAngle) * u
			end
			applyMovable(v.movable, v.movable.baseCF * CFrame.fromAxisAngle(v.axis, v.angle))
		else
			v.waitLeft -= dt
			if v.waitLeft <= 0 then
				local stepAngle = rng:NextNumber(VAULT_STEP_MIN, VAULT_STEP_MAX)
				local nextAngle = v.angle + v.dir * stepAngle
				if nextAngle > VAULT_MAX_ANGLE or nextAngle < -VAULT_MAX_ANGLE then
					v.dir = -v.dir
					nextAngle = v.angle + v.dir * stepAngle
				end
				v.fromAngle = v.angle
				v.toAngle = nextAngle
				v.moveT = 0
				v.moving = true
			end
		end
	end

	-- 5d. Workshop Wrench / Hammer: tiny gentle swing
	for i = #tools, 1, -1 do
		local tEntry = tools[i]
		if not tEntry.movable.root:IsDescendantOf(workspace) then
			hookedProps[tEntry.movable.root] = nil
			movableByRoot[tEntry.movable.root] = nil
			toolByRoot[tEntry.movable.root] = nil
			table.remove(tools, i)
		else
			local angle = math.sin((clock / tEntry.period) * TWO_PI + tEntry.phase) * TOOL_SWING_ANGLE
			applyMovable(tEntry.movable, tEntry.movable.baseCF * CFrame.fromAxisAngle(tEntry.axis, angle))
		end
	end

	debug.profileend()
end

----------------------------------------------------------------------------
-- Lifecycle & diagnostics
----------------------------------------------------------------------------
function BaseAmbienceController.getStats(): { paused: boolean, ticks: number, screens: number, glows: number }
	return {
		paused = paused,
		ticks = activeTicks,
		screens = #screens,
		glows = #glows,
	}
end

function BaseAmbienceController.start()
	if started then
		return
	end
	started = true

	scanRoot(PlotLocator.root())
	workspace.DescendantAdded:Connect(inspectInstance)
	PlotLocator.Changed:Connect(scanRoot) -- your plot appeared or changed (old hooks prune themselves)
	Quality.Changed:Connect(function()
		setEffectsActive(not paused)
	end)
	RunService.Heartbeat:Connect(step)
end

return BaseAmbienceController
