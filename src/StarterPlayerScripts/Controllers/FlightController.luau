--!strict
-- FlightController: the drone simulation on the X/Y flight plane (client-owned
-- for zero-latency feel), the drone model, virtual altitude -> zone detection,
-- per-zone lighting blend, battery and the rocket-limit ceiling.
-- Numbers: plan/PROGRESS.md "Approved movement numbers" (via Balance.flight).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local Chapters = require(Shared.Config.Chapters)
local Drone = require(Shared.Config.Drone)
local ZoneLighting = require(Shared.Config.ZoneLighting)
local Quality = require(Shared.Quality)
local DataController = require(script.Parent.DataController)
local DroneUpgradeKit = require(script.Parent.DroneUpgradeKit)
local PostFxController = require(script.Parent.PostFxController)
local SkinFx = require(script.Parent.SkinFx)
local SkinFxStyle = require(Shared.SkinFxStyle)
local Signal = require(Shared.Util.Signal)
local CatchEvents = require(script.Parent.CatchEvents)

local F = Balance.flight
local RE = Balance.reentry
local ORIGIN = F.origin

local FlightController = {}
FlightController.ZoneChanged = Signal.new() -- (zone, isFirst)
FlightController.BatteryEmpty = Signal.new()
FlightController.CeilingHit = Signal.new()

