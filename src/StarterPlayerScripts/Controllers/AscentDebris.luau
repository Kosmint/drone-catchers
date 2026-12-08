--!strict
-- AscentDebris (Stage 4 #155): dodge debris while the rocket climbs (Chapter 2+).
--   AscentStart -> if the server published a debris run for this player (player attributes
--   AscentRunId/AscentSeed set by AscentService, only for chapters >= Rocket.debris.fromChapter),
--   build Rocket.debris.count rocks from the run seed along the climb, each with a pulsing warning
--   halo. The player steers the rocket left/right (A/D, arrows, thumbstick, or holding the left /
--   right half of a touch screen) through our own sideways offset on top of AscentController's pose.
--   A hit = red flash + camera shake + AscentDebrisHit(runId, index); the server lowers the max
--   altitude (validated there). Nothing happens in Chapter 1 (no attributes).
-- Hits (#399) are tested against the real rocket: at AscentStart the clone's parts are cut into
-- 1-stud slices (lateral extent per height), so every tier (T1..T3, boosters and all) is exact. A hit
-- knocks the rocket sideways and rocks it, throws sparks and smoke off the hull, breaks the rock
-- into flying chunks and plays its own sound (Audio.sfx.AscentDebrisHit).
-- Pieces are pooled and reused between launches; the per-frame work is a few CFrame writes.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)
local Rocket = require(ReplicatedStorage.Shared.Config.Rocket)

local Controllers = script.Parent
local LaunchEvents = require(Controllers.LaunchEvents)
local CameraController = require(Controllers.CameraController)
local HUDController = require(Controllers.HUDController)
local AudioController = require(Controllers.AudioController)
local UiLayers = require(script.Parent.UiLayers)

local AscentDebris = {}

local LANE = 13 -- studs the rocket can steer to each side (the real hull is ~11 wide, #399)
local ROCK_LANE = 9 -- rocks spawn within this band
local STEER_SPEED = 30 -- studs/s at full input
local STEER_SMOOTH = 10 -- 1/s, how fast the offset velocity follows the input
local MIN_HEIGHT, HEIGHT_STEP = 40, 30 -- first rock and spacing (studs above the pad); ends before the separation
local MIN_SHIFT = 5.5 -- lateral distance between neighbouring rocks, so a dodge is always possible
local ROCK_RADIUS = 2.4
local rockHitRadius = ROCK_RADIUS -- measured from the rock model (core + chunks), see newPiece
local SLICE = 1 -- studs per hull slice (#399)
local KNOCK_SPEED = 26 -- studs/s sideways push on a hit
local KNOCK_DECAY = 2.6 -- 1/s
local TILT_KICK = 2.4 -- rad/s of rocking on a hit
local TILT_SPRING, TILT_DAMP = 38, 5.5
local BIND = "AscentDebris"
local inflight = 0 -- AscentDebrisHit calls still waiting for a reply
local pendingMax: number? = nil -- lowest max altitude the server accepted this ascent (nil = no hit)
local ROCK_COLOR = Color3.fromRGB(112, 98, 92)
local ROCK_DARK = Color3.fromRGB(78, 68, 66)
local WARN = Color3.fromRGB(255, 120, 70)
local HIT_RED = Color3.fromRGB(255, 70, 60)
local CORNERS = {
	Vector3.new(1, 1, 1),
	Vector3.new(1, 1, -1),
	Vector3.new(1, -1, 1),
	Vector3.new(1, -1, -1),
	Vector3.new(-1, 1, 1),
	Vector3.new(-1, 1, -1),
	Vector3.new(-1, -1, 1),
	Vector3.new(-1, -1, -1),
}

type Piece = {
	model: Model,
	core: BasePart,
	halo: BasePart,
	puff: ParticleEmitter,
	x: number, -- lateral position (studs from the pad line)
	y: number, -- height above the pad
	phase: number,
	drift: number,
	spin: Vector3,
	hit: boolean,
}

local pool: { Piece } = {}
local active: { Piece } = {}
local conns: { RBXScriptConnection } = {}
local gui: ScreenGui? = nil
local flash: Frame? = nil
local hint: TextLabel? = nil

local running = false
local rocket: Model? = nil
local runId = 0
local t0 = 0
local offset = 0
local velocity = 0
local knock = 0 -- extra sideways velocity from hits (decays)
local tilt, tiltVel = 0, 0 -- rocking around the camera's view axis (radians)
local lastBase: CFrame? = nil -- AscentController's pose under our shift/tilt
-- hull profile: slice k covers [bottom + (k-1)*SLICE, bottom + k*SLICE]; lo/hi = lateral extent
-- relative to the rocket's pivot line along the camera right; part = a part in that slice (sparks)
type Slice = { lo: number, hi: number, part: BasePart }
local profile: { [number]: Slice } = {}
local profileRight = Vector3.zero -- the camera right the profile was cut for (rebuilt when it turns)
local rocketHeight = 0
local bottomOffset = 0 -- rocket bottom relative to its pivot (world Y)
local padOrigin = Vector3.zero -- the rocket's pivot at AscentStart (rocks hang off this)
local padBottom = 0
local collide = true -- off after the separation
local keyDir = 0
local stick = 0
local touches: { [InputObject]: number } = {}

----------------------------------------------------------------------------
-- pieces
----------------------------------------------------------------------------
local function block(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.Slate
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = parent
	return p
end

local function newPiece(): Piece
	local m = Instance.new("Model")
	m.Name = "AscentRock"
	local r = ROCK_RADIUS
	local core = block(m, "Core", Vector3.new(r * 1.5, r * 1.3, r * 1.4), CFrame.identity, ROCK_COLOR)
	block(m, "ChunkA", Vector3.new(r, r, r), CFrame.new(r * 0.5, r * 0.3, 0) * CFrame.Angles(0.5, 0.7, 0.2), ROCK_DARK)
	block(
		m,
		"ChunkB",
		Vector3.new(r * 0.9, r * 0.8, r),
		CFrame.new(-r * 0.4, -r * 0.4, 0.2) * CFrame.Angles(0.3, -0.6, 0.9),
		ROCK_COLOR
	)
	m.PrimaryPart = core
	-- warning halo: a soft glowing sphere that pulses so the rock reads as "danger" from far away
	local halo = block(m, "Halo", Vector3.one * (r * 2 + 3.2), CFrame.identity, WARN)
	halo.Shape = Enum.PartType.Ball
	halo.Material = Enum.Material.Neon
	halo.Transparency = 0.75
	local att = Instance.new("Attachment")
	att.Parent = core
	local puff = Instance.new("ParticleEmitter")
	puff.Color = ColorSequence.new(Color3.fromRGB(255, 220, 190), ROCK_COLOR)
	puff.LightEmission = 0.4
	puff.Speed = NumberRange.new(10, 22)
	puff.SpreadAngle = Vector2.new(180, 180)
	puff.Lifetime = NumberRange.new(0.4, 0.8)
	puff.Drag = 3
	puff.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0.2) })
	puff.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	puff.Rate = 0
	puff.Parent = att
	-- the hit radius follows what you see: the farthest corner of the core and chunks (not the halo)
	local far = 0
	for _, d in m:GetChildren() do
		if d:IsA("BasePart") and d ~= halo then
			for _, c in CORNERS do
				far = math.max(far, (d.CFrame:PointToWorldSpace(c * d.Size / 2) - core.Position).Magnitude)
			end
		end
	end
	rockHitRadius = math.max(ROCK_RADIUS, far * 0.92)
	return {
		model = m,
		core = core,
		halo = halo,
		puff = puff,
		x = 0,
		y = 0,
		phase = 0,
		drift = 0,
		spin = Vector3.zero,
		hit = false,
	}
end

local function setVisible(p: Piece, visible: boolean)
	for _, d in p.model:GetChildren() do
		if d:IsA("BasePart") then
			d.Transparency = if not visible then 1 elseif d == p.halo then 0.75 else 0
		end
	end
end

local function takePiece(): Piece
	local p = table.remove(pool) or newPiece()
	setVisible(p, true)
	p.hit = false
	return p
end

local function releasePieces()
	for _, p in active do
		p.model.Parent = nil
		table.insert(pool, p)
	end
	table.clear(active)
end

-- The deterministic list: same seed, same rocks (the server only needs the count to validate).
local function buildList(seed: number)
	local rng = Random.new(seed + 7919)
	local prevX: number? = nil
	for i = 1, Rocket.debris.count do
		local p = takePiece()
		local x = rng:NextNumber(-ROCK_LANE, ROCK_LANE)
		if prevX and math.abs(x - prevX) < MIN_SHIFT then
			x = if prevX > 0 then prevX - MIN_SHIFT - rng:NextNumber(0, 3) else prevX + MIN_SHIFT + rng:NextNumber(0, 3)
			x = math.clamp(x, -ROCK_LANE, ROCK_LANE)
		end
		prevX = x
		p.x = x
		p.y = MIN_HEIGHT + (i - 1) * HEIGHT_STEP + rng:NextNumber(-4, 4)
		p.phase = rng:NextNumber(0, math.pi * 2)
		p.drift = rng:NextNumber(0.6, 1.8) -- small sideways sway (studs); never closes a gap
		p.spin = Vector3.new(rng:NextNumber(-2, 2), rng:NextNumber(-2, 2), rng:NextNumber(-3, 3))
		table.insert(active, p)
	end
end

----------------------------------------------------------------------------
-- UI (flash + control hint), created once
----------------------------------------------------------------------------
local function ensureGui()
	if gui and gui.Parent then
		return
	end
	local g = Instance.new("ScreenGui")
	g.Name = "AscentDebris"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.ScreenInsets = Enum.ScreenInsets.None
	g.DisplayOrder = UiLayers.Cinematic
	g.Enabled = false
	local f = Instance.new("Frame")
	f.Name = "Flash"
	f.Size = UDim2.fromScale(1, 1)
	f.BackgroundColor3 = HIT_RED
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Active = false
	f.Parent = g
	local h = Instance.new("TextLabel")
	h.Name = "Hint"
	h.AnchorPoint = Vector2.new(0.5, 1)
	h.Position = UDim2.fromScale(0.5, 0.9)
	h.Size = UDim2.fromOffset(360, 36)
	h.BackgroundTransparency = 1
	h.Font = Enum.Font.GothamBold
	h.TextSize = 22
	h.TextColor3 = Color3.new(1, 1, 1)
	h.TextStrokeTransparency = 0.4
	h.Parent = g
	local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
	g.Parent = pg
	gui, flash, hint = g, f, h
end

local function showHint()
	local h = hint
	if not h then
		return
	end
	h.Text = if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
		then "Hold LEFT or RIGHT to dodge!"
		else "A / D or arrows to dodge!"
	h.TextTransparency = 0
	h.TextStrokeTransparency = 0.4
	TweenService:Create(h, TweenInfo.new(0.6), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
end

local function hitFlash()
	local f = flash
	if not f then
		return
	end
	f.BackgroundTransparency = 0.55
	TweenService:Create(f, TweenInfo.new(0.45, Enum.EasingStyle.Quad), { BackgroundTransparency = 1 }):Play()
end

----------------------------------------------------------------------------
-- input
----------------------------------------------------------------------------
local function steerInput(): number
	local touch = 0
	for _, side in touches do
		touch += side
	end
	local v = keyDir + stick + math.clamp(touch, -1, 1)
	return math.clamp(v, -1, 1)
end

local function readKeys()
	local d = 0
	if UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left) then
		d -= 1
	end
	if UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right) then
		d += 1
	end
	keyDir = d
