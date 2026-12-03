--!strict
-- DebrisHazard: Chapter 2 debris fields in Low Orbit (#339; Config/Hazards.byId.DebrisField,
-- band 0..200, telegraph 1.5 s, 6 s, up to 2 hits 1.5 s apart).
--
--   Telegraph (warnAt..t0): a horizontal "junk river" lane is marked across the screen (soft
--     amber band with dashed edges) and glints flash at the screen edge the junk comes from.
--     Mood Tension when the drone is near the lane.
--   Strike (t0..t1): broken solar panels, rods and metal chunks drift through the lane from
--     that side, spinning. A piece touching the drone -> HazardClient.hit (client cap = maxHits
--     / hitGap, the server checks the same); a close pass -> near-miss whoosh.
--   Counter-play: climb or dive out of the marked lane before the junk arrives.
--
-- Fairness (like Lightning #62): the lane is locked when the warning starts. Every 2nd field
-- runs through the drone's altitude; the others pass just above or below it, so a drone that
-- never moves takes about one hit per two fields and always gets 1.5 s+ of warning.
-- Lives only in a Chapter 2 run. Everything is pooled per run and destroyed at the run's end.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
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
local TimeScale = require(Controllers.TimeScale)

local KIND = "DebrisField"
local DEF = Hazards.byId[KIND]
local MAX_HITS = DEF.maxHits or 2
local HIT_GAP_CLIENT = (DEF.hitGap or 1.5) + 0.35 -- slack over the server's hitGap

local LANE_HALF = 4.5 -- studs above/below the lane centre
local OFFSET_MIN = LANE_HALF + 3 -- a non-aimed lane passes this far (centre to drone) or more
local OFFSET_MAX = LANE_HALF + 8
local PIECES = 12
local DRONE_R = 1.3
local NEAR_R = 4.5
local ENTRY_SPREAD = 3.0 -- pieces enter during the first seconds of the strike (+ cross < duration)
local CROSS_MIN, CROSS_MAX = 2.0, 2.6 -- seconds to cross the screen
local FADE_TIME = 0.5
local MIN_WARNING = 0.5 -- the lane must have been visible this long before a piece can hit
local DASHES = 18

local LANE_COLOR = Color3.fromRGB(255, 196, 96)
local PANEL_COLOR = Color3.fromRGB(58, 104, 196)
local PANEL_LINE = Color3.fromRGB(150, 196, 255)
local ROD_COLOR = Color3.fromRGB(176, 182, 196)
local CAP_COLOR = Color3.fromRGB(110, 116, 132)
local CHUNK_TINT = Color3.fromRGB(162, 166, 182)
local GLINT_COLOR = Color3.fromRGB(255, 250, 225)

type Piece = {
	card: HazardArt.Card,
	sizeW: number, -- world size multipliers of the slot's art (panel, rod, chunk)
	sizeH: number,
	r: number,
	delay: number,
	yOff: number,
	cross: number,
	spin: number,
	rot: number,
	state: "wait" | "fly" | "gone",
	x: number,
	prevX: number, -- last frame's x: hits test the swept segment (no tunnelling at low fps)
	y: number,
	vx: number,
	near: boolean,
	done: boolean, -- already hit or near-missed
}

local DebrisHazard = {}

local folder: Folder? = nil
local laneCard: HazardArt.Card? = nil
local laneFill: Frame? = nil
local laneDashes: { Frame } = {}
local glints: { HazardArt.Card } = {}
local pieces: { Piece } = {}
local burstPart: Part? = nil
local burst: ParticleEmitter? = nil
local shards: ParticleEmitter? = nil -- metal shards + the broken piece (#398)
local puff: ParticleEmitter? = nil

local event: HazardEvents.Event? = nil
local phase: "idle" | "telegraph" | "strike" | "fading" = "idle"
local laneY = 0
local fromSide = 1 -- 1 = junk comes in from the right and drifts left
local shownAt = 0
local fadeLeft = 0
local hitsDealt = 0
local lastHitAt = -math.huge
local moodState: "none" | "Tension" | "Danger" = "none"
local wasActive = false

local function setMood(target: "none" | "Tension" | "Danger")
	if target == moodState then
		return
	end
	moodState = target
	if target == "none" then
		Mood.release("Debris")
	else
		Mood.request("Debris", target)
	end
end

local function buildPiece(i: number, f: Folder): Piece
	local kind = i % 3
	local card: HazardArt.Card
	local w, h = 1, 1
	if kind == 0 then -- broken solar panel
		card = HazardArt.card("DebrisPanel" .. i, f, Vector2.new(128, 64))
		local body = HazardArt.frame(card.gui, PANEL_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.96, 0.9), 0.08)
		local stroke = Instance.new("UIStroke")
		stroke.Color = PANEL_LINE
		stroke.Thickness = 3
		stroke.Parent = body
		for k = 1, 3 do
			HazardArt.frame(body, PANEL_LINE, UDim2.fromScale(k / 4, 0.5), UDim2.new(0, 3, 1, 0))
		end
		HazardArt.frame(body, PANEL_LINE, UDim2.fromScale(0.5, 0.5), UDim2.new(1, 0, 0, 3))
		w, h = 2, 1
	elseif kind == 1 then -- rod / antenna
		card = HazardArt.card("DebrisRod" .. i, f, Vector2.new(128, 32))
		HazardArt.frame(card.gui, ROD_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.9, 0.45), 0.5)
		HazardArt.frame(card.gui, CAP_COLOR, UDim2.fromScale(0.08, 0.5), UDim2.fromScale(0.14, 0.95), 0.3)
		HazardArt.frame(card.gui, CAP_COLOR, UDim2.fromScale(0.92, 0.5), UDim2.fromScale(0.14, 0.95), 0.3)
		w, h = 2.6, 0.65
	else -- metal chunk (a faceted sky rock, tinted steel)
		card = HazardArt.card("DebrisChunk" .. i, f, Vector2.new(128, 128))
		local rocks = SkyArt.ch2.rocks
		local img = HazardArt.image(card.gui, rocks[(i % #rocks) + 1])
		img.ImageColor3 = CHUNK_TINT
		w, h = 2, 2
	end
	return {
		card = card,
		sizeW = w,
		sizeH = h,
		r = 1,
		delay = 0,
		yOff = 0,
		cross = 2.4,
		spin = 0,
		rot = 0,
		state = "gone",
		x = 0,
		y = 0,
		prevX = 0,
		vx = 0,
		near = false,
		done = false,
	}
end

local function glintCard(i: number, f: Folder): HazardArt.Card
	local c = HazardArt.card("DebrisGlint" .. i, f, Vector2.new(64, 64))
	HazardArt.frame(c.gui, GLINT_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 0.12), 0.5)
	HazardArt.frame(c.gui, GLINT_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.12, 1), 0.5)
	HazardArt.frame(c.gui, GLINT_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.34, 0.34), 0.5)
	return c
