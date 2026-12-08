--!strict
-- AscentController (Stage 4 #154): films the rocket ascent after ignition, side-on.
--   AscentStart(rocket?, seconds) -> clone the rocket for this engine level (or build a simple
--   placeholder) on <your plot>.LaunchPad.RocketMount and fly it up on an ease-in curve;
--   alpha ~0.85 -> the upper stage pops off with a puff, the drone slides out of `DroneBay` and
--   its rotors spin up; the camera moves from the rocket to the drone;
--   Separation -> keep filming the drone until the flight camera takes over (blendToFlight, or
--   enterFlight after a fade), then clean up. If the flight never starts (aborted launch), the
--   camera goes back to the character.
-- (#353) The climb is 7 s: the camera holds one close frame on the rocket (#801); a 3D cloud layer
-- (built per launch from Map.CloudSea's cloud mesh, client only) sits across the rocket's path, so
-- the rocket is seen entering it and coming out above; the flame, smoke and a small camera shake
-- grow with the speed. The cloud curtain (CloudTransition) only starts after that.
-- ExpeditionController drives the sequence and fires AscentProgress; this module only listens
-- (contract #150) and keeps its own clock for smooth motion. One RenderStepped connection,
-- only while a launch is running; nothing is allocated per frame except value types.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Balance = require(ReplicatedStorage.Shared.Config.Balance)
local Drone = require(ReplicatedStorage.Shared.Config.Drone)
local Rocket = require(ReplicatedStorage.Shared.Config.Rocket)

local Controllers = script.Parent
local LaunchEvents = require(Controllers.LaunchEvents)
local CameraController = require(Controllers.CameraController)
local FlightController = require(Controllers.FlightController)
local DataController = require(Controllers.DataController)
local PlotLocator = require(Controllers.PlotLocator)
local AscentDebris = require(Controllers.AscentDebris)
local SkinFx = require(Controllers.SkinFx)

local AscentController = {}

local CLIMB = 300 -- studs climbed over the whole ascent (ease-in: slow lift-off, fast at the end)
-- the 3D cloud layer the rocket flies through, as fractions of this launch's climb height
local CLOUD_BOTTOM, CLOUD_TOP = 0.46, 0.62
local CLOUD_COUNT = 18
local CLOUD_COLOR = Color3.fromRGB(242, 238, 248)
local SHAKE_MIN, SHAKE_MAX = 0.02, 0.09 -- camera shake while climbing, by speed
local SEPARATE_AT = 0.85 -- ascent alpha of the separation
local SLIDE_SPEED = 14 -- studs/s the drone leaves the bay with
local LEAD_MAX = 6 -- studs the focus leads the climbing rocket
local LEAD_EASE_OUT = 0.4 -- s to remove the lead after the release
local FOCUS_TO_DRONE = 0.55 -- s for the camera focus to move from the rocket to the drone
local HANDOVER_WAIT = 2.5 -- s after Separation without a flight camera = aborted launch
local ROTOR_MAX = 38 -- rad/s once spun up
local ROTOR_SPINUP = 0.6 -- s
local UPPER_GRAVITY = 60 -- studs/s^2 on the popped-off upper stage

local PLACEHOLDER_WHITE = Color3.fromRGB(236, 240, 246)
local PLACEHOLDER_ACCENT = Color3.fromRGB(255, 140, 92)
local PLACEHOLDER_DARK = Color3.fromRGB(56, 66, 86)
local FLAME = Color3.fromRGB(255, 196, 110)
local GOLD = Color3.fromRGB(255, 214, 80)
local COUGH_GREY = Color3.fromRGB(118, 118, 132)

-- The launch grade (MinigameResult, fired before AscentStart) changes how the climb LOOKS only;
-- the server applies the real bonus/penalty. Every grade takes the same time (the run clock is
-- tied to Rocket.ascentSeconds): the difference is in the shape of the curve.
--   power: height = CLIMB * a^power (a = 0..1): < 2 = quicker off the pad, > 2 = sluggish start
--   lean:  degrees it leans toward orbit at the end (a Perfect launch climbs straighter)
--   flame: scale of the engine flame (size and rate)
--   climb: how high it gets by the end of the ascent (x CLIMB): a Perfect launch goes higher in the
--          same time, a Bad one lower, so a sluggish start never ends in a faster finish
type GradeLook = { power: number, lean: number, flame: number, climb: number }
local GRADE_LOOK: { [string]: GradeLook } = {
	Perfect = { power = 1.6, lean = 3, flame = 1.35, climb = 1.15 },
	Good = { power = 2, lean = 6, flame = 1, climb = 1 },
	Bad = { power = 2.4, lean = 6, flame = 0.7, climb = 0.85 },
}
local COUGHS = { 0.15, 0.5, 0.9 } -- Bad: soft grey puffs + a small shake at these times (s)
local WOBBLE_DEG, WOBBLE_HZ, WOBBLE_DECAY = 4, 1.4, 1.1 -- Bad: a gentle roll that settles
local GLOW_SECONDS = 0.9 -- Perfect: one soft golden glow at lift-off (no flashing)

type Rotor = { motor: Motor6D, base: CFrame, axis: Vector3, dir: number }

-- one launch at a time; everything is cleared in cleanup()
local conn: RBXScriptConnection? = nil
local folder: Folder? = nil
local rocket: Model? = nil
local upper: BasePart? = nil -- the popped-off upper stage (moved by hand)
local droneRoot: BasePart? = nil
local rotors: { Rotor } = {}
local puff: ParticleEmitter? = nil

local startCF = CFrame.identity -- rocket pivot on the pad
local bayOffset = CFrame.identity -- DroneBay relative to the rocket pivot
local slideDir = Vector3.xAxis
local seconds = Rocket.ascentSeconds
local t = 0
local t0 = 0 -- os.clock() at AscentStart
local separatedAt = -1 -- t of the separation, -1 = not yet
local leadStuds = 0 -- how far the focus leads the rocket (studs); eased out after the release
local grade = "Good" -- the grade of the ascent in progress
local pendingGrade = "Good" -- from MinigameResult; taken by the next AscentStart, then reset
local look: GradeLook = GRADE_LOOK.Good
local coughsDone = 0
local coughEmitter: ParticleEmitter? = nil
local glowLight: PointLight? = nil
local separationSignalAt = -1 -- t of LaunchEvents.Separation, -1 = not yet
local dronePos = Vector3.zero
local droneVel = Vector3.zero
local upperVel = Vector3.zero
local upperSpin = 0
local rotorAngle = 0
type Flame = { e: ParticleEmitter, rate: number }
local flames: { Flame } = {} -- flame + smoke emitters with their base rates (scaled by speed)
local topSpeed = 1 -- climb speed at the end of the ascent (for the speed scaling)

----------------------------------------------------------------------------
-- models
----------------------------------------------------------------------------
local function part(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, shape: Enum.PartType?)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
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

-- A simple low-poly rocket in the model contract's shape (Body, Exhaust1, DroneBay, UpperStage)
-- so the launch still reads when the Studio model (#151) is missing. Pivot = base of the body.
local function buildPlaceholder(): Model
	local m = Instance.new("Model")
	m.Name = "RocketPlaceholder"
	local up = CFrame.Angles(0, 0, math.rad(90)) -- cylinders point along X; turn them upright
	local body =
		part(m, "Body", Vector3.new(14, 5, 5), CFrame.new(0, 7, 0) * up, PLACEHOLDER_WHITE, Enum.PartType.Cylinder)
	part(m, "Band", Vector3.new(1.2, 5.2, 5.2), CFrame.new(0, 3, 0) * up, PLACEHOLDER_ACCENT, Enum.PartType.Cylinder)
	part(
		m,
		"Window",
		Vector3.new(0.4, 1.8, 1.8),
		CFrame.new(0, 10, 2.45) * CFrame.Angles(0, math.rad(90), 0),
		PLACEHOLDER_DARK,
		Enum.PartType.Cylinder
	)
	for i = 0, 2 do
		local a = math.rad(120 * i + 30)
		part(
			m,
			"Fin",
			Vector3.new(0.5, 4, 2.6),
			CFrame.new(math.sin(a) * 3.2, 1.6, math.cos(a) * 3.2) * CFrame.Angles(0, a + math.rad(90), 0),
			PLACEHOLDER_ACCENT
		)
	end
	part(m, "Nozzle", Vector3.new(1.4, 3, 3), CFrame.new(0, -0.6, 0) * up, PLACEHOLDER_DARK, Enum.PartType.Cylinder)
	-- upper stage: a nose cone (stacked cylinders, low-poly look) welded on top
	local nose = part(
		m,
		"UpperStage",
		Vector3.new(2.4, 4.6, 4.6),
		CFrame.new(0, 15.2, 0) * up,
		PLACEHOLDER_ACCENT,
		Enum.PartType.Cylinder
	)
	part(nose, "Tip", Vector3.new(1.8, 3, 3), CFrame.new(0, 17.3, 0) * up, PLACEHOLDER_ACCENT, Enum.PartType.Cylinder)
	part(
		nose,
		"Point",
		Vector3.new(1.2, 1.4, 1.4),
		CFrame.new(0, 18.7, 0) * up,
		PLACEHOLDER_WHITE,
		Enum.PartType.Cylinder
	)
	m.PrimaryPart = body

	local ex = Instance.new("Attachment")
	ex.Name = "Exhaust1"
	ex.CFrame = body.CFrame:ToObjectSpace(CFrame.new(0, -2, 0))
	ex.Parent = body
	local bay = Instance.new("Attachment")
	bay.Name = "DroneBay"
	-- the bay faces +X so the drone slides out sideways across the screen
	bay.CFrame = body.CFrame:ToObjectSpace(CFrame.lookAt(Vector3.new(0, 12.2, 0), Vector3.new(1, 12.2, 0)))
	bay.Parent = body
	body.PivotOffset = body.CFrame:ToObjectSpace(CFrame.new(0, -2, 0)) -- pivot = base of the rocket
	return m
end

local function prepare(m: Model)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
end

-- Stage1..4 folders: show as many as the engine level unlocks (Rocket.engineVisuals)
local function applyEngineVisuals(m: Model, engineLevel: number)
	local shown = Rocket.visualStage(engineLevel)
	for i = 1, 4 do
		local f = m:FindFirstChild("Stage" .. i)
		if f then
			local visible = i <= shown
			for _, d in f:GetDescendants() do
				if d:IsA("BasePart") then
					d.LocalTransparencyModifier = if visible then 0 else 1
				elseif d:IsA("ParticleEmitter") or d:IsA("Light") or d:IsA("Beam") then
					(d :: any).Enabled = visible
				end
			end
		end
	end
end

local function engineLevel(): number
	local data = DataController.get()
	local lvl = data and data.rocket and data.rocket.engine
	return if typeof(lvl) == "number" then lvl else 1
end

-- Propulsion Tech (#337): a tech with its own rocket tier (Orbital Booster = T3) shows that model
local function rocketTech(): string?
	local data = DataController.get()
	local tech = data and data.rocket and data.rocket.tech
	return if typeof(tech) == "string" then tech else nil
end

local function rocketTemplate(): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local rockets = assets and assets:FindFirstChild("Rockets")
	if not rockets then
		return nil
	end
	local name = Rocket.tierFor(engineLevel(), rocketTech()).model
	-- QA (Studio only, visuals only): workspace:SetAttribute("ForceRocketTier", "T1" | "T2" | "T3")
	-- flies that model, e.g. to check the ascent debris hits (#399) on every tier in a Chapter 2 run
	local forced = if RunService:IsStudio() then workspace:GetAttribute("ForceRocketTier") else nil
	if typeof(forced) == "string" and rockets:FindFirstChild(forced) then
		name = forced
	end
	local m = rockets:FindFirstChild(name) or rockets:FindFirstChild("T1")
	return if m and m:IsA("Model") and m.PrimaryPart then m else nil
end

-- pad pose: <your plot>.LaunchPad.RocketMount (PlotLocator), else the pad itself, else beside the player
local function padCFrame(): (CFrame, number?)
	local base = PlotLocator.root()
	local pad = base and base:FindFirstChild("LaunchPad")
	local mount = pad and pad:FindFirstChild("RocketMount", true)
	if mount and mount:IsA("Attachment") then
		local yaw = mount:GetAttribute("CameraYaw")
		return mount.WorldCFrame, if typeof(yaw) == "number" then yaw else nil
	end
	if pad and pad:IsA("BasePart") then
		return CFrame.new(pad.Position + Vector3.new(0, pad.Size.Y / 2, 0)), nil
	elseif pad and pad:IsA("Model") then
		local cf, size = pad:GetBoundingBox()
		return CFrame.new(cf.Position + Vector3.new(0, size.Y / 2, 0)), nil
	end
	local char = Players.LocalPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local at = if hrp then hrp.Position + Vector3.new(0, -3, -60) else Vector3.new(0, 0, -60)
	return CFrame.new(at), nil
end

local function addExhaust(m: Model)
	local found = false
	-- Skin Bay (#622): the equipped rocket skin's flame and smoke colours (Default = the classic look)
	local skinPresets = SkinFx.presets(Players.LocalPlayer, "rocket")
	local flamePreset, trailPreset = skinPresets.flame, skinPresets.trail
	local flameTail = if flamePreset then flamePreset.color else FLAME
	local flameCore = if flamePreset then flamePreset.accent else Color3.new(1, 1, 0.9)
	local smokeColor = if trailPreset then trailPreset.color else Color3.fromRGB(245, 245, 250)
	for _, d in m:GetDescendants() do
		-- only exhausts on visible parts: booster exhausts live on the booster bells (Stage2), which
		-- applyEngineVisuals hides below their engine level, so a hidden booster never fires
		local holder = d.Parent
		-- (LocalTransparencyModifier only: a transparent helper part may still hold a real exhaust)
		local hidden = holder ~= nil and holder:IsA("BasePart") and holder.LocalTransparencyModifier >= 1
		if d:IsA("Attachment") and string.sub(d.Name, 1, 7) == "Exhaust" and not hidden then
			found = true
			local fire = Instance.new("ParticleEmitter")
			fire.Name = "AscentFlame"
			fire.Color = ColorSequence.new(flameCore, flameTail)
			fire.LightEmission = 1
			fire.LightInfluence = 0
			fire.EmissionDirection = Enum.NormalId.Bottom
			fire.Speed = NumberRange.new(16, 24)
			fire.SpreadAngle = Vector2.new(10, 10)
			fire.Lifetime = NumberRange.new(0.25, 0.4)
			fire.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.6), NumberSequenceKeypoint.new(1, 0.4) })
			fire.Transparency =
				NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
			fire.Rate = 90
			fire.Parent = d
			local smoke = Instance.new("ParticleEmitter")
			smoke.Name = "AscentSmoke"
			smoke.Color = ColorSequence.new(smokeColor)
			smoke.LightInfluence = 0.6
			smoke.EmissionDirection = Enum.NormalId.Bottom
			smoke.Speed = NumberRange.new(6, 10)
			smoke.SpreadAngle = Vector2.new(25, 25)
			smoke.Lifetime = NumberRange.new(1.2, 1.8)
			smoke.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 7) })
			smoke.Transparency =
				NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) })
			smoke.Rate = 30
			smoke.Parent = d
			local light = Instance.new("PointLight")
			light.Color = flameTail
			light.Range = 18
			light.Brightness = 2
			light.Shadows = false
			light.Parent = d
		end
	end
	return found
