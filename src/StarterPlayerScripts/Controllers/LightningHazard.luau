--!strict
-- LightningHazard: storm cells + telegraphed lightning in the upper half of Sunset Heights
-- (Stage 3, #62; Config/Hazards.byId.Lightning, band 300..400, telegraph 1.5 s).
--
--   ~3 s before the warning a dark, flat demo-style storm cloud drifts in above the drone.
--   Telegraph (warnAt..t0): the cloud flickers from inside (faster toward the strike), a soft
--     glowing strike column marks where the bolt will land, LightningRumble plays.
--   Strike (t0): a jagged bolt + screen flash + thunder. Inside the column -> HazardClient.hit
--     (the server allows 1 hit per Lightning event); close by -> HazardClient.nearMiss.
--
-- The server validates hits by time only (no flight sim), so the strike point is chosen on
-- the client when the warning starts: near the drone, offset by a deterministic 0..10 studs
-- from the event, so there is always something to dodge but never an unavoidable hit.
-- Lives only while the drone can steer (not during the locked tow dive / explosion), so it
-- also works on the re-entry descent (#67). Everything is pooled per run.

local Players = game:GetService("Players")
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
local HazardClient = require(Controllers.HazardClient)
local HazardEvents = require(Controllers.HazardEvents)
local UiLayers = require(script.Parent.UiLayers)

local DEF = Hazards.byId.Lightning
local BAND_FROM = if DEF then DEF.bandFrom else 300
local BAND_TO = if DEF then DEF.bandTo else 400
local ORIGIN = Balance.flight.origin

local ZONE_RADIUS = 4.5 -- strike column half-width (studs): inside = hit
local NEAR_RADIUS = 9 -- near miss: flash + thump, no damage
local MAX_OFFSET = 10 -- strike point distance from the drone at warning time
local CELL_HEIGHT = 15 -- storm cloud centre above the strike point
local CELL_WIDTH = 26
local CELL_LEAD = 3 -- seconds before warnAt the cloud starts drifting in
local CELL_DRIFT = 22 -- studs it drifts in from the side
local DANGER_RADIUS = 6 -- strike this close to the drone -> Mood Danger during the telegraph
local TENSION_RADIUS = 30 -- a cell this close -> Mood Tension
local BOLT_SEGMENTS = 8
local BOLT_TIME = 0.35
local FLASH_TIME = 0.3
local FADE_TIME = 0.8

local CELL_TINT = Color3.fromRGB(70, 64, 104) -- slate-indigo storm cloud
local CELL_LIT = Color3.fromRGB(205, 200, 255) -- inner flicker
local BOLT_COLOR = Color3.fromRGB(235, 240, 255)
local ZONE_COLOR = Color3.fromRGB(255, 244, 170)
local PARK = CFrame.new(0, -10000, 0)

type Phase = "idle" | "incoming" | "telegraph" | "strike" | "fading"

local LightningHazard = {}

local folder: Folder? = nil
local cellPart: Part? = nil
local cellImage: ImageLabel? = nil
local zonePart: Part? = nil
local zoneFrame: Frame? = nil -- gradient beam drawn on the column part
local boltParts: { Part } = {}
local gui: ScreenGui? = nil
local flashFrame: Frame? = nil

local phase: Phase = "idle"
local event: HazardEvents.Event? = nil -- the HazardSchedule event being shown
local targetX, targetY = 0, 0 -- strike point (flight coords)
local cellX, cellY = 0, 0
local driftFrom = 0 -- cell x offset at the start of the drift
local flashLeft = 0
local fadeLeft = 0
local boltLeft = 0
local hitDone = false
local moodCell = false
local moodDanger = false
local wasActive = false
local flickerPhase = 0 -- accumulated flicker angle since the warning (never from the run clock)
local shownAt = 0 -- hazard clock when the strike column appeared
local cursor = 1 -- first schedule index scanIncoming still has to look at
local lightningIndex: { [number]: number } = {} -- event id -> its ordinal among Lightning events
local MIN_WARNING = 0.5 -- the column must have been visible this long before a strike can hit
local FLICKER_MAX_HZ = 3 -- inner cloud flicker ends at about 3 flashes per second (kid-safe)

local function inBand(y: number): boolean
	return y >= BAND_FROM and y <= BAND_TO
end

local function setMood(cellNear: boolean)
	if cellNear ~= moodCell then
		moodCell = cellNear
		if cellNear then
			Mood.request("Lightning", "Tension")
		else
			Mood.release("Lightning")
		end
	end
end

local function ensureWorld()
	if folder and folder.Parent then
		return
	end
	local f = Instance.new("Folder")
	f.Name = "LightningHazard"
	f.Parent = workspace:FindFirstChild("FlightSpace") or workspace
	folder = f

	-- storm cell: flat card like SkyController's clouds, tinted dark
	local art = SkyArt.clouds[2] or SkyArt.clouds[1]
	local c = Instance.new("Part")
	c.Name = "StormCell"
	c.Anchored, c.CanCollide, c.CanQuery, c.CanTouch, c.CastShadow = true, false, false, false, false
	c.Transparency = 1
	c.Size = Vector3.new(CELL_WIDTH, CELL_WIDTH * art.unitsH / art.unitsW, 0.05)
	c.CFrame = PARK
	local g = Instance.new("SurfaceGui")
	g.Face = Enum.NormalId.Back -- the camera looks down -Z and sees the +Z (Back) face
	g.LightInfluence = 0
	g.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	g.CanvasSize = Vector2.new(512, math.floor(512 * art.unitsH / art.unitsW))
	g.Parent = c
	local img = Instance.new("ImageLabel")
	img.BackgroundTransparency = 1
	img.Size = UDim2.fromScale(1, 1)
	img.Image = art.image
	img.ImageColor3 = CELL_TINT
	img.ImageTransparency = 1
	img.Parent = g
	c.Parent = f
	cellPart, cellImage = c, img

	-- strike column: a soft light beam, faint under the cloud and bright where the bolt lands
	local z = Instance.new("Part")
	z.Name = "StrikeZone"
	z.Anchored, z.CanCollide, z.CanQuery, z.CanTouch, z.CastShadow = true, false, false, false, false
	z.Transparency = 1
	z.Size = Vector3.new(ZONE_RADIUS * 2, CELL_HEIGHT + 4, 0.05)
	z.CFrame = PARK
	local zg = Instance.new("SurfaceGui")
	zg.Face = Enum.NormalId.Back
	zg.LightInfluence = 0
	zg.Brightness = 2
	zg.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	zg.CanvasSize = Vector2.new(90, 190)
	zg.Parent = z
	local zf = Instance.new("Frame")
	zf.Size = UDim2.fromScale(1, 1)
	zf.BackgroundColor3 = ZONE_COLOR
	zf.BackgroundTransparency = 1
	zf.BorderSizePixel = 0
	zf.Parent = zg
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = zf
	local grad = Instance.new("UIGradient")
	grad.Rotation = 90 -- top -> bottom
	grad.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), ZONE_COLOR)
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.85),
		NumberSequenceKeypoint.new(0.75, 0.35),
		NumberSequenceKeypoint.new(1, 0.1),
	})
	grad.Parent = zf
	z.Parent = f
	zonePart, zoneFrame = z, zf

	table.clear(boltParts)
	for i = 1, BOLT_SEGMENTS do
		local b = Instance.new("Part")
		b.Name = "Bolt" .. i
		b.Anchored, b.CanCollide, b.CanQuery, b.CanTouch, b.CastShadow = true, false, false, false, false
		b.Material = Enum.Material.Neon
		b.Color = BOLT_COLOR
		b.Size = Vector3.new(0.45, 1, 0.45)
		b.CFrame = PARK
		b.Parent = f
		table.insert(boltParts, b)
	end
