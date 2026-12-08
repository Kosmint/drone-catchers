--!strict
-- MeteorHazard: Chapter 1 meteor showers in Sunset Heights & Edge of Space (Stage 3, #63),
-- and Chapter 2 micrometeoroid showers in Moon Approach (#339, Micrometeoroids): the same
-- shower with its own PROFILES entry (smaller, faster, icy-blue grains, shorter shower).
-- Listens to HazardEvents for MeteorShower (Config/Hazards.byId.MeteorShower):
--   * Telegraph (3 s): danger warning banner, faint orange glow on the incoming screen edge,
--     Mood Tension for 3 s.
--   * Shower (t0..t1, 30 s): deterministic waves of glowing flat demo-style meteors streaking
--     across the visible flight area, Mood Danger until Ended.
--   * Near miss (<= ~6 studs, no hit): HazardClient.nearMiss, 3D MeteorWhoosh, hollow shockwave
--     ring at the closest point, CameraController.shake(0.25).
--   * Direct hit (<= ~2 studs): HazardClient.hit (capped by Config maxHits / hitGap),
--     MeteorImpact, stronger shake, warm screen flash, impact burst and light knockback.
-- All world parts, trails, shockwave rings, impact bursts and screen overlays are pooled and
-- reused (zero per-frame Instance.new), cleaned up on Ended and at run end.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local Hazards = require(Shared.Config.Hazards)
local Mood = require(Shared.Mood)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local CameraController = require(Controllers.CameraController)
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)
local HazardClient = require(Controllers.HazardClient)
local HazardEvents = require(Controllers.HazardEvents)
local TimeScale = require(Controllers.TimeScale)
local UiLayers = require(script.Parent.UiLayers)

-- One profile per shower kind (only one kind exists per run: Config/Hazards `chapter`).
-- Band, telegraph and hit caps come from Config/Hazards; the rest is the look and pacing.
type Range = { min: number, max: number }
type Profile = {
	kind: string,
	bandFrom: number,
	bandTo: number,
	telegraph: number,
	maxHits: number,
	hitGap: number,
	warning: string,
	pitch: number, -- whoosh / impact sound pitch
	flight: Range, -- seconds a meteor crosses the view
	gap: Range, -- seconds between two meteors
	angle: Range, -- degrees below horizontal
	radius: Range, -- head size (studs)
	core: Color3,
	halo: Color3,
	tail: Color3,
	path: Color3,
	ring: Color3,
	flash: Color3,
}

local function profileFor(
	kind: string,
	fallback: { bandFrom: number, bandTo: number, telegraph: number, maxHits: number, hitGap: number },
	look: { [string]: any }
): Profile
	local cfg = Hazards.byId[kind]
	return {
		kind = kind,
		bandFrom = if cfg then cfg.bandFrom else fallback.bandFrom,
		bandTo = if cfg then cfg.bandTo else fallback.bandTo,
		telegraph = if cfg then cfg.telegraph else fallback.telegraph,
		maxHits = if cfg and cfg.maxHits then cfg.maxHits else fallback.maxHits,
		hitGap = if cfg and cfg.hitGap then cfg.hitGap else fallback.hitGap,
		warning = look.warning,
		pitch = look.pitch,
		flight = look.flight,
		gap = look.gap,
		angle = look.angle,
		radius = look.radius,
		core = look.core,
		halo = look.halo,
		tail = look.tail,
		path = look.path,
		ring = look.ring,
		flash = look.flash,
	}
end

local PROFILES: { [string]: Profile } = {
	MeteorShower = profileFor(
		"MeteorShower",
		{ bandFrom = 200, bandTo = 600, telegraph = 3.0, maxHits = 3, hitGap = 2 },
		{
			warning = "Meteor shower!",
			pitch = 1,
			flight = { min = 1.5, max = 2.5 },
			gap = { min = 0.8, max = 1.4 },
			angle = { min = 22, max = 40 },
			radius = { min = 1.15, max = 1.75 },
			core = Color3.fromRGB(255, 253, 238),
			halo = Color3.fromRGB(255, 212, 74),
			tail = Color3.fromRGB(255, 132, 42),
			path = Color3.fromRGB(255, 192, 84),
			ring = Color3.fromRGB(255, 198, 78),
			flash = Color3.fromRGB(255, 185, 92),
		}
	),
	-- Chapter 2 (#339): a quick, dense hail of tiny icy grains. Same fairness rules (3 s warm-up
	-- without aimed grains, ~1 danger grain per shower, red sightline before it).
	Micrometeoroids = profileFor(
		"Micrometeoroids",
		{ bandFrom = 200, bandTo = 400, telegraph = 2.5, maxHits = 3, hitGap = 1.5 },
		{
			warning = "Micrometeoroid shower!",
			pitch = 1.35,
			flight = { min = 0.9, max = 1.4 },
			gap = { min = 0.45, max = 0.8 },
			angle = { min = 30, max = 52 },
			radius = { min = 0.6, max = 0.95 },
			core = Color3.fromRGB(240, 250, 255),
			halo = Color3.fromRGB(150, 212, 255),
			tail = Color3.fromRGB(96, 140, 255),
			path = Color3.fromRGB(150, 200, 255),
			ring = Color3.fromRGB(170, 215, 255),
			flash = Color3.fromRGB(200, 225, 255),
		}
	),
}
local profile: Profile = PROFILES.MeteorShower -- the shower being shown (set on Telegraph / Strike)

local ORIGIN = Balance.flight.origin
local VIEW_HEIGHT = Balance.flight.viewHeight

local HIT_RADIUS = 2.0
local HIT_RADIUS_SQ = HIT_RADIUS * HIT_RADIUS
local SAFE_CLEARANCE = HIT_RADIUS + 2.0 -- min perpendicular distance during warm-up & for random meteors
local NEAR_MISS_RADIUS = 6.0
local NEAR_MISS_RADIUS_SQ = NEAR_MISS_RADIUS * NEAR_MISS_RADIUS
local NEAR_MISS_BAND_MIN = 3.0
local NEAR_MISS_BAND_MAX = 5.0
local DANGER_OFFSET_MAX = HIT_RADIUS * 0.65 -- stays inside HIT_RADIUS even with idle drone bob

local WARMUP_DURATION = 3.0 -- first 3 s stay outside SAFE_CLEARANCE so kids can read the shower first
local PATH_TELEGRAPH_TIME = 0.45 -- brief glowing sightline for non-danger meteors
local DANGER_PATH_TELEGRAPH_TIME = 0.8 -- longer sightline for meteors aimed inside HIT_RADIUS
local DANGER_AIMED_FIRST = 3 -- 3rd post-warmup aimed meteor (~10-13 s into the shower)
local DANGER_AIMED_EVERY = 6 -- 1 danger meteor per 6 post-warmup aimed (~1 per 30 s shower)
local HIT_GAP_SLACK = 0.35 -- client slack over the server hitGap to avoid arrival-time jitter
local METEOR_POOL_SIZE = 8
local RING_POOL_SIZE = 6
local IMPACT_POOL_SIZE = 3
local HIT_FLASH_DURATION = 0.35
local HIT_FLASH_MAX_ALPHA = 0.42
local HIT_KNOCKBACK = 16
local IMPACT_LIGHT_DURATION = 0.35
local IMPACT_LIGHT_BRIGHTNESS = 7

local PARK_CF = CFrame.new(0, -10000, 0)
local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"

local WHITE = Color3.new(1, 1, 1)
local CORE_COLOR = Color3.fromRGB(255, 253, 238)
local HALO_COLOR = Color3.fromRGB(255, 212, 74)
local ORANGE_COLOR = Color3.fromRGB(255, 132, 42)
local PATH_COLOR = Color3.fromRGB(255, 192, 84)
local DANGER_PATH_COLOR = Color3.fromRGB(255, 96, 68)
local RING_OUTER_COLOR = Color3.fromRGB(255, 198, 78)
local RING_INNER_COLOR = Color3.fromRGB(255, 248, 210)
local HIT_RING_COLOR = Color3.fromRGB(255, 128, 56)
local HIT_FLASH_COLOR = Color3.fromRGB(255, 185, 92)

local CORE_TRAIL_COLOR = ColorSequence.new({
	ColorSequenceKeypoint.new(0, CORE_COLOR),
	ColorSequenceKeypoint.new(0.45, HALO_COLOR),
	ColorSequenceKeypoint.new(1, ORANGE_COLOR),
})
local OUTER_TRAIL_COLOR = ColorSequence.new({
	ColorSequenceKeypoint.new(0, HALO_COLOR),
	ColorSequenceKeypoint.new(0.4, ORANGE_COLOR),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 92, 38)),
})
local CORE_TRAIL_ALPHA = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.05),
	NumberSequenceKeypoint.new(0.65, 0.35),
	NumberSequenceKeypoint.new(1, 1),
})
local OUTER_TRAIL_ALPHA = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.22),
	NumberSequenceKeypoint.new(0.55, 0.52),
	NumberSequenceKeypoint.new(1, 1),
})
local TRAIL_WIDTH_CORE = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(1, 0.08),
})
local TRAIL_WIDTH_OUTER = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(1, 0.04),
})
local SPARK_COLOR_SEQ = ColorSequence.new(Color3.fromRGB(255, 250, 195), ORANGE_COLOR)
local SPARK_SIZE_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.55),
	NumberSequenceKeypoint.new(1, 0),
})
local SPARK_ALPHA_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.1),
	NumberSequenceKeypoint.new(0.7, 0.4),
	NumberSequenceKeypoint.new(1, 1),
})
local IMPACT_SIZE_SEQ = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0.9),
	NumberSequenceKeypoint.new(1, 0),
})
local SIDE_GLOW_COLOR = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 174, 68)),
	ColorSequenceKeypoint.new(0.45, Color3.fromRGB(255, 124, 44)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(255, 96, 36)),
})
local SIDE_GLOW_ALPHA = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.35, 0.42),
	NumberSequenceKeypoint.new(0.75, 0.84),
	NumberSequenceKeypoint.new(1, 1),
})

