--!strict
-- MoodController: the run's mood, smoothed, with its screen effects (plan/00_GAME_DESIGN.md §8, #59).
-- Calm -> Tension -> Danger -> relief, kid-friendly: exciting, never scary or hard to read.
--
-- Every frame it reads Shared/Mood.evaluate() (the highest request wins) and applies hysteresis:
--   * up at once (Calm -> Tension -> Danger);
--   * down only after the lower state has held for DOWN_HOLD seconds (no flicker at thresholds);
--   * Triumph (Mood.triumph) overrides the effects for its seconds, then the smoothed state returns.
-- Built-in requests (#134: relief comes quickly, a kid shouldn't sit in tense music for minutes):
--   * "Battery": Tension < 25 % (the HUD already shows a low-battery toast), Danger < 10 % (+ a banner);
--     released while recalling home (FlightController.state.diving, also the #67 re-entry).
--   * "HullHit": Danger for ~6 s (HULL_HIT_DANGER + DOWN_HOLD) after a hit that leaves the drone one hit from exploding;
--     "Hull": then only Tension while hull stays at 1 (Danger again only for a real threat).
-- Legendary+ catch -> Mood.triumph(4). Everything is released and eased back out at run end.
--
-- Effects (eased ~0.6 s, flight only): MoodGrade ColorCorrection on the camera (on top of the zone CC,
-- never replacing it), an edge vignette below the HUD, FOV -3 deg in Danger (CameraController.setFovOffset),
-- a slow red edge pulse in Danger, a golden tint + edge sparkles for Triumph.
--
--   MoodController.current()   -> "Calm" | "Tension" | "Danger" (smoothed; AudioController reads this)
--   MoodController.triumph()   -> boolean
--   MoodController.Changed     -> Signal (state, triumph)
--
-- Studio only: ReplicatedStorage.DevHooks.Mood (client-side BindableEvent). During Play, switch the
-- command bar to the Client context (or use the MCP's Client datamodel), e.g.:
--   game.ReplicatedStorage.DevHooks.Mood:Fire("Danger", 6)    -- request for 6 s (nil = until "Calm")
--   game.ReplicatedStorage.DevHooks.Mood:Fire("Triumph", 4)
--   game.ReplicatedStorage.DevHooks.Mood:Fire("Calm")         -- release the dev request
--   game.ReplicatedStorage.DevHooks.MoodState:Invoke()         -- { state, triumph, sources = { Cold = "Tension", ... } }
-- (Mood lives on the client, so the server's DebugCommand "dump" can't see it; use MoodState.)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local Mood = require(Shared.Mood)
local Signal = require(Shared.Util.Signal)

local Controllers = script.Parent
local CatchEvents = require(Controllers.CatchEvents)
local CameraController = require(Controllers.CameraController)
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)
local UiLayers = require(script.Parent.UiLayers)

local MoodController = {}
MoodController.Changed = Signal.new() -- (state: Mood.State, triumph: boolean)

local DOWN_HOLD = 2.5 -- seconds a lower state must hold before the mood goes down
local EASE_TAU = 0.2 -- exponential easing time constant: ~95 % after 0.6 s
local SETTLE = 0.002 -- weights closer than this to their target snap to it

-- battery triggers (fraction of batteryMax); release a bit above the threshold so the
-- request itself doesn't flicker either
-- same thresholds as the HUD battery colours and the "Battery low" toast (Balance.battery)
local BATTERY_TENSION = Balance.battery.lowThreshold
local BATTERY_TENSION_OFF = BATTERY_TENSION + 0.02
local BATTERY_DANGER = Balance.battery.criticalThreshold
local BATTERY_DANGER_OFF = BATTERY_DANGER + 0.02
local HULL_HIT_DANGER = 3.5 -- request seconds after a hit that leaves hull at 1 (+ DOWN_HOLD = ~6 s of Danger)
local TRIUMPH_SECONDS = 4
local TRIUMPH_MIN_TIER = 4 -- Legendary

local DANGER_FOV = -3
local PULSE_PERIOD = 1.2

local RANK = Mood.RANK

----------------------------------------------------------------------------
-- smoothed state
----------------------------------------------------------------------------
local smoothed: Mood.State = "Calm"
local triumphOn = false
local lowerSince: number? = nil -- when raw first dropped below `smoothed`
local lowerPeak: Mood.State = "Calm" -- highest raw state seen while below
local batteryLevel: Mood.State = "Calm" -- current "Battery" request (with release margin)
local hullLowOn = false -- current "Hull" (Tension) request
local lastHull = -1 -- hull seen last frame (-1 = no run yet)
local batteryWarned: Mood.State = "Calm" -- highest battery warning shown this run

function MoodController.current(): Mood.State
	return smoothed
end

function MoodController.triumph(): boolean
	return triumphOn
end

local function stepState(raw: Mood.State, now: number): Mood.State
	if RANK[raw] > RANK[smoothed] then
		lowerSince = nil
		return raw
	elseif RANK[raw] == RANK[smoothed] then
		lowerSince = nil
		return smoothed
	end
	local since = lowerSince
	if not since then
		lowerSince, lowerPeak = now, raw
		return smoothed
	end
	if RANK[raw] > RANK[lowerPeak] then
		lowerPeak = raw
	end
	if now - since < DOWN_HOLD then
		return smoothed
	end
	-- held long enough: step down to the highest state seen meanwhile, then keep watching
	local nextState: Mood.State = lowerPeak
	if RANK[raw] < RANK[nextState] then
		lowerSince, lowerPeak = now, raw
	else
		lowerSince = nil
	end
	return nextState
end

----------------------------------------------------------------------------
-- built-in triggers
----------------------------------------------------------------------------
local function updateTriggers()
	local s = FlightController.state
	local frac = if s.batteryMax > 0 then s.battery / s.batteryMax else 1
	local level: Mood.State = batteryLevel
	-- recalling home: the player already did the right thing, let them relax
	if s.diving or (level ~= "Calm" and frac >= BATTERY_TENSION_OFF) then
		level = "Calm"
	elseif frac < BATTERY_DANGER then
		level = "Danger"
	elseif frac < BATTERY_TENSION then
		level = if level == "Danger" and frac < BATTERY_DANGER_OFF then "Danger" else "Tension"
	elseif level == "Danger" then
		level = "Tension"
	end
	if level ~= batteryLevel then
		batteryLevel = level
		if level == "Calm" then
			Mood.release("Battery")
		else
			Mood.request("Battery", level)
			-- tell the player why the music got scarier. Below 25 % the HUD already explains it
			-- (amber battery bar + ExpeditionController's "Battery low: recall soon" toast);
			-- below 10 % only the bar pulses, so add a banner once per run.
			if level == "Danger" and batteryWarned ~= "Danger" then
				batteryWarned = "Danger"
				HUDController.warning("Battery almost empty! Recall now", "danger")
			end
		end
	end

	-- hull: a hit that leaves one hit to spare -> short Danger, then only Tension.
	-- Request/release only when something changes (no new request table every frame).
	local hullLow = s.hullMax > 1 and s.hull <= 1 and s.hull > 0
	if lastHull >= 0 and s.hull < lastHull and hullLow then
		Mood.request("HullHit", "Danger", HULL_HIT_DANGER)
	end
	lastHull = s.hull
	if hullLow ~= hullLowOn then
		hullLowOn = hullLow
		if hullLow then
			Mood.request("Hull", "Tension")
		else
			Mood.release("Hull")
		end
	end
end

local function releaseTriggers()
	batteryLevel = "Calm"
	batteryWarned = "Calm"
	hullLowOn = false
	lastHull = -1
	Mood.release("Battery")
	Mood.release("Hull")
	Mood.release("HullHit")
end

----------------------------------------------------------------------------
-- screen layer (created once, below the HUD)
----------------------------------------------------------------------------
type Edge = { size: UDim2, pos: UDim2, rot: number }

-- top, bottom, left, right; thin enough to stay clear of the drone in the middle
local EDGES: { Edge } = {
	{ size = UDim2.fromScale(1, 0.22), pos = UDim2.fromScale(0, 0), rot = 90 },
	{ size = UDim2.fromScale(1, 0.22), pos = UDim2.fromScale(0, 0.78), rot = 270 },
	{ size = UDim2.fromScale(0.16, 1), pos = UDim2.fromScale(0, 0), rot = 0 },
	{ size = UDim2.fromScale(0.16, 1), pos = UDim2.fromScale(0.84, 0), rot = 180 },
}

local VIGNETTE_COLOR = Color3.fromRGB(8, 10, 28)
local PULSE_COLOR = Color3.fromRGB(255, 70, 60)
local GOLD_COLOR = Color3.fromRGB(255, 205, 90)

-- peak opacity of each edge layer (0..1, an edge strip is this opaque at the very edge)
local VIGNETTE_TENSION = 0.22
local VIGNETTE_DANGER = 0.38
local PULSE_MAX = 0.3
local GOLD_MAX = 0.35

local gui: ScreenGui? = nil
local vignette: { Frame } = {}
local pulse: { Frame } = {}
local gold: { Frame } = {}
local sparkles: { Frame } = {}
local SPARKLE_COUNT = 18

local function edgeSet(parent: ScreenGui, name: string, color: Color3): { Frame }
	local out = {}
	for _, e in EDGES do
		local fr = Instance.new("Frame")
		fr.Name = name
		fr.Size = e.size
		fr.Position = e.pos
		fr.BackgroundColor3 = color
		fr.BackgroundTransparency = 1
		fr.BorderSizePixel = 0
		fr.Visible = false
		fr.Parent = parent
		local grad = Instance.new("UIGradient")
		grad.Rotation = e.rot
		-- the gradient is the shape: opaque at the screen edge, clear toward the centre (eased)
		grad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0),
			NumberSequenceKeypoint.new(0.35, 0.45),
			NumberSequenceKeypoint.new(1, 1),
		})
		grad.Parent = fr
		table.insert(out, fr)
	end
	return out