end

local function ensureWorld()
	if folder and folder.Parent then
		return
	end
	local f = HazardArt.folder("DebrisHazard")
	folder = f

	local lane = HazardArt.card("DebrisLane", f, Vector2.new(1024, 96))
	local fill = HazardArt.frame(lane.gui, LANE_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1))
	fill.BackgroundTransparency = 1
	local grad = Instance.new("UIGradient")
	grad.Rotation = 90
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.5, 0.85),
		NumberSequenceKeypoint.new(1, 0.3),
	})
	grad.Parent = fill
	table.clear(laneDashes)
	for k = 0, DASHES - 1 do
		for _, yy in { 0.03, 0.97 } do
			local d = HazardArt.frame(
				lane.gui,
				LANE_COLOR,
				UDim2.fromScale((k + 0.5) / DASHES, yy),
				UDim2.new(0.6 / DASHES, 0, 0, 6),
				0.5
			)
			d.BackgroundTransparency = 1
			table.insert(laneDashes, d)
		end
	end
	laneCard, laneFill = lane, fill

	table.clear(glints)
	for i = 1, 3 do
		table.insert(glints, glintCard(i, f))
	end
	table.clear(pieces)
	for i = 1, PIECES do
		table.insert(pieces, buildPiece(i, f))
	end

	local bp = Instance.new("Part")
	bp.Name = "DebrisBurst"
	bp.Anchored, bp.CanCollide, bp.CanQuery, bp.CanTouch, bp.CastShadow = true, false, false, false, false
	bp.Transparency = 1
	bp.Size = Vector3.one * 0.4
	bp.CFrame = HazardArt.PARK
	local pe = Instance.new("ParticleEmitter")
	pe.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	pe.Color = ColorSequence.new(Color3.fromRGB(255, 240, 200), Color3.fromRGB(150, 170, 210))
	pe.Size = NumberSequence.new(0.6, 0)
	pe.Lifetime = NumberRange.new(0.3, 0.6)
	pe.Speed = NumberRange.new(10, 22)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.Drag = 3
	pe.LightEmission = 1
	pe.LightInfluence = 0
	pe.Rate = 0
	pe.Parent = bp
	-- metal shards: small steel flakes that tumble away (the piece breaking apart)
	local sh = Instance.new("ParticleEmitter")
	sh.Name = "Shards"
	sh.Color = ColorSequence.new(Color3.fromRGB(210, 214, 226), CAP_COLOR)
	sh.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 0.25) })
	sh.Squash = NumberSequence.new(-0.6)
	sh.Lifetime = NumberRange.new(0.6, 1.0)
	sh.Speed = NumberRange.new(14, 26)
	sh.SpreadAngle = Vector2.new(180, 180)
	sh.Drag = 2.5
	sh.Rotation = NumberRange.new(0, 360)
	sh.RotSpeed = NumberRange.new(-480, 480)
	sh.LightEmission = 0.15
	sh.LightInfluence = 0.4
	sh.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.7, 0.1),
		NumberSequenceKeypoint.new(1, 1),
	})
	sh.Rate = 0
	sh.Parent = bp
	-- a short grey puff where it struck
	local pf = Instance.new("ParticleEmitter")
	pf.Name = "Puff"
	pf.Texture = "rbxasset://textures/particles/smoke_main.dds"
	pf.Color = ColorSequence.new(Color3.fromRGB(190, 194, 206), Color3.fromRGB(120, 124, 140))
	pf.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 3.2) })
	pf.Lifetime = NumberRange.new(0.5, 0.8)
	pf.Speed = NumberRange.new(2, 6)
	pf.SpreadAngle = Vector2.new(180, 180)
	pf.Drag = 2
	pf.LightInfluence = 0.5
	pf.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) })
	pf.Rate = 0
	pf.Parent = bp
	bp.Parent = f
	burstPart, burst, shards, puff = bp, pe, sh, pf