end

local function makePuff(parent: Instance): ParticleEmitter
	local a = Instance.new("Attachment")
	a.Name = "SeparationPuff"
	a.Parent = parent
	local e = Instance.new("ParticleEmitter")
	e.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255))
	e.LightInfluence = 0.5
	e.Speed = NumberRange.new(6, 14)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Lifetime = NumberRange.new(0.5, 0.9)
	e.Drag = 4
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.5), NumberSequenceKeypoint.new(1, 5) })
	e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
	e.Rate = 0
	e.Parent = a
	return e
end

local function spawnDrone(parent: Instance, at: CFrame)
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local drones = assets and assets:FindFirstChild("Drones")
	local tpl = Drone.resolveModel(drones, Drone.tierFor(rocketTech()))
	if not (tpl and tpl:IsA("Model") and tpl.PrimaryPart) then
		return
	end
	local m = tpl:Clone()
	m.Name = "AscentDrone"
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
	local root = m.PrimaryPart :: BasePart
	root.Anchored = true -- the other parts hang on the root's welds / rotor Motor6Ds
	table.clear(rotors)
	local rotorFolder = m:FindFirstChild("Rotors")
	if rotorFolder then
		local i = 0
		for _, r in rotorFolder:GetChildren() do
			local hub = r:FindFirstChild("Hub")
			local motor = hub and hub:FindFirstChild("Spin")
			if hub and motor and motor:IsA("Motor6D") then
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
	end
	droneRoot = root
	dronePos = at.Position
	m:PivotTo(CFrame.new(dronePos))
	m.Parent = parent