end

local function ensureScreen(): ScreenGui
	local existing = gui
	if existing and existing.Parent then
		return existing
	end
	local g = Instance.new("ScreenGui")
	g.Name = "Mood"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.ScreenInsets = Enum.ScreenInsets.None
	g.DisplayOrder = UiLayers.MoodVignette
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui = g
	vignette = edgeSet(g, "Vignette", VIGNETTE_COLOR)
	pulse = edgeSet(g, "DangerPulse", PULSE_COLOR)
	gold = edgeSet(g, "TriumphGlow", GOLD_COLOR)
	sparkles = {}
	for _ = 1, SPARKLE_COUNT do
		local sp = Instance.new("Frame")
		sp.Name = "Sparkle"
		sp.AnchorPoint = Vector2.new(0.5, 0.5)
		sp.BackgroundColor3 = Color3.fromRGB(255, 236, 160)
		sp.BackgroundTransparency = 1
		sp.BorderSizePixel = 0
		sp.Rotation = 45
		sp.Visible = false
		sp.Parent = g
		local ratio = Instance.new("UIAspectRatioConstraint")
		ratio.Parent = sp
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.25, 0)
		corner.Parent = sp
		table.insert(sparkles, sp)
	end
	return g
end

local function setEdges(frames: { Frame }, opacity: number)
	local visible = opacity > 0.001
	for _, fr in frames do
		fr.Visible = visible
		if visible then
			fr.BackgroundTransparency = 1 - opacity
		end
	end
