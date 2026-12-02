--!strict
-- SatelliteHazard: Chapter 2 sweeping satellites in upper Low Orbit (#339;
-- Config/Hazards.byId.SatelliteSweep, band 80..200, telegraph 2 s, sweep 4 s, 1 hit).
--
--   Telegraph (warnAt..t0): a red beacon blinks at the screen edge the satellite comes from and
--     a dark "shadow lane" with travel chevrons marks the altitude it will sweep. Warning beep,
--     Mood Tension when the drone is near the lane.
--   Strike (t0..t1): the satellite (Chapter 2 sky art, SkyArt.ch2.satellites) sweeps across the
--     screen through the lane once. So it never looks like the harmless background satellites,
--     the art is tinted red/amber, a pulsing red danger halo rides behind it and the blinking
--     beacon rides on it for the whole sweep. Touching it -> HazardClient.hit (1 per event, the server
--     checks the same); passing close -> near-miss whoosh.
--   Counter-play: move up or down out of the shadow lane before it arrives.
--
-- Fairness: the lane is locked when the warning starts. Every 2nd sweep aims at the drone's
-- altitude; the others pass just above or below, so a still drone is hit at most every other
-- sweep, always after a 2 s warning. Chapter 2 runs only; pooled per run.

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

local KIND = "SatelliteSweep"
local DEF = Hazards.byId[KIND]

local SAT_W = 18 -- studs (the art is 2:1)
local SAT_H = 9
local HIT_HALF_W = SAT_W * 0.44 -- the solid part of the art (panels + body)
local HIT_HALF_H = SAT_H * 0.3
local LANE_HALF = HIT_HALF_H + 1.5 -- the marked lane covers the hit box with a little margin
local DRONE_R = 1.3
local NEAR_EXTRA = 3
local OFFSET_MIN = LANE_HALF + DRONE_R + 2.5 -- a non-aimed sweep passes at least this far away
local OFFSET_MAX = LANE_HALF + DRONE_R + 7
local MIN_WARNING = 0.5
local FADE_TIME = 0.5
local BEACON_HZ = 2.5 -- kid-safe blink

local SHADOW_COLOR = Color3.fromRGB(20, 26, 60)
local LANE_EDGE = Color3.fromRGB(255, 110, 96)
local BEACON_COLOR = Color3.fromRGB(255, 70, 60)
local SAT_TINT = Color3.fromRGB(255, 140, 105) -- red/amber: "this one hurts"
local HALO_COLOR = Color3.fromRGB(255, 50, 40)
local HALO_W = SAT_W * 1.2 -- the halo card behind the satellite
local HALO_H = SAT_H * 1.35
local HALO_HZ = 2 -- kid-safe pulse
local Z_HALO = HazardArt.Z_FRONT - 0.05 -- just behind the satellite
local Z_BEACON = HazardArt.Z_FRONT + 0.05 -- just in front of it

local SatelliteHazard = {}

local folder: Folder? = nil
local sat: HazardArt.Card? = nil
local satImage: ImageLabel? = nil
local halo: HazardArt.Card? = nil
local haloFill: Frame? = nil
local haloRing: UIStroke? = nil
local lane: HazardArt.Card? = nil
local laneFill: Frame? = nil
local laneEdges: { Frame } = {}
local chevrons: TextLabel? = nil
local beacon: HazardArt.Card? = nil
local beaconDot: Frame? = nil

local event: HazardEvents.Event? = nil
local phase: "idle" | "telegraph" | "strike" | "fading" = "idle"
local laneY = 0
local fromSide = 1 -- 1 = enters on the right, travels left
local startX, endX = 0, 0
local shownAt = 0
local fadeLeft = 0
local hitDone = false
local nearState: "none" | "close" | "done" = "none"
local moodState: "none" | "Tension" | "Danger" = "none"
local wasActive = false
local beepedAt = -math.huge

local function setMood(target: "none" | "Tension" | "Danger")
	if target == moodState then
		return
	end
	moodState = target
	if target == "none" then
		Mood.release("Satellite")
	else
		Mood.request("Satellite", target)
	end
end

