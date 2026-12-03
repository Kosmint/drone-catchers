--!strict
-- DroneStandController (Stage 5, #196): places the player's drone on their own Hangar Stand
-- (PlotLocator, streaming-safe) with a slow hover bob + turn, and attaches runtime low-poly
-- upgrade visuals matching DataController.get().drone levels.
-- Rebuilds without flicker on BaseEvents.UpgradeBought("drone", ...) and DataController.Changed("drone"),
-- emitting a small sparkle when any visual tier goes up. Pauses its single Heartbeat loop during flight.

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Drone = require(ReplicatedStorage.Shared.Config.Drone)
local Upgrades = require(ReplicatedStorage.Shared.Config.Upgrades)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local FlightController = require(Controllers.FlightController)
local PlotLocator = require(Controllers.PlotLocator)

local DroneStandController = {}

-- Visual upgrade level thresholds (levels 1..25; drone reads clearly more upgraded at 1 / 10 / 25).
local THRESHOLDS = {
	battery = { 1, 10, 20 }, -- 3 under-body battery pack sizes + 1 / 2 / 3 glowing cell strips
	beam = { 1, 10, 20 }, -- max(beamStrength, beamRange) -> 1 / 2 / 3 cyan rings at the nozzle
	scanner = { 1, 10, 20 }, -- taller dorsal antenna mast; blinking cyan tip from tier 2 (lvl 10+)
	armor = { 4, 13, 20 }, -- side armor plates from lvl 4, thicker + rib at 13, heavy at 20
	cargo = { 10, 20 }, -- compact lower-side cargo pods at 10, larger twin-banded pods at 20
	speed = { 10, 20 }, -- swept rear aero fins at 10, larger fins with cyan edge trim at 20
}

local DRONE_NAME = "StandDrone"
local HOVER_HEIGHT = 2.0 -- studs above the top of the Hangar Stand
local MIN_CLEARANCE = 0.85 -- minimum air gap under the base drone for underside add-ons + bob
local BOB_AMPLITUDE = 0.18
local BOB_SPEED = 1.8 -- rad/s
local TURN_SPEED = 0.45 -- rad/s
local SWAY_SPEED = 1.15 -- rad/s
local SWAY_ANGLE = math.rad(2.5)
local TWO_PI = math.pi * 2

local SCANNER_PERIOD = 1.2
local SCANNER_ON = 0.24

local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local SPARK_LIFETIME = 1.05
local FLASH_SECONDS = 0.28

-- Default quadcopter palette (red hull, dark slate hardware, light titanium trim, Mission Control cyan).
local DEFAULT_HULL_RED = Color3.fromRGB(214, 62, 62)
local HULL_DARK = Color3.fromRGB(48, 56, 72)
local HULL_LIGHT = Color3.fromRGB(224, 232, 242)
local ACCENT_CYAN = Color3.fromRGB(57, 213, 255)
local SCANNER_DIM = Color3.fromRGB(24, 72, 92)
local SPARK_GOLD = Color3.fromRGB(255, 224, 120)

local BATTERY_CELL_COLORS = {
	Color3.fromRGB(64, 212, 255), -- tier 1: cool cyan
	Color3.fromRGB(78, 240, 214), -- tier 2: bright aqua-mint
	Color3.fromRGB(110, 255, 195), -- tier 3: charged hyper-mint
}

type DroneLevels = {
	battery: number,
	speed: number,
	beamStrength: number,
	beamRange: number,
	cargo: number,
	scanner: number,
	armor: number,
}

type TierState = {
	battery: number,
	beam: number,
	scanner: number,
	armor: number,
	cargo: number,
	speed: number,
}

type Palette = {
	primary: Color3,
	dark: Color3,
	light: Color3,
	cyan: Color3,
}

type DroneGeometry = {
	bodyCenter: Vector3,
	bodySize: Vector3,
	bodyHalfX: number,
	bodyHalfY: number,
	bodyHalfZ: number,
	bodyTopY: number,
	bodyBottomY: number,
	nozzlePos: Vector3,
	scale: number,
	centerInPivot: Vector3,
	hoverY: number,
}

local activeDrone: Model? = nil
local activeHangar: Instance? = nil
local activeStand: Instance? = nil
local activeStandTop = Vector3.zero
local activeCenterInPivot = Vector3.zero
local activeHoverY = HOVER_HEIGHT
local activeScannerTip: BasePart? = nil
local activeScannerLight: PointLight? = nil
local scannerLit: boolean? = nil

local shownTiers: TierState? = nil
local shownDroneTier: string = ""
local levelOverrides: { [string]: number } = {}
local hasSyncedData = false
local pendingRebuild = false
local started = false
local paused = false
local hoverClock = 0

----------------------------------------------------------------------------
-- Level & tier helpers
----------------------------------------------------------------------------
local function tierFor(level: number, steps: { number }): number
	local tier = 0
	for i, minLevel in steps do
		if level >= minLevel then
			tier = i
		end
	end
	return tier
end

local function clampDroneLevel(id: string, raw: unknown): number
	local def = Upgrades.drone[id]
	local maxLevel = if def then def.maxLevel else 25
	if typeof(raw) ~= "number" or raw ~= raw or raw == math.huge or raw == -math.huge then
		return 1
	end
	return math.clamp(math.floor(raw), 1, maxLevel)
end

local function readDroneLevels(): DroneLevels
	local data = DataController.get()
	local drone = if data and typeof(data.drone) == "table" then data.drone else nil
	local function getLevel(id: string): number
		local baseLvl = clampDroneLevel(id, if drone then drone[id] else 1)
		local ov = levelOverrides[id]
		if ov ~= nil then
			return math.max(baseLvl, clampDroneLevel(id, ov))
		end
		return baseLvl
	end
	return {
		battery = getLevel("battery"),
		speed = getLevel("speed"),
		beamStrength = getLevel("beamStrength"),
		beamRange = getLevel("beamRange"),
		cargo = getLevel("cargo"),
		scanner = getLevel("scanner"),
		armor = getLevel("armor"),
	}
end

local function computeTiers(levels: DroneLevels): TierState
	return {
		battery = tierFor(levels.battery, THRESHOLDS.battery),
		beam = tierFor(math.max(levels.beamStrength, levels.beamRange), THRESHOLDS.beam),
		scanner = tierFor(levels.scanner, THRESHOLDS.scanner),
		armor = tierFor(levels.armor, THRESHOLDS.armor),
		cargo = tierFor(levels.cargo, THRESHOLDS.cargo),
		speed = tierFor(levels.speed, THRESHOLDS.speed),
	}
end

local function tiersEqual(a: TierState?, b: TierState): boolean
	if not a then
		return false
	end
	return a.battery == b.battery
		and a.beam == b.beam
		and a.scanner == b.scanner
		and a.armor == b.armor
		and a.cargo == b.cargo
		and a.speed == b.speed
end

local function anyTierUp(prev: TierState?, curr: TierState): boolean
	if not prev then
		return false
	end
	return curr.battery > prev.battery
		or curr.beam > prev.beam
		or curr.scanner > prev.scanner
		or curr.armor > prev.armor
		or curr.cargo > prev.cargo
		or curr.speed > prev.speed
end

----------------------------------------------------------------------------
-- Stand & template discovery (PlotLocator, streaming-safe)
----------------------------------------------------------------------------
local function findHangarAndStand(): (Instance?, Instance?)
	local root = PlotLocator.root()
	if not root then
		return nil, nil
	end
	local hangar = root:FindFirstChild("Hangar")
	if not hangar then
		return nil, nil
	end
	local stand = hangar:FindFirstChild("Stand") or hangar:FindFirstChild("Stand", true)
	if not stand then
		return nil, nil
	end
	if not (stand:IsA("BasePart") or stand:IsA("Model")) then
		return nil, nil
	end
	return hangar, stand
end

local function worldHalfExtent(cf: CFrame, sz: Vector3): Vector3
	local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
	local ex = (math.abs(r.X) * sz.X + math.abs(u.X) * sz.Y + math.abs(l.X) * sz.Z) * 0.5
	local ey = (math.abs(r.Y) * sz.X + math.abs(u.Y) * sz.Y + math.abs(l.Y) * sz.Z) * 0.5
	local ez = (math.abs(r.Z) * sz.X + math.abs(u.Z) * sz.Y + math.abs(l.Z) * sz.Z) * 0.5
	return Vector3.new(ex, ey, ez)
end

-- Exact world-space top center of a BasePart (handles rotated cylinders) or Model.
local function standTopPosition(stand: Instance): Vector3?
	local cf: CFrame
	local size: Vector3
	if stand:IsA("BasePart") then
		cf = stand.CFrame
		size = stand.Size
	elseif stand:IsA("Model") then
		local hasPart = false
		for _, d in stand:GetDescendants() do
			if d:IsA("BasePart") then
				hasPart = true
				break
			end
		end
		if not hasPart then
			return nil
		end
		cf, size = stand:GetBoundingBox()
	else
		return nil
	end
	local half = worldHalfExtent(cf, size)
	return Vector3.new(cf.Position.X, cf.Position.Y + half.Y, cf.Position.Z)
end

local function currentTech(): string?
	local data = DataController.get()
	local tech = data and data.rocket and data.rocket.tech
	return if typeof(tech) == "string" then tech else nil
end

local function droneTemplate(): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local drones = assets and assets:FindFirstChild("Drones")
	return Drone.resolveModel(drones, Drone.tierFor(currentTech()))
end

----------------------------------------------------------------------------
-- Base drone inspection & low-poly part builders
----------------------------------------------------------------------------
local function makePart(
	parent: Instance,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material?,
	shape: Enum.PartType?
): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	p.Shape = shape or Enum.PartType.Block
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function makeWedge(
	parent: Instance,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material?
): WedgePart
	local w = Instance.new("WedgePart")
	w.Name = name
	w.Size = size
	w.CFrame = cf
	w.Color = color
	w.Material = material or Enum.Material.SmoothPlastic
	w.Anchored = true
	w.CanCollide = false
	w.CanQuery = false
	w.CanTouch = false
	w.CastShadow = false
	w.TopSurface = Enum.SurfaceType.Smooth
	w.BottomSurface = Enum.SurfaceType.Smooth
	w.Parent = parent
	return w
end

local function prepareClone(clone: Model)
	for _, d in clone:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("ParticleEmitter") then
			d:Destroy()
		elseif d:IsA("Light") then
			d.Enabled = false
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
end

local function expandBounds(minV: Vector3, maxV: Vector3, part: BasePart): (Vector3, Vector3)
	local half = worldHalfExtent(part.CFrame, part.Size)
	local lo = part.Position - half
	local hi = part.Position + half
	return Vector3.new(math.min(minV.X, lo.X), math.min(minV.Y, lo.Y), math.min(minV.Z, lo.Z)),
		Vector3.new(math.max(maxV.X, hi.X), math.max(maxV.Y, hi.Y), math.max(maxV.Z, hi.Z))
end

local function nameMatchesAny(nameLower: string, words: { string }): boolean
	for _, word in words do
		if string.find(nameLower, word, 1, true) ~= nil then
			return true
		end
	end
	return false
end

local BODY_WORDS = { "body", "hull", "chassis", "fuselage", "core", "shell" }
local SKIP_WORDS = { "leg", "skid", "foot", "arm", "strut", "rotor", "blade", "prop", "hub", "cap" }

-- Sample a non-textured accent color from the drone body when present; fall back to the red quadcopter palette.
local function buildPalette(clone: Model): Palette
	local rotorsFolder = clone:FindFirstChild("Rotors")
	local primary = DEFAULT_HULL_RED
	local bestSat = 0.28
	for _, d in clone:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 0.9 and (not rotorsFolder or not d:IsDescendantOf(rotorsFolder)) then
			local textured = d:IsA("MeshPart")
				and (d.TextureID ~= "" or d:FindFirstChildOfClass("SurfaceAppearance") ~= nil)
			if not textured and d.Material ~= Enum.Material.Neon then
				local _, s, v = d.Color:ToHSV()
				if s > bestSat and v > 0.25 then
					bestSat = s
					primary = d.Color
				end
			end
		end
	end
	return {
		primary = primary,
		dark = HULL_DARK,
		light = HULL_LIGHT,
		cyan = ACCENT_CYAN,
	}
end

-- Measure the base drone in CFrame.identity pivot space so add-ons fit snugly without clipping rotors or legs.
local function measureDrone(clone: Model): DroneGeometry
	local allCF, allSize = clone:GetBoundingBox()
	local rotorsFolder = clone:FindFirstChild("Rotors")

	local inf = math.huge
	local allMin, allMax = Vector3.new(inf, inf, inf), Vector3.new(-inf, -inf, -inf)
	local namedMin, namedMax = Vector3.new(inf, inf, inf), Vector3.new(-inf, -inf, -inf)
	local bodyMin, bodyMax = Vector3.new(inf, inf, inf), Vector3.new(-inf, -inf, -inf)
	local hasAll, hasNamed, hasBody = false, false, false

	for _, d in clone:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 0.95 then
			hasAll = true
			allMin, allMax = expandBounds(allMin, allMax, d)
			if not rotorsFolder or not d:IsDescendantOf(rotorsFolder) then
				local lower = string.lower(d.Name)
				if nameMatchesAny(lower, BODY_WORDS) then
					hasNamed = true
					namedMin, namedMax = expandBounds(namedMin, namedMax, d)
				elseif not nameMatchesAny(lower, SKIP_WORDS) then
					hasBody = true
					bodyMin, bodyMax = expandBounds(bodyMin, bodyMax, d)
				end
			end
		end
	end

	if not hasAll then
		allMin = allCF.Position - allSize * 0.5
		allMax = allCF.Position + allSize * 0.5
	end
	local span = allMax - allMin
	local center = (allMin + allMax) * 0.5

	local bMin: Vector3
	local bMax: Vector3
	if hasNamed then
		bMin, bMax = namedMin, namedMax
	elseif hasBody then
		bMin, bMax = bodyMin, bodyMax
	else
		local fallbackHalf = Vector3.new(span.X * 0.24, span.Y * 0.30, span.Z * 0.24)
		bMin = center - fallbackHalf
		bMax = center + fallbackHalf
	end

	local bodyCenter = (bMin + bMax) * 0.5
	local rawBodySize = bMax - bMin
	local bodyHalfX = math.clamp(rawBodySize.X * 0.5, math.max(0.35, span.X * 0.14), math.max(0.5, span.X * 0.34))
	local bodyHalfY = math.clamp(rawBodySize.Y * 0.5, math.max(0.28, span.Y * 0.18), math.max(0.45, span.Y * 0.44))
	local bodyHalfZ = math.clamp(rawBodySize.Z * 0.5, math.max(0.35, span.Z * 0.14), math.max(0.5, span.Z * 0.34))
	local bodySize = Vector3.new(bodyHalfX * 2, bodyHalfY * 2, bodyHalfZ * 2)
	local bodyTopY = bodyCenter.Y + bodyHalfY
	local bodyBottomY = bodyCenter.Y - bodyHalfY

	local scale = math.clamp(math.max(bodySize.X, bodySize.Z) / 2.2, 0.7, 1.45)

	local nozzlePos = Vector3.new(bodyCenter.X, bodyBottomY - 0.12 * scale, bodyCenter.Z + bodyHalfZ * 0.25)
	local nozzleAtt = clone:FindFirstChild("Nozzle", true)
	if nozzleAtt and nozzleAtt:IsA("Attachment") then
		nozzlePos = nozzleAtt.WorldPosition
	end

	local hoverY = math.max(HOVER_HEIGHT, (center.Y - allMin.Y) + MIN_CLEARANCE)

	return {
		bodyCenter = bodyCenter,
		bodySize = bodySize,
		bodyHalfX = bodyHalfX,
		bodyHalfY = bodyHalfY,
		bodyHalfZ = bodyHalfZ,
		bodyTopY = bodyTopY,
		bodyBottomY = bodyBottomY,
		nozzlePos = nozzlePos,
		scale = scale,
		centerInPivot = center,
		hoverY = hoverY,
	}
end

----------------------------------------------------------------------------
-- Runtime low-poly upgrade add-ons
----------------------------------------------------------------------------
local function buildBatteryPack(folder: Folder, tier: number, geom: DroneGeometry, pal: Palette)
	if tier <= 0 then
		return
	end
	local u = geom.scale
	local w = (0.52 + (tier - 1) * 0.28) * u
	local h = (0.22 + (tier - 1) * 0.08) * u
	local d = (0.38 + (tier - 1) * 0.09) * u

	-- Tuck slightly away from the nozzle along Z if the nozzle sits directly under the center.
	local nRel = geom.nozzlePos - geom.bodyCenter
	local packZ = geom.bodyCenter.Z
	if math.abs(nRel.X) < geom.bodyHalfX * 0.6 and nRel.Y < 0 then
		if math.abs(nRel.Z) < geom.bodyHalfZ * 0.45 then
			packZ = geom.bodyCenter.Z - geom.bodyHalfZ * 0.34
		elseif nRel.Z > 0 then
			packZ = geom.bodyCenter.Z - geom.bodyHalfZ * 0.22
		else
			packZ = geom.bodyCenter.Z + geom.bodyHalfZ * 0.22
		end
	end
	local packY = geom.bodyBottomY - h * 0.42
	local centerPos = Vector3.new(geom.bodyCenter.X, packY, packZ)

	-- Dark slate housing
	makePart(folder, "BatteryHousing", Vector3.new(w, h, d), CFrame.new(centerPos), pal.dark)

	-- Red end caps (grow with tier for a clean low-poly pack silhouette)
	local capW = (0.06 + tier * 0.015) * u
	for _, side in { -1, 1 } do
		local tag = if side < 0 then "L" else "R"
		makePart(
			folder,
			"BatteryCap" .. tag,
			Vector3.new(capW, h * 0.92, d * 0.94),
			CFrame.new(centerPos + Vector3.new(side * (w * 0.5 + capW * 0.42), 0, 0)),
			pal.primary
		)
	end

	-- Glowing Neon cell strips (1, 2, or 3 cells, protruding slightly on front & back so they read from all angles)
	local cellColor = BATTERY_CELL_COLORS[tier] or pal.cyan
	local cellCount = tier
	local usableW = w * 0.78
	local gap = 0.07 * u
	local cellW = math.max(0.08 * u, (usableW - gap * (cellCount - 1)) / cellCount)
	local cellH = h * 0.44
	local cellD = d + 0.04 * u
	local startX = -((cellCount - 1) * (cellW + gap)) * 0.5
	for i = 1, cellCount do
		local cx = startX + (i - 1) * (cellW + gap)
		makePart(
			folder,
			"BatteryCell" .. i,
			Vector3.new(cellW, cellH, cellD),
			CFrame.new(centerPos + Vector3.new(cx, 0, 0)),
			cellColor,
			Enum.Material.Neon
		)
	end

	-- Tier 3 underside titanium rail
	if tier >= 3 then
		makePart(
			folder,
			"BatteryRail",
			Vector3.new(w * 0.84, 0.055 * u, d * 0.46),
			CFrame.new(centerPos + Vector3.new(0, -(h * 0.5 + 0.025 * u), 0)),
			pal.light
		)
	end
end

local function buildBeamRings(folder: Folder, tier: number, geom: DroneGeometry, pal: Palette)
	if tier <= 0 then
		return
	end
	local u = geom.scale
	local rel = geom.nozzlePos - geom.bodyCenter
	local isForward = math.abs(rel.Z) > geom.bodyHalfZ * 0.85 and math.abs(rel.Y) < geom.bodyHalfY * 0.55

	local dir: Vector3
	local cylRot: CFrame
	if isForward then
		dir = Vector3.new(0, 0, if rel.Z >= 0 then 1 else -1)
		cylRot = CFrame.Angles(0, math.rad(90), 0)
	else
		dir = Vector3.new(0, -1, 0)
		cylRot = CFrame.Angles(0, 0, math.rad(90))
	end

	-- Dark inner barrel so each glowing cyan cylinder reads clearly as a ring collar
	local coreLen = (0.14 + tier * 0.115) * u
	local coreDiam = 0.30 * u
	makePart(
		folder,
		"NozzleBarrel",
		Vector3.new(coreLen, coreDiam, coreDiam),
		CFrame.new(geom.nozzlePos + dir * (coreLen * 0.42)) * cylRot,
		pal.dark,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Cylinder
	)

	-- One glowing cyan ring per tier (tapered emitter stack at higher tiers)
	local ringThick = 0.068 * u
	local ringStep = 0.115
	for i = 1, tier do
		local diam = (0.46 + (tier - i) * 0.085) * u
		local dist = (0.04 + (i - 1) * ringStep) * u
		makePart(
			folder,
			"NozzleRing" .. i,
			Vector3.new(ringThick, diam, diam),
			CFrame.new(geom.nozzlePos + dir * dist) * cylRot,
			pal.cyan,
			Enum.Material.Neon,
			Enum.PartType.Cylinder
		)
	end
end

local function buildScannerAntenna(
	folder: Folder,
	tier: number,
	geom: DroneGeometry,
	pal: Palette
): (BasePart?, PointLight?)
	if tier <= 0 then
		return nil, nil
	end
	local u = geom.scale
	local upCyl = CFrame.Angles(0, 0, math.rad(90))
	local basePos = Vector3.new(geom.bodyCenter.X, geom.bodyTopY, geom.bodyCenter.Z - geom.bodyHalfZ * 0.15)

	-- Pedestal + red collar
	local pedH = 0.11 * u
	makePart(
		folder,
		"ScannerBase",
		Vector3.new(pedH, 0.34 * u, 0.34 * u),
		CFrame.new(basePos + Vector3.new(0, pedH * 0.4, 0)) * upCyl,
		pal.dark,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Cylinder
	)
	local collarH = 0.06 * u
	makePart(
		folder,
		"ScannerCollar",
		Vector3.new(collarH, 0.24 * u, 0.24 * u),
		CFrame.new(basePos + Vector3.new(0, pedH + collarH * 0.3, 0)) * upCyl,
		pal.primary,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Cylinder
	)

	-- Mast grows taller per tier
	local mastH = (0.42 + (tier - 1) * 0.42) * u
	local mastDiam = (0.07 + (tier - 1) * 0.01) * u
	local mastBaseY = basePos.Y + pedH + collarH * 0.5
	makePart(
		folder,
		"ScannerMast",
		Vector3.new(mastH, mastDiam, mastDiam),
		CFrame.new(basePos.X, mastBaseY + mastH * 0.5, basePos.Z) * upCyl,
		pal.light,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Cylinder
	)

	-- Telemetry crossbars at higher tiers
	if tier >= 2 then
		local cross1Y = mastBaseY + mastH * 0.58
		makePart(
			folder,
			"ScannerCross1",
			Vector3.new(0.44 * u, 0.055 * u, 0.055 * u),
			CFrame.new(basePos.X, cross1Y, basePos.Z),
			pal.primary
		)
		makePart(
			folder,
			"ScannerDish",
			Vector3.new(0.05 * u, 0.22 * u, 0.22 * u),
			CFrame.new(basePos.X, cross1Y, basePos.Z) * upCyl,
			pal.dark,
			Enum.Material.SmoothPlastic,
			Enum.PartType.Cylinder
		)
	end
	if tier >= 3 then
		local cross2Y = mastBaseY + mastH * 0.34
		makePart(
			folder,
			"ScannerCross2",
			Vector3.new(0.055 * u, 0.055 * u, 0.58 * u),
			CFrame.new(basePos.X, cross2Y, basePos.Z),
			pal.light
		)
	end

	-- Sensor tip (static at tier 1; blinking Neon + PointLight from tier 2 / lvl 10+)
	local tipDiam = (0.15 + (tier - 1) * 0.055) * u
	local tipPos = Vector3.new(basePos.X, mastBaseY + mastH + tipDiam * 0.4, basePos.Z)
	local blinking = tier >= 2
	local tip = makePart(
		folder,
		"ScannerTip",
		Vector3.new(tipDiam, tipDiam, tipDiam),
		CFrame.new(tipPos),
		if blinking then pal.cyan else SCANNER_DIM:Lerp(pal.cyan, 0.45),
		if blinking then Enum.Material.Neon else Enum.Material.SmoothPlastic,
		Enum.PartType.Ball
	)
	if not blinking then
		return nil, nil
	end

	local light = Instance.new("PointLight")
	light.Name = "ScannerTipLight"
	light.Color = pal.cyan
	light.Range = 4 + tier
	light.Brightness = 0.8 + tier * 0.25
	light.Shadows = false
	light.Enabled = false
	light.Parent = tip
	return tip, light
end

local function buildArmorPlates(folder: Folder, tier: number, geom: DroneGeometry, pal: Palette)
	if tier <= 0 then
		return
	end
	-- Thin plates flush against the hull sides (#246). Every size is a fraction of the hull, so a
	-- plate never gets taller or longer than the body it sits on, at any armor tier.
	-- The hull is round: its smallest extent is the ball's diameter (bodySize.Y can include the
	-- canopy), and the flat plate has to fit the narrower side of the curve.
	local u = geom.scale
	local hull = math.min(geom.bodySize.X, geom.bodySize.Y, geom.bodySize.Z)
	local thick = math.min((0.07 + (tier - 1) * 0.025) * u, geom.bodyHalfX * 0.22)
	-- kept small enough that the corners still sit close to the curve (|h|,|l| / diameter <= ~0.44)
	local height = hull * math.min(0.32 + (tier - 1) * 0.04, 0.4)
	local length = hull * math.min(0.36 + (tier - 1) * 0.04, 0.44)
	local trim = math.min(0.05 * u, height * 0.08)

	for _, side in { -1, 1 } do
		local tag = if side < 0 then "L" else "R"
		-- the plate's inner face sinks a little into the curved hull side
		local plateCF = CFrame.new(
			geom.bodyCenter.X + side * (geom.bodyHalfX * 0.86 + thick * 0.5),
			geom.bodyCenter.Y,
			geom.bodyCenter.Z
		)

		-- Dark rim just behind the red plate (a hair larger, half as thick, against the hull)
		makePart(
			folder,
			"ArmorBack" .. tag,
			Vector3.new(thick * 0.5, height + trim * 2, length + trim * 2),
			plateCF * CFrame.new(-side * thick * 0.25, 0, 0),
			pal.dark
		)
		makePart(folder, "ArmorPlate" .. tag, Vector3.new(thick, height, length), plateCF, pal.primary)

		-- Tier 2+ (lvl 13+): a slim titanium strip along the middle of the plate
		if tier >= 2 then
			makePart(
				folder,
				"ArmorRib" .. tag,
				Vector3.new(thick * 0.35, height * 0.22, length * 0.8),
				plateCF * CFrame.new(side * thick * 0.6, 0, 0),
				pal.light
			)
		end

		-- Tier 3 (lvl 20+): dark bolt strips at the top and bottom edge, inside the plate outline
		if tier >= 3 then
			for _, dy in { 0.36, -0.36 } do
				makePart(
					folder,
					"ArmorBolt" .. tag,
					Vector3.new(thick * 0.3, height * 0.1, length * 0.86),
					plateCF * CFrame.new(side * thick * 0.6, height * dy, 0),
					pal.dark
				)
			end
		end
	end
end

local function buildCargoPods(folder: Folder, tier: number, geom: DroneGeometry, pal: Palette)
	if tier <= 0 then
		return
	end
	local u = geom.scale
	local diam = (0.25 + (tier - 1) * 0.085) * u
	local length = (0.52 + (tier - 1) * 0.18) * u
	local zCyl = CFrame.Angles(0, math.rad(90), 0)

	for _, side in { -1, 1 } do
		local tag = if side < 0 then "L" else "R"
		local podPos = Vector3.new(
			geom.bodyCenter.X + side * (geom.bodyHalfX + diam * 0.56),
			geom.bodyBottomY + diam * 0.12,
			geom.bodyCenter.Z + geom.bodyHalfZ * 0.14
		)

		-- Strut into the lower chassis
		makePart(
			folder,
			"CargoStrut" .. tag,
			Vector3.new(diam * 0.7, 0.08 * u, length * 0.35),
			CFrame.new(podPos + Vector3.new(-side * diam * 0.45, diam * 0.18, 0)),
			pal.dark
		)

		-- Main cylindrical canister
		makePart(
			folder,
			"CargoPod" .. tag,
			Vector3.new(length, diam, diam),
			CFrame.new(podPos) * zCyl,
			pal.dark,
			Enum.Material.SmoothPlastic,
			Enum.PartType.Cylinder
		)

		-- Red end caps + light center band
		local capLen = 0.065 * u
		for _, endSign in { -1, 1 } do
			local endTag = if endSign < 0 then "B" else "F"
			makePart(
				folder,
				"CargoCap" .. tag .. endTag,
				Vector3.new(capLen, diam * 1.08, diam * 1.08),
				CFrame.new(podPos + Vector3.new(0, 0, endSign * (length * 0.46))) * zCyl,
				pal.primary,
				Enum.Material.SmoothPlastic,
				Enum.PartType.Cylinder
			)
		end
		makePart(
			folder,
			"CargoBand" .. tag,
			Vector3.new(0.08 * u, diam * 1.10, diam * 1.10),
			CFrame.new(podPos) * zCyl,
			pal.light,
			Enum.Material.SmoothPlastic,
			Enum.PartType.Cylinder
		)

		-- Tier 2 (lvl 20+): outer cyan status strip
		if tier >= 2 then
			makePart(
				folder,
				"CargoStatus" .. tag,
				Vector3.new(0.04 * u, diam * 0.24, length * 0.56),
				CFrame.new(podPos + Vector3.new(side * (diam * 0.51), 0, 0)),
				pal.cyan,
				Enum.Material.Neon
			)
		end
	end
end

local function buildSpeedFins(folder: Folder, tier: number, geom: DroneGeometry, pal: Palette)
	if tier <= 0 then
		return
	end
	local u = geom.scale
	local thick = (0.065 + (tier - 1) * 0.012) * u
	local span = (0.48 + (tier - 1) * 0.24) * u
	local chord = (0.44 + (tier - 1) * 0.14) * u

	for _, side in { -1, 1 } do
		local tag = if side < 0 then "L" else "R"
		-- Right-handed swept-back wing basis: local +Y = outward & slightly up, local +Z = rear (-Z).
		local vY = Vector3.new(side * 0.94, 0.34, 0).Unit
		local vZ = Vector3.new(0, 0, -1)
		local vX = vY:Cross(vZ)

		local finPos = Vector3.new(
			geom.bodyCenter.X + side * (geom.bodyHalfX * 0.72 + span * 0.46),
			geom.bodyTopY - geom.bodySize.Y * 0.14 + span * 0.14,
			geom.bodyCenter.Z - geom.bodyHalfZ * 0.72 - chord * 0.22
		)
		local finCF = CFrame.fromMatrix(finPos, vX, vY, vZ)

		makeWedge(folder, "SpeedFin" .. tag, Vector3.new(thick, span, chord), finCF, pal.primary)

		-- Tier 2 (lvl 20+): inner titanium strake + slim glowing cyan trailing edge
		if tier >= 2 then
			makeWedge(
				folder,
				"SpeedStrake" .. tag,
				Vector3.new(thick * 1.45, span * 0.52, chord * 0.65),
				finCF * CFrame.new(0, -span * 0.22, chord * 0.12),
				pal.light
			)
			makePart(
				folder,
				"SpeedTrim" .. tag,
				Vector3.new(thick * 0.7, span * 0.88, 0.045 * u),
				finCF * CFrame.new(0, 0, chord * 0.5 + 0.02 * u),
				pal.cyan,
				Enum.Material.Neon
			)
		end
	end
end

local function attachUpgrades(clone: Model, tiers: TierState, geom: DroneGeometry): (BasePart?, PointLight?)
	local pal = buildPalette(clone)
	local folder = Instance.new("Folder")
	folder.Name = "Upgrades"
	folder.Parent = clone

	buildBatteryPack(folder, tiers.battery, geom, pal)
	buildBeamRings(folder, tiers.beam, geom, pal)
	local tipPart, tipLight = buildScannerAntenna(folder, tiers.scanner, geom, pal)
	buildArmorPlates(folder, tiers.armor, geom, pal)
	buildCargoPods(folder, tiers.cargo, geom, pal)
	buildSpeedFins(folder, tiers.speed, geom, pal)

	return tipPart, tipLight
end

----------------------------------------------------------------------------
-- Hover pose & tier-up sparkle FX
----------------------------------------------------------------------------
local function computeHoverCFrame(standTop: Vector3, centerInPivot: Vector3, hoverY: number, t: number): CFrame
	local bobY = math.sin(t * BOB_SPEED) * BOB_AMPLITUDE
	local yaw = (t * TURN_SPEED) % TWO_PI
	local swayX = math.sin(t * SWAY_SPEED) * SWAY_ANGLE
	local swayZ = math.cos(t * SWAY_SPEED * 0.8) * SWAY_ANGLE * 0.7
	local worldCenter = Vector3.new(standTop.X, standTop.Y + hoverY + bobY, standTop.Z)
	return CFrame.new(worldCenter) * CFrame.Angles(swayX, yaw, swayZ) * CFrame.new(-centerInPivot)
end

local function playTierUpSparkle(worldPos: Vector3)
	local holder = Instance.new("Part")
	holder.Name = "DroneStandSparkle"
	holder.Transparency = 1
	holder.Size = Vector3.new(0.2, 0.2, 0.2)
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CastShadow = false
	holder.CFrame = CFrame.new(worldPos)
	holder.Parent = workspace

	local light = Instance.new("PointLight")
	light.Color = ACCENT_CYAN
	light.Range = 8
	light.Brightness = 1.8
	light.Shadows = false
	light.Parent = holder
	local flashInfo = TweenInfo.new(FLASH_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(light, flashInfo, { Brightness = 0 }):Play()

	local kp = NumberSequenceKeypoint.new
	local sparks = Instance.new("ParticleEmitter")
	sparks.Texture = SPARK_TEX
	sparks.Color = ColorSequence.new(ACCENT_CYAN, SPARK_GOLD)
	sparks.LightEmission = 1
	sparks.LightInfluence = 0
	sparks.Lifetime = NumberRange.new(0.35, 0.65)
	sparks.Speed = NumberRange.new(3, 7)
	sparks.SpreadAngle = Vector2.new(180, 180)
	sparks.Acceleration = Vector3.new(0, 2.5, 0)
	sparks.Drag = 3.5
	sparks.Size = NumberSequence.new({ kp(0, 0.45), kp(0.4, 0.55), kp(1, 0) })
	sparks.Transparency = NumberSequence.new({ kp(0, 0.05), kp(1, 1) })
	sparks.Rate = 0
	sparks.Enabled = false
	sparks.Parent = holder
	sparks:Emit(14)

	Debris:AddItem(holder, SPARK_LIFETIME)
end

----------------------------------------------------------------------------
-- Rebuild (no flicker: build new model first, then remove old)
----------------------------------------------------------------------------
local function clearActive()
	if activeDrone and activeDrone.Parent then
		activeDrone:Destroy()
	end
	activeDrone = nil
	activeHangar = nil
	activeStand = nil
	activeScannerTip = nil
	activeScannerLight = nil
	scannerLit = nil
end

local function rebuild(allowFx: boolean)
	local hangar, stand = findHangarAndStand()
	if not hangar or not stand then
		if activeHangar ~= hangar then
			clearActive()
		end
		return
	end

	local standTop = standTopPosition(stand)
	if not standTop then
		return
	end

	local dataReady = DataController.get() ~= nil
	local levels = readDroneLevels()
	local nextTiers = computeTiers(levels)

	local oldDrones: { Instance } = {}
	local hasExtra = false
	for _, child in hangar:GetChildren() do
		if child.Name == DRONE_NAME then
			table.insert(oldDrones, child)
			if child ~= activeDrone then
				hasExtra = true
			end
		end
	end

	local hasCurrent = activeDrone ~= nil
		and activeDrone.Parent == hangar
		and activeHangar == hangar
		and activeStand == stand
		and not hasExtra

	if hasCurrent and tiersEqual(shownTiers, nextTiers) and shownDroneTier == Drone.tierFor(currentTech()).id then
		activeStandTop = standTop
		if dataReady then
			hasSyncedData = true
		end
		return
	end

	local tpl = droneTemplate()
	if not tpl then
		return
	end

	local prevDrone = activeDrone
	local prevTiers = shownTiers
	local wasSynced = hasSyncedData

	local clone = tpl:Clone()
	clone.Name = DRONE_NAME
	prepareClone(clone)
	clone:PivotTo(CFrame.identity)
	if not clone.PrimaryPart then
		clone.WorldPivot = CFrame.identity
	end

	local geom = measureDrone(clone)
	local tipPart, tipLight = attachUpgrades(clone, nextTiers, geom)

	local targetCF = computeHoverCFrame(standTop, geom.centerInPivot, geom.hoverY, hoverClock)
	clone:PivotTo(targetCF)
	clone.Parent = hangar

	-- Destroy previous stand drones only after the new one is parented (zero flicker).
	for _, old in oldDrones do
		old:Destroy()
	end
	if prevDrone and prevDrone.Parent and prevDrone ~= clone then
		prevDrone:Destroy()
	end

	activeDrone = clone
	activeHangar = hangar
	activeStand = stand
	activeStandTop = standTop
	activeCenterInPivot = geom.centerInPivot
	activeHoverY = geom.hoverY
	activeScannerTip = tipPart
	activeScannerLight = tipLight
	scannerLit = nil
	shownTiers = nextTiers
	shownDroneTier = Drone.tierFor(currentTech()).id

	if dataReady then
		hasSyncedData = true
	end

	if allowFx and wasSynced and anyTierUp(prevTiers, nextTiers) and not FlightController.state.active then
		local fxPos = Vector3.new(standTop.X, standTop.Y + geom.hoverY, standTop.Z)
		playTierUpSparkle(fxPos)
	end
end

local function scheduleRebuild()
	if pendingRebuild then
		return
	end
	pendingRebuild = true
	task.defer(function()
		pendingRebuild = false
		rebuild(false)
	end)
end

local function isHangarRelevant(inst: Instance): boolean
	local root = PlotLocator.root()
	if not root then
		return false
	end
	if inst.Name == "Hangar" then
		return inst.Parent == root
	end
	local hangar = root:FindFirstChild("Hangar")
	if not hangar then
		return false
	end
	if inst.Name == "Stand" then
		return inst:IsDescendantOf(hangar)
	end
	if inst.Name == DRONE_NAME and inst ~= activeDrone then
		return inst.Parent == hangar
	end
	if inst:IsA("BasePart") then
		local stand = hangar:FindFirstChild("Stand") or hangar:FindFirstChild("Stand", true)
		if stand and stand:IsA("Model") and inst:IsDescendantOf(stand) then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------
-- Single Heartbeat loop (base only; pauses while flying)
----------------------------------------------------------------------------
local function step(rawDt: number)
	if FlightController.state.active then
		if not paused then
			paused = true
			if activeScannerLight and activeScannerLight.Parent then
				activeScannerLight.Enabled = false
			end
			scannerLit = nil
		end
		return
	end

	if paused then
		paused = false
	end

	local drone = activeDrone
	local stand = activeStand
	if not drone or not stand then
		return
	end
	if not drone:IsDescendantOf(workspace) or not stand:IsDescendantOf(workspace) then
		clearActive()
		scheduleRebuild()
		return
	end

	local dt = math.min(rawDt, 0.1)
	hoverClock += dt

	drone:PivotTo(computeHoverCFrame(activeStandTop, activeCenterInPivot, activeHoverY, hoverClock))

	local tip = activeScannerTip
	if tip and tip.Parent then
		local lit = (hoverClock % SCANNER_PERIOD) < SCANNER_ON
		if scannerLit ~= lit then
			scannerLit = lit
			tip.Color = if lit then ACCENT_CYAN else SCANNER_DIM
			if activeScannerLight and activeScannerLight.Parent then
				activeScannerLight.Enabled = lit
			end
		end
	end
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------
function DroneStandController.start()
	if started then
		return
	end
	started = true

	DataController.Loaded:Connect(function()
		table.clear(levelOverrides)
		rebuild(false)
	end)
	DataController.Changed:Connect(function(key: unknown)
		if key == "rocket" and Drone.tierFor(currentTech()).id ~= shownDroneTier then
			rebuild(true)
		elseif key == "drone" then
			table.clear(levelOverrides)
			rebuild(true)
		end
	end)
	BaseEvents.UpgradeBought:Connect(function(category: unknown, id: unknown, newLevel: unknown)
		if category ~= "drone" then
			return
		end
		if typeof(id) == "string" and typeof(newLevel) == "number" then
			local data = DataController.get()
			local cur = if data and typeof(data.drone) == "table" then data.drone[id] else nil
			if typeof(cur) ~= "number" or cur < newLevel then
				levelOverrides[id] = newLevel
			end
		end
		rebuild(true)
	end)
	workspace.DescendantAdded:Connect(function(inst: Instance)
		if isHangarRelevant(inst) then
			scheduleRebuild()
		end
	end)
	PlotLocator.Changed:Connect(scheduleRebuild)
	RunService.Heartbeat:Connect(step)

	rebuild(false)
end

return DroneStandController