end

local sparkleRng = Random.new()

local function sparkleBurst()
	ensureScreen()
	for i, sp in sparkles do
		-- a random point near one of the four edges, drifting a little toward the centre
		local side = (i - 1) % 4
		local along = sparkleRng:NextNumber(0.05, 0.95)
		local depth = sparkleRng:NextNumber(0.02, 0.1)
		local x, y
		if side == 0 then
			x, y = along, depth
		elseif side == 1 then
			x, y = along, 1 - depth
		elseif side == 2 then
			x, y = depth, along
		else
			x, y = 1 - depth, along
		end
		local drift = sparkleRng:NextNumber(0.03, 0.06)
		local tx = x + (0.5 - x) * drift
		local ty = y + (0.5 - y) * drift
		local size = sparkleRng:NextNumber(0.012, 0.026)
		local delay = sparkleRng:NextNumber(0, 0.5)
		local life = sparkleRng:NextNumber(0.7, 1.1)

		sp.Position = UDim2.fromScale(x, y)
		sp.Size = UDim2.fromScale(0, 0)
		sp.Rotation = 45
		sp.BackgroundTransparency = 0.05
		sp.Visible = true
		local grow = TweenService:Create(
			sp,
			TweenInfo.new(life * 0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out, 0, false, delay),
			{ Size = UDim2.fromScale(size, size) }
		)
		local fade = TweenService:Create(
			sp,
			TweenInfo.new(life, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, delay),
			{ Position = UDim2.fromScale(tx, ty), Rotation = 135, BackgroundTransparency = 1 }
		)
		grow:Play()
		fade:Play()
		fade.Completed:Once(function(status)
			if status == Enum.PlaybackState.Completed then
				sp.Visible = false
			end
		end)
	end
