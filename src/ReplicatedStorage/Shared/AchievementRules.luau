--!strict
-- AchievementRules (Stage 10 #464): pure rules for the Achievement Board. Tracks are passed in, so
-- this module never requires Config and reads nothing from player data: the caller hands it the
-- track definitions, the per-track achievement entry and the "derived" stats it needs. No Roblox
-- services, no remotes. Covered by scripts/tests/AchievementRules.spec.luau.
--
-- Shapes (contract #463, Config/Achievements + Types):
--   track   = { id = string, stat = string, derived = boolean?, tiers = { { goal = number, ... }, ... } }
--   entry   = { progress = number, claimed = number }   -- data.achievements[track.id]
--   derived = ProgressDataRules.derivedValues(data)     -- { engineLevel = n, collectionCount = n, ... }
--
-- A track with `derived = true` reads its progress from `derived[track.stat]` (a value read from the
-- profile); every other track is a counter and reads `entry.progress`. Tiers are 1-indexed and
-- claimed in order; `claimed` is the index of the highest tier already claimed (0 = none).

export type Tier = {
	goal: number,
}

export type Track = {
	id: string,
	stat: string,
	derived: boolean?,
	tiers: { Tier },
}

export type Entry = {
	progress: number?,
	claimed: number?,
}

export type Derived = { [string]: number? }

local AchievementRules = {}

-- Whole, non-negative number or nil. NaN, ±inf, negatives and non-numbers are junk (nil).
local function whole(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge and n >= 0 then
		return math.floor(n)
	end
	return nil
end

-- Current progress of a track: `derived[track.stat]` for derived tracks, `entry.progress` otherwise.
function AchievementRules.progressOf(track: Track?, entry: Entry?, derived: Derived?): number
	if track and track.derived == true then
		return whole(derived and derived[track.stat]) or 0
	end
	return whole(entry and entry.progress) or 0
end

-- The next tier (claimed + 1) when its goal is met, or nil (nothing to claim, or all claimed).
function AchievementRules.claimableTier(track: Track?, entry: Entry?, derived: Derived?): number?
	local tiers = track and track.tiers
	if type(tiers) ~= "table" then
		return nil
	end
	local claimed = whole(entry and entry.claimed) or 0
	local nextTier = tiers[claimed + 1]
	local goal = whole(nextTier and nextTier.goal)
	if goal ~= nil and AchievementRules.progressOf(track, entry, derived) >= goal then
		return claimed + 1
	end
	return nil
end

local MAX_PROGRESS = 2 ^ 31 -- 2147483648

-- Adds a whole, non-negative amount to `entry.progress` and returns the same entry. NaN, ±inf and
-- negative amounts add 0; fractional amounts are floored; the stored value is capped at 2^31.
function AchievementRules.addProgress(entry: Entry, amount: number): Entry
	local a = whole(amount) or 0
	local total = (whole(entry.progress) or 0) + a
	if total > MAX_PROGRESS then
		total = MAX_PROGRESS
	end
	entry.progress = total
	return entry
end

-- Number of tracks that have a claimable tier right now (the "!" badge).
function AchievementRules.readyCount(tracks: { Track }?, achievements: { [string]: Entry? }?, derived: Derived?): number
	local count = 0
	for _, track in ipairs(tracks or {}) do
		local entry = achievements and track and achievements[track.id]
		if AchievementRules.claimableTier(track, entry, derived) ~= nil then
			count += 1
		end
	end
	return count
end

return AchievementRules
