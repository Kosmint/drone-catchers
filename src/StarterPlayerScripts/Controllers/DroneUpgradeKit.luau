--!strict
-- DroneUpgradeKit (#805): shared low-poly upgrade add-on builder for both the Hangar stand
-- drone (DroneStandController) and the flight drone (FlightController).
--
-- Places every add-on exclusively through the named mount Attachments on Root (MountsVersion = 1):
--   SideFront, SideRight, SideLeft, SideBack : widest ring of the egg (y = -0.30, r ~ 1.07),
--                                              centred in the 4 gaps between the arms
--   AntennaTip                               : tip of the model's own curly antenna (one antenna)
--   BodyBottom, Nozzle                       : underside of the egg + beam origin (preserved)
--   Arm1Mid .. Arm4Mid                       : top of each arm halfway out (symmetric)
--
-- Optional per-tier override Attachments on Root (e.g. Tier2, to clear OrbitalKit):
--   CargoLeft, CargoRight                    : exact cargo pod centres (LookVector outward);
--                                              replaces SideLeft/SideRight with no extra offset
--   ArmorFront, ArmorRight, ArmorLeft,       : exact armor plate centres (LookVector outward);
--   ArmorBack                                  replaces Side* with no extra offset (tilt stays)
--
-- Every assembly embeds >= 0.04 stud into the base model (egg / arm / antenna) so nothing floats,
-- and sub-parts overlap their parent housing. Uses simple Part/WedgePart primitives with shadows,
-- collisions and queries off to stay light on phones.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Upgrades = require(ReplicatedStorage.Shared.Config.Upgrades)

local DroneUpgradeKit = {}

-- Visual upgrade level thresholds (levels 1..25; clear visual jumps at levels 1, 10, and 20).
DroneUpgradeKit.THRESHOLDS = {
	battery = { 1, 10, 20 }, -- 1 / 2 / 3 glowing energy cells on front + back lower hull
	beam = { 1, 10, 20 }, -- max(beamStrength, beamRange) -> 1 / 2 / 3 tapered cyan emitter rings
	scanner = { 1, 10, 20 }, -- decorates the model's own antenna tip; blinks from tier 2 (lvl 10+)
	armor = { 4, 10, 20 }, -- contoured 4-way upper-belt armor plates; ribs at 10, cyan trim at 20
	cargo = { 10, 20 }, -- saddle canisters on CargoLeft/CargoRight (or SideLeft/SideRight); lit band at 20
	speed = { 10, 20 }, -- symmetric aero fairings on Arm1Mid..Arm4Mid; cyan speed strips at 20
}

local SCANNER_PERIOD = 1.2
local SCANNER_ON = 0.24

-- Default quadcopter palette (red hull, dark slate hardware, light titanium trim, Mission Control cyan).
local DEFAULT_HULL_RED = Color3.fromRGB(214, 62, 62)
local HULL_DARK = Color3.fromRGB(48, 56, 72)
local HULL_LIGHT = Color3.fromRGB(224, 232, 242)
local ACCENT_CYAN = Color3.fromRGB(57, 213, 255)
local SCANNER_DIM = Color3.fromRGB(24, 72, 92)

local BATTERY_CELL_COLORS = {
	Color3.fromRGB(64, 212, 255), -- tier 1: cool cyan
	Color3.fromRGB(78, 240, 214), -- tier 2: bright aqua-mint
	Color3.fromRGB(110, 255, 195), -- tier 3: charged hyper-mint
}

local CYL_Y = CFrame.Angles(0, 0, math.rad(90))

local ARMOR_SIDES = { "Front", "Right", "Left", "Back" }
local SIDE_BATTERY = { "SideFront", "SideBack" }
local CARGO_SIDES = { "Left", "Right" }
local ARM_MOUNTS = { "Arm1Mid", "Arm2Mid", "Arm3Mid", "Arm4Mid" }

export type DroneLevels = {
	battery: number,
	speed: number,
	beamStrength: number,
	beamRange: number,
	cargo: number,
	scanner: number,
	armor: number,
}

export type TierState = {
	battery: number,
	beam: number,
	scanner: number,
	armor: number,
	cargo: number,
	speed: number,
}

export type AttachOptions = {
	anchored: boolean?,
	includeLight: boolean?,
}

export type KitHandle = {
	folder: Folder,
	tiers: TierState,
	partCount: number,
	scannerTip: BasePart?,
	scannerLight: PointLight?,
	setScannerLit: (lit: boolean) -> (),
	updateBlink: (clock: number) -> (),
}

type Palette = {
	primary: Color3,
	dark: Color3,
	light: Color3,
	cyan: Color3,
}

type BuildCtx = {
	root: BasePart,
	rootCF: CFrame,
	folder: Folder,
	pal: Palette,
	anchored: boolean,
	includeLight: boolean,
	partCount: number,
}

local warnedMissing: { [string]: boolean } = {}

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

function DroneUpgradeKit.clampLevel(id: string, raw: unknown): number
	local def = Upgrades.drone[id]
	local maxLevel = if def then def.maxLevel else 25
	if typeof(raw) ~= "number" or raw ~= raw or raw == math.huge or raw == -math.huge then
		return 1
	end
	return math.clamp(math.floor(raw), 1, maxLevel)
end

function DroneUpgradeKit.readLevels(droneData: { [string]: unknown }?, overrides: { [string]: number }?): DroneLevels
	local function getLevel(id: string): number
		local baseLvl = DroneUpgradeKit.clampLevel(id, if droneData then droneData[id] else 1)
		local ov = if overrides then overrides[id] else nil
		if ov ~= nil then
			return math.max(baseLvl, DroneUpgradeKit.clampLevel(id, ov))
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

function DroneUpgradeKit.computeTiers(levels: DroneLevels): TierState
	local th = DroneUpgradeKit.THRESHOLDS
	return {
		battery = tierFor(levels.battery, th.battery),
		beam = tierFor(math.max(levels.beamStrength, levels.beamRange), th.beam),
		scanner = tierFor(levels.scanner, th.scanner),
		armor = tierFor(levels.armor, th.armor),
		cargo = tierFor(levels.cargo, th.cargo),
		speed = tierFor(levels.speed, th.speed),
	}
end

function DroneUpgradeKit.tiersEqual(a: TierState?, b: TierState): boolean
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

function DroneUpgradeKit.anyTierUp(prev: TierState?, curr: TierState): boolean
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
-- Palette & mount helpers
----------------------------------------------------------------------------
-- Sample a non-textured saturated hull color from the drone body; fall back to the red palette.
local function buildPalette(model: Model): Palette
	local rotorsFolder = model:FindFirstChild("Rotors")
	local primary = DEFAULT_HULL_RED
	local bestSat = 0.28
	for _, d in model:GetDescendants() do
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

local function findOptionalMount(root: BasePart, name: string): Attachment?
	local inst = root:FindFirstChild(name)
	if inst and inst:IsA("Attachment") then
		return inst
	end
	return nil
end

local function findMount(root: BasePart, name: string): Attachment?
	local att = findOptionalMount(root, name)
	if att then
		return att
	end
	if not warnedMissing[name] then
		warnedMissing[name] = true
		warn(("[DroneUpgradeKit] missing mount Attachment Root.%s"):format(name))
	end
	return nil
end

-- Orthonormal basis at a Side* mount:
--   local -Z (LookVector) = outward from the egg
--   local +Z              = inward into the egg
--   local +Y              = upright along Root +Y
--   local +X              = tangent right along the egg's ring
local function sideBasis(rootCF: CFrame, att: Attachment): CFrame
	local localCF = att.CFrame
	local out = localCF.LookVector
	if out.Magnitude < 1e-4 then
		local radial = Vector3.new(localCF.Position.X, 0, localCF.Position.Z)
		out = if radial.Magnitude > 1e-4 then radial.Unit else Vector3.zAxis
	else
		out = out.Unit
	end
	local right = out:Cross(Vector3.yAxis)
	if right.Magnitude < 1e-4 then
		right = Vector3.xAxis
	else
		right = right.Unit
	end
	local up = right:Cross(out).Unit
	return rootCF * CFrame.fromMatrix(localCF.Position, right, up, -out)
end

-- Symmetric orthonormal basis on top of an arm (Arm1Mid..Arm4Mid):
--   local +Y              = straight up off the arm
--   local -Z (LookVector) = radially outward along the arm toward the rotor
--   local +Z              = radially inward toward the body
--   local +X              = across the arm width
local function armBasis(rootCF: CFrame, att: Attachment): CFrame
	local pos = att.CFrame.Position
	local radial = Vector3.new(pos.X, 0, pos.Z)
	if radial.Magnitude < 1e-4 then
		radial = att.CFrame.LookVector
		radial = Vector3.new(radial.X, 0, radial.Z)
	end
	local out = if radial.Magnitude > 1e-4 then radial.Unit else Vector3.xAxis
	local up = Vector3.yAxis
	local side = out:Cross(up).Unit
	return rootCF * CFrame.fromMatrix(pos, side, up, -out)
end

local function configurePart(
	ctx: BuildCtx,
	p: BasePart,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	mat: Enum.Material?
)
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = mat or Enum.Material.SmoothPlastic
	p.Anchored = ctx.anchored
	p.Massless = not ctx.anchored
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = ctx.folder
	if not ctx.anchored then
		local weld = Instance.new("WeldConstraint")
		weld.Part0 = ctx.root
		weld.Part1 = p
		weld.Parent = p
	end
	ctx.partCount += 1
end

local function makePart(
	ctx: BuildCtx,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material?,
	shape: Enum.PartType?
): Part
	local p = Instance.new("Part")
	p.Shape = shape or Enum.PartType.Block
	configurePart(ctx, p, name, size, cf, color, material)
	return p
end

local function makeWedge(
	ctx: BuildCtx,
	name: string,
	size: Vector3,
	cf: CFrame,
	color: Color3,
	material: Enum.Material?
): WedgePart
	local w = Instance.new("WedgePart")
	configurePart(ctx, w, name, size, cf, color, material)
	return w
end

----------------------------------------------------------------------------
-- Upgrade system builders (each anchored exclusively on named mounts)
----------------------------------------------------------------------------

-- 1. Scanner (AntennaTip): decorates the model's own antenna; never creates a second mast.
local function buildScanner(ctx: BuildCtx, tier: number): (BasePart?, PointLight?)
	if tier <= 0 then
		return nil, nil
	end
	local att = findMount(ctx.root, "AntennaTip")
	if not att then
		return nil, nil
	end
	local tipCF = ctx.rootCF * CFrame.new(att.CFrame.Position)
	local pal = ctx.pal

	-- Base sleeve grips the existing antenna tip (extends 0.09 stud below AntennaTip).
	local collarDiam = 0.16 + (tier - 1) * 0.02
	makePart(
		ctx,
		"ScannerCollar",
		Vector3.new(0.14, collarDiam, collarDiam),
		tipCF * CFrame.new(0, -0.02, 0) * CYL_Y,
		pal.dark,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Cylinder
	)

	-- Tier 2+: flange ring + telemetry disc seated onto the collar.
	if tier >= 2 then
		local ringDiam = 0.28 + (tier - 2) * 0.04
		makePart(
			ctx,
			"ScannerRing",
			Vector3.new(0.05, ringDiam, ringDiam),
			tipCF * CFrame.new(0, 0.04, 0) * CYL_Y,
			pal.primary,
			Enum.Material.SmoothPlastic,
			Enum.PartType.Cylinder
		)
		local dishDiam = 0.38 + (tier - 2) * 0.08
		makePart(
			ctx,
			"ScannerDish",
			Vector3.new(0.04, dishDiam, dishDiam),
			tipCF * CFrame.new(0, 0.08, 0) * CYL_Y,
			pal.light,
			Enum.Material.SmoothPlastic,
			Enum.PartType.Cylinder
		)
	end

	-- Tier 3: crossed telemetry spars seated through the dish.
	if tier >= 3 then
		makePart(ctx, "ScannerCross1", Vector3.new(0.54, 0.045, 0.045), tipCF * CFrame.new(0, 0.08, 0), pal.primary)
		makePart(ctx, "ScannerCross2", Vector3.new(0.045, 0.045, 0.54), tipCF * CFrame.new(0, 0.08, 0), pal.dark)
	end

	-- Sensor beacon bulb (static at tier 1; blinking Neon + optional PointLight from tier 2).
	local tipDiam = 0.16 + (tier - 1) * 0.05
	local tipY = if tier >= 2 then 0.16 else 0.08
	local blinking = tier >= 2
	local tip = makePart(
		ctx,
		"ScannerTip",
		Vector3.new(tipDiam, tipDiam, tipDiam),
		tipCF * CFrame.new(0, tipY, 0),
		if blinking then pal.cyan else SCANNER_DIM:Lerp(pal.cyan, 0.45),
		if blinking then Enum.Material.Neon else Enum.Material.SmoothPlastic,
		Enum.PartType.Ball
	)
	if not blinking then
		return nil, nil
	end

	local light: PointLight? = nil
	if ctx.includeLight then
		local pl = Instance.new("PointLight")
		pl.Name = "ScannerTipLight"
		pl.Color = pal.cyan
		pl.Range = 4 + tier
		pl.Brightness = 0.8 + tier * 0.25
		pl.Shadows = false
		pl.Enabled = false
		pl.Parent = tip
		light = pl
	end
	return tip, light
end

-- 2. Beam Emitter (BodyBottom + Nozzle): compact tapered collar around Nozzle, clear of Battery.
local function buildBeam(ctx: BuildCtx, tier: number)
	if tier <= 0 then
		return
	end
	local bottomAtt = findMount(ctx.root, "BodyBottom")
	local nozzleAtt = findMount(ctx.root, "Nozzle")
	if not bottomAtt or not nozzleAtt then
		return
	end
	local pal = ctx.pal
	local topPos = bottomAtt.CFrame.Position
	local nozPos = nozzleAtt.CFrame.Position
	local cx, cz = nozPos.X, nozPos.Z

	-- Penetrate 0.08 stud upward into the egg so the emitter housing is firmly seated.
	local housingTopY = topPos.Y + 0.08
	local housingBotY = nozPos.Y - (if tier >= 3 then 0.04 else 0.01)
	local housingH = math.max(0.18, housingTopY - housingBotY)
	local housingCenterY = (housingTopY + housingBotY) * 0.5
	local housingDiam = 0.34 + (tier - 1) * 0.04

	makePart(
		ctx,
		"NozzleHousing",
		Vector3.new(housingH, housingDiam, housingDiam),
		ctx.rootCF * CFrame.new(cx, housingCenterY, cz) * CYL_Y,
		pal.dark,
		Enum.Material.SmoothPlastic,
		Enum.PartType.Cylinder
	)

	-- Tier 2+: upper mounting flange flush against BodyBottom.
	if tier >= 2 then
		local flangeDiam = 0.50 + (tier - 2) * 0.08
		makePart(
			ctx,
			"NozzleCollar",
			Vector3.new(0.06, flangeDiam, flangeDiam),
			ctx.rootCF * CFrame.new(cx, topPos.Y + 0.01, cz) * CYL_Y,
			pal.primary,
			Enum.Material.SmoothPlastic,
			Enum.PartType.Cylinder
		)
	end

	-- 1 / 2 / 3 glowing cyan emitter rings stacked cleanly along the nozzle housing.
	local ringTopY = topPos.Y - 0.04
	local ringBotY = nozPos.Y + 0.01
	for i = 1, tier do
		local frac = if tier == 1 then 1 else (i - 1) / (tier - 1)
		local ry = ringTopY + (ringBotY - ringTopY) * frac
		local diam = 0.44 + (tier - i) * 0.07
		makePart(
			ctx,
			"NozzleRing" .. i,
			Vector3.new(0.055, diam, diam),
			ctx.rootCF * CFrame.new(cx, ry, cz) * CYL_Y,
			pal.cyan,
			Enum.Material.Neon,
			Enum.PartType.Cylinder
		)
	end
end

-- 3. Battery (SideFront + SideBack, lower hull): contoured power packs with 1 / 2 / 3 glowing cells.
local function buildBattery(ctx: BuildCtx, tier: number)
	if tier <= 0 then
		return
	end
	local pal = ctx.pal
	local w = 0.42 + (tier - 1) * 0.12
	local h = 0.22 + (tier - 1) * 0.04
	local d = 0.18 + (tier - 1) * 0.03
	local cellColor = BATTERY_CELL_COLORS[tier] or pal.cyan

	for idx, mountName in SIDE_BATTERY do
		local att = findMount(ctx.root, mountName)
		if not att then
			continue
		end
		local tag = if idx == 1 then "F" else "B"
		-- Lower hull (dy = -0.28 -> y ~ -0.58), tilted -11 deg so bottom hugs the egg's lower taper.
		local packCF = sideBasis(ctx.rootCF, att) * CFrame.new(0, -0.28, 0.02) * CFrame.Angles(math.rad(-11), 0, 0)

		-- Dark slate housing embedded into the lower egg.
		makePart(ctx, "BatteryHousing" .. tag, Vector3.new(w, h, d), packCF, pal.dark)

		-- 1 / 2 / 3 glowing energy cells inset on the outward (-Z) face.
		local usableW = w * 0.78
		local gap = 0.055
		local cellW = math.max(0.08, (usableW - gap * (tier - 1)) / tier)
		local cellH = h * 0.52
		local cellD = 0.06
		local startX = -((tier - 1) * (cellW + gap)) * 0.5
		for i = 1, tier do
			local cx = startX + (i - 1) * (cellW + gap)
			makePart(
				ctx,
				"BatteryCell" .. tag .. i,
				Vector3.new(cellW, cellH, cellD),
				packCF * CFrame.new(cx, 0, -(d * 0.5 + 0.005)),
				cellColor,
				Enum.Material.Neon
			)
		end

		-- Tier 2+: red/primary top mounting frame overlapping the housing.
		if tier >= 2 then
			makePart(
				ctx,
				"BatteryFrame" .. tag,
				Vector3.new(w + 0.04, 0.055, d * 0.86),
				packCF * CFrame.new(0, h * 0.5 - 0.01, 0),
				pal.primary
			)
		end

		-- Tier 3: titanium lower bumper rail overlapping the housing.
		if tier >= 3 then
			makePart(
				ctx,
				"BatteryRail" .. tag,
				Vector3.new(w * 0.86, 0.05, d * 0.76),
				packCF * CFrame.new(0, -(h * 0.5 - 0.01), -0.01),
				pal.light
			)
		end
	end
end

-- 4. Armor (Armor* if present, else Side* upper belt):
--    4 contoured armor segments tilted +12 deg inward to hug the egg's upper curve with zero gaps.
local function buildArmor(ctx: BuildCtx, tier: number)
	if tier <= 0 then
		return
	end
	local pal = ctx.pal
	local w = 0.44 + (tier - 1) * 0.06
	local h = 0.30 + (tier - 1) * 0.04
	local thick = 0.12 + (tier - 1) * 0.025

	for idx, side in ARMOR_SIDES do
		local overrideAtt = findOptionalMount(ctx.root, "Armor" .. side)
		local att = overrideAtt or findMount(ctx.root, "Side" .. side)
		if not att then
			continue
		end
		local tag = tostring(idx)
		-- Optional Armor* mounts sit directly at the plate centre; Side* mounts shift up to the
		-- upper belt (dy = +0.26, z = +0.04). Tilt +12 deg so the top leans inward with the hull.
		local plateCF = sideBasis(ctx.rootCF, att)
		if not overrideAtt then
			plateCF *= CFrame.new(0, 0.26, 0.04)
		end
		plateCF *= CFrame.Angles(math.rad(12), 0, 0)

		-- Dark armored backing frame embedded into the hull.
		makePart(ctx, "ArmorBack" .. tag, Vector3.new(w, h, thick), plateCF, pal.dark)

		-- Primary armored outer plate seated on the backing frame.
		local capD = thick * 0.55
		makePart(
			ctx,
			"ArmorPlate" .. tag,
			Vector3.new(w * 0.84, h * 0.78, capD),
			plateCF * CFrame.new(0, 0, -(thick * 0.5 + capD * 0.15)),
			pal.primary
		)

		-- Tier 2+: horizontal titanium reinforcement rib across the plate.
		if tier >= 2 then
			makePart(
				ctx,
				"ArmorRib" .. tag,
				Vector3.new(w * 0.92, h * 0.22, 0.055),
				plateCF * CFrame.new(0, 0, -(thick * 0.5 + capD * 0.45)),
				pal.light
			)
		end

		-- Tier 3: glowing cyan reactive-shield accent inset along the titanium rib.
		if tier >= 3 then
			makePart(
				ctx,
				"ArmorGlow" .. tag,
				Vector3.new(w * 0.62, h * 0.10, 0.04),
				plateCF * CFrame.new(0, 0, -(thick * 0.5 + capD * 0.55)),
				pal.cyan,
				Enum.Material.Neon
			)
		end
	end
end

-- 5. Cargo (CargoLeft/CargoRight if present, else SideLeft/SideRight lower hull):
--    saddle-mounted canisters hugging the egg sides.
local function buildCargo(ctx: BuildCtx, tier: number)
	if tier <= 0 then
		return
	end
	local pal = ctx.pal
	local diam = 0.24 + (tier - 1) * 0.06
	local length = 0.48 + (tier - 1) * 0.14

	for idx, side in CARGO_SIDES do
		local overrideAtt = findOptionalMount(ctx.root, "Cargo" .. side)
		local att = overrideAtt or findMount(ctx.root, "Side" .. side)
		if not att then
			continue
		end
		local tag = if idx == 1 then "L" else "R"
		local baseCF = sideBasis(ctx.rootCF, att)
		if not overrideAtt then
			baseCF *= CFrame.new(0, -0.28, 0.02)
		end
		baseCF *= CFrame.Angles(math.rad(-11), 0, 0)

		-- Sturdy mounting cradle embedded 0.10 stud into the egg.
		makePart(ctx, "CargoMount" .. tag, Vector3.new(0.36, 0.16, 0.24), baseCF, pal.dark)

		-- Cylindrical canister seated firmly into the cradle (axis along local X, tangent to hull).
		local podCF = baseCF * CFrame.new(0, 0, -0.12)
		makePart(
			ctx,
			"CargoPod" .. tag,
			Vector3.new(length, diam, diam),
			podCF,
			pal.dark,
			Enum.Material.SmoothPlastic,
			Enum.PartType.Cylinder
		)

		-- Primary-colored end caps overlapping both ends of the canister.
		for _, endSign in { -1, 1 } do
			local endTag = if endSign < 0 then "A" else "B"
			makePart(
				ctx,
				"CargoCap" .. tag .. endTag,
				Vector3.new(0.06, diam * 1.08, diam * 1.08),
				podCF * CFrame.new(endSign * (length * 0.46), 0, 0),
				pal.primary,
				Enum.Material.SmoothPlastic,
				Enum.PartType.Cylinder
			)
		end

		-- Tier 2 (lvl 20+): titanium center collar + glowing cyan capacity strip on the outer face.
		if tier >= 2 then
			makePart(
				ctx,
				"CargoBand" .. tag,
				Vector3.new(0.08, diam * 1.12, diam * 1.12),
				podCF,
				pal.light,
				Enum.Material.SmoothPlastic,
				Enum.PartType.Cylinder
			)
			makePart(
				ctx,
				"CargoStatus" .. tag,
				Vector3.new(length * 0.52, diam * 0.22, 0.05),
				podCF * CFrame.new(0, 0, -(diam * 0.46)),
				pal.cyan,
				Enum.Material.Neon
			)
		end
	end
end

-- 6. Speed (Arm1Mid..Arm4Mid): symmetric aerodynamic arm fairings + swept fins + cyan speed strips.
local function buildSpeed(ctx: BuildCtx, tier: number)
	if tier <= 0 then
		return
	end
	local pal = ctx.pal
	local clampLen = 0.36 + (tier - 1) * 0.08
	local finW = 0.09 + (tier - 1) * 0.02
	local finH = 0.18 + (tier - 1) * 0.09
	local finLen = 0.38 + (tier - 1) * 0.10

	for idx, mountName in ARM_MOUNTS do
		local att = findMount(ctx.root, mountName)
		if not att then
			continue
		end
		local tag = tostring(idx)
		local cf = armBasis(ctx.rootCF, att)

		-- Dark saddle clamp seated 0.07 stud down into the top of the arm.
		makePart(ctx, "SpeedClamp" .. tag, Vector3.new(0.22, 0.12, clampLen), cf * CFrame.new(0, -0.01, 0), pal.dark)

		-- Swept aero fin tapering outward toward the rotor (-Z), overlapping the clamp.
		makeWedge(
			ctx,
			"SpeedFin" .. tag,
			Vector3.new(finW, finH, finLen),
			cf * CFrame.new(0, 0.01 + finH * 0.5, 0),
			pal.primary
		)

		-- Tier 2 (lvl 20+): glowing cyan speed strip wrapping both sides of the clamp.
		if tier >= 2 then
			makePart(
				ctx,
				"SpeedTrim" .. tag,
				Vector3.new(0.24, 0.045, clampLen * 0.78),
				cf * CFrame.new(0, 0.03, 0),
				pal.cyan,
				Enum.Material.Neon
			)
		end
	end
end

----------------------------------------------------------------------------
-- Public entry points
----------------------------------------------------------------------------
function DroneUpgradeKit.attach(model: Model, tiers: TierState, opts: AttachOptions?): KitHandle?
	local rootInst: Instance? = model.PrimaryPart or model:FindFirstChild("Root")
	if not rootInst or not rootInst:IsA("BasePart") then
		warn("[DroneUpgradeKit] drone model has no Root BasePart")
		return nil
	end

	local existing = model:FindFirstChild("Upgrades")
	if existing then
		existing:Destroy()
	end

	local folder = Instance.new("Folder")
	folder.Name = "Upgrades"
	folder.Parent = model

	local anchored = if opts and opts.anchored ~= nil then opts.anchored else true
	local includeLight = if opts and opts.includeLight ~= nil then opts.includeLight else true

	local ctx: BuildCtx = {
		root = rootInst,
		rootCF = rootInst.CFrame,
		folder = folder,
		pal = buildPalette(model),
		anchored = anchored,
		includeLight = includeLight,
		partCount = 0,
	}

	buildBattery(ctx, tiers.battery)
	buildBeam(ctx, tiers.beam)
	local scannerTip, scannerLight = buildScanner(ctx, tiers.scanner)
	buildArmor(ctx, tiers.armor)
	buildCargo(ctx, tiers.cargo)
	buildSpeed(ctx, tiers.speed)

	local scannerLit: boolean? = nil
	local function setScannerLit(lit: boolean)
		if scannerLit == lit then
			return
		end
		scannerLit = lit
		if scannerTip and scannerTip.Parent then
			scannerTip.Color = if lit then ACCENT_CYAN else SCANNER_DIM
		end
		if scannerLight and scannerLight.Parent then
			scannerLight.Enabled = lit
		end
	end

	local function updateBlink(clock: number)
		if not scannerTip or not scannerTip.Parent then
			return
		end
		setScannerLit((clock % SCANNER_PERIOD) < SCANNER_ON)
	end

	return {
		folder = folder,
		tiers = tiers,
		partCount = ctx.partCount,
		scannerTip = scannerTip,
		scannerLight = scannerLight,
		setScannerLit = setScannerLit,
		updateBlink = updateBlink,
	}
end

function DroneUpgradeKit.attachFromLevels(model: Model, levels: DroneLevels, opts: AttachOptions?): KitHandle?
	return DroneUpgradeKit.attach(model, DroneUpgradeKit.computeTiers(levels), opts)
end

return DroneUpgradeKit