end

local function ensureGui()
	if gui and gui.Parent then
		return
	end
	local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
	local sg = Instance.new("ScreenGui")
	sg.Name = "LightningFlash"
	sg.IgnoreGuiInset = true
	sg.ScreenInsets = Enum.ScreenInsets.None
	sg.ResetOnSpawn = false
	sg.DisplayOrder = UiLayers.WorldFx
	local fr = Instance.new("Frame")
	fr.Size = UDim2.fromScale(1, 1)
	fr.BackgroundColor3 = Color3.new(1, 1, 1)
	fr.BackgroundTransparency = 1
	fr.BorderSizePixel = 0
	fr.Parent = sg
	sg.Parent = pg
	gui, flashFrame = sg, fr
end

local function hideAll()
	if cellPart then
		cellPart.CFrame = PARK
	end
	if cellImage then
		cellImage.ImageTransparency = 1
	end
	if zonePart then
		zonePart.CFrame = PARK
	end
	if zoneFrame then
		zoneFrame.BackgroundTransparency = 1
	end
	for _, b in boltParts do
		b.CFrame = PARK
	end
	if flashFrame then
		flashFrame.BackgroundTransparency = 1
	end
end

local function reset()
	phase = "idle"
	event = nil
	hitDone = false
	flashLeft, fadeLeft, boltLeft = 0, 0, 0
	setMood(false)
	if moodDanger then
		moodDanger = false
		Mood.release("LightningStrike")
	end
	hideAll()
