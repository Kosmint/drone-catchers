--!strict
-- WindHazard: Low Sky wind gusts (Stage 3, #61).
-- Listens to HazardEvents.Telegraph / Strike / Ended for "WindGust" events while the
-- drone is inside the WindGust altitude band (Low Sky, Config/Hazards).
--   Telegraph : soft rounded white wind streaks slide across the screen in the gust
--               direction, starting faint and growing; plays WindGustTelegraph; asks
--               for Mood Tension.
--   Strike    : pushes the drone via FlightController.push("wind", ...) with a clamped
--               vertical component (never pins to floor or ceiling); streaks become
--               stronger and faster; plays WindGust; small CameraController.shake(0.1).
--   Ended     : streaks fade out and FlightController.clearPush("wind").
-- Streak frames are pooled once and reused across runs; cleaned up at run end.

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
local HazardEvents = require(Controllers.HazardEvents)
local UiLayers = require(script.Parent.UiLayers)

local DEF = Hazards.byId.WindGust
local FLOOR_Y = Balance.flight.floor
local FLOOR_MARGIN = 18 -- suppress downward push near the floor
local CEILING_MARGIN = 18 -- suppress upward push near the engine ceiling
local MAX_DIR_Y = 0.5 -- keep gust angle within +/-30 deg of horizontal
local MOOD_SECONDS = 2.5
local STRIKE_SHAKE = 0.1

local POOL_SIZE = 22
local FADE_OUT_SECONDS = 0.45
local WRAP_HALF = 0.68 -- screen-diagonal fractions along the gust axis before wrapping
local LANE_HALF = 0.54 -- screen-diagonal fractions across the gust axis

local STREAK_WHITE = Color3.fromRGB(255, 255, 255)
local STREAK_TINT = Color3.fromRGB(232, 248, 255)

type Phase = "idle" | "telegraph" | "strike" | "fading"

type Streak = {
	frame: Frame,
	along: number,
	lane: number,
	speedMul: number,
	lenMul: number,
	thickMul: number,
	alphaMul: number,
	wavePhase: number,
	telegraphVisible: boolean,
}

local WindHazard = {}

local gui: ScreenGui? = nil
local streaks: { Streak } = {}
local rng = Random.new()

local phase: Phase = "idle"
local phaseElapsed = 0
local activeEventId: number? = nil
local gustDirX = 1
local gustDirY = 0

local lastAlpha = 0
local lastSpeed = 0
local lastLenScale = 1
local lastThickScale = 1

local fadeStartAlpha = 0
local fadeStartSpeed = 0
local fadeStartLen = 1
local fadeStartThick = 1
local fadeShowAll = false

----------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------
local function inBand(): boolean
	local fs = FlightController.state
	if not fs.active or fs.diving then -- hazards end at Recall (#357)
		return false
	end
	return fs.y >= DEF.bandFrom and fs.y <= DEF.bandTo
end

local function clampDir(dx: number, dy: number, sign: number, y: number, top: number): (number, number)
	local clampedY = math.clamp(dy, -MAX_DIR_Y, MAX_DIR_Y)
	local nearFloor = y <= FLOOR_Y + FLOOR_MARGIN and clampedY < 0
	local nearCeiling = y >= top - CEILING_MARGIN and clampedY > 0
	if nearFloor or nearCeiling then
		clampedY = 0
	end
	local signX = if dx < 0 then -1 elseif dx > 0 then 1 else sign
	local nx = signX * math.sqrt(math.max(0, 1 - clampedY * clampedY))
	return nx, clampedY
end

local function streakRotationDeg(): number
	-- Screen +Y is down while flight +Y is up, so screen velocity is (gustDirX, -gustDirY).
	return math.deg(math.atan2(-gustDirY, gustDirX))
end

local function applyStreakRotation()
	local deg = streakRotationDeg()
	for _, s in streaks do
		s.frame.Rotation = deg
	end
end

local function ensurePool()
	local existing = gui
	if existing and existing.Parent then
		return
	end
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	local screen = Instance.new("ScreenGui")
	screen.Name = "WindHazard"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.ScreenInsets = Enum.ScreenInsets.None
	-- Strictly below TouchStick (5) and HUD (10) so streaks never cover controls or panels.
	screen.DisplayOrder = UiLayers.WorldFxBack
	screen.Enabled = false
	screen.Parent = playerGui
	gui = screen

	table.clear(streaks)
	for i = 1, POOL_SIZE do
		local f = Instance.new("Frame")
		f.Name = "Streak"
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.BackgroundColor3 = if i % 3 == 0 then STREAK_TINT else STREAK_WHITE
		f.BackgroundTransparency = 1
		f.BorderSizePixel = 0
		f.Active = false
		f.Selectable = false
		f.Visible = false
		f.Parent = screen

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.5, 0)
		corner.Parent = f

		-- Smooth tail taper: invisible at trailing tip (0), bright near leading head (0.82).
		local grad = Instance.new("UIGradient")
		grad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.35, 0.2),
			NumberSequenceKeypoint.new(0.82, 0),
			NumberSequenceKeypoint.new(1, 0.8),
		})
		grad.Parent = f

		local laneSpan = 2 * LANE_HALF
		local baseLane = -LANE_HALF + ((i - 0.5) / POOL_SIZE) * laneSpan
		table.insert(streaks, {
			frame = f,
			along = 0,
			lane = baseLane,
			speedMul = rng:NextNumber(0.8, 1.25),
			lenMul = rng:NextNumber(0.75, 1.35),
			thickMul = rng:NextNumber(0.75, 1.25),
			alphaMul = rng:NextNumber(0.76, 1),
			wavePhase = rng:NextNumber(0, math.pi * 2),
			-- Evenly spread 2/3 of the lanes across the screen during telegraph; all join on strike.
			telegraphVisible = i % 3 ~= 0,
		})
	end
