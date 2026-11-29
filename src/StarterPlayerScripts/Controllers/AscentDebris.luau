--!strict
-- AscentDebris (Stage 4 #155): dodge debris while the rocket climbs (Chapter 2+).
--   AscentStart -> if the server published a debris run for this player (player attributes
--   AscentRunId/AscentSeed set by AscentService, only for chapters >= Rocket.debris.fromChapter),
--   build Rocket.debris.count rocks from the run seed along the climb, each with a pulsing warning
--   halo. The player steers the rocket left/right (A/D, arrows, thumbstick, or holding the left /
--   right half of a touch screen) through our own sideways offset on top of AscentController's pose.
--   A hit = red flash + camera shake + AscentDebrisHit(runId, index); the server lowers the max
--   altitude (validated there). Nothing happens in Chapter 1 (no attributes).
-- Pieces are pooled and reused between launches; the per-frame work is a few CFrame writes.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)
local Rocket = require(ReplicatedStorage.Shared.Config.Rocket)

local Controllers = script.Parent
local LaunchEvents = require(Controllers.LaunchEvents)
local CameraController = require(Controllers.CameraController)
local HUDController = require(Controllers.HUDController)

local AscentDebris = {}

local LANE = 9 -- studs the rocket can steer to each side
local STEER_SPEED = 30 -- studs/s at full input
local STEER_SMOOTH = 10 -- 1/s, how fast the offset velocity follows the input
local MIN_HEIGHT, HEIGHT_STEP = 40, 30 -- first rock and spacing (studs above the pad); ends before the separation
local MIN_SHIFT = 5.5 -- lateral distance between neighbouring rocks, so a dodge is always possible
local ROCK_RADIUS = 2.4
local ROCKET_RADIUS = 2.2
local DEFAULT_ROCKET_HEIGHT = 14
local BIND = "AscentDebris"
local inflight = 0 -- AscentDebrisHit calls still waiting for a reply
local pendingMax: number? = nil -- lowest max altitude the server accepted this ascent (nil = no hit)
local ROCK_COLOR = Color3.fromRGB(112, 98, 92)
local ROCK_DARK = Color3.fromRGB(78, 68, 66)
local WARN = Color3.fromRGB(255, 120, 70)
local HIT_RED = Color3.fromRGB(255, 70, 60)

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
local lastSet: CFrame? = nil
local lastShift = Vector3.zero
local rocketHeight = DEFAULT_ROCKET_HEIGHT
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
		local x = rng:NextNumber(-LANE, LANE)
		if prevX and math.abs(x - prevX) < MIN_SHIFT then
			x = if prevX > 0 then prevX - MIN_SHIFT - rng:NextNumber(0, 3) else prevX + MIN_SHIFT + rng:NextNumber(0, 3)
			x = math.clamp(x, -LANE, LANE)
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
	g.DisplayOrder = 40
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
	rocket, lastSet = nil, nil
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

local function onHit(p: Piece, index: number, myRun: number)
	p.hit = true
	p.puff:Emit(20)
	setVisible(p, false)
	hitFlash()
	CameraController.shake(1.2)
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
	offset = math.clamp(offset + velocity * dt, -LANE, LANE)
	if math.abs(offset) >= LANE then
		velocity = 0
	end

	-- AscentController wrote this frame's base pose (or ours is still in place: take our shift back off)
	local base = m:GetPivot()
	if lastSet and base == lastSet then
		base -= lastShift
	end
	local cam = workspace.CurrentCamera
	local right = Vector3.xAxis
	if cam then
		local r = cam.CFrame.RightVector
		local flat = Vector3.new(r.X, 0, r.Z)
		if flat.Magnitude > 0.01 then
			right = flat.Unit
		end
	end
	local shift = right * offset
	local pose = base + shift
	m:PivotTo(pose)
	lastSet, lastShift = pose, shift

	-- rocks are fixed in the pad's frame; the rocket's bottom is its pivot plus bottomOffset
	local bottom = base.Y + bottomOffset
	local pad = padOrigin
	for i, p in active do
		local sway = math.sin(now * 1.4 + p.phase) * p.drift
		local x = p.x + sway
		local pos = Vector3.new(pad.X, padBottom + p.y, pad.Z) + right * x
		p.model:PivotTo(CFrame.new(pos) * CFrame.fromEulerAnglesXYZ(now * p.spin.X, now * p.spin.Y, now * p.spin.Z))
		p.halo.CFrame = CFrame.new(pos)
		p.halo.Transparency = 0.62 + 0.2 * math.sin(now * 7 + p.phase)
		if collide and not p.hit then
			-- 2D check in the (right, up) plane: the rocket is a vertical segment of rocketHeight
			local dx = (base.Position - pad):Dot(right) + offset - x
			local lo, hi = bottom, bottom + rocketHeight
			local py = math.clamp(pos.Y, lo, hi)
			local dy = pos.Y - py
			if dx * dx + dy * dy < (ROCK_RADIUS + ROCKET_RADIUS) ^ 2 then
				onHit(p, i, runId)
			end
		end
	end
end

local function onAscentStart()
	stop()
	pendingMax = nil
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
		lastSet = nil
		local pivot = m:GetPivot()
		local bbox, size = m:GetBoundingBox()
		bottomOffset = bbox.Y - size.Y / 2 - pivot.Y
		rocketHeight = math.max(8, size.Y * 0.85)
		padOrigin = pivot.Position
		padBottom = pivot.Y + bottomOffset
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
