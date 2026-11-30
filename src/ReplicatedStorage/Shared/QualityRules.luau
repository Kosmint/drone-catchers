--!strict
-- Pure quality-tier rules (Stage 7 #279): maps Roblox's SavedQualityLevel to "low" | "mid" | "high"
-- and tracks rolling average frame time when SavedQualityLevel is Automatic.
-- Drops one tier if the rolling average stays under 40 fps for 10 s. Never steps back up
-- automatically within a session (no flicker).

local QualityRules = {}

export type Tier = "low" | "mid" | "high"

export type Tracker = {
	tier: Tier,
	isAuto: boolean,
	avgDt: number,
	slowSeconds: number,
}

QualityRules.DROP_FPS = 40
QualityRules.DROP_DT = 1 / 40
QualityRules.DROP_SECONDS = 10
QualityRules.SMOOTH_SECONDS = 1.0
QualityRules.MAX_DT = 0.25
QualityRules.LOW_AQUARIUM_IDLE_MAX = 4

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
	return {
		tier = tier,
		isAuto = isAuto,
		avgDt = 1 / 60,
		slowSeconds = 0,
	}
end

-- Updates the tracker when SavedQualityLevel changes. Returns true if the effective tier changed.
-- Never raises the tier within a session (prevents flicker).
function QualityRules.onSavedLevel(tracker: Tracker, levelValue: number, touchOnly: boolean): boolean
	local baseTier: Tier, isAuto: boolean = QualityRules.fromSavedLevel(levelValue, touchOnly)
	tracker.isAuto = isAuto
	tracker.slowSeconds = 0
	local nextTier: Tier = QualityRules.minTier(tracker.tier, baseTier)
	if nextTier ~= tracker.tier then
		tracker.tier = nextTier
		return true
	end
	return false
end

-- Feeds one frame delta (seconds) into the rolling average. Only drops when Automatic and
-- above "low". Returns true if the tier stepped down on this frame.
function QualityRules.step(tracker: Tracker, dt: number): boolean
	if not tracker.isAuto or tracker.tier == "low" then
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
			tracker.slowSeconds = 0
			return true
		end
	else
		tracker.slowSeconds = 0
	end
	return false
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

function QualityRules.particleRate(baseRate: number, tier: Tier): number
	if tier == "low" then
		return baseRate * 0.5
	end
	return baseRate
end

function QualityRules.particleBurst(baseCount: number, tier: Tier): number
	if tier == "low" then
		return math.max(1, math.floor(baseCount * 0.5 + 0.5))
	end
	return baseCount
end

function QualityRules.maxAquariumIdle(tier: Tier): number?
	if tier == "low" then
		return QualityRules.LOW_AQUARIUM_IDLE_MAX
	end
	return nil
end

return QualityRules