end

local function hideSparkles()
	for _, sp in sparkles do
		sp.Visible = false
	end
end

----------------------------------------------------------------------------
-- colour grade (own effect on the camera: the zone CC in Lighting stays untouched, and
-- FlightController's FindFirstChildOfClass on Lighting can't pick this one up)
----------------------------------------------------------------------------
local grade: ColorCorrectionEffect? = nil

local function ensureGrade(): ColorCorrectionEffect?
	local cam = workspace.CurrentCamera
	if not cam then
		return nil
	end
	if not grade then
		local made = Instance.new("ColorCorrectionEffect")
		made.Name = "MoodGrade"
		made.Enabled = false
		grade = made
	end
	local cc = grade :: ColorCorrectionEffect
	if cc.Parent ~= cam then
		cc.Parent = cam
	end
	return cc
end

-- per-mood grade offsets, blended by the eased weights
local TENSION_TINT = Color3.new(0.95, 0.98, 1) -- slightly cool
local DANGER_TINT = Color3.new(1, 0.94, 0.88) -- a bit warmer
local TRIUMPH_TINT = Color3.new(1, 0.93, 0.76) -- warm gold

local function mulTint(a: Color3, b: Color3, w: number): Color3
	return Color3.new(a.R * (1 + (b.R - 1) * w), a.G * (1 + (b.G - 1) * w), a.B * (1 + (b.B - 1) * w))
end

----------------------------------------------------------------------------
-- eased weights (0..1) for each effect layer
----------------------------------------------------------------------------
local wTension, wDanger, wTriumph = 0, 0, 0
local lastFov = 0
local lastT, lastD, lastG = -1, -1, -1 -- weights last written to the grade / vignette / gold glow
local pulseT = 0
local effectsIdle = true -- everything at rest (nothing to write each frame)

local function ease(w: number, target: number, k: number): number
	local v = w + (target - w) * k
	if math.abs(target - v) < SETTLE then
		return target
	end
	return v
end