export type State = {
	active: boolean,
	x: number,
	y: number,
	vx: number,
	vy: number,
	tilt: number,
	t: number,
	battery: number, -- seconds left
	batteryMax: number,
	batteryOnCatch: number, -- fraction of batteryMax given back per confirmed catch (aquarium boost, #208)
	sunlightDrain: number, -- battery drain multiplier in sunlit zones (server's BoostRules.sunlightDrainMult, #428)
	beaming: boolean,
	peak: number,
	maxAltitude: number,
	chapter: number,
	speedMult: number,
	zoneId: string,
	locked: boolean, -- no player control (deploy / return)
	diving: boolean, -- on the way out (the exit dive): no battery drain, no player thrust
	batteryPaused: boolean, -- inside a rift (#505): the battery doesn't drain (the server pauses it too)
	reentry: boolean, -- the Recall / tow exit dive (#357): straight down, camera held
	reentryT: number, -- seconds since the exit dive started
	ceilingWarned: boolean,
	batteryFired: boolean,
	bounce: number,
	hull: number, -- server-confirmed hull points (HazardClient.setHull via setHull)
	hullMax: number,
	pvx: number, -- push velocity from hazards (wind, impulses): separate from thrust, never clamped
	pvy: number,
}

local state: State = {
	active = false,
	x = 0,
	y = 0,
	vx = 0,
	vy = 0,
	tilt = 0,
	t = 0,
	battery = 1,
	batteryMax = 1,
	batteryOnCatch = 0,
	sunlightDrain = 1,
	beaming = false,
	peak = 0,
	maxAltitude = 600,
	chapter = 1,
	speedMult = 1,
	zoneId = "",
	locked = false,
	diving = false,
	batteryPaused = false,
	reentry = false,
	reentryT = 0,
	ceilingWarned = false,
	batteryFired = false,
	bounce = 0,
	hull = 1,
	hullMax = 1,
	pvx = 0,
	pvy = 0,
}
FlightController.state = state

-- external pushes (Stage 3 contract #58): hazards push the drone through this API only
type Push = { ax: number, ay: number, untilT: number? }
local pushes: { [string]: Push } = {}
local PUSH_DRAG = 2.2 -- push velocity fades out like air drag once the push stops
local drainMults: { [string]: number } = {}

-- drone model ---------------------------------------------------------------
type Rotor = { motor: Motor6D, base: CFrame, axis: Vector3, dir: number }
local model: Model? = nil
local root: BasePart? = nil
local nozzle: Attachment? = nil
local rotors: { Rotor } = {}
local rotorAngle = 0

-- polish (Stage 2, #31): outline so the drone reads on every sky, thruster glow from speed,
-- blinking nav lights on the outer rotor caps, rotor spin-up when it deploys
local THRUST_COLOR = Color3.fromRGB(110, 220, 255)
local HEAT_COLOR = Color3.fromRGB(255, 150, 60) -- re-entry glow (#67): warm and friendly, not fiery-red
local NAV_LEFT = Color3.fromRGB(255, 70, 85)
local NAV_RIGHT = Color3.fromRGB(80, 255, 150)
local NAV_PERIOD = 1.1 -- seconds per blink cycle
local NAV_ON = 0.14 -- seconds lit per cycle
local DEPLOY_TIME = 0.8
type NavLight = { part: BasePart, light: PointLight, color: Color3, phase: number, lit: boolean }
type NavSpec = { part: BasePart?, color: Color3, phase: number }
local navLights: { NavLight } = {}
local upgradeKit: DroneUpgradeKit.KitHandle? = nil
local thrustLight: PointLight? = nil
local thrustEmitter: ParticleEmitter? = nil
local thrustRateMult = 1 -- Skin Bay drone trail style (1 for the Default skin)
local heatLight: PointLight? = nil
local heatEmitter: ParticleEmitter? = nil
local heatLevel = 0 -- 0..1 smoothed re-entry glow
local deployLeft = 0
-- a hard knock (#398): the drone rolls on a damped spring and its outline fills red for a moment
local knockRoll, knockRollVel, knockFlash = 0, 0, 0
local outline: Highlight? = nil
local KNOCK_FLASH = Color3.fromRGB(255, 70, 60)
local navT = 0

local POSE = CFrame.Angles(math.rad(14), 0, 0) * CFrame.Angles(0, math.rad(-20), 0) -- tilted toward the camera

-- lighting ------------------------------------------------------------------
local atmosphere: Atmosphere? = nil
local colorCorrection: ColorCorrectionEffect? = nil
local sunRays: SunRaysEffect? = nil
local savedLighting: { [Instance]: { [string]: any } } = {}
local lightingTimer = 0

local LIGHT_PROPS = { "ClockTime", "GeographicLatitude", "Brightness", "Ambient", "OutdoorAmbient" }
local ATMOS_PROPS = { "Density", "Offset", "Color", "Decay", "Glare", "Haze" }
local CC_PROPS = { "Saturation", "Contrast", "Brightness", "TintColor" }

local function snapshot(inst: Instance?, props: { string })
	if not inst then
		return
	end
	local t = {}
	for _, p in props do
		t[p] = (inst :: any)[p]
	end
	savedLighting[inst] = t
end

local function restoreLighting()
	for inst, props in savedLighting do
		for p, v in props do
			(inst :: any)[p] = v
		end
	end
	table.clear(savedLighting)
end

local function lerpPreset(a: ZoneLighting.Preset, b: ZoneLighting.Preset, t: number): ZoneLighting.Preset
	local out: any = {}
	for k, va in a :: any do
		local vb = (b :: any)[k]
		if typeof(va) == "number" then
			out[k] = va + (vb - va) * t
		else
			out[k] = (va :: Color3):Lerp(vb, t)
		end
	end
	return out
end

local function presetAt(chapterId: number, y: number): ZoneLighting.Preset
	local zones = Chapters.get(chapterId).zones
	local band = ZoneLighting.blendBand
	local presets = ZoneLighting.presets
	local function get(z: Chapters.Zone): ZoneLighting.Preset
		return presets[z.id] or presets.LowSky
	end
	for i = 1, #zones - 1 do
		local boundary = zones[i].to
		if y < boundary - band then
			return get(zones[i])
		end
		if y <= boundary + band then
			return lerpPreset(get(zones[i]), get(zones[i + 1]), (y - (boundary - band)) / (2 * band))
		end
	end
	return get(zones[#zones])
end

-- particle layers in FlightSpace (stars, rain...) tagged with attribute FxLayer
type FxEmitter = { emitter: ParticleEmitter, field: string, baseRate: number }
local fxEmitters: { FxEmitter } = {}
-- Parallax rig for painted sky layers and stars (camera never rotates, so flat cards work).
-- Attributes on a BasePart: SkyLockY (offset from the camera eye at the anchor altitude),
-- SkyLockZ (depth offset from the flight plane), ParallaxX/ParallaxY (0 = locked to the camera
-- = infinitely far, 1 = fixed in the world), AnchorAlt, SkyLockRoll (degrees).
type SkyLock = { part: BasePart, y: number, z: number, roll: number, kx: number, ky: number, anchorY: number }
local skyLocks: { SkyLock } = {}
-- painted images faded per zone: ImageLabels with attribute FxLayer (e.g. "skyLow" -> preset fxSkyLow)
type FxImage = { label: ImageLabel, field: string, base: number }
local fxImages: { FxImage } = {}
-- scrolling textures (drifting mist): ImageLabels with attribute ScrollSpeed (studs/s); label is one tile wider than its card
type Scroller = { label: ImageLabel, perSec: number, period: number }
local scrollers: { Scroller } = {}
local scrollT = 0

local function fxField(layer: string): string
	return "fx" .. string.upper(string.sub(layer, 1, 1)) .. string.sub(layer, 2)
end

local function collectFx()
	table.clear(fxEmitters)
	table.clear(skyLocks)
	table.clear(fxImages)
	table.clear(scrollers)
	local space = workspace:FindFirstChild("FlightSpace")
	if not space then
		return
	end
	for _, d in space:GetDescendants() do
		if d:IsA("BasePart") and typeof(d:GetAttribute("SkyLockY")) == "number" then
			table.insert(skyLocks, {
				part = d,
				y = d:GetAttribute("SkyLockY") :: number,
				z = (d:GetAttribute("SkyLockZ") or -500) :: number,
				roll = math.rad((d:GetAttribute("SkyLockRoll") or 0) :: number),
				kx = (d:GetAttribute("ParallaxX") or 0) :: number,
				ky = (d:GetAttribute("ParallaxY") or 0) :: number,
				anchorY = ORIGIN.Y + ((d:GetAttribute("AnchorAlt") or 0) :: number),
			})
		elseif d:IsA("ImageLabel") and typeof(d:GetAttribute("FxLayer")) == "string" then
			-- remember the authored transparency (see-through foreground clouds keep it when faded in)
			local base = d:GetAttribute("BaseTransparency")
			if typeof(base) ~= "number" then
				base = d.ImageTransparency
				d:SetAttribute("BaseTransparency", base)
			end
			table.insert(
				fxImages,
				{ label = d, field = fxField(d:GetAttribute("FxLayer") :: string), base = base :: number }
			)
			local speed = d:GetAttribute("ScrollSpeed")
			local card = d:FindFirstAncestorWhichIsA("BasePart")
			if typeof(speed) == "number" and card then
				table.insert(scrollers, { label = d, perSec = speed / card.Size.X, period = d.Size.X.Scale - 1 })
			end
		end
		if d:IsA("ParticleEmitter") then
			local layer = d:GetAttribute("FxLayer")
			local base = d:GetAttribute("BaseRate")
			if typeof(layer) == "string" and typeof(base) == "number" then
				table.insert(fxEmitters, { emitter = d, field = fxField(layer), baseRate = base })
			end
		end
	end
end

local lastPreset: any = nil

-- current blended value of a preset field (e.g. "fxSkyStorm" = how much of the storm set is in view)
function FlightController.weight(field: string): number
	local v = lastPreset and lastPreset[field]
	return if typeof(v) == "number" then v else 0
end

local function applyLighting(p: ZoneLighting.Preset)
	lastPreset = p
	for _, fx in fxEmitters do
		local w = (p :: any)[fx.field]
		fx.emitter.Rate = Quality.particleRate(fx.baseRate * (if typeof(w) == "number" then w else 0))
	end
	for _, fi in fxImages do
		local w = (p :: any)[fi.field]
		local wc = math.clamp(if typeof(w) == "number" then w else 0, 0, 1)
		fi.label.ImageTransparency = 1 - wc * (1 - fi.base)
	end
	Lighting.GeographicLatitude = p.latitude
	Lighting.ClockTime = p.clockTime
	Lighting.Brightness = p.brightness
	Lighting.Ambient = p.ambient
	Lighting.OutdoorAmbient = p.outdoorAmbient
	if atmosphere then
		atmosphere.Density = p.atmosDensity
		atmosphere.Offset = p.atmosOffset
		atmosphere.Color = p.atmosColor
		atmosphere.Decay = p.atmosDecay
		atmosphere.Glare = p.atmosGlare
		atmosphere.Haze = p.atmosHaze
	end
	if sunRays then
		sunRays.Intensity = p.sunRays
	end
	if colorCorrection then
		colorCorrection.Saturation = p.ccSaturation
		colorCorrection.Contrast = p.ccContrast
		colorCorrection.Brightness = p.ccBrightness
		colorCorrection.TintColor = p.ccTint
	end
end

----------------------------------------------------------------------------
-- helpers
----------------------------------------------------------------------------
function FlightController.toWorld(x: number, y: number): Vector3
	return Vector3.new(ORIGIN.X + x, ORIGIN.Y + y, ORIGIN.Z)
end

function FlightController.dronePosition(): Vector3
	return FlightController.toWorld(state.x, state.y)
end

function FlightController.nozzleWorld(): Vector3
	if nozzle then
		return nozzle.WorldPosition
	end
	return FlightController.dronePosition()
end

function FlightController.nozzleAttachment(): Attachment?
	return nozzle
end

function FlightController.bounce()
	state.bounce = 1
end

-- A hard knock (#398, debris): the drone spins on its roll toward `dir` (-1/1) and settles, and its
-- outline flashes red. strength 1 = a debris hit. Visual only (the shove is FlightController.impulse).
function FlightController.knock(dir: number, strength: number)
	if strength ~= strength then
		return
	end
	knockRollVel += (if dir < 0 then -1 else 1) * 7 * math.clamp(strength, 0, 3)
	knockFlash = 1
end

local function spawnModel()
	local data = DataController.get()
	local tech = data and data.rocket and data.rocket.tech
	local tpl = Drone.resolveModel(
		ReplicatedStorage.Assets.Drones,
		Drone.tierFor(if typeof(tech) == "string" then tech else nil)
	)
	assert(tpl, "[FlightController] missing Assets.Drones.Tier1")
	local m = tpl:Clone()
	m.Name = "Drone"
	root = m.PrimaryPart
	nozzle = (root :: BasePart):FindFirstChild("Nozzle") :: Attachment?
	local droneData = if data and typeof(data.drone) == "table" then data.drone :: { [string]: unknown } else nil
	upgradeKit = DroneUpgradeKit.attachFromLevels(m, DroneUpgradeKit.readLevels(droneData), { anchored = false })
	table.clear(rotors)
	local i = 0
	for _, r in (m:FindFirstChild("Rotors") :: Instance):GetChildren() do
		local hub = r:FindFirstChild("Hub")
		local motor = hub and hub:FindFirstChild("Spin") :: Motor6D?
		if hub and motor then
			i += 1
			local axis = hub:GetAttribute("SpinAxis")
			table.insert(rotors, {
				motor = motor,
				base = motor.C0,
				axis = if typeof(axis) == "Vector3" then axis else Vector3.yAxis,
				dir = if i % 2 == 0 then 1 else -1,
			})
		end
	end
	-- outline: a thin light rim so the drone stays readable over white clouds and dark space
	local hl = Instance.new("Highlight")
	hl.Name = "Outline"
	hl.FillTransparency = 1
	hl.OutlineColor = Color3.fromRGB(255, 255, 255)
	hl.OutlineTransparency = 0.1
	hl.DepthMode = Enum.HighlightDepthMode.Occluded
	hl.Adornee = m
	hl.Parent = m
	outline = hl

	-- thruster glow under the body (light + soft particles pointing down)
	local ta = Instance.new("Attachment")
	ta.Name = "Thruster"
	ta.Position = Vector3.new(0, -1.25, 0)
	ta.Parent = root
	local tl = Instance.new("PointLight")
	tl.Color = THRUST_COLOR
	tl.Range = 10
	tl.Brightness = 0.4
	tl.Enabled = false
	tl.Shadows = false
	tl.Parent = ta
	local te = Instance.new("ParticleEmitter")
	te.Color = ColorSequence.new(Color3.new(1, 1, 1), THRUST_COLOR)
	te.LightEmission = 1
	te.LightInfluence = 0
	te.EmissionDirection = Enum.NormalId.Bottom
	te.Speed = NumberRange.new(7, 12)
	te.SpreadAngle = Vector2.new(14, 14)
	te.Lifetime = NumberRange.new(0.25, 0.45)
	te.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.4), NumberSequenceKeypoint.new(1, 0.2) })
	te.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
	te.Rate = 0
	te.Parent = ta
	-- Skin Bay (#656): the equipped drone skin's trail restyles the steering thruster (Default: untouched)
	thrustRateMult = 1
	local trailPreset = SkinFx.presets(Players.LocalPlayer, "drone").trail
	if trailPreset and not SkinFx.isDefault("trail", trailPreset) then
		local look = SkinFxStyle.trail(trailPreset.style)
		te.Color = ColorSequence.new(trailPreset.color, trailPreset.accent)
		te.Lifetime = NumberRange.new(look.lifeMin, look.lifeMax)
		te.SpreadAngle = Vector2.new(look.spread, look.spread)
		te.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1.4 * look.sizeMult),
			NumberSequenceKeypoint.new(1, 0.2),
		})
		tl.Color = trailPreset.color
		thrustRateMult = look.rateMult
	end
	thrustLight, thrustEmitter = tl, te

	-- re-entry glow (#67): soft orange light + sparks streaming up from the underside
	local ha = Instance.new("Attachment")
	ha.Name = "Heat"
	ha.Position = Vector3.new(0, -1.0, 0)
	ha.Parent = root
	local hlit = Instance.new("PointLight")
	hlit.Color = HEAT_COLOR
	hlit.Range = 16
	hlit.Brightness = 0
	hlit.Enabled = false
	hlit.Shadows = false
	hlit.Parent = ha
	local he = Instance.new("ParticleEmitter")
	he.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 220, 120)),
		ColorSequenceKeypoint.new(0.4, HEAT_COLOR),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 90, 60)),
	})
	he.LightEmission = 1
	he.LightInfluence = 0
	he.EmissionDirection = Enum.NormalId.Top -- streams up behind the falling drone
	he.Speed = NumberRange.new(14, 22)
	he.SpreadAngle = Vector2.new(28, 28)
	he.Lifetime = NumberRange.new(0.3, 0.55)
	he.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.2), NumberSequenceKeypoint.new(1, 0.3) })
	he.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.05), NumberSequenceKeypoint.new(1, 1) })
	he.Rate = 0
	he.Parent = ha
	heatLight, heatEmitter = hlit, he
	heatLevel = 0

	-- nav lights: the leftmost rotor cap blinks red, the rightmost green
	table.clear(navLights)
	local leftCap: BasePart?, rightCap: BasePart? = nil, nil
	local minX, maxX = math.huge, -math.huge
	for _, r in (m:FindFirstChild("Rotors") :: Instance):GetChildren() do
		local cap = r:FindFirstChild("Cap")
		if cap and cap:IsA("BasePart") then
			local x = (root :: BasePart).CFrame:PointToObjectSpace(cap.Position).X
			if x < minX then
				minX, leftCap = x, cap
			end
			if x > maxX then
				maxX, rightCap = x, cap
			end
		end
	end
	local navSpecs: { NavSpec } = {
		{ part = leftCap, color = NAV_LEFT, phase = 0 },
		{ part = rightCap, color = NAV_RIGHT, phase = 0.5 },
	}
	for _, spec in navSpecs do
		local cap = spec.part
		if cap then
			cap.Material = Enum.Material.Neon
			local pl = Instance.new("PointLight")
			pl.Color = spec.color
			pl.Range = 5
			pl.Brightness = 3
			pl.Enabled = false
			pl.Shadows = false
			pl.Parent = cap
			-- lit=true forces the first frame to write the dim state
			table.insert(navLights, { part = cap, light = pl, color = spec.color, phase = spec.phase, lit = true })
		end
	end
	deployLeft, navT = DEPLOY_TIME, 0

	m.Parent = workspace:FindFirstChild("FlightSpace") or workspace
	model = m