end

----------------------------------------------------------------------------
-- sequence
----------------------------------------------------------------------------
local function cleanup()
	if conn then
		conn:Disconnect()
	end
	conn = nil
	if folder then
		folder:Destroy()
	end
	folder, rocket, upper, droneRoot, puff = nil, nil, nil, nil, nil
	table.clear(rotors)
	table.clear(flames)
	coughEmitter, glowLight, coughsDone = nil, nil, 0
end

local function ease(a: number): number
	return math.max(a, 0) ^ look.power -- ease-in; the grade sets the power (Good = a^2)
end

-- climb speed (studs/s) at ascent time tt: d/dt of CLIMB * (tt / seconds)^power
local function climbSpeed(tt: number): number
	local a = math.max(tt, 1e-3) / seconds
	return CLIMB * look.climb * look.power * a ^ (look.power - 1) / seconds
end

local function rocketCFrame(a: number): CFrame
	-- a gentle lean away from the pad in the last part (it reads as heading for orbit)
	local lean = math.rad(look.lean) * math.max(0, (a - 0.5) / 0.5) ^ 2
	local pose = startCF * CFrame.new(0, CLIMB * look.climb * ease(a), 0) * CFrame.Angles(0, 0, -lean)
	if grade == "Bad" then
		-- a wobbly start: a soft roll that dies out within a couple of seconds (never violent)
		local tt = a * seconds
		local amp = math.rad(WOBBLE_DEG) * math.exp(-tt * WOBBLE_DECAY)
		local w = tt * WOBBLE_HZ * 2 * math.pi
		pose *= CFrame.Angles(amp * 0.4 * math.sin(w * 1.3), 0, amp * math.sin(w))
	end
	return pose