local function ensureWorld()
	if folder and folder.Parent then
		return
	end
	local f = HazardArt.folder("SatelliteHazard")
	folder = f

	local l = HazardArt.card("SatelliteLane", f, Vector2.new(1024, 96))
	local fill = HazardArt.frame(l.gui, SHADOW_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1))
	fill.BackgroundTransparency = 1
	table.clear(laneEdges)
	for _, yy in { 0.02, 0.98 } do
		local edge = HazardArt.frame(l.gui, LANE_EDGE, UDim2.fromScale(0.5, yy), UDim2.new(1, 0, 0, 4))
		edge.BackgroundTransparency = 1
		table.insert(laneEdges, edge)
	end
	local chev = Instance.new("TextLabel")
	chev.BackgroundTransparency = 1
	chev.AnchorPoint = Vector2.new(0.5, 0.5)
	chev.Position = UDim2.fromScale(0.5, 0.5)
	chev.Size = UDim2.fromScale(1, 0.8)
	chev.Font = Enum.Font.FredokaOne
	chev.TextScaled = true
	chev.TextColor3 = LANE_EDGE
	chev.TextTransparency = 1
	chev.Parent = l.gui
	lane, laneFill, chevrons = l, fill, chev

	local b = HazardArt.card("SatelliteBeacon", f, Vector2.new(64, 64))
	local beaconGlow = HazardArt.frame(b.gui, BEACON_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(1, 1), 0.5)
	beaconGlow.BackgroundTransparency = 0.7
	local dot = HazardArt.frame(b.gui, BEACON_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.fromScale(0.45, 0.45), 0.5)
	beacon, beaconDot = b, dot

	local s = HazardArt.card("Satellite", f, Vector2.new(512, 256))
	local img = HazardArt.image(s.gui, SkyArt.ch2.satellites[1].image)
	img.ImageColor3 = SAT_TINT
	sat, satImage = s, img

	-- pulsing red danger halo: a soft oval glow with a bright outline ring
	local h = HazardArt.card("SatelliteHalo", f, Vector2.new(512, 256))
	local hf = HazardArt.frame(h.gui, HALO_COLOR, UDim2.fromScale(0.5, 0.5), UDim2.new(1, -16, 1, -16), 0.5)
	hf.BackgroundTransparency = 1
	local ring = Instance.new("UIStroke")
	ring.Color = HALO_COLOR
	ring.Thickness = 10
	ring.Transparency = 1
	ring.Parent = hf
	halo, haloFill, haloRing = h, hf, ring
end

local function hideAll()
	for _, c in { sat, halo, lane, beacon } do
		if c then
			HazardArt.park(c)
		end
	end
	if laneFill then
		laneFill.BackgroundTransparency = 1
	end
	for _, edge in laneEdges do
		edge.BackgroundTransparency = 1
	end
	if chevrons then
		chevrons.TextTransparency = 1
	end
	if haloFill then
		haloFill.BackgroundTransparency = 1
	end
	if haloRing then
		haloRing.Transparency = 1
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
	folder, sat, satImage, lane, laneFill, chevrons, beacon, beaconDot = nil, nil, nil, nil, nil, nil, nil, nil
	halo, haloFill, haloRing = nil, nil, nil
	table.clear(laneEdges)
	wasActive = false
end