type MeteorMode = "random" | "nearMiss" | "danger"

type MeteorPlan = {
	telegraphAt: number,
	launchAt: number,
	flightTime: number,
	angleRad: number,
	fracX: number,
	fracY: number,
	mode: MeteorMode,
	perpOffset: number,
	perpSign: number,
	radius: number,
}

type MeteorSlot = {
	state: "idle" | "telegraph" | "flying",
	head: Part,
	halo: Part,
	coreA0: Attachment,
	coreA1: Attachment,
	outerA0: Attachment,
	outerA1: Attachment,
	trailCore: Trail,
	trailOuter: Trail,
	sparks: ParticleEmitter,
	line: Part,
	startX: number,
	startY: number,
	endX: number,
	endY: number,
	prevX: number,
	prevY: number,
	dirX: number,
	dirY: number,
	rotCF: CFrame,
	radius: number,
	isDanger: boolean,
	telegraphLeft: number,
	telegraphTotal: number,
	flyElapsed: number,
	flightTime: number,
	hitTriggered: boolean,
	nearMissTriggered: boolean,
	wasInsideNear: boolean,
	minDistSq: number,
	closestX: number,
	closestY: number,
}

type RingSlot = {
	active: boolean,
	part: Part,
	bb: BillboardGui,
	outerStroke: UIStroke,
	innerStroke: UIStroke,
	elapsed: number,
	duration: number,
	startSize: number,
	endSize: number,
}

type ImpactSlot = {
	active: boolean,
	part: Part,
	sparks: ParticleEmitter,
	light: PointLight,
	lightLeft: number,
}

local MeteorHazard = {}

-- world pools (built once per run, destroyed at run end)
local worldFolder: Folder? = nil
local meteorPool: { MeteorSlot } = {}
local ringPool: { RingSlot } = {}
local impactPool: { ImpactSlot } = {}

-- screen overlay (built once, reused)
local gui: ScreenGui? = nil
local leftGlow: Frame? = nil
local rightGlow: Frame? = nil
local hitFlashFrame: Frame? = nil