local function applyEffects(dt: number, visual: Mood.State, triumphing: boolean, inFlight: boolean)
	local tTension = if inFlight and not triumphing and visual == "Tension" then 1 else 0
	local tDanger = if inFlight and not triumphing and visual == "Danger" then 1 else 0
	local tTriumph = if inFlight and triumphing then 1 else 0
	if
		effectsIdle
		and tTension == 0
		and tDanger == 0
		and tTriumph == 0
		and wTension == 0
		and wDanger == 0
		and wTriumph == 0
	then
		return
	end
	effectsIdle = false

	local k = 1 - math.exp(-dt / EASE_TAU)
	wTension = ease(wTension, tTension, k)
	wDanger = ease(wDanger, tDanger, k)
	wTriumph = ease(wTriumph, tTriumph, k)

	-- grade, vignette and gold glow only change while the weights move; once settled, skip them
	-- (only the danger pulse animates every frame)
	local weightsMoved = wTension ~= lastT or wDanger ~= lastD or wTriumph ~= lastG
	lastT, lastD, lastG = wTension, wDanger, wTriumph

	-- colour grade
	local cc = if weightsMoved then ensureGrade() else nil
	if cc then
		local any = wTension + wDanger + wTriumph > 0
		cc.Enabled = any
		if any then
			local tint = Color3.new(1, 1, 1)
			tint = mulTint(tint, TENSION_TINT, wTension)
			tint = mulTint(tint, DANGER_TINT, wDanger)
			tint = mulTint(tint, TRIUMPH_TINT, wTriumph)
			cc.TintColor = tint
			cc.Saturation = -0.1 * wTension + 0.04 * wDanger + 0.1 * wTriumph
			cc.Contrast = 0.02 * wTension + 0.08 * wDanger
			cc.Brightness = 0.04 * wTriumph
		end
	end

	-- vignette (tension light, danger stronger; triumph keeps a whisper of it while fading)
	ensureScreen()
	if weightsMoved then
		setEdges(vignette, VIGNETTE_TENSION * wTension + VIGNETTE_DANGER * wDanger)
	end

	-- slow danger pulse: a smooth sine, never a fast flash
	if wDanger > 0 then
		pulseT = (pulseT + dt) % PULSE_PERIOD
		local wave = 0.5 - 0.5 * math.cos(pulseT / PULSE_PERIOD * math.pi * 2)
		setEdges(pulse, PULSE_MAX * wave * wDanger)
	else
		pulseT = 0
		setEdges(pulse, 0)
	end

	-- triumph: golden edge glow
	if weightsMoved then
		setEdges(gold, GOLD_MAX * wTriumph)
	end

	-- FOV (only write when it moved)
	local fov = DANGER_FOV * wDanger
	if math.abs(fov - lastFov) > 0.0005 then
		lastFov = fov
		CameraController.setFovOffset(fov)
	end

	if wTension == 0 and wDanger == 0 and wTriumph == 0 and tTension == 0 and tDanger == 0 and tTriumph == 0 then
		effectsIdle = true
	end
end

----------------------------------------------------------------------------
-- frame
----------------------------------------------------------------------------
local wasActive = false

local function setState(state: Mood.State, triumphing: boolean)
	if state ~= smoothed or triumphing ~= triumphOn then
		smoothed, triumphOn = state, triumphing
		MoodController.Changed:Fire(state, triumphing)
	end
end

local function step(dt: number)
	local now = os.clock()
	local active = FlightController.state.active
	if active then
		updateTriggers()
	elseif wasActive then
		-- run over (recall, explosion, quit): drop our requests and calm down at once
		releaseTriggers()
		lowerSince = nil
		hideSparkles()
	end
	local raw, triumphing = Mood.evaluate(now)
	if active then
		if triumphing and not triumphOn then
			sparkleBurst()
		end
		setState(stepState(raw :: Mood.State, now), triumphing)
	else
		setState("Calm", false)
	end
	wasActive = active
	applyEffects(dt, smoothed, triumphOn, active)
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
function MoodController.init()
	CatchEvents.Landed:Connect(function(info: CatchEvents.CatchInfo)
		if info.rarity.tier >= TRIUMPH_MIN_TIER and FlightController.state.active then
			Mood.triumph(TRIUMPH_SECONDS)
		end
	end)

	if not RunService:IsStudio() then
		return
	end
	local folder = ReplicatedStorage:FindFirstChild("DevHooks")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "DevHooks"
		folder.Parent = ReplicatedStorage
	end
	local ev = Instance.new("BindableEvent")
	ev.Name = "Mood"
	ev.Event:Connect(function(state: unknown, seconds: unknown)
		local secs = if typeof(seconds) == "number" and seconds > 0 then seconds else nil
		if state == "Triumph" then
			Mood.triumph(secs or TRIUMPH_SECONDS)
		elseif state == "Tension" or state == "Danger" then
			Mood.request("Dev", state :: Mood.State, secs)
		elseif state == "Calm" or state == nil then
			Mood.release("Dev")
		else
			warn("[MoodController] DevHooks.Mood: unknown state " .. tostring(state))
		end
	end)
	ev.Parent = folder

	local stateFn = Instance.new("BindableFunction")
	stateFn.Name = "MoodState"
	stateFn.OnInvoke = function()
		return { state = smoothed, triumph = triumphOn, sources = Mood.sources() }
	end
	stateFn.Parent = folder
end

function MoodController.start()
	RunService.Heartbeat:Connect(step)
end

return MoodController
