--!strict
-- Pure quality-tier rules (Stage 7 #279): maps Roblox's SavedQualityLevel to "low" | "mid" | "high"
-- and tracks rolling average frame time when SavedQualityLevel is Automatic.
-- - A manual level (1..10) sets the tier directly, up or down.
-- - Automatic: desktop stays "high". A touch-only device starts "mid" and drops one tier if the
--   rolling average stays under 40 fps for 10 s. An automatic drop never steps back up within a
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
}

QualityRules.DROP_FPS = 40
QualityRules.DROP_DT = 1 / 40
QualityRules.DROP_SECONDS = 10
QualityRules.SMOOTH_SECONDS = 1.0
QualityRules.MAX_DT = 0.25
QualityRules.LOW_AQUARIUM_IDLE_MAX = 4
QualityRules.MID_AQUARIUM_IDLE_MAX = 8

-- Highlights (outlines) outside the catch target / intake / own companions in flight.
-- Roblox draws at most 31 Highlights at once; each one is a screen pass.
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
	}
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
-- touch-only device and above "low". Returns true if the tier stepped down on this frame.
function QualityRules.step(tracker: Tracker, dt: number): boolean
	if not QualityRules.needsStepper(tracker) then
		return false
	end
	if type(dt) ~= "number" or dt ~= dt or dt <= 0 then
		return false
	end
	local clamped = math.min(dt, QualityRules.MAX_DT)
	local alpha = 1 - math.exp(-clamped / QualityRules.SMOOTH_SECONDS)
	tracker.avgDt += (clamped - tracker.avgDt) * alpha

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
-- Shared outline budget across sources (aquarium, companions, flight). Each source lists the
-- squared distances of its candidates; returns the largest squared distance that still fits in
-- the nearest `budget` of all of them (-1 = none fit, math.huge = all fit). `scratch` is reused.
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
	return scratch[budget]
end

return QualityRules