end

local function touchSide(input: InputObject): number
	local cam = workspace.CurrentCamera
	local w = if cam then cam.ViewportSize.X else 1000
	return if input.Position.X < w / 2 then -1 else 1
end

local function connectInput()
	table.insert(
		conns,
		UserInputService.InputBegan:Connect(function(input, processed)
			if input.UserInputType == Enum.UserInputType.Touch and not processed then
				touches[input] = touchSide(input)
			end
		end)
	)
	table.insert(
		conns,
		UserInputService.InputChanged:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch and touches[input] then
				touches[input] = touchSide(input)
			elseif input.KeyCode == Enum.KeyCode.Thumbstick1 then
				local x = input.Position.X
				stick = if math.abs(x) > 0.2 then x else 0
			end
		end)
	)
	table.insert(
		conns,
		UserInputService.InputEnded:Connect(function(input)
			touches[input] = nil
		end)
	)
end

----------------------------------------------------------------------------
-- hull profile + hit effects (#399)
----------------------------------------------------------------------------

-- The ascent camera's right, known up front: CameraController.enterAscent looks from yaw
-- CameraYaw (rocket attribute, degrees), so its right is (cos, 0, -sin). The live camera only eases
-- into that view, so following it would turn the rocks and the hull cut during the intro.
local fixedRight: Vector3? = nil

local function cameraRight(): Vector3
	if fixedRight then
		return fixedRight
	end
	local cam = workspace.CurrentCamera
	if cam then
		local r = cam.CFrame.RightVector
		local flat = Vector3.new(r.X, 0, r.Z)
		if flat.Magnitude > 0.01 then
			return flat.Unit
		end
	end
	return Vector3.xAxis
end

-- Cut the rocket's visible parts into horizontal slices (lateral extent per slice).
local function buildProfile(m: Model, right: Vector3, pivotPos: Vector3, bottomY: number)
	table.clear(profile)
	profileRight = right
	local top = 0
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 0.9 then
			local cf, half = d.CFrame, d.Size / 2
			local minL, maxL, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
			for _, c in CORNERS do
				local w = cf:PointToWorldSpace(c * half)
				local l = (w - pivotPos):Dot(right)
				minL, maxL = math.min(minL, l), math.max(maxL, l)
				minY, maxY = math.min(minY, w.Y), math.max(maxY, w.Y)
			end
			local k0 = math.max(1, math.floor((minY - bottomY) / SLICE) + 1)
			local k1 = math.floor((maxY - bottomY) / SLICE) + 1
			for k = k0, k1 do
				local sl = profile[k]
				if not sl then
					profile[k] = { lo = minL, hi = maxL, part = d }
				else
					if maxL - minL > sl.hi - sl.lo then
						sl.part = d
					end
					sl.lo, sl.hi = math.min(sl.lo, minL), math.max(sl.hi, maxL)
				end
			end
			top = math.max(top, maxY - bottomY)
		end
	end
	rocketHeight = top
end

-- Circle (rock) against the hull slices: the closest contact point (world) and its slice, or nil.
local function hullHit(
	rocketX: number,
	bottom: number,
	rockX: number,
	rockY: number,
	right: Vector3,
	pad: Vector3
): (Vector3?, Slice?)
	local r = rockHitRadius
	local k0 = math.max(1, math.floor((rockY - r - bottom) / SLICE) + 1)
	local k1 = math.floor((rockY + r - bottom) / SLICE) + 1
	local best: Vector3? = nil
	local bestSlice: Slice? = nil
	local bestD = r * r
	for k = k0, k1 do
		local sl = profile[k]
		if sl then
			local y0, y1 = bottom + (k - 1) * SLICE, bottom + k * SLICE
			local cx = math.clamp(rockX, rocketX + sl.lo, rocketX + sl.hi)
			local cy = math.clamp(rockY, y0, y1)
			local dx, dy = rockX - cx, rockY - cy
			local d = dx * dx + dy * dy
			if d < bestD then
				bestD = d
				best = Vector3.new(pad.X, cy, pad.Z) + right * cx
				bestSlice = sl
			end
		end
	end
	return best, bestSlice
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Rate = 0
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

-- Sparks and smoke off the hull at the contact, riding with the rocket.
local function hullBurst(part: BasePart, at: Vector3)
	local att = Instance.new("Attachment")
	att.Name = "DebrisHitFx"
	att.Parent = part
	att.WorldPosition = at
	local sparks = emitter(att, {
		Color = ColorSequence.new(Color3.fromRGB(255, 236, 170), Color3.fromRGB(255, 120, 40)),
		LightEmission = 1,
		Speed = NumberRange.new(22, 44),
		SpreadAngle = Vector2.new(70, 70),
		Lifetime = NumberRange.new(0.25, 0.55),
		Acceleration = Vector3.new(0, -60, 0),
		Drag = 2,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(1, 0) }),
		Squash = NumberSequence.new(1.6),
		Orientation = Enum.ParticleOrientation.VelocityParallel,
	})
	local smoke = emitter(att, {
		Color = ColorSequence.new(Color3.fromRGB(120, 112, 108), Color3.fromRGB(70, 66, 66)),
		LightEmission = 0,
		Speed = NumberRange.new(3, 8),
		SpreadAngle = Vector2.new(180, 180),
		Lifetime = NumberRange.new(0.9, 1.5),
		Drag = 1.5,
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2.2), NumberSequenceKeypoint.new(1, 6) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) }),
		RotSpeed = NumberRange.new(-60, 60),
		LockedToPart = false,
	})
	sparks:Emit(48)
	smoke:Emit(20)
	Debris:AddItem(att, 2.2)