end

-- the grade's look on the engines: flame scale; Perfect adds a gold spark trail and a soft glow,
-- Bad gets a grey "cough" emitter on the main nozzle
local function applyGradeLook(m: Model)
	local main: Attachment? = nil
	for _, d in m:GetDescendants() do
		if d:IsA("ParticleEmitter") and d.Name == "AscentFlame" then
			local k = look.flame
			d.Size =
				NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.6 * k), NumberSequenceKeypoint.new(1, 0.4 * k) })
			d.Rate = 90 * k
			if
				grade == "Perfect" and SkinFx.isDefault("flame", SkinFx.presets(Players.LocalPlayer, "rocket").flame)
			then
				-- a golden flame (warm core, gold tail); full light emission washes it to white
				d.Color = ColorSequence.new(Color3.fromRGB(255, 232, 150), Color3.fromRGB(255, 176, 40))
				d.LightEmission = 0.5
			end
			local holder = d.Parent
			if holder and holder:IsA("Attachment") and holder.Name == "Exhaust1" then
				main = holder
			end
		end
	end
	if not main then
		return
	end
	if grade == "Perfect" then
		local sparks = Instance.new("ParticleEmitter")
		sparks.Name = "PerfectSparks"
		sparks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
		sparks.Color = ColorSequence.new(GOLD, Color3.fromRGB(255, 244, 200))
		sparks.LightEmission = 1
		sparks.LightInfluence = 0
		sparks.EmissionDirection = Enum.NormalId.Bottom
		sparks.Speed = NumberRange.new(8, 14)
		sparks.SpreadAngle = Vector2.new(18, 18)
		sparks.Lifetime = NumberRange.new(0.6, 1.1)
		sparks.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.2), NumberSequenceKeypoint.new(1, 0) })
		sparks.Rate = 70
		sparks.Parent = main
		local glow = Instance.new("PointLight")
		glow.Name = "PerfectGlow"
		glow.Color = GOLD
		glow.Range = 26
		glow.Brightness = 0
		glow.Shadows = false
		glow.Parent = main
		glowLight = glow
	elseif grade == "Bad" then
		local cough = Instance.new("ParticleEmitter")
		cough.Name = "BadCough"
		cough.Texture = "rbxasset://textures/particles/smoke_main.dds"
		cough.Color = ColorSequence.new(COUGH_GREY)
		cough.LightInfluence = 0.5
		cough.EmissionDirection = Enum.NormalId.Bottom
		cough.Speed = NumberRange.new(6, 11)
		cough.SpreadAngle = Vector2.new(85, 85)
		cough.Lifetime = NumberRange.new(0.9, 1.4)
		cough.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 3.5), NumberSequenceKeypoint.new(1, 8) })
		cough.Transparency =
			NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
		cough.Rate = 0
		cough.Enabled = false
		cough.Parent = main
		coughEmitter = cough
	end