-- per-shower / per-run state
local wasFlightActive = false
local activeEvent: HazardEvents.Event? = nil
local eventPhase: "none" | "telegraph" | "striking" = "none"
local fromSide = 1 -- 1 = incoming from right (moving left-down), -1 = incoming from left (moving right-down)
local plans: { MeteorPlan } = {}
local nextPlanIdx = 1
local warnedForEvent = false
local hitsDealt = 0
local lastHitAt = -math.huge
local moodState: "none" | "Tension" | "Danger" = "none"
local glowAlpha = 0
local hitFlashAlpha = 0
local fxClock = 0

----------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------
local function inBand(y: number): boolean
	local yClamped = math.min(y, FlightController.state.maxAltitude)
	return yClamped >= profile.bandFrom and yClamped <= profile.bandTo
end

local function setMood(target: "none" | "Tension" | "Danger", duration: number?)
	if target == moodState then
		return
	end
	moodState = target
	if target == "none" then
		Mood.release("Meteors")
	elseif target == "Tension" then
		Mood.request("Meteors", "Tension", duration or profile.telegraph)
	else
		Mood.request("Meteors", "Danger")
	end
end

local function visibleView(): (number, number, number, number)
	local fs = FlightController.state
	local cam = workspace.CurrentCamera
	local aspect = 16 / 9
	local viewX, viewY = fs.x, fs.y
	if cam then
		local vp = cam.ViewportSize
		if vp.Y > 0 then
			aspect = vp.X / vp.Y
		end
		local cf = cam.CFrame
		local look = cf.LookVector
		if math.abs(look.Z) > 1e-4 then
			local t = (ORIGIN.Z - cf.Position.Z) / look.Z
			if t > 0 then
				local hit = cf.Position + look * t
				viewX = hit.X - ORIGIN.X
				viewY = hit.Y - ORIGIN.Y
			end
		end
	end
	return viewX, viewY, VIEW_HEIGHT * aspect, VIEW_HEIGHT
end

