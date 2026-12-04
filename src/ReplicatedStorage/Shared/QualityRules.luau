--!strict
-- Pure quality-tier rules (Stage 7 #279): maps Roblox's SavedQualityLevel to "low" | "mid" | "high"
-- and tracks rolling average frame time when SavedQualityLevel is Automatic.
-- - A manual level (1..10) sets the tier directly, up or down.
-- - Automatic: desktop stays "high". A touch-only device starts "mid" and drops one tier if the
--   rolling average stays under 28 fps for 10 s (a steady 30 fps cap stays "mid"). Counting starts
--   only once the tracker is armed (game loaded + first data snapshot) and GRACE_SECONDS have
--   passed, so a slow join or streaming burst can't drop the tier. An automatic drop never steps back up within a
--   session (no flicker), also after a detour through a manual level.

local QualityRules = {}

export type Tier = "low" | "mid" | "high"

export type Tracker = {
	tier: Tier, -- effective tier
	isAuto: boolean, -- SavedQualityLevel is Automatic
	touchOnly: boolean, -- frame-time stepping only runs on touch-only devices
	autoTier: Tier, -- tier used while Automatic; only ever goes down within a session
	avgDt: number,
	slowSeconds: number,
	armed: boolean, -- game loaded + data arrived; nothing is counted before this
	graceLeft: number, -- seconds after arming before slow frames count
}

QualityRules.DROP_FPS = 28
QualityRules.DROP_DT = 1 / 28
QualityRules.GRACE_SECONDS = 15
QualityRules.DROP_SECONDS = 10
QualityRules.SMOOTH_SECONDS = 1.0
QualityRules.MAX_DT = 0.25
QualityRules.LOW_AQUARIUM_IDLE_MAX = 4
QualityRules.MID_AQUARIUM_IDLE_MAX = 8

-- Ambient Highlights (outlines): all except the always-on ones (drone, catch targets / intake,
-- own companions in flight on mid/high, the selected aquarium creature). Roblox draws at most 31
-- Highlights at once and silently drops the rest; each one is a screen pass.
QualityRules.MAX_HIGHLIGHTS = 31
QualityRules.HIGHLIGHT_RESERVE = 2 -- base lock shades / flash Highlights, outside the budget
QualityRules.HIGHLIGHT_BUDGET = {
	high = 24,
	mid = 8,
	low = 0,
} :: { [Tier]: number }

local RANK: { [Tier]: number } = {
	low = 1,
	mid = 2,
	high = 3,
}

function QualityRules.rank(tier: Tier): number
	return RANK[tier] or 3
end

function QualityRules.stepDown(tier: Tier): Tier
	if tier == "high" then
		return "mid"
	end
	return "low"
end

function QualityRules.minTier(a: Tier, b: Tier): Tier
	return if QualityRules.rank(a) <= QualityRules.rank(b) then a else b
end

-- Maps Enum.SavedQualitySetting.Value (0 = Automatic, 1..10 = QualityLevel1..10) to a tier
-- and whether automatic frame-time stepping is active.
function QualityRules.fromSavedLevel(levelValue: number, touchOnly: boolean): (Tier, boolean)
	if type(levelValue) ~= "number" or levelValue ~= levelValue or levelValue <= 0 then
		local autoTier: Tier = if touchOnly then "mid" else "high"
		return autoTier, true
	end
	local lvl = math.floor(levelValue)
	if lvl <= 3 then
		return "low" :: Tier, false
	elseif lvl <= 7 then
		return "mid" :: Tier, false
	end
	return "high" :: Tier, false
end

function QualityRules.newTracker(levelValue: number, touchOnly: boolean): Tracker
	local tier: Tier, isAuto: boolean = QualityRules.fromSavedLevel(levelValue, touchOnly)
	local autoTier: Tier = QualityRules.fromSavedLevel(0, touchOnly)
	return {
		tier = tier,
		isAuto = isAuto,
		touchOnly = touchOnly,
		autoTier = autoTier,
		avgDt = 1 / 60,
		slowSeconds = 0,
		armed = false,
		graceLeft = QualityRules.GRACE_SECONDS,
	}
end

-- Called once the game has loaded and the first data snapshot arrived; GRACE_SECONDS later the
-- stepper starts counting slow frames.
function QualityRules.arm(tracker: Tracker)
	if not tracker.armed then
		tracker.armed = true
		tracker.graceLeft = QualityRules.GRACE_SECONDS
		tracker.slowSeconds = 0
	end
end

-- Does the frame-time stepper need to run? (Automatic, touch-only, not already low.)
function QualityRules.needsStepper(tracker: Tracker): boolean
	return tracker.isAuto and tracker.touchOnly and tracker.tier ~= "low"
end

-- Updates the tracker when SavedQualityLevel changes. Returns true if the effective tier changed.
-- A manual level sets the tier directly; Automatic returns to the session's automatic tier.
function QualityRules.onSavedLevel(tracker: Tracker, levelValue: number, touchOnly: boolean): boolean
	tracker.touchOnly = touchOnly
	local manualTier: Tier, isAuto: boolean = QualityRules.fromSavedLevel(levelValue, touchOnly)
	if isAuto then
		-- a desktop that turned into touch-only (or back) keeps the lower of the two
		tracker.autoTier = QualityRules.minTier(tracker.autoTier, manualTier)
	end
	tracker.isAuto = isAuto
	tracker.slowSeconds = 0
	local nextTier: Tier = if isAuto then tracker.autoTier else manualTier
	if nextTier ~= tracker.tier then
		tracker.tier = nextTier
		return true
	end
	return false
end

-- Feeds one frame delta (seconds) into the rolling average. Only drops when Automatic on a
-- touch-only device, above "low", armed and past the grace period. Returns true if the tier
-- stepped down on this frame.
function QualityRules.step(tracker: Tracker, dt: number): boolean
	if not QualityRules.needsStepper(tracker) then
		return false
	end
	if type(dt) ~= "number" or dt ~= dt or dt <= 0 then
		return false
	end
	if not tracker.armed then
		return false
	end
	local clamped = math.min(dt, QualityRules.MAX_DT)
	local alpha = 1 - math.exp(-clamped / QualityRules.SMOOTH_SECONDS)
	tracker.avgDt += (clamped - tracker.avgDt) * alpha
	if tracker.graceLeft > 0 then
		-- the average keeps settling during the grace period, but nothing counts yet
		tracker.graceLeft = math.max(0, tracker.graceLeft - clamped)
		return false
	end

	if tracker.avgDt > QualityRules.DROP_DT then
		tracker.slowSeconds += clamped
		if tracker.slowSeconds >= QualityRules.DROP_SECONDS then
			tracker.tier = QualityRules.stepDown(tracker.tier)
			tracker.autoTier = tracker.tier
			tracker.slowSeconds = 0
			return true
		end
	else
		tracker.slowSeconds = 0
	end
	return false
end

-- Parses a Studio test override ("low" | "mid" | "high"); anything else is nil.
function QualityRules.parseOverride(value: any): Tier?
	if value == "low" or value == "mid" or value == "high" then
		return value :: Tier
	end
	return nil
end

function QualityRules.allowOptionalLights(tier: Tier): boolean
	return tier ~= "low"
end

function QualityRules.allowNearClouds(tier: Tier): boolean
	return tier ~= "low"
end

-- Bloom / SunRays / DepthOfField and the base's global shadows (#281). ColorCorrection stays on.
function QualityRules.allowPostFx(tier: Tier): boolean
	return tier ~= "low"
end

-- The value a post-fx flag (Bloom/SunRays/DoF Enabled, Lighting.GlobalShadows) should have:
-- what the place authored, off on low, and off in flight when the flag is on the flight-off list.
function QualityRules.postFxWanted(authored: boolean, tier: Tier, flying: boolean, flightOff: boolean): boolean
	return authored and QualityRules.allowPostFx(tier) and not (flying and flightOff)
end

-- Low tier: world SurfaceGuis further than this from the camera are disabled (#281).
QualityRules.LOW_GUI_RADIUS = 120

function QualityRules.lowGuiOff(distance: number): boolean
	return distance > QualityRules.LOW_GUI_RADIUS
end

-- Shop night lights (tag NightLight): on only when it is night and the tier is not low (#281).
function QualityRules.nightLightOn(night: number, tier: Tier): boolean
	return night > 0.02 and tier ~= "low"
end

function QualityRules.allowAmbientHighlights(tier: Tier): boolean
	return tier ~= "low"
end

-- Particles are halved on mid and low; high keeps the full rate.
function QualityRules.particleRate(baseRate: number, tier: Tier): number
	if tier ~= "high" then
		return baseRate * 0.5
	end
	return baseRate
end

function QualityRules.particleBurst(baseCount: number, tier: Tier): number
	if tier ~= "high" then
		return math.max(1, math.floor(baseCount * 0.5 + 0.5))
	end
	return baseCount
end

-- Aquarium creatures that run CreatureIdle (nearest first); nil = no cap.
function QualityRules.maxAquariumIdle(tier: Tier): number?
	if tier == "low" then
		return QualityRules.LOW_AQUARIUM_IDLE_MAX
	elseif tier == "mid" then
		return QualityRules.MID_AQUARIUM_IDLE_MAX
	end
	return nil
end

-- Ambient outlines allowed in total (aquarium + base + flight), nearest first.
function QualityRules.highlightBudget(tier: Tier): number
	return QualityRules.HIGHLIGHT_BUDGET[tier] or 0
end

-- Ambient outlines that fit next to `alwaysOn` always-on Highlights without passing Roblox's cap:
-- min(tierBudget, 31 - reserve - alwaysOn), never below 0.
function QualityRules.ambientBudget(tierBudget: number, alwaysOn: number): number
	local room = QualityRules.MAX_HIGHLIGHTS - QualityRules.HIGHLIGHT_RESERVE - math.max(0, alwaysOn)
	return math.max(0, math.min(tierBudget, room))
end

-- Shared outline budget across sources (aquarium, companions, flight). Each source lists the
-- squared distances of its candidates; returns a cutoff such that the candidates with
-- `d < cutoff` are the nearest ones and never more than `budget` (a tie at the edge drops out).
-- -1 = none fit, math.huge = all fit. `scratch` is reused.
function QualityRules.highlightCutoff(sources: { [string]: { number } }, budget: number, scratch: { number }): number
	if budget <= 0 then
		return -1
	end
	table.clear(scratch)
	for _, list in sources do
		for _, d in list do
			table.insert(scratch, d)
		end
	end
	if #scratch <= budget then
		return math.huge
	end
	table.sort(scratch)
	return scratch[budget + 1]
end

return QualityRules