local function onTelegraph(e: HazardEvents.Event)
	if e.kind ~= KIND or not HazardArt.inChapter(DEF) or not HazardArt.live(DEF) then
		return
	end
	ensureWorld()
	local fs = FlightController.state
	local ordinal = HazardArt.ordinal(KIND, e.id)
	local rng = Random.new(e.id * 7151 + 3)
	local lo = math.max(DEF.bandFrom, Balance.flight.floor) + 1
	local hi = math.min(DEF.bandTo, fs.maxAltitude) - 1
	if ordinal % 2 == 0 then
		local side = if e.dirY >= 0 then 1 else -1
		laneY = HazardArt.sideLane(fs.y, rng:NextNumber(OFFSET_MIN, OFFSET_MAX), side, lo, hi, OFFSET_MIN)
	else
		laneY = math.clamp(fs.y, lo, math.max(lo, hi))
	end
	fromSide = if e.dirX >= 0 then 1 else -1
	local arts = SkyArt.ch2.satellites
	if satImage then
		satImage.Image = arts[(ordinal % #arts) + 1].image
	end
	if chevrons then
		chevrons.Text = if fromSide > 0 then "<    <    <    <    <    <" else ">    >    >    >    >    >"
	end
	event = e
	phase = "telegraph"
	hitDone = false
	nearState = "none"
	shownAt = HazardClient.clock()
	beepedAt = -math.huge
end

local function onStrike(e: HazardEvents.Event)
	if not event or event.id ~= e.id or phase ~= "telegraph" then
		return
	end
	local vx, _vy, vw, _vh = HazardArt.view()
	startX = vx + fromSide * (vw / 2 + SAT_W / 2 + 2)
	endX = vx - fromSide * (vw / 2 + SAT_W / 2 + 2)
	phase = "strike"
	AudioController.play("WindGust", { pitch = 0.7, volume = 0.8 })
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
	local s, l, b, fill, chev, dot = sat, lane, beacon, laneFill, chevrons, beaconDot
	local h, hf, ring = halo, haloFill, haloRing
	if phase == "idle" or not e then
		return
	end
	if not s or not l or not b or not fill or not chev or not dot or not h or not hf or not ring then
		reset()
		return
	end
	local dt = math.min(rawDt, 0.1)
	local now = HazardClient.clock()
	local live = HazardArt.live(DEF)
	local vx, vy, vw, vh = HazardArt.view()

	local fade = 1
	if phase == "fading" then
		fadeLeft -= dt
		fade = math.clamp(fadeLeft / FADE_TIME, 0, 1)
	end

	-- shadow lane
	HazardArt.place(l, vx, laneY, vw + 40, LANE_HALF * 2, 0, HazardArt.Z_BACK)
	if phase == "telegraph" then
		local u = math.clamp((now - e.warnAt) / math.max(0.1, e.t0 - e.warnAt), 0, 1)
		fill.BackgroundTransparency = 0.75 - 0.2 * u
		chev.TextTransparency = 0.6 - 0.35 * u + 0.15 * math.sin(now * 8)
		for _, edge in laneEdges do
			edge.BackgroundTransparency = 0.5 - 0.35 * u
		end
	else
		fill.BackgroundTransparency = 1 - 0.3 * fade
		chev.TextTransparency = 1
		for _, edge in laneEdges do
			edge.BackgroundTransparency = 1 - 0.5 * fade
		end
	end

	local beaconOn = math.sin(now * BEACON_HZ * 2 * math.pi) > 0

	-- the sweep: the tinted satellite, its pulsing halo behind and the beacon riding on it
	local satX = startX
	local sweeping = false
	if phase == "strike" or phase == "fading" then
		local u = math.clamp((now - e.t0) / math.max(0.1, e.t1 - e.t0), 0, 1)
		satX = startX + (endX - startX) * u
		sweeping = not (phase == "fading" and (u >= 1 or fade <= 0))
		if sweeping then
			local wobble = math.sin(now * 1.7 + e.id) * 0.06
			local satY = laneY + math.sin(now * 2.3) * 0.3
			HazardArt.place(s, satX, satY, SAT_W, SAT_H, wobble, HazardArt.Z_FRONT)
			local pulse = 0.5 + 0.5 * math.sin(now * HALO_HZ * 2 * math.pi)
			local grow = 1 + 0.06 * pulse
			HazardArt.place(h, satX, satY, HALO_W * grow, HALO_H * grow, wobble, Z_HALO)
			hf.BackgroundTransparency = 1 - (0.2 + 0.2 * pulse) * fade
			ring.Transparency = 1 - (0.45 + 0.5 * pulse) * fade
			-- the beacon sits on the satellite's body, a little above the middle
			HazardArt.place(b, satX, satY + SAT_H * 0.32, 3.2, 3.2, 0, Z_BEACON)
			dot.BackgroundTransparency = if beaconOn then 1 - fade else 1 - 0.3 * fade
		end
	end
	if not sweeping then
		HazardArt.park(s)
		HazardArt.park(h)
	end

	-- telegraph: the beacon blinks at the incoming edge (clamped to the screen so it is seen)
	if phase == "telegraph" then
		local by = math.clamp(laneY, vy - vh / 2 + 3, vy + vh / 2 - 3)
		HazardArt.place(b, vx + fromSide * (vw / 2 - 3), by, 3.2, 3.2, 0, HazardArt.Z_FRONT)
		dot.BackgroundTransparency = if beaconOn then 0 else 0.7
		if beaconOn and now - beepedAt > 0.8 then
			beepedAt = now
			AudioController.play("Warning", { volume = 0.45, pitch = 1.2 })
		end
	elseif not sweeping then
		HazardArt.park(b)
	end

	-- hit / near miss
	if phase == "strike" and live and not hitDone then
		local dx = math.abs(fs.x - satX) - HIT_HALF_W
		local dy = math.abs(fs.y - laneY) - HIT_HALF_H
		local gap = math.max(dx, dy)
		if gap <= DRONE_R and now - shownAt >= MIN_WARNING then
			hitDone = true
			HazardClient.hit(e)
			AudioController.play("MeteorImpact", { pitch = 0.9 })
			CameraController.shake(0.5)
			FlightController.impulse(-fromSide * 14, if fs.y >= laneY then 8 else -8)
		elseif gap <= DRONE_R + NEAR_EXTRA then
			if nearState == "none" then
				nearState = "close"
			end
		elseif nearState == "close" then
			nearState = "done"
			HazardClient.nearMiss(e)
			AudioController.play("MeteorWhoosh", { position = FlightController.toWorld(satX, laneY), pitch = 0.8 })
			CameraController.shake(0.15)
		end
	end

	-- mood
	local nearLane = math.abs(fs.y - laneY) <= LANE_HALF + 10
	local mood: "none" | "Tension" | "Danger" = "none"
	if live and phase ~= "fading" then
		if phase == "strike" and math.abs(fs.y - laneY) <= LANE_HALF + DRONE_R then
			mood = "Danger"
		elseif nearLane then
			mood = "Tension"
		end
	end
	setMood(mood)

	if phase == "fading" and fade <= 0 then
		reset()
	end
end

function SatelliteHazard.init()
	HazardEvents.Telegraph:Connect(onTelegraph)
	HazardEvents.Strike:Connect(onStrike)
	HazardEvents.Ended:Connect(onEnded)
	RunService.Heartbeat:Connect(step)
end

return SatelliteHazard