----------------------------------------------------------------------------
-- Screen UI (built once, reused)
----------------------------------------------------------------------------
local function makeEdgeGlow(parent: Instance, name: string, pos: UDim2, rotation: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Size = UDim2.fromScale(0.24, 1)
	f.Position = pos
	f.BackgroundColor3 = WHITE
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Active = false
	f.ZIndex = 1
	f.Parent = parent

	local grad = Instance.new("UIGradient")
	grad.Rotation = rotation
	grad.Color = SIDE_GLOW_COLOR
	grad.Transparency = SIDE_GLOW_ALPHA
	grad.Parent = f

	return f
end

local function ensureGui(): ScreenGui
	if gui and gui.Parent then
		return gui
	end
	local g = Instance.new("ScreenGui")
	g.Name = "MeteorHazardFx"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.ScreenInsets = Enum.ScreenInsets.None
	g.DisplayOrder = UiLayers.ScreenFx
	g.Enabled = false
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui = g

	leftGlow = makeEdgeGlow(g, "LeftGlow", UDim2.fromScale(0, 0), 0)
	rightGlow = makeEdgeGlow(g, "RightGlow", UDim2.fromScale(0.76, 0), 180)

	local flash = Instance.new("Frame")
	flash.Name = "HitFlash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BackgroundColor3 = HIT_FLASH_COLOR
	flash.BackgroundTransparency = 1
	flash.BorderSizePixel = 0
	flash.Active = false
	flash.ZIndex = 3
	flash.Parent = g
	hitFlashFrame = flash

	return g
end

----------------------------------------------------------------------------
-- World pools (built once per run, reused across showers)
----------------------------------------------------------------------------
local function newBasePart(name: string, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.CFrame = PARK_CF
	p.Parent = parent
	return p
end

local function parkMeteor(slot: MeteorSlot)
	slot.state = "idle"
	slot.trailCore.Enabled = false
	slot.trailOuter.Enabled = false
	slot.trailCore:Clear()
	slot.trailOuter:Clear()
	slot.sparks.Enabled = false
	slot.sparks:Clear()
	slot.head.Transparency = 1
	slot.halo.Transparency = 1
	slot.line.Transparency = 1
	slot.head.CFrame = PARK_CF
	slot.halo.CFrame = PARK_CF
	slot.line.CFrame = PARK_CF
end

local function parkRing(slot: RingSlot)
	slot.active = false
	slot.bb.Enabled = false
	slot.part.CFrame = PARK_CF
end

local function ensureWorldPool()
	if worldFolder and worldFolder.Parent then
		return
	end
	local space = workspace:FindFirstChild("FlightSpace") or workspace
	local f = Instance.new("Folder")
	f.Name = "MeteorHazardFx"
	f.Parent = space
	worldFolder = f

	table.clear(meteorPool)
	for i = 1, METEOR_POOL_SIZE do
		local head = newBasePart("MeteorHead" .. i, f)
		head.Shape = Enum.PartType.Ball
		head.Material = Enum.Material.Neon
		head.Color = CORE_COLOR
		head.Size = Vector3.one * 1.4
		head.Transparency = 1

		local halo = newBasePart("MeteorHalo" .. i, f)
		halo.Shape = Enum.PartType.Ball
		halo.Material = Enum.Material.Neon
		halo.Color = HALO_COLOR
		halo.Size = Vector3.one * 2.4
		halo.Transparency = 1

		local coreA0 = Instance.new("Attachment")
		coreA0.Position = Vector3.new(0, 0.55, 0)
		coreA0.Parent = head
		local coreA1 = Instance.new("Attachment")
		coreA1.Position = Vector3.new(0, -0.55, 0)
		coreA1.Parent = head

		local trailCore = Instance.new("Trail")
		trailCore.Name = "CoreTrail"
		trailCore.Attachment0 = coreA0
		trailCore.Attachment1 = coreA1
		trailCore.Color = CORE_TRAIL_COLOR
		trailCore.Transparency = CORE_TRAIL_ALPHA
		trailCore.WidthScale = TRAIL_WIDTH_CORE
		trailCore.Lifetime = 0.28
		trailCore.MinLength = 0.08
		trailCore.LightEmission = 1
		trailCore.LightInfluence = 0
		trailCore.FaceCamera = true
		trailCore.Enabled = false
		trailCore.Parent = head

		local outerA0 = Instance.new("Attachment")
		outerA0.Position = Vector3.new(0, 1.25, 0)
		outerA0.Parent = head
		local outerA1 = Instance.new("Attachment")
		outerA1.Position = Vector3.new(0, -1.25, 0)
		outerA1.Parent = head

		local trailOuter = Instance.new("Trail")
		trailOuter.Name = "OuterTrail"
		trailOuter.Attachment0 = outerA0
		trailOuter.Attachment1 = outerA1
		trailOuter.Color = OUTER_TRAIL_COLOR
		trailOuter.Transparency = OUTER_TRAIL_ALPHA
		trailOuter.WidthScale = TRAIL_WIDTH_OUTER
		trailOuter.Lifetime = 0.48
		trailOuter.MinLength = 0.1
		trailOuter.LightEmission = 1
		trailOuter.LightInfluence = 0
		trailOuter.FaceCamera = true
		trailOuter.Enabled = false
		trailOuter.Parent = head

		local sparks = Instance.new("ParticleEmitter")
		sparks.Name = "MeteorSparks"
		sparks.Texture = SPARK_TEX
		sparks.Color = SPARK_COLOR_SEQ
		sparks.Size = SPARK_SIZE_SEQ
		sparks.Transparency = SPARK_ALPHA_SEQ
		sparks.Lifetime = NumberRange.new(0.2, 0.45)
		sparks.Speed = NumberRange.new(4, 10)
		sparks.SpreadAngle = Vector2.new(35, 35)
		sparks.LightEmission = 1
		sparks.LightInfluence = 0
		sparks.Rate = 24
		sparks.Enabled = false
		sparks.Parent = head

		local line = newBasePart("MeteorLine" .. i, f)
		line.Material = Enum.Material.Neon
		line.Color = PATH_COLOR
		line.Size = Vector3.new(1, 0.24, 0.08)
		line.Transparency = 1

		table.insert(meteorPool, {
			state = "idle",
			head = head,
			halo = halo,
			coreA0 = coreA0,
			coreA1 = coreA1,
			outerA0 = outerA0,
			outerA1 = outerA1,
			trailCore = trailCore,
			trailOuter = trailOuter,
			sparks = sparks,
			line = line,
			startX = 0,
			startY = 0,
			endX = 0,
			endY = 0,
			prevX = 0,
			prevY = 0,
			dirX = -1,
			dirY = 0,
			rotCF = CFrame.identity,
			radius = 1.4,
			isDanger = false,
			telegraphLeft = 0,
			telegraphTotal = PATH_TELEGRAPH_TIME,
			flyElapsed = 0,
			flightTime = 2,
			hitTriggered = false,
			nearMissTriggered = false,
			wasInsideNear = false,
			minDistSq = math.huge,
			closestX = 0,
			closestY = 0,
		})
	end

	table.clear(ringPool)
	for i = 1, RING_POOL_SIZE do
		local p = newBasePart("ShockwaveRing" .. i, f)
		p.Transparency = 1
		p.Size = Vector3.one

		local bb = Instance.new("BillboardGui")
		bb.Name = "RingGui"
		bb.Size = UDim2.fromScale(2, 2)
		bb.AlwaysOnTop = true
		bb.LightInfluence = 0
		bb.Adornee = p
		bb.Enabled = false
		bb.Parent = p

		local outerFrame = Instance.new("Frame")
		outerFrame.Size = UDim2.fromScale(1, 1)
		outerFrame.BackgroundTransparency = 1
		outerFrame.BorderSizePixel = 0
		outerFrame.Parent = bb
		local outerCorner = Instance.new("UICorner")
		outerCorner.CornerRadius = UDim.new(0.5, 0)
		outerCorner.Parent = outerFrame
		local outerStroke = Instance.new("UIStroke")
		outerStroke.Color = RING_OUTER_COLOR
		outerStroke.Thickness = 6
		outerStroke.Transparency = 0.08
		outerStroke.Parent = outerFrame

		local innerFrame = Instance.new("Frame")
		innerFrame.AnchorPoint = Vector2.new(0.5, 0.5)
		innerFrame.Position = UDim2.fromScale(0.5, 0.5)
		innerFrame.Size = UDim2.fromScale(0.76, 0.76)
		innerFrame.BackgroundTransparency = 1
		innerFrame.BorderSizePixel = 0
		innerFrame.Parent = bb
		local innerCorner = Instance.new("UICorner")
		innerCorner.CornerRadius = UDim.new(0.5, 0)
		innerCorner.Parent = innerFrame
		local innerStroke = Instance.new("UIStroke")
		innerStroke.Color = RING_INNER_COLOR
		innerStroke.Thickness = 4
		innerStroke.Transparency = 0.15
		innerStroke.Parent = innerFrame

		table.insert(ringPool, {
			active = false,
			part = p,
			bb = bb,
			outerStroke = outerStroke,
			innerStroke = innerStroke,
			elapsed = 0,
			duration = 0.48,
			startSize = 1.6,
			endSize = 12.5,
		})
	end

	table.clear(impactPool)
	for i = 1, IMPACT_POOL_SIZE do
		local p = newBasePart("MeteorImpact" .. i, f)
		p.Transparency = 1
		p.Size = Vector3.one * 0.4

		local sp = Instance.new("ParticleEmitter")
		sp.Texture = SPARK_TEX
		sp.Color = SPARK_COLOR_SEQ
		sp.Size = IMPACT_SIZE_SEQ
		sp.Transparency = SPARK_ALPHA_SEQ
		sp.Lifetime = NumberRange.new(0.35, 0.7)
		sp.Speed = NumberRange.new(12, 28)
		sp.SpreadAngle = Vector2.new(180, 180)
		sp.LightEmission = 1
		sp.LightInfluence = 0
		sp.Drag = 2.5
		sp.Rate = 0
		sp.Enabled = false
		sp.Parent = p

		local light = Instance.new("PointLight")
		light.Color = ORANGE_COLOR
		light.Range = 24
		light.Brightness = 0
		light.Shadows = false
		light.Enabled = false
		light.Parent = p

		table.insert(impactPool, {
			active = false,
			part = p,
			sparks = sp,
			light = light,
			lightLeft = 0,
		})
	end
end

local function destroyWorldPool()
	if worldFolder then
		worldFolder:Destroy()
		worldFolder = nil
	end
	table.clear(meteorPool)
	table.clear(ringPool)
	table.clear(impactPool)
end

-- colour the pooled parts and the screen overlay for the current profile (once per shower)
local function applyLook()
	local p = profile
	local ch1 = p == PROFILES.MeteorShower -- the Chapter 1 look stays exactly as tuned in #63
	local trailCore = if ch1
		then CORE_TRAIL_COLOR
		else ColorSequence.new({
			ColorSequenceKeypoint.new(0, p.core),
			ColorSequenceKeypoint.new(0.45, p.halo),
			ColorSequenceKeypoint.new(1, p.tail),
		})
	local trailOuter = if ch1
		then OUTER_TRAIL_COLOR
		else ColorSequence.new({
			ColorSequenceKeypoint.new(0, p.halo),
			ColorSequenceKeypoint.new(0.4, p.tail),
			ColorSequenceKeypoint.new(1, p.tail:Lerp(Color3.new(0, 0, 0), 0.15)),
		})
	local sparks = if ch1 then SPARK_COLOR_SEQ else ColorSequence.new(p.core:Lerp(p.halo, 0.3), p.tail)
	for _, slot in meteorPool do
		slot.head.Color = p.core
		slot.halo.Color = p.halo
		slot.trailCore.Color = trailCore
		slot.trailOuter.Color = trailOuter
		slot.sparks.Color = sparks
	end
	for _, imp in impactPool do
		imp.sparks.Color = sparks
		imp.light.Color = if ch1 then ORANGE_COLOR else p.tail
	end
	ensureGui()
	local side = if ch1
		then SIDE_GLOW_COLOR
		else ColorSequence.new({
			ColorSequenceKeypoint.new(0, p.halo),
			ColorSequenceKeypoint.new(0.45, p.tail),
			ColorSequenceKeypoint.new(1, p.tail:Lerp(Color3.new(0, 0, 0), 0.1)),
		})
	for _, glowFrame in { leftGlow, rightGlow } do
		local grad = if glowFrame then glowFrame:FindFirstChildOfClass("UIGradient") else nil
		if grad then
			grad.Color = side
		end
	end
	if hitFlashFrame then
		hitFlashFrame.BackgroundColor3 = p.flash
	end
end

-- start showing a shower of this kind (returns false for other hazard kinds)
local function useProfile(kind: string): boolean
	local p = PROFILES[kind]
	if not p then
		return false
	end
	profile = p
	ensureWorldPool()
	applyLook()
	return true
end

local function parkTelegraphMeteors()
	for _, slot in meteorPool do
		if slot.state == "telegraph" then
			parkMeteor(slot)
		end
	end
end

----------------------------------------------------------------------------
-- Effects (pooled, zero allocations)
----------------------------------------------------------------------------
local function spawnShockwave(worldPos: Vector3, isHit: boolean)
	ensureWorldPool()
	local chosen: RingSlot? = nil
	local oldest: RingSlot? = nil
	for _, r in ringPool do
		if not r.active then
			chosen = r
			break
		end
		if not oldest or r.elapsed > oldest.elapsed then
			oldest = r
		end
	end
	local slot = chosen or oldest
	if not slot then
		return
	end
	slot.active = true
	slot.elapsed = 0
	slot.duration = if isHit then 0.42 else 0.48
	slot.startSize = 1.6
	slot.endSize = if isHit then 15 else 12.5
	slot.part.CFrame = CFrame.new(worldPos)
	slot.outerStroke.Color = if isHit then HIT_RING_COLOR else profile.ring
	slot.outerStroke.Thickness = 6
	slot.outerStroke.Transparency = 0.08
	slot.innerStroke.Color = RING_INNER_COLOR
	slot.innerStroke.Thickness = 4
	slot.innerStroke.Transparency = 0.15
	slot.bb.Size = UDim2.fromScale(slot.startSize, slot.startSize)
	slot.bb.Enabled = true
end

local function spawnImpactBurst(worldPos: Vector3)
	ensureWorldPool()
	local chosen: ImpactSlot? = nil
	local oldest: ImpactSlot? = nil
	for _, imp in impactPool do
		if not imp.active then
			chosen = imp
			break
		end
		if not oldest or imp.lightLeft < oldest.lightLeft then
			oldest = imp
		end
	end
	local slot = chosen or oldest
	if not slot then
		return
	end
	slot.active = true
	slot.part.CFrame = CFrame.new(worldPos)
	slot.sparks:Emit(28)
	slot.lightLeft = IMPACT_LIGHT_DURATION
	slot.light.Brightness = IMPACT_LIGHT_BRIGHTNESS
	slot.light.Enabled = true
end

local function triggerHitFlash()
	ensureGui()
	hitFlashAlpha = HIT_FLASH_MAX_ALPHA
end

----------------------------------------------------------------------------
-- Deterministic shower schedule + meteor spawning
----------------------------------------------------------------------------
local function buildPlans(event: HazardEvents.Event)
	table.clear(plans)
	nextPlanIdx = 1
	fromSide = if event.dirX < 0 then 1 else -1

	local rng = Random.new(event.id * 7919 + 101)
	local duration = math.max(1, event.t1 - event.t0)
	local t = 0.35
	local idx = 0
	local postWarmupAimIdx = 0
	while t < duration do
		local flightTime = rng:NextNumber(profile.flight.min, profile.flight.max)
		if t + flightTime > duration - 0.1 then
			break
		end
		idx += 1
		local isWarmup = t < WARMUP_DURATION
		local isAimed = idx % 3 == 0
		local angleRad = math.rad(rng:NextNumber(profile.angle.min, profile.angle.max))
		local perpSign = if rng:NextInteger(0, 1) == 0 then -1 else 1
		local radius = rng:NextNumber(profile.radius.min, profile.radius.max)

		local mode: MeteorMode = "random"
		local fracX = 0
		local fracY = 0
		local perpOffset = 0
		local telegraphTime = PATH_TELEGRAPH_TIME

		if isAimed then
			if isWarmup then
				mode = "nearMiss"
				perpOffset = perpSign * rng:NextNumber(SAFE_CLEARANCE, NEAR_MISS_BAND_MAX)
			else
				postWarmupAimIdx += 1
				local isDanger = postWarmupAimIdx >= DANGER_AIMED_FIRST
					and (postWarmupAimIdx - DANGER_AIMED_FIRST) % DANGER_AIMED_EVERY == 0
				if isDanger then
					mode = "danger"
					perpOffset = rng:NextNumber(-DANGER_OFFSET_MAX, DANGER_OFFSET_MAX)
					telegraphTime = DANGER_PATH_TELEGRAPH_TIME
				else
					mode = "nearMiss"
					perpOffset = perpSign * rng:NextNumber(NEAR_MISS_BAND_MIN, NEAR_MISS_BAND_MAX)
				end
			end
		else
			fracX = rng:NextNumber(-0.36, 0.36)
			fracY = rng:NextNumber(-0.34, 0.34)
		end

		table.insert(plans, {
			telegraphAt = math.max(0, t - telegraphTime),
			launchAt = t,
			flightTime = flightTime,
			angleRad = angleRad,
			fracX = fracX,
			fracY = fracY,
			mode = mode,
			perpOffset = perpOffset,
			perpSign = perpSign,
			radius = radius,
		})
		t += rng:NextNumber(profile.gap.min, profile.gap.max)
	end
end

local function acquireMeteorSlot(): MeteorSlot?
	ensureWorldPool()
	for _, slot in meteorPool do
		if slot.state == "idle" then
			return slot
		end
	end
	return nil
end

local function beginMeteor(plan: MeteorPlan): boolean
	local slot = acquireMeteorSlot()
	if not slot then
		return false
	end

	local fs = FlightController.state
	local viewX, viewY, viewW, viewH = visibleView()
	local dirX = -fromSide * math.cos(plan.angleRad)
	local dirY = -math.sin(plan.angleRad)
	local perpX = -dirY
	local perpY = dirX

	local aimX: number
	local aimY: number
	if plan.mode == "random" then
		aimX = viewX + plan.fracX * viewW
		aimY = viewY + plan.fracY * viewH
		-- Random meteors never hit a still drone: shift out to >= HIT_RADIUS + 2 along perpendicular
		local signedPerp = (aimX - fs.x) * perpX + (aimY - fs.y) * perpY
		local absPerp = math.abs(signedPerp)
		if absPerp < SAFE_CLEARANCE then
			local pushSign = if absPerp <= 1e-4 then plan.perpSign elseif signedPerp >= 0 then 1 else -1
			local shift = SAFE_CLEARANCE - absPerp
			aimX += perpX * pushSign * shift
			aimY += perpY * pushSign * shift
		end
	else
		aimX = fs.x + perpX * plan.perpOffset
		aimY = fs.y + perpY * plan.perpOffset
	end

	local halfSpan = math.clamp(viewW * 0.56, 56, 72)
	local startX = aimX - dirX * halfSpan
	local startY = aimY - dirY * halfSpan
	local endX = aimX + dirX * halfSpan
	local endY = aimY + dirY * halfSpan
	local isDanger = plan.mode == "danger"

	slot.startX = startX
	slot.startY = startY
	slot.endX = endX
	slot.endY = endY
	slot.prevX = startX
	slot.prevY = startY
	slot.dirX = dirX
	slot.dirY = dirY
	slot.rotCF = CFrame.lookAt(Vector3.zero, Vector3.new(dirX, dirY, 0))
	slot.radius = plan.radius
	slot.isDanger = isDanger
	slot.telegraphTotal = math.max(0.05, plan.launchAt - plan.telegraphAt)
	slot.telegraphLeft = slot.telegraphTotal
	slot.flyElapsed = 0
	slot.flightTime = plan.flightTime
	slot.hitTriggered = false
	slot.nearMissTriggered = false
	slot.wasInsideNear = false
	slot.minDistSq = math.huge
	slot.closestX = aimX
	slot.closestY = aimY

	local rotZ = math.atan2(dirY, dirX)
	slot.line.Color = if isDanger then DANGER_PATH_COLOR else profile.path
	slot.line.Size = Vector3.new(halfSpan * 2, if isDanger then 0.34 else 0.24, 0.08)
	slot.line.CFrame = CFrame.new(ORIGIN.X + aimX, ORIGIN.Y + aimY, ORIGIN.Z - 0.6) * CFrame.Angles(0, 0, rotZ)
	slot.line.Transparency = if isDanger then 0.85 else 0.9

	slot.head.Transparency = 1
	slot.halo.Transparency = 1
	slot.trailCore.Enabled = false
	slot.trailOuter.Enabled = false
	slot.sparks.Enabled = false
	slot.state = "telegraph"
	return true
end

local function launchMeteor(slot: MeteorSlot)
	local startWorld = FlightController.toWorld(slot.startX, slot.startY)
	local cf = slot.rotCF + startWorld

	slot.head.Size = Vector3.one * slot.radius
	slot.halo.Size = Vector3.one * (slot.radius * 1.75)
	slot.coreA0.Position = Vector3.new(0, slot.radius * 0.42, 0)
	slot.coreA1.Position = Vector3.new(0, -slot.radius * 0.42, 0)
	slot.outerA0.Position = Vector3.new(0, slot.radius * 0.95, 0)
	slot.outerA1.Position = Vector3.new(0, -slot.radius * 0.95, 0)

	slot.head.CFrame = cf
	slot.halo.CFrame = cf
	slot.trailCore:Clear()
	slot.trailOuter:Clear()
	slot.head.Transparency = 0
	slot.halo.Transparency = 0.42
	slot.trailCore.Enabled = true
	slot.trailOuter.Enabled = true
	slot.sparks.Enabled = true

	slot.prevX = slot.startX
	slot.prevY = slot.startY
	slot.flyElapsed = 0
	slot.state = "flying"
end

----------------------------------------------------------------------------
-- Hit & near-miss handling
----------------------------------------------------------------------------
local function triggerNearMiss(event: HazardEvents.Event, x: number, y: number)
	local worldPos = FlightController.toWorld(x, y)
	HazardClient.nearMiss(event)
	AudioController.play("MeteorWhoosh", { position = worldPos, pitch = profile.pitch })
	spawnShockwave(worldPos, false)
	CameraController.shake(0.25)
end

local function triggerDirectHit(event: HazardEvents.Event, slot: MeteorSlot, x: number, y: number): boolean
	local now = HazardClient.clock()
	if hitsDealt >= profile.maxHits or (now - lastHitAt) < profile.hitGap + HIT_GAP_SLACK then
		return false
	end
	lastHitAt = now

	local worldPos = FlightController.toWorld(x, y)
	HazardClient.hit(event)
	AudioController.play("MeteorImpact", { pitch = profile.pitch })
	CameraController.shake(0.55)
	triggerHitFlash()
	spawnShockwave(worldPos, true)
	spawnImpactBurst(worldPos)
	FlightController.impulse(slot.dirX * HIT_KNOCKBACK, slot.dirY * HIT_KNOCKBACK)
	return true
end

local function checkMeteorProximity(slot: MeteorSlot, currX: number, currY: number, dx: number, dy: number)
	local event = activeEvent
	if not event or slot.hitTriggered or slot.nearMissTriggered then
		return
	end

	local segX = currX - slot.prevX
	local segY = currY - slot.prevY
	local segLenSq = segX * segX + segY * segY
	local u = 0
	if segLenSq > 1e-6 then
		u = math.clamp(((dx - slot.prevX) * segX + (dy - slot.prevY) * segY) / segLenSq, 0, 1)
	end
	local closeX = slot.prevX + segX * u
	local closeY = slot.prevY + segY * u
	local distX = dx - closeX
	local distY = dy - closeY
	local distSq = distX * distX + distY * distY

	if distSq <= HIT_RADIUS_SQ then
		slot.hitTriggered = true
		slot.nearMissTriggered = true
		if triggerDirectHit(event, slot, closeX, closeY) then
			parkMeteor(slot)
		else
			triggerNearMiss(event, closeX, closeY)
		end
		return
	end

	if distSq <= NEAR_MISS_RADIUS_SQ then
		slot.wasInsideNear = true
		if distSq < slot.minDistSq then
			slot.minDistSq = distSq
			slot.closestX = closeX
			slot.closestY = closeY
		end
	end

	if slot.wasInsideNear then
		local passed = (currX - dx) * slot.dirX + (currY - dy) * slot.dirY >= 0
		if passed then
			slot.nearMissTriggered = true
			triggerNearMiss(event, slot.closestX, slot.closestY)
		end
	end
end

----------------------------------------------------------------------------
-- Shower & run lifecycle
----------------------------------------------------------------------------
local function warnOnce()
	if warnedForEvent then
		return
	end
	warnedForEvent = true
	HUDController.warning(profile.warning, "danger")
end

local function onTelegraph(event: HazardEvents.Event)
	if not useProfile(event.kind) then
		return
	end
	activeEvent = event
	eventPhase = "telegraph"
	warnedForEvent = false
	hitsDealt = 0
	lastHitAt = -math.huge
	buildPlans(event)
	ensureWorldPool()

	local fs = FlightController.state
	if fs.active and not fs.diving and inBand(fs.y) then
		ensureGui()
		warnOnce()
		setMood("Tension", profile.telegraph)
	end
end

local function onStrike(event: HazardEvents.Event)
	if PROFILES[event.kind] == nil then
		return
	end
	if not activeEvent or activeEvent.id ~= event.id then
		useProfile(event.kind)
		activeEvent = event
		warnedForEvent = false
		hitsDealt = 0
		lastHitAt = -math.huge
		buildPlans(event)
		ensureWorldPool()
	end
	eventPhase = "striking"

	local fs = FlightController.state
	if fs.active and not fs.diving and inBand(fs.y) then
		ensureGui()
		warnOnce()
		setMood("Danger")
	end
end

local function onHullChanged(_hull: number, _hullMax: number, event: HazardEvents.Event?)
	if event and activeEvent and event.id == activeEvent.id then
		hitsDealt += 1
	end
end

local function onEnded(event: HazardEvents.Event)
	if PROFILES[event.kind] == nil then
		return
	end
	if activeEvent and activeEvent.id ~= event.id then
		return
	end
	activeEvent = nil
	eventPhase = "none"
	table.clear(plans)
	nextPlanIdx = 1
	parkTelegraphMeteors()
	setMood("none")
end

local function cleanupRun()
	wasFlightActive = false
	activeEvent = nil
	eventPhase = "none"
	warnedForEvent = false
	hitsDealt = 0
	lastHitAt = -math.huge
	table.clear(plans)
	nextPlanIdx = 1
	glowAlpha = 0
	hitFlashAlpha = 0
	setMood("none")
	destroyWorldPool()
	if gui then
		gui.Enabled = false
	end
	if leftGlow then
		leftGlow.BackgroundTransparency = 1
	end
	if rightGlow then
		rightGlow.BackgroundTransparency = 1
	end
	if hitFlashFrame then
		hitFlashFrame.BackgroundTransparency = 1
	end
end

----------------------------------------------------------------------------
-- Per-frame update
----------------------------------------------------------------------------
local function updateRings(dt: number)
	for _, r in ringPool do
		if not r.active then
			continue
		end
		r.elapsed += dt
		local u = math.clamp(r.elapsed / r.duration, 0, 1)
		if u >= 1 then
			parkRing(r)
		else
			local ease = 1 - (1 - u) * (1 - u)
			local sz = r.startSize + (r.endSize - r.startSize) * ease
			r.bb.Size = UDim2.fromScale(sz, sz)
			r.outerStroke.Transparency = 0.08 + 0.92 * u
			r.outerStroke.Thickness = 6 - 4.2 * u
			r.innerStroke.Transparency = math.clamp(0.15 + 1.15 * u, 0, 1)
			r.innerStroke.Thickness = math.max(1, 4 - 3 * u)
		end
	end
end

local function updateImpacts(dt: number)
	for _, imp in impactPool do
		if not imp.active then
			continue
		end
		if imp.lightLeft > 0 then
			imp.lightLeft = math.max(0, imp.lightLeft - dt)
			local frac = imp.lightLeft / IMPACT_LIGHT_DURATION
			imp.light.Brightness = IMPACT_LIGHT_BRIGHTNESS * frac
			if imp.lightLeft <= 0 then
				imp.light.Enabled = false
				imp.active = false
			end
		else
			imp.active = false
		end
	end
end

local function updateOverlay(dt: number, inZoneNow: boolean)
	local targetGlow = 0
	if inZoneNow and activeEvent then
		if eventPhase == "telegraph" then
			targetGlow = 0.24 + 0.12 * (0.5 + 0.5 * math.sin(fxClock * 5.2))
		elseif eventPhase == "striking" then
			targetGlow = 0.14 + 0.08 * (0.5 + 0.5 * math.sin(fxClock * 3.0))
		end
	end

	local rate = if targetGlow > glowAlpha then 2.4 else 1.8
	local stepAmt = rate * dt
	if glowAlpha < targetGlow then
		glowAlpha = math.min(targetGlow, glowAlpha + stepAmt)
	else
		glowAlpha = math.max(targetGlow, glowAlpha - stepAmt)
	end

	if hitFlashAlpha > 0 then
		hitFlashAlpha = math.max(0, hitFlashAlpha - (HIT_FLASH_MAX_ALPHA / HIT_FLASH_DURATION) * dt)
	end

	local visible = glowAlpha > 0.002 or hitFlashAlpha > 0.002
	if not visible then
		if gui and gui.Enabled then
			gui.Enabled = false
		end
		return
	end

	local g = ensureGui()
	g.Enabled = true

	if leftGlow and rightGlow then
		if fromSide == -1 then
			leftGlow.BackgroundTransparency = 1 - glowAlpha
			rightGlow.BackgroundTransparency = 1
		else
			rightGlow.BackgroundTransparency = 1 - glowAlpha
			leftGlow.BackgroundTransparency = 1
		end
	end
	if hitFlashFrame then
		hitFlashFrame.BackgroundTransparency = 1 - hitFlashAlpha
	end
end

local function step(rawDt: number)
	local fs = FlightController.state
	if not fs.active then
		if wasFlightActive or activeEvent or worldFolder or glowAlpha > 0 or hitFlashAlpha > 0 then
			cleanupRun()
		end
		return
	end
	wasFlightActive = true

	local dt = math.min(rawDt, 0.1)
	local moveDt = dt * TimeScale.get()
	fxClock += dt

	-- meteors stay live on the re-entry descent (#67); the locked tow dive / explosion skip them
	local inZoneNow = not fs.locked and fs.hull > 0 and inBand(fs.y)
	local event = activeEvent

	-- Handle entering/leaving the MeteorShower altitude band mid-event
	if event then
		if inZoneNow then
			if eventPhase == "telegraph" then
				warnOnce()
				local left = math.max(0.5, event.t0 - HazardClient.clock())
				setMood("Tension", left)
			elseif eventPhase == "striking" then
				warnOnce()
				setMood("Danger")
			end
		else
			setMood("none")
		end

		-- Spawn deterministic waves during the active shower window while inside the band
		if eventPhase == "striking" then
			local showerElapsed = HazardClient.clock() - event.t0
			while nextPlanIdx <= #plans and plans[nextPlanIdx].telegraphAt <= showerElapsed do
				local plan = plans[nextPlanIdx]
				if inZoneNow and not beginMeteor(plan) then
					break
				end
				nextPlanIdx += 1
			end
		end
	end

	-- Advance active meteors
	for _, slot in meteorPool do
		if slot.state == "telegraph" then
			slot.telegraphLeft -= moveDt
			local p = 1 - math.clamp(slot.telegraphLeft / slot.telegraphTotal, 0, 1)
			local pulse = math.sin(p * math.pi)
			slot.line.Transparency = if slot.isDanger then 0.85 - 0.45 * pulse else 0.9 - 0.28 * pulse
			if slot.telegraphLeft <= 0 then
				launchMeteor(slot)
			end
		elseif slot.state == "flying" then
			slot.flyElapsed += moveDt
			local alpha = math.clamp(slot.flyElapsed / slot.flightTime, 0, 1)
			local currX = slot.startX + (slot.endX - slot.startX) * alpha
			local currY = slot.startY + (slot.endY - slot.startY) * alpha

			local cf = slot.rotCF + FlightController.toWorld(currX, currY)
			slot.head.CFrame = cf
			slot.halo.CFrame = cf

			if slot.line.Transparency < 1 then
				slot.line.Transparency = math.min(1, slot.line.Transparency + moveDt * 3.5)
			end

			if inZoneNow then
				checkMeteorProximity(slot, currX, currY, fs.x, fs.y)
			end

			if slot.state == "flying" then
				slot.prevX = currX
				slot.prevY = currY
				if alpha >= 1 then
					if
						slot.wasInsideNear
						and not slot.nearMissTriggered
						and not slot.hitTriggered
						and inZoneNow
						and event
					then
						slot.nearMissTriggered = true
						triggerNearMiss(event, slot.closestX, slot.closestY)
					end
					parkMeteor(slot)
				end
			end
		end
	end

	updateRings(dt)
	updateImpacts(dt)
	updateOverlay(dt, inZoneNow)
end

function MeteorHazard.init()
	HazardEvents.Telegraph:Connect(onTelegraph)
	HazardEvents.Strike:Connect(onStrike)
	HazardEvents.Ended:Connect(onEnded)
	HazardEvents.HullChanged:Connect(onHullChanged)
	RunService.Heartbeat:Connect(step)
end

return MeteorHazard