end

local function setLaneAlpha(fillA: number, dashA: number)
	if laneFill then
		laneFill.BackgroundTransparency = 1 - fillA
	end
	for _, d in laneDashes do
		d.BackgroundTransparency = 1 - dashA
	end
end

local function hideAll()
	if laneCard then
		HazardArt.park(laneCard)
	end
	setLaneAlpha(0, 0)
	for _, g in glints do
		HazardArt.park(g)
	end
	for _, p in pieces do
		p.state = "gone"
		HazardArt.park(p.card)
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
	folder, laneCard, laneFill, burstPart, burst = nil, nil, nil, nil, nil
	shards, puff = nil, nil
	table.clear(laneDashes)
	table.clear(glints)
	table.clear(pieces)
	wasActive = false
end

-- lock the lane and plan the pieces (deterministic per event, so a replay looks the same)
local function plan(e: HazardEvents.Event)
	local fs = FlightController.state
	local ordinal = HazardArt.ordinal(KIND, e.id)
	local rng = Random.new(e.id * 4099 + 17)
	fromSide = if e.dirX >= 0 then 1 else -1
	local lo = math.max(DEF.bandFrom, Balance.flight.floor) + 2
	local hi = math.min(DEF.bandTo, fs.maxAltitude) - 2
	if ordinal % 2 == 0 then
		local side = if e.dirY >= 0 then 1 else -1
		laneY = HazardArt.sideLane(fs.y, rng:NextNumber(OFFSET_MIN, OFFSET_MAX), side, lo, hi, OFFSET_MIN)
	else
		laneY = math.clamp(fs.y, lo, math.max(lo, hi))
	end
	for i, p in pieces do
		p.delay = (i - 1) / PIECES * ENTRY_SPREAD + rng:NextNumber(0, 0.25)
		p.yOff = rng:NextNumber(-LANE_HALF + 0.8, LANE_HALF - 0.8)
		p.r = rng:NextNumber(0.75, 1.5)
		p.cross = rng:NextNumber(CROSS_MIN, CROSS_MAX)
		p.spin = rng:NextNumber(-2.2, 2.2)
		p.rot = rng:NextNumber(0, math.pi * 2)
		p.state = "wait"
		p.near = false
		p.done = false
		HazardArt.park(p.card)
	end