end

local function cleanupRun()
	reset()
	if folder then
		folder:Destroy()
	end
	folder, cellPart, cellImage, zonePart, zoneFrame = nil, nil, nil, nil, nil
	table.clear(boltParts)
	table.clear(lightningIndex)
	cursor = 1
	wasActive = false
end

-- Lightning-only ordinals (ids are shared by every hazard kind)
local function buildIndex()
	table.clear(lightningIndex)
	local n = 0
	for _, e in HazardClient.events() do
		if e.kind == "Lightning" then
			n += 1
			lightningIndex[e.id] = n
		end
	end
end

-- pick the strike point near the drone: deterministic offset from the event. Like the meteor
-- balance (#63), every 3rd Lightning strike aims at the drone itself; the others land to the
-- SIDE (same altitude), so a drone that doesn't move gets a near miss and is never inside the
-- visible column without being hit
local function aimAt(e: HazardEvents.Event)
	local fs = FlightController.state
	local u = (math.abs(e.x) * 0.137) % 1
	local ordinal = lightningIndex[e.id] or e.id
	local side = if e.dirX >= 0 then 1 else -1
	local r = if ordinal % 3 == 0 then 3 * u else ZONE_RADIUS + 1.5 + (MAX_OFFSET - ZONE_RADIUS - 1.5) * u
	targetX = fs.x + side * r
	targetY = fs.y
	cellX = targetX
	cellY = targetY + CELL_HEIGHT
end

-- a jagged bolt from the cloud to the strike point, re-randomized each flicker frame
local function placeBolt()
	local top = Vector3.new(ORIGIN.X + cellX, ORIGIN.Y + cellY - 2, ORIGIN.Z + 0.3)
	local bottom = Vector3.new(ORIGIN.X + targetX, ORIGIN.Y + targetY - 1, ORIGIN.Z + 0.3)
	local prev = top
	for i = 1, BOLT_SEGMENTS do
		local k = i / BOLT_SEGMENTS
		local p = top:Lerp(bottom, k)
		if i < BOLT_SEGMENTS then
			p += Vector3.new((math.random() - 0.5) * 3.2, 0, 0)
		end
		local mid = (prev + p) / 2
		local len = (p - prev).Magnitude
		local b = boltParts[i]
		b.Size = Vector3.new(0.45, len + 0.2, 0.45)
		b.CFrame = CFrame.lookAt(mid, p) * CFrame.Angles(math.pi / 2, 0, 0)
		prev = p
	end
end

local function hideBolt()
	for _, b in boltParts do
		b.CFrame = PARK
	end
end

local function strike()
	local e = event
	if not e then
		return
	end
	local fs = FlightController.state
	local dx, dy = fs.x - targetX, fs.y - targetY
	local dist = math.sqrt(dx * dx + dy * dy)
	-- after a long hitch Telegraph + Strike can fire in the same frame: never hit unwarned
	local warned = HazardClient.clock() - shownAt >= MIN_WARNING
	phase = "strike"
	boltLeft = BOLT_TIME
	flashLeft = FLASH_TIME
	placeBolt()
	AudioController.play("LightningStrike")
	if not hitDone and warned and dist <= ZONE_RADIUS then
		hitDone = true
		HazardClient.hit(e)
		CameraController.shake(0.5)
		FlightController.impulse(if dx >= 0 then 10 else -10, 6)
	elseif dist <= NEAR_RADIUS then
		HazardClient.nearMiss(e)
		CameraController.shake(0.25)
		flashLeft = FLASH_TIME * 0.6
	else
		CameraController.shake(0.08)
		flashLeft = FLASH_TIME * 0.35
	end
	ensureGui()
end

local function onTelegraph(e: HazardEvents.Event)
	if e.kind ~= "Lightning" then
		return
	end
	local fs = FlightController.state
	if not fs.active or fs.locked or not inBand(fs.y) then
		return
	end
	ensureWorld()
	if not event or event.id ~= e.id then
		driftFrom = 0
	end
	event = e
	aimAt(e) -- lock the strike point now (the incoming cloud has been following the drone)
	phase = "telegraph"
	hitDone = false
	flickerPhase = 0
	shownAt = HazardClient.clock()
	AudioController.play("LightningRumble", { position = FlightController.toWorld(cellX, cellY) })
end

local function onStrike(e: HazardEvents.Event)
	if e.kind ~= "Lightning" or not event or event.id ~= e.id or phase ~= "telegraph" then
		return
	end
	strike()
end

local function onEnded(e: HazardEvents.Event)
	if e.kind ~= "Lightning" or not event or event.id ~= e.id or phase == "fading" then
		return
	end
	phase = "fading"
	fadeLeft = FADE_TIME
	if moodDanger then
		moodDanger = false
		Mood.release("LightningStrike")
	end
end

-- start drifting a cloud in a few seconds before the next warning (only in the band)
local function scanIncoming(now: number)
	local events = HazardClient.events()
	if next(lightningIndex) == nil then
		buildIndex()
	end
	while cursor <= #events do
		local e = events[cursor]
		if e.kind ~= "Lightning" or e.warnAt <= now then
			cursor += 1 -- another kind, or already warned/struck
		elseif e.warnAt - now <= CELL_LEAD then
			cursor += 1
			ensureWorld()
			event = e
			aimAt(e)
			driftFrom = if e.dirX >= 0 then -CELL_DRIFT else CELL_DRIFT
			phase = "incoming"
			return
		else
			return -- the next Lightning is still more than CELL_LEAD away
		end
	end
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
	local dt = math.min(rawDt, 0.1)
	local now = HazardClient.clock()
	local live = not fs.locked and inBand(fs.y)

	if phase == "idle" then
		if live then
			scanIncoming(now)
		end
		if phase == "idle" then
			setMood(false)
			return
		end
	end
	local cur = event
	local stale = phase == "incoming" and cur ~= nil and now > cur.warnAt + 0.5
	if (not live or stale) and phase ~= "idle" and phase ~= "fading" then
		-- left the band (or the tow dive / explosion locked it): let the cloud fade away
		phase = "fading"
		fadeLeft = FADE_TIME
		if moodDanger then
			moodDanger = false
			Mood.release("LightningStrike")
		end
	end

	local e = event
	local cell = cellPart
	local img = cellImage
	local zone = zonePart
	local beam = zoneFrame
	if not e or not cell or not img or not zone or not beam then
		reset()
		return
	end

	if phase == "incoming" then
		aimAt(e) -- follow the drone until the warning locks the strike point
	end
	-- cloud position: drifts in during "incoming", then hovers with a slow sway
	local driftK = if phase == "incoming" then math.clamp(1 - (e.warnAt - now) / CELL_LEAD, 0, 1) else 1
	local sway = math.sin(now * 0.7 + e.id) * 0.8
	local cx = cellX + driftFrom * (1 - driftK) * (1 - driftK) + sway
	cell.CFrame = CFrame.new(ORIGIN.X + cx, ORIGIN.Y + cellY, ORIGIN.Z - 0.8)

	-- cloud visibility + inner flicker
	local alpha = 0
	local lit = 0
	if phase == "incoming" then
		alpha = 1 - driftK
	elseif phase == "telegraph" then
		local u = math.clamp((now - e.warnAt) / math.max(0.1, e.t0 - e.warnAt), 0, 1)
		-- flashes per second grow from 1 to FLICKER_MAX_HZ; accumulate the phase (no aliasing)
		flickerPhase += (1 + (FLICKER_MAX_HZ - 1) * u) * 2 * math.pi * dt
		lit = if math.sin(flickerPhase) > 0.3 then 0.35 + 0.35 * u else 0
	elseif phase == "strike" then
		lit = 0.8
		if boltLeft <= 0 then -- don't depend on Ended (it doesn't come after a recall/explosion)
			phase = "fading"
			fadeLeft = FADE_TIME
		end
	elseif phase == "fading" then
		fadeLeft -= dt
		alpha = 1 - math.clamp(fadeLeft / FADE_TIME, 0, 1)
		if fadeLeft <= 0 then
			reset()
			return
		end
	end
	img.ImageTransparency = 0.05 + 0.95 * alpha
	img.ImageColor3 = CELL_TINT:Lerp(CELL_LIT, lit)

	-- strike column during the telegraph: pulses brighter toward the strike
	if phase == "telegraph" then
		local u = math.clamp((now - e.warnAt) / math.max(0.1, e.t0 - e.warnAt), 0, 1)
		zone.CFrame = CFrame.new(ORIGIN.X + targetX, ORIGIN.Y + targetY + (CELL_HEIGHT - 4) / 2, ORIGIN.Z - 0.4)
		beam.BackgroundTransparency = math.clamp(0.55 - 0.45 * u + 0.12 * math.sin(now * 16), 0, 1)
	elseif beam.BackgroundTransparency < 1 then
		beam.BackgroundTransparency = math.min(1, beam.BackgroundTransparency + dt * 3)
		if beam.BackgroundTransparency >= 1 then
			zone.CFrame = PARK
		end
	end

	-- bolt flicker + screen flash
	if boltLeft > 0 then
		boltLeft -= dt
		if boltLeft > 0 then
			placeBolt()
		else
			hideBolt()
		end
	end
	if flashLeft > 0 and flashFrame then
		flashLeft = math.max(0, flashLeft - dt)
		flashFrame.BackgroundTransparency = 1 - 0.55 * (flashLeft / FLASH_TIME)
	end

	-- mood: Danger while the drone is close to the strike column during the telegraph
	local sdx, sdy = fs.x - targetX, fs.y - targetY
	local danger = live and phase == "telegraph" and sdx * sdx + sdy * sdy <= DANGER_RADIUS * DANGER_RADIUS
	if danger ~= moodDanger then
		moodDanger = danger
		if danger then
			Mood.request("LightningStrike", "Danger")
		else
			Mood.release("LightningStrike")
		end
	end
	-- mood: Tension while a cell hangs near the drone in the band
	local ndx, ndy = fs.x - cx, fs.y - cellY
	setMood(live and phase ~= "fading" and ndx * ndx + ndy * ndy <= TENSION_RADIUS * TENSION_RADIUS)
end

function LightningHazard.init()
	HazardEvents.Telegraph:Connect(onTelegraph)
	HazardEvents.Strike:Connect(onStrike)
	HazardEvents.Ended:Connect(onEnded)
	RunService.Heartbeat:Connect(step)
end

return LightningHazard