end

local function seedStreaks()
	ensurePool()
	local deg = streakRotationDeg()
	local laneSpan = 2 * LANE_HALF
	for i, s in streaks do
		local baseLane = -LANE_HALF + ((i - 0.5) / POOL_SIZE) * laneSpan
		s.along = rng:NextNumber(-WRAP_HALF, WRAP_HALF)
		s.lane = baseLane + rng:NextNumber(-0.02, 0.02)
		s.wavePhase = rng:NextNumber(0, math.pi * 2)
		s.frame.Rotation = deg
		s.frame.BackgroundTransparency = 1
		s.frame.Visible = false
	end
	local screen = gui
	if screen then
		screen.Enabled = true
	end
end

local function hideAll()
	for _, s in streaks do
		s.frame.Visible = false
		s.frame.BackgroundTransparency = 1
	end
	local screen = gui
	if screen then
		screen.Enabled = false
	end
end

local function reset()
	phase = "idle"
	phaseElapsed = 0
	activeEventId = nil
	lastAlpha = 0
	lastSpeed = 0
	FlightController.clearPush("wind")
	Mood.release("Wind")
	hideAll()
end

local function beginFade()
	if phase == "idle" or phase == "fading" then
		return
	end
	fadeShowAll = phase == "strike"
	fadeStartAlpha = lastAlpha
	fadeStartSpeed = math.max(lastSpeed, 0.7)
	fadeStartLen = lastLenScale
	fadeStartThick = lastThickScale
	phase = "fading"
	phaseElapsed = 0
end

----------------------------------------------------------------------------
-- Event handlers
----------------------------------------------------------------------------
local function onTelegraph(event: HazardEvents.Event)
	if event.kind ~= "WindGust" or not inBand() then
		return
	end
	local fs = FlightController.state
	local fallbackSign = if event.id % 2 == 0 then 1 else -1
	gustDirX, gustDirY = clampDir(event.dirX, event.dirY, fallbackSign, fs.y, fs.maxAltitude)
	activeEventId = event.id
	phase = "telegraph"
	phaseElapsed = 0
	lastAlpha = 0
	lastSpeed = 0.55
	lastLenScale = 0.65
	lastThickScale = 0.75

	seedStreaks()
	AudioController.play("WindGustTelegraph")
	Mood.request("Wind", "Tension", MOOD_SECONDS)
end

local function onStrike(event: HazardEvents.Event)
	if event.kind ~= "WindGust" then
		return
	end
	if activeEventId ~= event.id then
		return
	end
	if not inBand() then
		activeEventId = nil
		FlightController.clearPush("wind")
		Mood.release("Wind")
		beginFade()
		return
	end

	local fs = FlightController.state
	local fallbackSign = if gustDirX < 0 then -1 else 1
	local nx, ny = clampDir(gustDirX, gustDirY, fallbackSign, fs.y, fs.maxAltitude)
	if nx ~= gustDirX or ny ~= gustDirY then
		gustDirX, gustDirY = nx, ny
		applyStreakRotation()
	end

	local push = DEF.push or 55
	FlightController.push("wind", gustDirX * push, gustDirY * push, DEF.duration)

	phase = "strike"
	phaseElapsed = 0
	AudioController.play("WindGust")
	CameraController.shake(STRIKE_SHAKE)
end

local function onEnded(event: HazardEvents.Event)
	if event.kind ~= "WindGust" then
		return
	end
	if activeEventId ~= event.id then
		return
	end
	activeEventId = nil
	FlightController.clearPush("wind")
	Mood.release("Wind")
	beginFade()
end