end

-- The rock breaks: chunks fly off, spin and fade.
local function shatter(parent: Instance, at: Vector3, away: Vector3)
	for i = 1, 7 do
		local s = 0.5 + math.random() * 0.9
		local chunk = Instance.new("Part")
		chunk.Name = "RockChunk"
		chunk.Size = Vector3.new(s, s * (0.7 + math.random() * 0.5), s * (0.8 + math.random() * 0.4))
		chunk.Color = if i % 2 == 0 then ROCK_DARK else ROCK_COLOR
		chunk.Material = Enum.Material.Slate
		chunk.Anchored, chunk.CanCollide, chunk.CanQuery, chunk.CanTouch = true, false, false, false
		chunk.CastShadow = false
		local jitter = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 1.5
		chunk.CFrame = CFrame.new(at + jitter) * CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
		chunk.Parent = parent
		local dir = away * (0.6 + math.random())
			+ Vector3.new(0, math.random() * 1.2 - 0.3, 0)
			+ Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 0.6
		local goal = chunk.Position + dir.Unit * (7 + math.random() * 7) + Vector3.new(0, -3, 0)
		local info = TweenInfo.new(0.9 + math.random() * 0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		TweenService:Create(chunk, info, {
			CFrame = CFrame.new(goal) * CFrame.Angles(math.random() * 9, math.random() * 9, math.random() * 9),
			Transparency = 1,
		}):Play()
		Debris:AddItem(chunk, 1.4)
	end
end

----------------------------------------------------------------------------
-- sequence
----------------------------------------------------------------------------
local function stop()
	running = false
	pcall(RunService.UnbindFromRenderStep, RunService, BIND)
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	table.clear(touches)
	keyDir, stick = 0, 0
	releasePieces()
	if gui then
		gui.Enabled = false
	end
	rocket, lastBase = nil, nil
	-- offset and tilt stay: AscentController keeps drawing the rocket until the flight blend ends,
	-- and applyPose holds the last pose so it doesn't jump back (reset at the next AscentStart)
	knock, tiltVel = 0, 0
	table.clear(profile)
end

-- AscentController calls this with its pose every frame before drawing the rocket (#399): our
-- sideways offset and the hit rocking go on top, and its base pose is kept for the hit test.
function AscentDebris.applyPose(base: CFrame): CFrame
	if not running then
		-- after Deployed: hold the last dodge shift (no rocking) until the next AscentStart
		return if offset ~= 0 then base + cameraRight() * offset else base
	end
	lastBase = base
	local pose = base + cameraRight() * offset
	if math.abs(tilt) > 1e-3 then
		local cam = workspace.CurrentCamera
		local axis = if cam then cam.CFrame.LookVector else Vector3.zAxis
		local mid = pose.Position + Vector3.new(0, bottomOffset + rocketHeight * 0.5, 0)
		pose = CFrame.new(mid) * CFrame.fromAxisAngle(axis, tilt) * CFrame.new(-mid) * pose
	end
	return pose
end

-- The server's max altitude after this ascent's hits (nil = no hit). Waits briefly for hit replies
-- still in flight, so ExpeditionController builds the flight plan with the same number the server
-- rebuilt its world with.
function AscentDebris.settledMaxAltitude(): number?
	local deadline = os.clock() + 3
	while inflight > 0 and os.clock() < deadline do
		task.wait()
	end
	return pendingMax
end

local function onHit(
	p: Piece,
	index: number,
	myRun: number,
	contact: Vector3,
	slice: Slice?,
	side: number,
	right: Vector3
)
	p.hit = true
	local rockPos = p.core.Position
	p.puff:Emit(26)
	setVisible(p, false)
	hitFlash()
	CameraController.shake(1.8)
	-- the rocket is shoved away from the rock and rocks on its base
	knock += side * KNOCK_SPEED
	tiltVel += -side * TILT_KICK
	if slice then
		hullBurst(slice.part, contact)
	end
	local folder = p.model.Parent
	if folder then
		shatter(folder, rockPos, -right * side)
	end
	AudioController.play("AscentDebrisHit", { position = contact })
	task.spawn(function()
		inflight += 1
		local ok, res = pcall(Net.invoke, "AscentDebrisHit", myRun, index)
		inflight -= 1
		if ok and typeof(res) == "table" and res.ok then
			local newMax = tonumber(res.maxAltitude)
			if newMax then
				pendingMax = if pendingMax then math.min(pendingMax, newMax) else newMax
			end
			HUDController.toast("Debris hit! Max altitude lowered", WARN)
		end
	end)
end

local function step(dt: number)
	local m = rocket
	if not running or not m or not m.Parent then
		if running then
			stop()
		end
		return
	end
	local now = os.clock() - t0
	readKeys()
	local target = steerInput() * STEER_SPEED
	velocity += (target - velocity) * math.min(1, STEER_SMOOTH * dt)
	knock *= math.exp(-KNOCK_DECAY * dt)
	offset = math.clamp(offset + (velocity + knock) * dt, -LANE, LANE)
	if math.abs(offset) >= LANE then
		velocity, knock = 0, 0
	end
	-- rocking after a hit: a damped spring back to upright
	tiltVel += (-TILT_SPRING * tilt - TILT_DAMP * tiltVel) * dt
	tilt += tiltVel * dt

	-- AscentController hands us its pose every frame (applyPose) and draws ours: the camera
	-- follows its unshifted pose, so the sideways offset and the rocking show on screen (#399)
	local base = lastBase or m:GetPivot()
	local right = cameraRight()
	-- AscentStart cut the hull for the base camera; once the ascent camera takes over (another
	-- yaw), cut it again so the fins and boosters match the side you see
	if right:Dot(profileRight) < 0.9995 and math.abs(tilt) < 0.02 then
		local pivot = m:GetPivot()
		buildProfile(m, right, pivot.Position, pivot.Y + bottomOffset)
	end

	-- rocks are fixed in the pad's frame; the rocket's bottom is its pivot plus bottomOffset
	local bottom = base.Y + bottomOffset
	local pad = padOrigin
	for i, p in active do
		local sway = math.sin(now * 1.4 + p.phase) * p.drift
		local x = p.x + sway
		local pos = Vector3.new(pad.X, padBottom + p.y, pad.Z) + right * x
		p.model:PivotTo(CFrame.new(pos) * CFrame.fromEulerAnglesXYZ(now * p.spin.X, now * p.spin.Y, now * p.spin.Z))
		p.halo.CFrame = CFrame.new(pos)
		if not p.hit then -- a broken rock keeps its halo hidden (setVisible)
			p.halo.Transparency = 0.62 + 0.2 * math.sin(now * 7 + p.phase)
		end
		if collide and not p.hit then
			-- 2D check in the (right, up) plane against the hull slices (#399)
			local rocketX = (base.Position - pad):Dot(right) + offset
			local contact, slice = hullHit(rocketX, bottom, x, pos.Y, right, pad)
			if contact then
				onHit(p, i, runId, contact, slice, if rocketX >= x then 1 else -1, right)
			end
		end
	end
end

local function onAscentStart()
	stop()
	pendingMax = nil
	offset, velocity, knock, tilt, tiltVel = 0, 0, 0, 0, 0
	fixedRight = nil
	local player = Players.LocalPlayer
	local id = player:GetAttribute("AscentRunId")
	local seed = player:GetAttribute("AscentSeed")
	if typeof(id) ~= "number" or typeof(seed) ~= "number" then
		return -- Chapter 1 (or no run): no debris
	end
	-- AscentController clones the rocket in its own AscentStart handler; wait for it briefly
	task.spawn(function()
		local m: Model? = nil
		for _ = 1, 30 do
			local folder = workspace:FindFirstChild("Ascent")
			local r = folder and folder:FindFirstChild("AscentRocket")
			if r and r:IsA("Model") then
				m = r
				break
			end
			task.wait(0.03)
		end
		if not m then
			return
		end
		running, rocket, runId = true, m, id
		t0 = os.clock()
		offset, velocity, collide = 0, 0, true
		knock, tilt, tiltVel = 0, 0, 0
		lastBase = nil
		local yaw = m:GetAttribute("CameraYaw")
		fixedRight = if typeof(yaw) == "number"
			then Vector3.new(math.cos(math.rad(yaw)), 0, -math.sin(math.rad(yaw)))
			else nil
		local pivot = m:GetPivot()
		local bbox, size = m:GetBoundingBox()
		bottomOffset = bbox.Y - size.Y / 2 - pivot.Y
		padOrigin = pivot.Position
		padBottom = pivot.Y + bottomOffset
		buildProfile(m, cameraRight(), pivot.Position, padBottom)
		ensureGui()
		if gui then
			gui.Enabled = true
		end
		showHint()
		buildList(seed)
		local folder = m.Parent
		for _, p in active do
			p.model.Parent = folder -- cleaned up with the Ascent folder, and back in the pool by stop()
		end
		connectInput()
		RunService:BindToRenderStep(BIND, Enum.RenderPriority.Last.Value, step)
	end)
end

function AscentDebris.init()
	LaunchEvents.AscentStart:Connect(onAscentStart)
	-- no more collisions once the upper stage pops off; the whole thing ends with the handover
	LaunchEvents.Separation:Connect(function()
		collide = false
	end)
	LaunchEvents.Deployed:Connect(stop)
end

return AscentDebris