end

local function updateModel(dt: number)
	if not root then
		return
	end
	state.bounce = math.max(0, state.bounce - dt * 3.2)
	-- gulp: quick dip as it swallows, then a hop up with a nose-up tilt that settles
	local e = 1 - state.bounce -- 0..1 since the catch
	local bounceY, bounceTilt = 0, 0
	if state.bounce > 0 then
		local dip = -math.sin(math.clamp(e / 0.25, 0, 1) * math.pi) * 0.35
		local hop = math.sin(math.clamp((e - 0.15) / 0.85, 0, 1) * math.pi) * 0.9
		bounceY = dip + hop
		bounceTilt = math.sin(e * math.pi * 2) * 0.16 * state.bounce
	end
	-- the exit dive: a light rattle while it's hot (no steering, so no lean)
	local shake = if state.reentry then math.sin(state.t * 31) * 0.05 * heatLevel else 0
	-- a knock (FlightController.knock): damped roll + a red flash on the outline
	knockRollVel += (-70 * knockRoll - 7 * knockRollVel) * dt
	knockRoll += knockRollVel * dt
	if knockFlash > 0 then
		knockFlash = math.max(0, knockFlash - dt / 0.4)
		local hl = outline
		if hl then
			hl.FillColor = KNOCK_FLASH
			hl.FillTransparency = 1 - 0.55 * knockFlash
		end
	end
	local cf = CFrame.new(FlightController.dronePosition() + Vector3.new(0, bounceY, 0))
		* CFrame.Angles(0, 0, -state.tilt + bounceTilt + shake + knockRoll)
		* POSE
	root.CFrame = cf
	-- deploy: rotors spin up from rest, glow and nav lights come on
	deployLeft = math.max(0, deployLeft - dt)
	local k = deployLeft / DEPLOY_TIME
	local spinUp = 1 - k * k
	-- rotors: faster when moving
	local speed = math.sqrt(state.vx * state.vx + state.vy * state.vy)
	rotorAngle = (rotorAngle + dt * (32 + speed * 0.5) * spinUp) % (math.pi * 2)
	for _, r in rotors do
		r.motor.C0 = r.base * CFrame.fromAxisAngle(r.axis, rotorAngle * r.dir)
	end
	-- thruster glow: idle hover glow, brighter with speed and when climbing
	if thrustLight and thrustEmitter then
		local maxV = F.maxSpeed * state.speedMult
		local push = math.clamp(speed / maxV, 0, 1)
		local climb = math.clamp(state.vy / maxV, 0, 1)
		local power = (0.25 + 0.55 * push + 0.3 * climb) * spinUp * (if state.diving then 0.3 else 1)
		local on = power > 0.01
		if thrustLight.Enabled ~= on then
			thrustLight.Enabled = on
		end
		local b = 0.4 + 2.4 * power
		if on and math.abs(thrustLight.Brightness - b) > 0.05 then
			thrustLight.Brightness = b
		end
		thrustEmitter.Rate = Quality.particleRate((6 + 54 * power) * thrustRateMult)
	end
	-- re-entry glow: follows the exit dive (full at heatPeak of it), whatever the altitude (#357)
	if heatLight and heatEmitter then
		local target = 0
		if state.reentry then
			target = math.clamp(state.reentryT / (RE.diveSeconds * RE.heatPeak), 0, 1)
		end
		heatLevel += (target - heatLevel) * (1 - math.exp(-4 * dt))
		local on = heatLevel > 0.02
		if heatLight.Enabled ~= on then
			heatLight.Enabled = on
		end
		if on then
			local hb = 1 + 5 * heatLevel
			if math.abs(heatLight.Brightness - hb) > 0.05 then
				heatLight.Brightness = hb
			end
		end
		local rate = if on then math.floor(Quality.particleRate(20 + 110 * heatLevel)) else 0
		if heatEmitter.Rate ~= rate then
			heatEmitter.Rate = rate
		end
	end
	-- nav lights: short blinks, left and right half a cycle apart; on once deployed halfway
	navT += dt
	for _, n in navLights do
		local lit = spinUp > 0.5 and ((navT / NAV_PERIOD + n.phase) % 1) * NAV_PERIOD < NAV_ON
		if lit ~= n.lit then
			n.lit = lit
			n.part.Color = if lit then n.color else n.color:Lerp(Color3.new(0, 0, 0), 0.6)
			n.light.Enabled = lit
		end
	end
	if upgradeKit and spinUp > 0.5 then
		upgradeKit.updateBlink(navT)
	end
end

----------------------------------------------------------------------------
-- run lifecycle
----------------------------------------------------------------------------
-- run = server launch reply { chapter, maxAltitude, stats }
function FlightController.begin(run: any)
	state.active = true
	state.chapter = run.chapter
	state.maxAltitude = run.maxAltitude
	state.speedMult = run.stats.speed
	state.batteryMax = run.stats.battery
	state.battery = run.stats.battery
	local back = tonumber(run.batteryOnCatch) or 0
	state.batteryOnCatch = if back == back then math.clamp(back, 0, 1) else 0
	local sun = tonumber(run.sunlightDrain) or 1
	state.sunlightDrain = if sun == sun then math.clamp(sun, 0.5, 1) else 1
	state.x, state.y = 0, F.deployAltitude
	state.vx, state.vy = 0, F.deploySpeed
	state.tilt, state.t, state.peak = 0, 0, state.y
	state.beaming, state.locked, state.diving = false, false, false
	state.batteryPaused = false
	state.reentry, state.reentryT = false, 0
	state.ceilingWarned, state.batteryFired = false, false
	state.zoneId = ""
	state.bounce = 0
	knockRoll, knockRollVel, knockFlash = 0, 0, 0
	state.hull, state.hullMax = run.stats.armor, run.stats.armor
	state.pvx, state.pvy = 0, 0
	table.clear(pushes)
	table.clear(drainMults)

	atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	colorCorrection = Lighting:FindFirstChildOfClass("ColorCorrectionEffect")
	sunRays = Lighting:FindFirstChildOfClass("SunRaysEffect")
	snapshot(Lighting, LIGHT_PROPS)
	snapshot(atmosphere, ATMOS_PROPS)
	snapshot(colorCorrection, CC_PROPS)
	snapshot(sunRays, { "Intensity" })
	-- GPU (#281): PostFxController turns shadows, sun rays and depth of field off while flying.
	PostFxController.setFlying(true)
	collectFx()
	applyLighting(presetAt(state.chapter, state.y))
	lightingTimer = 0

	spawnModel()
	updateModel(0)
end

function FlightController.finish()
	state.active = false
	state.batteryPaused = false
	table.clear(pushes)
	table.clear(drainMults)
	state.pvx, state.pvy = 0, 0
	outline = nil
	if model then
		model:Destroy()
	end
	model, root, nozzle = nil, nil, nil
	table.clear(rotors)
	table.clear(navLights)
	upgradeKit = nil
	thrustLight, thrustEmitter = nil, nil
	heatLight, heatEmitter, heatLevel = nil, nil, 0
	state.reentry = false
	for _, fx in fxEmitters do
		fx.emitter.Rate = 0
		fx.emitter:Clear()
	end
	table.clear(fxEmitters)
	table.clear(fxImages)
	table.clear(skyLocks)
	restoreLighting()
	PostFxController.setFlying(false)
end

-- Push the drone with an acceleration (studs/s^2) for `seconds` of flight time (nil =
-- until clearPush). Same id replaces the previous push (e.g. one per wind gust event).
-- Stage 3 contract #58: wind (#61), lightning knock-back (#62), re-entry (#67) use this.
function FlightController.push(id: string, ax: number, ay: number, seconds: number?)
	pushes[id] = { ax = ax, ay = ay, untilT = if seconds then state.t + seconds else nil }
end

function FlightController.clearPush(id: string)
	pushes[id] = nil
end

-- Instant shove (studs/s added to the push velocity, fades out with the push drag).
function FlightController.impulse(vx: number, vy: number)
	state.pvx += vx
	state.pvy += vy
end

-- Server-confirmed hull (HazardClient). The HUD reads state.hull / state.hullMax.
function FlightController.setHull(hull: number, hullMax: number)
	state.hull = math.max(0, hull)
	state.hullMax = math.max(1, hullMax)
end

-- Battery back (#208): the server confirmed a catch and grew the run's battery allowance by
-- batteryOnCatch x batteryMax seconds (ExpeditionService); the bar gets the same seconds but never
-- goes above max (the server caps at a full bar too, but never below this bar).
function FlightController.addBattery(seconds: number)
	if not state.active or state.batteryFired or seconds ~= seconds or seconds <= 0 then
		return
	end
	state.battery = math.min(state.batteryMax, state.battery + seconds)
end

CatchEvents.Caught:Connect(function(info: CatchEvents.CatchInfo)
	if not info.isTest and state.batteryOnCatch > 0 then
		FlightController.addBattery(state.batteryOnCatch * state.batteryMax)
	end
end)

-- Rift (#505): the battery bar holds still while the drone is inside a rift (RiftOpened ..
-- RiftClosed); the server adds the same paused seconds to every battery deadline.
function FlightController.setBatteryPaused(paused: boolean)
	state.batteryPaused = paused
end

-- External battery drain multipliers (e.g. ColdHazard). Product of all active entries.
function FlightController.setDrainMult(id: string, mult: number)
	drainMults[id] = mult
end

function FlightController.clearDrainMult(id: string)
	drainMults[id] = nil
end

-- The exit dive (#357, Recall and battery tow): controls off, the drone dives straight down and
-- out of the frame while the camera holds where it was; no battery drain (state.diving), no beam.
-- ExpeditionController times the rest (clouds, world swap). MoodController and ColdHazard release
-- their tension while state.diving is true (#134).
local exitFocus: Vector3? = nil -- where the camera looked at Recall (held during the dive)

-- `focus` = where the camera looks right now (CameraController.flightFocus()): holding that, not
-- the drone's lead target the smoothed camera hasn't reached yet, keeps the view from sliding on
function FlightController.startExit(focus: Vector3?)
	exitFocus = focus or FlightController.cameraTarget()
	state.locked = true
	state.diving = true
	state.reentry = true
	state.reentryT = 0
	state.beaming = false
	state.vx = 0
	state.pvx, state.pvy = 0, 0
	table.clear(pushes)
end

-- Studio QA (#812): the workspace attribute "DebugFlightTo" = Vector2(x, y) (studs right of the
-- flight origin, studs up) puts the drone there once, then clears itself. Sky layers are checked at
-- set altitudes and sideways offsets this way. Ignored outside Studio.
local IS_STUDIO = RunService:IsStudio()
local function debugTeleport()
	local to = workspace:GetAttribute("DebugFlightTo")
	if typeof(to) ~= "Vector2" then
		return
	end
	workspace:SetAttribute("DebugFlightTo", nil) -- set it from the Client context: a server value stays
	if to.X ~= to.X or to.Y ~= to.Y then
		return -- NaN
	end
	state.x = math.clamp(to.X, -F.halfWidth, F.halfWidth)
	state.y = math.clamp(to.Y, 0, state.maxAltitude)
	state.vx, state.vy, state.pvx, state.pvy = 0, 0, 0, 0
end

function FlightController.update(dt: number, input: Vector2, batteryDt: number?)
	if not state.active then
		return
	end
	if IS_STUDIO then
		debugTeleport()
	end
	state.t += dt
	local ix, iy = input.X, input.Y
	if state.locked then
		ix, iy = 0, 0
	end
	if state.reentry then
		ix, iy = 0, 0 -- the exit dive takes no input
	end

	-- thrust + exponential drag (demo feel)
	local thin = if state.y > F.thinAirAltitude then F.thinAirAccelMult else 1
	local accel = F.accel * state.speedMult * thin
	state.vx += ix * accel * dt
	state.vy += iy * accel * dt
	local drag = math.exp(-F.drag * dt)
	state.vx *= drag
	state.vy *= drag
	state.vy += math.sin(state.t * F.bobFrequency) * F.bobAmplitude * dt

	if state.reentry then
		-- the exit dive: straight down, speeding up (set directly, the air drag above would hold it back)
		state.reentryT += dt
		state.vy = -(RE.diveStartSpeed + RE.diveAccel * state.reentryT)
		state.vx = 0
	else
		local maxSpeed = F.maxSpeed * state.speedMult
		local sp = math.sqrt(state.vx * state.vx + state.vy * state.vy)
		if sp > maxSpeed then
			state.vx *= maxSpeed / sp
			state.vy *= maxSpeed / sp
		end
	end

	-- hazard pushes: accelerate a separate push velocity, so a gust really moves the drone
	-- even at full player speed; the player fights it with thrust
	local pax, pay = 0, 0
	for id, push in pushes do
		local untilT = push.untilT
		if untilT and state.t > untilT then
			pushes[id] = nil
		else
			pax += push.ax
			pay += push.ay
		end
	end
	local pdrag = math.exp(-PUSH_DRAG * dt)
	state.pvx = (state.pvx + pax * dt) * pdrag
	state.pvy = (state.pvy + pay * dt) * pdrag

	state.x += (state.vx + state.pvx) * dt
	state.y += (state.vy + state.pvy) * dt

	if not state.diving then
		-- soft side walls, rocket ceiling, ground floor
		if math.abs(state.x) > F.halfWidth then
			state.vx -= math.sign(state.x) * F.edgePush * dt
		end
		if state.y > state.maxAltitude then
			state.vy -= (state.y - state.maxAltitude) * F.ceilingSpring * dt
			if not state.ceilingWarned then
				state.ceilingWarned = true
				FlightController.CeilingHit:Fire()
			end
		end
		if state.y < F.floor then
			state.vy += (F.floor - state.y) * F.floorSpring * dt
		end
	end

	-- tilt leans into horizontal speed
	local targetTilt = math.clamp(state.vx * F.tiltPerSpeed, -F.maxTilt, F.maxTilt)
	state.tilt += (targetTilt - state.tilt) * (1 - math.exp(-F.tiltSmoothing * dt))

	-- battery (real time via batteryDt so low FPS / TimeScale don't drift vs server)
	if not state.diving and not state.batteryPaused then
		local drainDt = batteryDt or dt
		local drainMult = if state.beaming then Balance.beam.batteryDrainMult else 1
		for _, mult in drainMults do
			drainMult *= mult
		end
		if state.sunlightDrain < 1 and Chapters.zoneAt(state.chapter, math.max(0, state.y)).sunlight then
			drainMult *= state.sunlightDrain -- solar cells offset part of the drain (#428)
		end
		state.battery -= drainDt * drainMult
		if state.battery <= 0 then
			state.battery = 0
			if not state.batteryFired then
				state.batteryFired = true
				FlightController.BatteryEmpty:Fire()
			end
		end
	end

	state.peak = math.max(state.peak, state.y)

	-- zone detection (not during the exit dive: the falling drone would pop zone banners and shift
	-- the light while the camera is held for the cloud cover)
	local zone = Chapters.zoneAt(state.chapter, math.max(0, state.y))
	if zone.id ~= state.zoneId and not state.reentry then
		local first = state.zoneId == ""
		state.zoneId = zone.id
		FlightController.ZoneChanged:Fire(zone, first)
	end

	-- lighting at 10 Hz (property writes are not free)
	lightingTimer -= dt
	if lightingTimer <= 0 and not state.reentry then
		lightingTimer = 0.1
		applyLighting(presetAt(state.chapter, math.max(0, state.y)))
	end

	updateModel(dt)
end

-- call after the camera moved this frame
function FlightController.updateSky()
	scrollT = state.t
	for _, s in scrollers do
		if s.period > 0 then
			s.label.Position = UDim2.fromScale(-((scrollT * s.perSec) % s.period), 0)
		end
	end
	if #skyLocks == 0 then
		return
	end
	local cam = workspace.CurrentCamera.CFrame.Position
	for _, s in skyLocks do
		local x = cam.X + (ORIGIN.X - cam.X) * s.kx
		local y = cam.Y + s.y + (s.anchorY - cam.Y) * s.ky
		s.part.CFrame = CFrame.new(x, y, ORIGIN.Z + s.z) * CFrame.Angles(0, 0, s.roll)
	end
end

-- camera target: drone + velocity lead
function FlightController.cameraTarget(): Vector3
	if state.reentry and exitFocus then
		return exitFocus -- the exit dive: the camera holds still, the drone leaves the frame
	end
	local p = FlightController.dronePosition()
	if state.diving then
		return p
	end
	return p + Vector3.new(state.vx * F.cameraLeadX, state.vy * F.cameraLeadY, 0)
end

return FlightController