end

local function separate(now: CFrame)
	separatedAt = t
	local m = rocket
	if not m or not folder then
		return
	end
	-- the upper stage pops off (a child named UpperStage on the model, if it has one)
	local us = m:FindFirstChild("UpperStage", true)
	local usPart: BasePart? = nil
	if us and us:IsA("BasePart") then
		usPart = us
	elseif us and us:IsA("Model") and us.PrimaryPart then
		usPart = us.PrimaryPart
	end
	local rocketVel = startCF.UpVector * climbSpeed(t)
	if us and usPart then
		-- take the stage off the rocket and weld it to one part so it moves as one piece
		us.Parent = folder
		for _, d in us:GetDescendants() do
			if d:IsA("BasePart") and d ~= usPart then
				local w = Instance.new("WeldConstraint")
				w.Part0, w.Part1 = usPart, d
				w.Parent = usPart
				d.Anchored = false
			end
		end
		usPart.Anchored = true
		upper = usPart
		upperVel = rocketVel * 0.8 + Vector3.new(-9, 4, 0)
		upperSpin = 0
	end
	local p = puff
	if p then
		p:Emit(24)
	end
	-- the drone leaves the bay with the rocket's speed plus a sideways slide
	local bay = now * bayOffset
	slideDir = bay.LookVector
	spawnDrone(folder, bay)
	droneVel = rocketVel * 0.7 + slideDir * SLIDE_SPEED
