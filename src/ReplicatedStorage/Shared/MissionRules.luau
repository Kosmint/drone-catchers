--!strict
-- MissionRules (Stage 10 #465): pure rules for the daily and weekly missions. The mission pools
-- come from Config/Missions and are passed in, so this module reads nothing from player data and
-- uses no Roblox services. Covered by scripts/tests/MissionRules.spec.luau.
--
-- Shapes (contract #463, Config/Missions + Types):
--   mission = { id = string, stat = string, filter? = { [string]: any }, goal = number, ... }
--   entry   = { id = string, progress = number, claimed = boolean }   -- Types.MissionEntry
--   slot    = { day = number, list = { entry } } | { week = number, list = { entry } }
--
--   seedFor(userId, stamp)       -> number   the roll seed for a player and a day (or week)
--   roll(pool, count, seed)      -> { id }   a seeded pick, no duplicates
--   needsReset(slot, stamp)      -> boolean  slot.day (or slot.week) < stamp
--   matches(mission, stat, info) -> boolean  same stat and filter is a subset of info
--   advance(entry, goal, amount) -> entry    progress + amount, capped at the goal

export type Mission = {
	id: string,
	stat: string,
	filter: { [string]: any }?,
	goal: number,
}

local MissionRules = {}

local MAX = 2 ^ 31

-- A whole, non-negative number, or nil for junk (NaN, +-inf, negatives, non-numbers).
local function whole(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge and n >= 0 then
		return math.floor(n)
	end
	return nil
end

-- A usable Random seed: any finite number floored, junk becomes 0.
local function seedNumber(s: any): number
	if type(s) == "number" and s == s and s ~= math.huge and s ~= -math.huge then
		return math.floor(s)
	end
	return 0
end

-- The roll seed for a player on a UTC day (or week): (userId mod 2^31) * 1000003 + stamp. The mod
-- keeps it below 2^53 (about 2.1e15), so day and day + 1 never round to the same double for big ids.
function MissionRules.seedFor(userId: number?, stamp: number?): number
	local u = seedNumber(userId) % 2 ^ 31
	return u * 1000003 + seedNumber(stamp)
end

-- A seeded, duplicate-free pick of `count` mission ids. count is floored; 0 or less -> {}.
-- count >= #pool -> every id once. The same seed always gives the same ids (the seed the caller
-- passes is seedFor(userId, day or week), so a player keeps the same missions all day).
function MissionRules.roll(pool: { any }?, count: number?, seed: number?): { string }
	local ids: { string } = {}
	if type(pool) == "table" then
		for _, m in pool do
			if type(m) == "table" and type(m.id) == "string" then
				table.insert(ids, m.id)
			end
		end
	end
	local rng = Random.new(seedNumber(seed))
	for i = #ids, 2, -1 do
		local j = rng:NextInteger(1, i)
		ids[i], ids[j] = ids[j], ids[i]
	end
	local countTo = whole(count) or 0
	local out: { string } = {}
	for i = 1, math.min(countTo, #ids) do
		table.insert(out, ids[i])
	end
	return out
end

-- Whether the stored mission slot is for an older day/week than `stamp` (so it must re-roll).
-- The slot carries either `.day` (daily) or `.week` (weekly). A missing slot, or one with no stamp,
-- needs a roll; a junk `stamp` never triggers one.
function MissionRules.needsReset(slot: { [string]: any }?, stamp: number?): boolean
	if type(slot) ~= "table" then
		return true
	end
	local t = whole(stamp)
	if t == nil then
		return false
	end
	local stored = slot.day
	if stored == nil then
		stored = slot.week
	end
	if stored == nil then
		return true
	end
	local s = whole(stored)
	-- only a newer stamp rolls; an older one (a server a few seconds behind) keeps the list
	return s == nil or s < t
end

-- Same ProgressEvents stat, and every key of the mission filter equals the same key in the event
-- info (the filter is a subset of info). A mission without a filter matches any event of its stat.
function MissionRules.matches(
	mission: { stat: string?, filter: { [string]: any }? }?,
	stat: string?,
	info: { [string]: any }?
): boolean
	if type(mission) ~= "table" or type(stat) ~= "string" then
		return false
	end
	if mission.stat ~= stat then
		return false
	end
	local filter = mission.filter
	if type(filter) ~= "table" then
		return true
	end
	if type(info) ~= "table" then
		return false
	end
	for k, v in filter do
		if info[k] ~= v then
			return false
		end
	end
	return true
end

-- Adds a whole, non-negative amount to entry.progress and returns the same entry. The result is
-- capped at the goal (and never exceeds 2^31). NaN, +-inf and negative amounts add 0; fractional
-- amounts are floored.
function MissionRules.advance<T>(entry: T, goal: number?, amount: number?): T
	local a = whole(amount) or 0
	local total = (whole((entry :: any).progress) or 0) + a
	if total > MAX then
		total = MAX
	end
	local g = whole(goal)
	if g ~= nil and total > g then
		total = g
	end
	(entry :: any).progress = total
	return entry
end

return MissionRules
