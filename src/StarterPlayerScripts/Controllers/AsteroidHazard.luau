--!strict
-- AsteroidHazard: Chapter 2 asteroid collisions in the Asteroid Belt (#339;
-- Config/Hazards.byId.AsteroidCollision, band 400..600, telegraph 1.5 s, burst 1.2 s, 1 hit).
--
--   Telegraph (warnAt..t0): two faceted rocks (Chapter 2 sky art) glow orange and drift toward
--     each other; a red dashed circle marks the blast area where they will meet, pulsing faster
--     toward the crash. Mood Danger inside the circle, Tension nearby.
--   Strike (t0): the rocks crash: white-orange flash, a burst ring grows to the circle's size,
--     rock shards fly out. Inside the ring as it grows -> HazardClient.hit (1 per event, the
--     server checks the same); just outside -> near-miss shockwave.
--   Counter-play: fly out of the red circle before the rocks meet.
--
-- Fairness (like Lightning #62): the crash point is locked when the warning starts. Every 3rd
-- crash is aimed at the drone; the others land beside it, so a still drone sees most of them
-- as near misses. Chapter 2 runs only; pooled per run.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Hazards = require(Shared.Config.Hazards)
local SkyArt = require(Shared.Config.SkyArt)
local Mood = require(Shared.Mood)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local CameraController = require(Controllers.CameraController)
local FlightController = require(Controllers.FlightController)
local HazardArt = require(Controllers.HazardArt)
local HazardClient = require(Controllers.HazardClient)
local HazardEvents = require(Controllers.HazardEvents)

local KIND = "AsteroidCollision"
local DEF = Hazards.byId[KIND]

local BLAST_R = 6 -- studs: the marked circle = the burst's full size
local DRONE_R = 1.2
local NEAR_R = BLAST_R + 5
local AIM_JITTER = 2 -- an aimed crash lands this close to the drone
local SIDE_MIN = BLAST_R + DRONE_R + 2 -- a side crash keeps the drone at least this far outside
local SIDE_MAX = BLAST_R + DRONE_R + 7
local START_GAP = 16 -- rocks start this far from the crash point
local ROCK_A, ROCK_B = 5, 4 -- rock sizes (studs)
local BLAST_TIME = 0.3 -- the burst ring grows to BLAST_R in this time (the hit window)
local SHARDS = 6
local MIN_WARNING = 0.5
local FADE_TIME = 0.6

local ROCK_TINT = Color3.fromRGB(214, 190, 170)
local GLOW_COLOR = Color3.fromRGB(255, 150, 70)
local RING_COLOR = Color3.fromRGB(255, 84, 70)
local FLASH_COLOR = Color3.fromRGB(255, 236, 200)

local AsteroidHazard = {}

type Rock = { card: HazardArt.Card, glow: Frame, img: ImageLabel }

local folder: Folder? = nil
local rocks: { Rock } = {}
local ring: HazardArt.Card? = nil
local ringFill: Frame? = nil
local ringStroke: UIStroke? = nil
local blast: HazardArt.Card? = nil
local blastFill: Frame? = nil
local shards: { HazardArt.Card } = {}
local burstPart: Part? = nil
local burst: ParticleEmitter? = nil

local event: HazardEvents.Event? = nil
local phase: "idle" | "telegraph" | "strike" | "fading" = "idle"
local px, py = 0, 0 -- crash point (flight coords)
local axisX, axisY = 1, 0 -- the rocks approach along this axis
local shownAt = 0
local fadeLeft = 0
local hitDone = false
local nearDone = false
local moodState: "none" | "Tension" | "Danger" = "none"
local wasActive = false
local shardDir: { Vector2 } = {}

local function setMood(target: "none" | "Tension" | "Danger")
	if target == moodState then
		return
	end
	moodState = target
	if target == "none" then
		Mood.release("Asteroids")
	else
		Mood.request("Asteroids", target)
	end
end

local function ensureWorld()
	if folder and folder.Parent then
		return
	end
	local f = HazardArt.folder("AsteroidHazard")
	folder = f
	local art = SkyArt.ch2.rocks

	local r = HazardArt.card("AsteroidRing", f, Vector2.new(256, 256))
	local rf = HazardArt.frame(r.gui, RING_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.97, 0.97), 0.5)
	rf.BackgroundTransparency = 1
	local stroke = Instance.new("UIStroke")
	stroke.Color = RING_COLOR
	stroke.Thickness = 7
	stroke.Transparency = 1
	stroke.Parent = rf
	ring, ringFill, ringStroke = r, rf, stroke

	local b = HazardArt.card("AsteroidBlast", f, Vector2.new(256, 256))
	local bf = HazardArt.frame(b.gui, FLASH_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1), 0.5)
	bf.BackgroundTransparency = 1
	local grad = Instance.new("UIGradient")
	grad.Color = ColorSequence.new(FLASH_COLOR, GLOW_COLOR)
	grad.Parent = bf
	blast, blastFill = b, bf

	table.clear(rocks)
	for i = 1, 2 do
		local c = HazardArt.card("AsteroidRock" .. i, f, Vector2.new(256, 256))
		local glow = HazardArt.frame(c.gui, GLOW_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1), 0.5)
		glow.BackgroundTransparency = 1
		local img = HazardArt.image(c.gui, art[i])
		img.ImageColor3 = ROCK_TINT
		img.Size = UDim2.fromScale(0.8, 0.8)
		img.AnchorPoint = Vector2.new(0.5, 0.5)
		img.Position = UDim2.fromScale(0.5, 0.5)
		table.insert(rocks, { card = c, glow = glow, img = img })
	end

	table.clear(shards)
	for i = 1, SHARDS do
		local c = HazardArt.card("AsteroidShard" .. i, f, Vector2.new(64, 64))
		local img = HazardArt.image(c.gui, art[(i % #art) + 1])
		img.ImageColor3 = ROCK_TINT
		table.insert(shards, c)
	end

	local bp = Instance.new("Part")
	bp.Name = "AsteroidBurst"
	bp.Anchored, bp.CanCollide, bp.CanQuery, bp.CanTouch, bp.CastShadow = true, false, false, false, false
	bp.Transparency = 1
	bp.Size = Vector3.one * 0.4
	bp.CFrame = HazardArt.PARK
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Color = ColorSequence.new(Color3.fromRGB(255, 236, 190), GLOW_COLOR)
	pe.Size = NumberSequence.new(0.9, 0)
	pe.Lifetime = NumberRange.new(0.35, 0.8)
	pe.Speed = NumberRange.new(14, 30)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Drag = 2.5
	pe.LightEmission = 1
	pe.LightInfluence = 0
	pe.Rate = 0
	pe.Parent = bp
	bp.Parent = f
	burstPart, burst = bp, pe
end

local function hideAll()
	for _, rk in rocks do
		HazardArt.park(rk.card)
	end
	for _, s in shards do
		HazardArt.park(s)
	end
	if ring then
		HazardArt.park(ring)
	end
	if blast then
		HazardArt.park(blast)
	end
end

local function reset()
	phase = "idle"
	event = nil
	setMood("none")
	hideAll()
end

local function cleanupRun()
	reset()
	if folder then
		folder:Destroy()
	end
	folder, ring, ringFill, ringStroke, blast, blastFill, burstPart, burst = nil, nil, nil, nil, nil, nil, nil, nil
	table.clear(rocks)
	table.clear(shards)
	wasActive = false
end

local function onTelegraph(e: HazardEvents.Event)
	if e.kind ~= KIND or not HazardArt.inChapter(DEF) or not HazardArt.live(DEF) then
		return
	end
	ensureWorld()
	local fs = FlightController.state
	local ordinal = HazardArt.ordinal(KIND, e.id)
	local rng = Random.new(e.id * 6007 + 11)
	local ang = math.atan2(e.dirY, e.dirX)
	local dist = if ordinal % 3 == 0 then rng:NextNumber(0, AIM_JITTER) else rng:NextNumber(SIDE_MIN, SIDE_MAX)
	local top = math.min(DEF.bandTo, fs.maxAltitude)
	-- a side crash must stay beside the drone: near the band edge or the rocket ceiling, mirror
	-- the angle (up <-> down), and if that doesn't fit either, put it level with the drone
	if ordinal % 3 ~= 0 then
		local function fits(a: number): boolean
			local y = fs.y + math.sin(a) * dist
			return y >= DEF.bandFrom and y <= top
		end
		if not fits(ang) then
			ang = if fits(-ang) then -ang elseif math.cos(ang) >= 0 then 0 else math.pi
		end
	end
	px = fs.x + math.cos(ang) * dist
	py = math.clamp(fs.y + math.sin(ang) * dist, DEF.bandFrom, top)
	-- the rocks approach roughly sideways (easy to read), tilted up to ~35 degrees
	local tilt = rng:NextNumber(-0.6, 0.6)
	axisX, axisY = math.cos(tilt), math.sin(tilt)
	table.clear(shardDir)
	for i = 1, SHARDS do
		local a = (i / SHARDS) * 2 * math.pi + rng:NextNumber(-0.3, 0.3)
		table.insert(shardDir, Vector2.new(math.cos(a), math.sin(a)) * rng:NextNumber(10, 18))
	end
	event = e
	phase = "telegraph"
	hitDone = false
	nearDone = false
	shownAt = HazardClient.clock()
	AudioController.play("LightningRumble", { position = FlightController.toWorld(px, py), volume = 0.6, pitch = 1.3 })
end

local function onStrike(e: HazardEvents.Event)
	if not event or event.id ~= e.id or phase ~= "telegraph" then
		return
	end
	phase = "strike"
	AudioController.play("MeteorImpact", { position = FlightController.toWorld(px, py), pitch = 0.7 })
	CameraController.shake(0.25)
	if burstPart and burst then
		burstPart.CFrame = CFrame.new(FlightController.toWorld(px, py))
		burst:Emit(36)
	end
end

local function onEnded(e: HazardEvents.Event)
	if not event or event.id ~= e.id or phase == "idle" or phase == "fading" then
		return
	end
	phase = "fading"
	fadeLeft = FADE_TIME
	setMood("none")
end

local function step(rawDt: number)
	local fs = FlightController.state
	if not fs.active then
		if wasActive then
			cleanupRun()
		end
		return
	end
	wasActive = true
	local e = event
	local r, rf, rs, b, bf = ring, ringFill, ringStroke, blast, blastFill
	if phase == "idle" or not e then
		return
	end
	if not r or not rf or not rs or not b or not bf or #rocks < 2 then
		reset()
		return
	end
	local dt = math.min(rawDt, 0.1)
	local now = HazardClient.clock()
	local live = HazardArt.live(DEF)
	local dx, dy = fs.x - px, fs.y - py
	local dist = math.sqrt(dx * dx + dy * dy)

	if phase == "telegraph" then
		local u = math.clamp((now - e.warnAt) / math.max(0.1, e.t0 - e.warnAt), 0, 1)
		-- rocks accelerate toward each other and meet exactly at t0
		local gap = START_GAP * (1 - u * u)
		local spin = now * 0.8
		HazardArt.place(
			rocks[1].card,
			px + axisX * (gap + ROCK_A * 0.4),
			py + axisY * (gap + ROCK_A * 0.4),
			ROCK_A,
			ROCK_A,
			spin,
			HazardArt.Z_FRONT
		)
		HazardArt.place(
			rocks[2].card,
			px - axisX * (gap + ROCK_B * 0.4),
			py - axisY * (gap + ROCK_B * 0.4),
			ROCK_B,
			ROCK_B,
			-spin * 1.3,
			HazardArt.Z_FRONT
		)
		for _, rk in rocks do
			rk.glow.BackgroundTransparency = 0.85 - 0.45 * u
		end
		-- the danger circle pulses faster toward the crash (max ~3 Hz)
		local pulse = 0.5 + 0.5 * math.sin((now - e.warnAt) * (2 + 4 * u) * math.pi)
		HazardArt.place(r, px, py, BLAST_R * 2, BLAST_R * 2, 0, HazardArt.Z_BACK)
		rs.Transparency = 0.45 - 0.35 * u * pulse
		rf.BackgroundTransparency = 0.9 - 0.12 * u
		HazardArt.park(b)
	elseif phase == "strike" or phase == "fading" then
		for _, rk in rocks do
			HazardArt.park(rk.card)
		end
		local t = now - e.t0
		local k = math.clamp(t / BLAST_TIME, 0, 1)
		local radius = BLAST_R * (1 - (1 - k) * (1 - k))
		local after = math.clamp((t - BLAST_TIME) / 0.6, 0, 1)
		if after < 1 then
			HazardArt.place(b, px, py, math.max(0.1, radius * 2), math.max(0.1, radius * 2), 0, HazardArt.Z_FRONT)
			bf.BackgroundTransparency = 0.1 + 0.9 * after
		else
			HazardArt.park(b)
		end
		rs.Transparency = math.min(1, 0.2 + t * 2)
		rf.BackgroundTransparency = 1
		if rs.Transparency >= 1 then
			HazardArt.park(r)
		end
		for i, s in shards do
			local d = shardDir[i]
			if d and t < 1.2 then
				local sz = 1.2 * (1 - t / 1.2) + 0.2
				HazardArt.place(s, px + d.X * t, py + d.Y * t, sz, sz, t * 4 + i, HazardArt.Z_FRONT)
			else
				HazardArt.park(s)
			end
		end
		-- the hit window: the burst ring growing through the drone
		if phase == "strike" and live and not hitDone and not nearDone then
			if t <= BLAST_TIME + 0.05 and dist <= radius + DRONE_R and now - shownAt >= MIN_WARNING then
				hitDone = true
				HazardClient.hit(e)
				CameraController.shake(0.55)
				AudioController.play("MeteorImpact", { pitch = 1.1 })
				local n = math.max(dist, 0.01)
				FlightController.impulse(dx / n * 16, dy / n * 16)
			elseif t > BLAST_TIME + 0.05 then
				nearDone = true
				if dist <= NEAR_R then
					HazardClient.nearMiss(e)
					CameraController.shake(0.2)
					AudioController.play("MeteorWhoosh", { position = FlightController.toWorld(px, py) })
				end
			end
		end
		if phase == "fading" then
			fadeLeft -= dt
			if fadeLeft <= 0 and t >= 1.2 then
				reset()
				return
			end
		end
	end

	-- mood
	local mood: "none" | "Tension" | "Danger" = "none"
	if live and phase ~= "fading" then
		if phase == "telegraph" and dist <= BLAST_R + DRONE_R + 1 then
			mood = "Danger"
		elseif dist <= 25 then
			mood = "Tension"
		end
	end
	setMood(mood)
end

function AsteroidHazard.init()
	HazardEvents.Telegraph:Connect(onTelegraph)
	HazardEvents.Strike:Connect(onStrike)
	HazardEvents.Ended:Connect(onEnded)
	RunService.Heartbeat:Connect(step)
end

return AsteroidHazard