end

local function onTelegraph(e: HazardEvents.Event)
	if e.kind ~= KIND or not HazardArt.inChapter(DEF) or not HazardArt.live(DEF) then
		return
	end
	ensureWorld()
	event = e
	phase = "telegraph"
	hitsDealt = 0
	lastHitAt = -math.huge
	shownAt = HazardClient.clock()
	plan(e)
	AudioController.play("WindGustTelegraph", { volume = 0.5, pitch = 1.25 })
end

local function onStrike(e: HazardEvents.Event)
	if not event or event.id ~= e.id or phase ~= "telegraph" then
		return
	end
	phase = "strike"
	AudioController.play("MeteorWhoosh", { volume = 0.6, pitch = 0.8 })
end

local function onEnded(e: HazardEvents.Event)
	if not event or event.id ~= e.id or phase == "fading" or phase == "idle" then
		return
	end
	phase = "fading"
	fadeLeft = FADE_TIME
	setMood("none")
end

local function onHullChanged(_hull: number, _hullMax: number, e: HazardEvents.Event?)
	if e and event and e.id == event.id then
		hitsDealt += 1
	end
end

local function hitPiece(e: HazardEvents.Event, p: Piece)
	local now = HazardClient.clock()
	if hitsDealt >= MAX_HITS or now - lastHitAt < HIT_GAP_CLIENT or now - shownAt < MIN_WARNING then
		return false
	end
	lastHitAt = now
	HazardClient.hit(e)
	-- a metal crash, not the meteor's blast (#398): its own clang, a hard shove the way the junk
	-- was going plus a spin, a red flash on the hull, sparks + shards, and the piece breaks
	local up = if FlightController.state.y >= p.y then 1 else -1
	AudioController.play("DebrisHit", { position = FlightController.toWorld(p.x, p.y) })
	CameraController.shake(0.6)
	FlightController.impulse(-fromSide * 22, up * 8)
	FlightController.knock(-fromSide, 1)
	if burstPart and burst then
		burstPart.CFrame = CFrame.new(
			FlightController.toWorld((p.x + FlightController.state.x) / 2, (p.y + FlightController.state.y) / 2)
		)
		burst:Emit(36)
		if shards then
			shards:Emit(16)
		end
		if puff then
			puff:Emit(6)
		end
	end
	return true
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
	if phase == "idle" or not e then
		return
	end
	local dt = math.min(rawDt, 0.1)
	local moveDt = dt * TimeScale.get()
	local now = HazardClient.clock()
	local live = HazardArt.live(DEF)
	local vx, _vy, vw, _vh = HazardArt.view()
	local lane = laneCard
	if not lane then
		reset()
		return
	end

	-- lane marker: follows the view sideways (the river is endless), locked in altitude
	local fade = 1
	if phase == "fading" then
		fadeLeft -= dt
		fade = math.clamp(fadeLeft / FADE_TIME, 0, 1)
	end
	HazardArt.place(lane, vx, laneY, vw + 40, LANE_HALF * 2, 0, HazardArt.Z_BACK)
	if phase == "telegraph" then
		local u = math.clamp((now - e.warnAt) / math.max(0.1, e.t0 - e.warnAt), 0, 1)
		local pulse = 0.5 + 0.5 * math.sin(now * 9)
		setLaneAlpha(0.25 + 0.2 * u * pulse, 0.45 + 0.4 * u)
	else
		setLaneAlpha(0.12 * fade, 0.4 * fade)
	end

	-- glints at the incoming edge during the warning
	for i, g in glints do
		if phase == "telegraph" then
			local k = 0.5 + 0.5 * math.sin(now * 10 + i * 2.1)
			local s = 0.6 + 1.4 * k
			local gx = vx + fromSide * (vw / 2 - 3 - i * 1.5)
			HazardArt.place(g, gx, laneY + (i - 2) * 2.6, s, s, now * 1.5 + i, HazardArt.Z_FRONT)
		else
			HazardArt.park(g)
		end
	end

	-- pieces
	local strikeT = now - e.t0
	local anyFlying = false
	local inLane = live and math.abs(fs.y - laneY) <= LANE_HALF + DRONE_R
	for _, p in pieces do
		if p.state == "wait" and (phase == "strike" or phase == "fading") and strikeT >= p.delay then
			if phase == "fading" then
				p.state = "gone" -- the field is over: nothing new enters
				continue
			end
			local span = vw / 2 + 6
			p.x = vx + fromSide * span
			p.y = laneY + p.yOff
			p.vx = -fromSide * (2 * span) / p.cross
			p.state = "fly"
		end
		if p.state ~= "fly" then
			continue
		end
		anyFlying = true
		p.prevX = p.x
		p.x += p.vx * moveDt
		p.rot += p.spin * moveDt
		local w, h = p.sizeW * p.r, p.sizeH * p.r
		HazardArt.place(p.card, p.x, p.y, w, h, p.rot, HazardArt.Z_FRONT)
		if math.abs(p.x - vx) > vw / 2 + 12 and (p.x - vx) * p.vx > 0 then
			p.state = "gone"
			HazardArt.park(p.card)
			continue
		end
		if live and not p.done and phase == "strike" then
			-- closest point of this frame's path (pieces move straight sideways)
			local cx = math.clamp(fs.x, math.min(p.prevX, p.x), math.max(p.prevX, p.x))
			local dx, dy = fs.x - cx, fs.y - p.y
			local d = math.sqrt(dx * dx + dy * dy)
			local reach = DRONE_R + p.r * 0.75
			if d <= reach then
				p.done = true
				if hitPiece(e, p) then
					p.state = "gone"
					HazardArt.park(p.card)
				end
			elseif d <= NEAR_R + p.r then
				p.near = true
			elseif p.near then
				p.done = true
				HazardClient.nearMiss(e)
				AudioController.play("MeteorWhoosh", { position = FlightController.toWorld(p.x, p.y), pitch = 1.4 })
				CameraController.shake(0.12)
			end
		end
	end

	-- mood
	local mood: "none" | "Tension" | "Danger" = "none"
	if live and phase ~= "fading" then
		if phase == "strike" and inLane then
			mood = "Danger"
		elseif math.abs(fs.y - laneY) <= LANE_HALF + 12 then
			mood = "Tension"
		end
	end
	setMood(mood)

	if phase == "fading" and fade <= 0 and not anyFlying then
		reset()
	end
end

function DebrisHazard.init()
	HazardEvents.Telegraph:Connect(onTelegraph)
	HazardEvents.Strike:Connect(onStrike)
	HazardEvents.Ended:Connect(onEnded)
	HazardEvents.HullChanged:Connect(onHullChanged)
	RunService.Heartbeat:Connect(step)
end

return DebrisHazard
