--!strict
-- Unit tests for Shared/MissionRules (Stage 10 #465, run with lune).
-- Run from the repo root:  lune run scripts/tests/MissionRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local MissionRules = mock.require(mock.Shared.MissionRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0
local inf = math.huge

local pool = {
	{ id = "M1", stat = "catch", goal = 10 },
	{ id = "M2", stat = "catch", filter = { rarity = "Rare" }, goal = 1 },
	{ id = "M3", stat = "launch", goal = 5 },
	{ id = "M4", stat = "sell", goal = 10 },
	{ id = "M5", stat = "place", goal = 1 },
	{ id = "M6", stat = "upgrade", goal = 2 },
	{ id = "M7", stat = "coinsEarned", goal = 50000 },
	{ id = "M8", stat = "catch", filter = { modified = true }, goal = 1 },
}

local function joined(ids: { string }): string
	return table.concat(ids, ",")
end

-- roll: deterministic, no duplicates, respects count
do
	local a = MissionRules.roll(pool, 3, 42)
	local b = MissionRules.roll(pool, 3, 42)
	check(joined(a) == joined(b), "same seed gives the same missions")

	check(#a == 3, "roll picks exactly count")
	local seen: { [string]: boolean } = {}
	local dup = false
	for _, id in a do
		dup = dup or seen[id] == true
		seen[id] = true
	end
	check(not dup, "roll has no duplicates")

	check(#MissionRules.roll(pool, 0, 42) == 0, "count 0 -> empty")
	check(#MissionRules.roll(pool, -2, 42) == 0, "negative count -> empty")
	check(#MissionRules.roll(pool, nan, 42) == 0, "NaN count -> empty")
	check(#MissionRules.roll(pool, 2.9, 42) == 2, "fractional count floors")

	local all = MissionRules.roll(pool, 99, 42)
	check(#all == #pool, "count larger than the pool returns every mission")
	local allSeen: { [string]: boolean } = {}
	local allDup = false
	for _, id in all do
		allDup = allDup or allSeen[id] == true
		allSeen[id] = true
	end
	check(not allDup, "pool smaller than count still has no duplicates")

	check(#MissionRules.roll({}, 3, 42) == 0, "empty pool -> empty")
	check(#MissionRules.roll(nil, 3, 42) == 0, "nil pool -> empty")
end

-- roll: different seeds (days) give different results
do
	local first = joined(MissionRules.roll(pool, 3, 1000003))
	local allSame = true
	for day = 1, 20 do
		local ids = MissionRules.roll(pool, 3, 1000003 + day)
		if joined(ids) ~= first then
			allSame = false
		end
	end
	check(not allSame, "different days (seeds) give different missions")
end

-- needsReset
do
	check(MissionRules.needsReset({ day = 5, list = {} }, 6) == true, "daily older day -> reset")
	check(MissionRules.needsReset({ day = 6, list = {} }, 6) == false, "daily day matches -> keep")
	check(MissionRules.needsReset({ week = 2, list = {} }, 3) == true, "weekly older week -> reset")
	check(MissionRules.needsReset({ week = 3, list = {} }, 3) == false, "weekly week matches -> keep")
	check(MissionRules.needsReset({ day = 7, list = {} }, 6) == false, "daily newer stored day (clock skew) -> keep")
	check(MissionRules.needsReset({ week = 4, list = {} }, 3) == false, "weekly newer stored week -> keep")
	check(MissionRules.needsReset({ day = 0, list = {} }, 6) == true, "fresh slot day 0 -> reset")
	check(MissionRules.needsReset({ day = "x", list = {} }, 6) == true, "junk stored day -> reset")
	check(MissionRules.needsReset(nil, 6) == true, "missing slot -> reset")
	check(MissionRules.needsReset({ list = {} }, 6) == true, "slot without a stamp -> reset")
	check(MissionRules.needsReset({ day = 6, list = {} }, nan) == false, "junk stamp never resets")
	check(MissionRules.needsReset({ day = 6.9, list = {} }, 6) == false, "stored day floors to match")
	check(MissionRules.needsReset({ day = 6.9, list = {} }, 7) == true, "stored day floors to older")
end

-- matches: same stat and the filter is a subset of info
do
	check(MissionRules.matches(pool[1], "catch", {}) == true, "same stat, no filter")
	check(MissionRules.matches(pool[2], "catch", { rarity = "Rare" }) == true, "filter subset match")
	check(
		MissionRules.matches(pool[2], "catch", { rarity = "Rare", zone = "SunsetHeights" }) == true,
		"extra info keys are fine"
	)
	check(MissionRules.matches(pool[2], "catch", { rarity = "Epic" }) == false, "filter mismatch")
	check(MissionRules.matches(pool[2], "launch", { rarity = "Rare" }) == false, "different stat")
	check(MissionRules.matches(pool[2], "catch", {}) == false, "filter with empty info fails")
	check(MissionRules.matches(pool[2], "catch", nil) == false, "filter with no info fails")
	check(MissionRules.matches(nil, "catch", {}) == false, "nil mission fails")
	check(MissionRules.matches(pool[1], nil, {}) == false, "nil stat fails")
	check(
		MissionRules.matches({ stat = "catch", filter = { highDemand = true } }, "catch", { highDemand = true }) == true,
		"boolean filter matches"
	)
end

-- advance: whole numbers only, capped at the goal, returns the same entry
do
	local e = { id = "M1", progress = 0 }
	check(MissionRules.advance(e, 10, 5) == e and e.progress == 5, "advance adds and returns the entry")
	check(MissionRules.advance(e, 10, 3.9).progress == 8, "fractional amount floors")
	check(MissionRules.advance(e, 10, nan).progress == 8, "NaN amount adds 0")
	check(MissionRules.advance(e, 10, inf).progress == 8, "inf amount adds 0")
	check(MissionRules.advance(e, 10, -inf).progress == 8, "-inf amount adds 0")
	check(MissionRules.advance(e, 10, -100).progress == 8, "negative amount adds 0")
	check(MissionRules.advance(e, 10, 100).progress == 10, "capped at the goal")
	check(MissionRules.advance(e, 10, 1).progress == 10, "already at the goal stays")
	local fractional = MissionRules.advance({ id = "M1", progress = 1.9 }, 10, 2)
	check(fractional.progress == 3, "fractional stored progress floors before adding")
	local junkGoal = MissionRules.advance({ id = "M1", progress = 0 }, nil, 100)
	check(junkGoal.progress == 100, "nil goal does not cap")
	check(MissionRules.advance({ id = "M1", progress = 0 }, nan, 100).progress == 100, "NaN goal does not cap")
	local big = MissionRules.advance({ id = "M1", progress = 0 }, 3e9, 3e9)
	check(big.progress == 2 ^ 31, "progress capped at 2^31")
end

-- seedFor: day and day + 1 stay different for big user ids (below 2^53)
do
	local big = 9_500_000_000
	check(MissionRules.seedFor(big, 20000) ~= MissionRules.seedFor(big, 20001), "big id: next day gives a new seed")
	check(MissionRules.seedFor(big, 20000) < 2 ^ 53, "seed below 2^53")
	check(MissionRules.seedFor(0 / 0, 5) == 5, "junk user id -> 0")
end

if failures > 0 then
	print(("MissionRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("MissionRules: %d passed"):format(passed))