----------------------------------------------------------------------------
-- Per-frame visual update
----------------------------------------------------------------------------
local function step(rawDt: number)
	if phase == "idle" then
		return
	end
	local fs = FlightController.state
	if not fs.active then
		reset()
		return
	end
	local activeGust = phase == "telegraph" or phase == "strike"
	if activeGust and not inBand() then
		activeEventId = nil
		FlightController.clearPush("wind")
		Mood.release("Wind")
		beginFade()
	end

	local dt = math.min(rawDt, 1 / 20)
	phaseElapsed += dt

	-- Keep an active strike from ever pinning the drone against the floor or ceiling.
	if phase == "strike" then
		local hitFloor = gustDirY < 0 and fs.y <= FLOOR_Y + FLOOR_MARGIN
		local hitCeiling = gustDirY > 0 and fs.y >= fs.maxAltitude - CEILING_MARGIN
		if hitFloor or hitCeiling then
			gustDirY = 0
			gustDirX = if gustDirX < 0 then -1 else 1
			applyStreakRotation()
			local push = DEF.push or 55
			local remaining = math.max(0.05, DEF.duration - phaseElapsed)
			FlightController.push("wind", gustDirX * push, 0, remaining)
		end
	end

	local alpha = 0
	local speed = 0
	local lenScale = 1
	local thickScale = 1
	local showAll = false
	local extraFade = 1

	if phase == "telegraph" then
		local dur = math.max(0.1, DEF.telegraph)
		local p = math.clamp(phaseElapsed / dur, 0, 1)
		local ramp = p * (0.45 + 0.55 * p)
		alpha = 0.5 * ramp
		speed = 0.55 + 0.6 * p
		lenScale = 0.65 + 0.35 * p
		thickScale = 0.75 + 0.25 * p
		showAll = false
	elseif phase == "strike" then
		local punch = math.min(1, phaseElapsed / 0.12)
		local pulse = 0.92 + 0.08 * math.sin(phaseElapsed * 14)
		alpha = (0.5 + 0.28 * punch) * pulse
		speed = 1.15 + 1.05 * punch
		lenScale = 1 + 0.45 * punch
		thickScale = 1 + 0.22 * punch
		showAll = true
		extraFade = punch
	else
		local f = math.clamp(1 - phaseElapsed / FADE_OUT_SECONDS, 0, 1)
		if f <= 0 then
			phase = "idle"
			phaseElapsed = 0
			hideAll()
			return
		end
		alpha = fadeStartAlpha * f * f
		speed = fadeStartSpeed * (0.45 + 0.55 * f)
		lenScale = fadeStartLen * (0.75 + 0.25 * f)
		thickScale = fadeStartThick * (0.75 + 0.25 * f)
		showAll = fadeShowAll
	end

	lastAlpha = alpha
	lastSpeed = speed
	lastLenScale = lenScale
	lastThickScale = thickScale

	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local vp = cam.ViewportSize
	if vp.X <= 0 or vp.Y <= 0 then
		return
	end
	local cx = vp.X * 0.5
	local cy = vp.Y * 0.5
	local diag = math.sqrt(vp.X * vp.X + vp.Y * vp.Y)

	-- Pixel-space basis aligned with the gust: streaks travel strictly along their own angle.
	local sx = gustDirX
	local sy = -gustDirY
	local px = -sy
	local py = sx

	local baseLen = math.max(70, vp.X * 0.15)
	local baseThick = math.clamp(vp.Y * 0.0085, 3.5, 9)
	local wrapSpan = 2 * WRAP_HALF
	local margin = baseLen * lenScale * 0.8 + 40

	for _, s in streaks do
		if not showAll and not s.telegraphVisible then
			if s.frame.Visible then
				s.frame.Visible = false
			end
			continue
		end

		s.along += speed * s.speedMul * dt
		if s.along > WRAP_HALF then
			s.along -= wrapSpan
			s.wavePhase = rng:NextNumber(0, math.pi * 2)
		end

		local drift = math.sin(phaseElapsed * 4.5 + s.wavePhase) * 0.006
		local lane = s.lane + drift
		local xPx = cx + (s.along * sx + lane * px) * diag
		local yPx = cy + (s.along * sy + lane * py) * diag

		local onScreen = xPx >= -margin and xPx <= vp.X + margin and yPx >= -margin and yPx <= vp.Y + margin
		if not onScreen then
			if s.frame.Visible then
				s.frame.Visible = false
			end
			continue
		end

		local lenPx = math.floor(baseLen * s.lenMul * lenScale + 0.5)
		local thickPx = math.max(3, math.floor(baseThick * s.thickMul * thickScale + 0.5))
		local layerAlpha = if s.telegraphVisible then alpha else alpha * extraFade
		local a = math.clamp(layerAlpha * s.alphaMul, 0, 1)

		s.frame.Position = UDim2.fromOffset(math.floor(xPx + 0.5), math.floor(yPx + 0.5))
		s.frame.Size = UDim2.fromOffset(lenPx, thickPx)
		s.frame.BackgroundTransparency = 1 - a
		if not s.frame.Visible then
			s.frame.Visible = true
		end
	end
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------
function WindHazard.init()
	ensurePool()
	HazardEvents.Telegraph:Connect(onTelegraph)
	HazardEvents.Strike:Connect(onStrike)
	HazardEvents.Ended:Connect(onEnded)
end

function WindHazard.start()
	local ok, signal = pcall(function()
		return (RunService :: any).PreRender
	end)
	local connSignal = if ok and signal then signal else RunService.RenderStepped
	connSignal:Connect(step)
end

return WindHazard