end

-- (#803) the rocket goes through the cloud layer, the camera never does: a puff fades out as the
-- camera gets within its radius, so no frame is ever filled by a single puff
local function fadeCloudsNearCamera()
	local f = folder
	local layer = f and f:FindFirstChild("CloudLayer")
	if not layer then
		return
	end
	local camPos = workspace.CurrentCamera.CFrame.Position
	for _, c in layer:GetChildren() do
		if c:IsA("BasePart") then
			-- largest dimension: the mesh is scaled and may be rotated, so its reach is unknown
			local r = math.max(c.Size.X, c.Size.Y, c.Size.Z) / 2
			local dist = (c.Position - camPos).Magnitude
			-- opaque beyond r + 20, gone inside r + 8
			local a = math.clamp((dist - (r + 8)) / 12, 0, 1)
			c.Transparency = 1 - a
		end
	end
end

local function step(rawDt: number)
	local dt = math.min(rawDt, 1 / 20) -- smoothing only; the sequence runs on the wall clock
	t = os.clock() - t0 -- like ExpeditionController's ascent timer, so a low frame rate can't lag it
	-- handover: the flight camera has taken over (blend finished or enterFlight after a fade)
	if CameraController.isFlight() then
		CameraController.exitAscent()
		cleanup()
		return
	end
	local blending = CameraController.isAscentBlending()
	if blending and not FlightController.state.active then
		-- the run closed during the blend (exitFlight was a no-op then): give the camera back
		CameraController.exitAscent()
		cleanup()
		return
	end
	if
		separationSignalAt >= 0
		and not blending
		and not FlightController.state.active
		and t - separationSignalAt > HANDOVER_WAIT
	then
		-- the flight never started (aborted launch): give the camera back
		CameraController.exitAscent()
		cleanup()
		return
	end

	local a = t / seconds -- keeps climbing past 1 until the handover
	local now = rocketCFrame(a)
	-- Chapter 2+ debris (#399): the player's sideways dodge and the hit rocking ride on top; the
	-- camera keeps following the unshifted pose (focus below), so both show on screen
	local posed = AscentDebris.applyPose(now)
	local m = rocket
	if m then
		m:PivotTo(posed)
	end
	if separatedAt < 0 and a >= SEPARATE_AT then
		separate(posed)
	end
	-- Bad: the engine coughs a few times (puff + a small shake; the flame itself never blinks)
	local cough = coughEmitter
	if cough and coughsDone < #COUGHS and t >= COUGHS[coughsDone + 1] then
		coughsDone += 1
		cough:Emit(16)
		CameraController.shake(0.18)
	end
	-- Perfect: one soft golden glow that rises and fades over GLOW_SECONDS
	local glow = glowLight
	if glow then
		local g = math.clamp(t / GLOW_SECONDS, 0, 1)
		glow.Brightness = 4 * math.sin(g * math.pi)
	end

	local focus = now.Position + now.UpVector * 8
	if separatedAt >= 0 then
		local since = t - separatedAt
		-- upper stage tumbles away
		local u = upper
		if u then
			upperVel += Vector3.new(0, -UPPER_GRAVITY * dt, 0)
			upperSpin += dt * 3
			u.CFrame = CFrame.new(u.Position + upperVel * dt) * CFrame.Angles(0, 0, upperSpin)
		end
		-- the drone settles toward the flight deploy speed (straight up, F.deploySpeed)
		local k = 1 - math.exp(-3 * dt)
		droneVel = droneVel:Lerp(Vector3.new(0, Balance.flight.deploySpeed, 0), k)
		dronePos += droneVel * dt
		local root = droneRoot
		if root then
			local tilt = math.clamp(-droneVel.X * 0.02, -0.35, 0.35)
			root.CFrame = CFrame.new(dronePos) * CFrame.Angles(0, 0, tilt)
		end
		rotorAngle += ROTOR_MAX * math.min(1, since / ROTOR_SPINUP) * dt
		for _, r in rotors do
			r.motor.C0 = r.base * CFrame.fromAxisAngle(r.axis, rotorAngle * r.dir)
		end
		-- ease the climb lead out so the focus doesn't jump when the release starts
		leadStuds = math.max(0, leadStuds - (LEAD_MAX / LEAD_EASE_OUT) * dt)
		focus += now.UpVector * leadStuds
		local f = math.clamp(since / FOCUS_TO_DRONE, 0, 1)
		focus = focus:Lerp(dronePos, f * f * (3 - 2 * f))
	elseif t > 0 then
		-- lead the rocket slightly so it sits a bit above centre as it accelerates
		local speed = climbSpeed(t)
		leadStuds = math.min(LEAD_MAX, speed * 0.04)
		focus += now.UpVector * leadStuds
		-- the engine roars harder as it speeds up: more flame and smoke, a growing rumble
		local sp = math.clamp(speed / topSpeed, 0, 1)
		for _, fl in flames do
			fl.e.Rate = fl.rate * (0.75 + 0.75 * sp)
		end
		CameraController.shake(SHAKE_MIN + (SHAKE_MAX - SHAKE_MIN) * sp)
	end

	if blending then
		CameraController.updateAscent(rawDt, FlightController.cameraTarget())
	else
		CameraController.updateAscent(rawDt, focus)
	end
	fadeCloudsNearCamera()
end

-- the cloud layer across the rocket's path: puffs around it, a few right on its line (so it is
-- seen entering one) and a couple between the camera and the rocket
local function buildCloudLayer(parent: Instance, base: CFrame, height: number, yawDeg: number?)
	local sea = workspace:FindFirstChild("Map")
	local seaFolder = sea and sea:FindFirstChild("CloudSea")
	local found = seaFolder and seaFolder:FindFirstChild("CloudMesh")
	local tpl = if found and found:IsA("BasePart") and found.Archivable then found else nil
	local rng = Random.new(math.floor(os.clock() * 1000) % 100000)
	local yaw = math.rad(yawDeg or 0)
	local toCam = Vector3.new(math.sin(yaw), 0, math.cos(yaw)) -- side the camera films from
	local side = Vector3.new(toCam.Z, 0, -toCam.X)
	local layer = Instance.new("Folder")
	layer.Name = "CloudLayer"
	for i = 1, CLOUD_COUNT do
		local along: number, depth: number
		if i <= 3 then
			along, depth = rng:NextNumber(-6, 6), rng:NextNumber(-6, 4) -- on the rocket's line
		elseif i <= 5 then
			along, depth = rng:NextNumber(-14, 14), rng:NextNumber(2, 8) -- in front of the rocket
		else
			along, depth = rng:NextNumber(-80, 80), rng:NextNumber(-70, 30)
		end
		local y = height * rng:NextNumber(CLOUD_BOTTOM, CLOUD_TOP)
		local pos = base.Position + side * along + toCam * depth + Vector3.new(0, y, 0)
		local width = if i <= 5 then rng:NextNumber(10, 18) else rng:NextNumber(14, 34)
		local p: BasePart
		if tpl then
			p = tpl:Clone()
			local s = tpl.Size
			p.Size = s * (width / math.max(s.X, 1))
		else
			-- no cloud mesh in this place: a flat puff (a sphere mesh can be squashed, a Ball part can't)
			local puffPart = Instance.new("Part")
			puffPart.Size = Vector3.new(width, width * 0.3, width * 0.8)
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = puffPart
			p = puffPart
		end
		p.Name = "AscentCloud"
		p.Anchored = true
		p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = false, false, false, false
		p.Color = CLOUD_COLOR
		p.CFrame = CFrame.new(pos) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0)
		p.Parent = layer
	end
	layer.Parent = parent
end

local function onAscentStart(given: unknown, secs: unknown)
	cleanup()
	grade, pendingGrade = pendingGrade, "Good"
	look = GRADE_LOOK[grade]
	seconds = if typeof(secs) == "number" and secs > 0 then secs else Rocket.ascentSeconds
	t, separatedAt, separationSignalAt = 0, -1, -1
	leadStuds = 0
	t0 = os.clock()
	rotorAngle = 0
	upperVel, droneVel = Vector3.zero, Vector3.zero

	local f = Instance.new("Folder")
	f.Name = "Ascent"
	folder = f
	local pad, yaw = padCFrame()
	startCF = pad

	local m: Model
	if typeof(given) == "Instance" and given:IsA("Model") and given.PrimaryPart then
		m = given:Clone()
	else
		local tpl = rocketTemplate()
		m = if tpl then tpl:Clone() else buildPlaceholder()
	end
	m.Name = "AscentRocket"
	prepare(m)
	applyEngineVisuals(m, engineLevel())
	coughsDone, coughEmitter, glowLight = 0, nil, nil
	if not addExhaust(m) then
		local primary = m.PrimaryPart :: BasePart
		local ex = Instance.new("Attachment")
		ex.Name = "Exhaust1"
		-- parent first: an unparented Attachment stores WorldCFrame as its local CFrame, so on a
		-- rotated Body it would land off the rocket and blow sideways
		ex.Parent = primary
		ex.WorldCFrame = CFrame.new(m:GetPivot().Position) * m:GetPivot().Rotation
		addExhaust(m)
	end
	applyGradeLook(m)
	table.clear(flames)
	for _, d in m:GetDescendants() do
		if d:IsA("ParticleEmitter") and (d.Name == "AscentFlame" or d.Name == "AscentSmoke") then
			table.insert(flames, { e = d, rate = d.Rate })
		end
	end
	topSpeed = math.max(1, CLIMB * look.climb * look.power / seconds)
	-- a Chapter 2+ debris run (AscentDebris) needs a clear view of its rocks at their tuned size: no
	-- cloud layer across them
	local primary = m.PrimaryPart :: BasePart
	local bay = m:FindFirstChild("DroneBay", true)
	local pivot = m:GetPivot()
	if bay and bay:IsA("Attachment") then
		bayOffset = pivot:ToObjectSpace(bay.WorldCFrame)
	else
		-- no bay: slide out of the upper body toward +X
		local size = m:GetExtentsSize()
		bayOffset = CFrame.lookAt(Vector3.new(0, size.Y * 0.7, 0), Vector3.new(1, size.Y * 0.7, 0))
	end
	puff = makePuff(primary)
	m:PivotTo(startCF)
	m:SetAttribute("CameraYaw", yaw or 0)
	m:SetAttribute("AscentSeconds", seconds)
	-- pick the camera side once, before the cloud layer and the debris read it
	local camYaw = CameraController.chooseAscentFraming(m)
	if Players.LocalPlayer:GetAttribute("AscentRunId") == nil then
		buildCloudLayer(f, startCF, CLIMB * look.climb, camYaw)
	end
	m.Parent = f
	rocket = m
	f.Parent = workspace

	CameraController.enterAscent(m)
	conn = RunService.RenderStepped:Connect(step)
end

function AscentController.init()
	LaunchEvents.MinigameResult:Connect(function(g: unknown)
		pendingGrade = if typeof(g) == "string" and GRADE_LOOK[g] then g else "Good"
	end)
	LaunchEvents.AscentStart:Connect(onAscentStart)
	LaunchEvents.Separation:Connect(function()
		if conn then
			separationSignalAt = os.clock() - t0
		end
	end)
end

return AscentController
