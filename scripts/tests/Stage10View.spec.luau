--!strict
-- Unit tests for Shared/Stage10View (Stage 10): the pure display helpers behind the
-- Achievement Board, the daily/weekly missions and the daily login streak.
-- Run from the repo root:  lune run scripts/tests/Stage10View.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local View = mock.require(mock.Shared.Stage10View)

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function eq(actual: any, expected: any, msg: string)
	check(actual == expected, ("%s (expected %q, got %q)"):format(msg, tostring(expected), tostring(actual)))
end

local function close(actual: number, expected: number, msg: string)
	check(math.abs(actual - expected) < 1e-9, ("%s (expected %.6f, got %.6f)"):format(msg, expected, actual))
end

-- rewardText
do
	eq(View.rewardText(nil), "", "reward nil")
	eq(View.rewardText({}), "", "reward empty table")
	eq(View.rewardText({ coins = 0 }), "", "reward zero coins skipped")
	eq(View.rewardText({ coins = 500 }), "500 coins", "reward coins")
	eq(View.rewardText({ coins = 1200 }), "1.2K coins", "reward coins short")
	eq(View.rewardText({ coins = 3400000 }), "3.4M coins", "reward coins 3.4M")
	eq(View.rewardText({ essence = 8 }), "8 essence", "reward essence")
	eq(View.rewardText({ title = "Null Walker" }), 'Title "Null Walker"', "reward title quoted")
	eq(
		View.rewardText({ coins = 500, potions = { Luck1 = 2 } }),
		"500 coins + 2x Luck Potion I",
		"reward coins + potions"
	)
	eq(View.rewardText({ potions = { Luck1 = 1 } }), "Luck Potion I", "reward single potion: no count")
	-- order: coins, essence, potions sorted by id, then title (title name from Config/Achievements)
	eq(
		View.rewardText({ title = "RocketAce", essence = 8, potions = { Luck1 = 2, Coin = 1 }, coins = 500 }),
		'500 coins + 8 essence + Coin Potion + 2x Luck Potion I + Title "Rocket Ace"',
		"reward full ordering (potions sorted by id)"
	)
	-- invalid fields are skipped
	eq(View.rewardText({ coins = 0 / 0 }), "", "reward NaN coins")
	eq(View.rewardText({ coins = -5 }), "", "reward negative coins")
	eq(View.rewardText({ potions = { Luck1 = 0 } }), "", "reward zero potion count")
	eq(View.rewardText({ potions = { [3] = 2 } :: any }), "", "reward junk potion id")
	eq(View.rewardText({ potions = { Luck1 = 0 / 0 } }), "", "reward NaN potion count")
	eq(View.rewardText({ title = "" }), "", "reward empty title")
	-- unknown ids fall back to the id
	eq(View.rewardText({ potions = { Mystery = 2 } }), "2x Mystery", "unknown potion id shown as id")
	eq(View.rewardText({ title = "Unknown" }), 'Title "Unknown"', "unknown title id shown as id")
end

-- progressText
do
	local s: string
	local f: number
	s, f = View.progressText(37, 100)
	eq(s, "37 / 100", "progress text")
	close(f, 0.37, "progress fraction")
	s = View.progressText(50000, 50000)
	eq(s, "50K / 50K", "50000/50000")
	s = View.progressText(1200, 5000)
	eq(s, "1.2K / 5K", "1200/5000")
	s = View.progressText(12500, 50000)
	eq(s, "12.5K / 50K", "12500/50000")
	s = View.progressText(3, 5)
	eq(s, "3 / 5", "3/5")
	s = View.progressText(0, 200)
	eq(s, "0 / 200", "0/200")
	s = View.progressText(1500000, 2500000)
	eq(s, "1.5M / 2.5M", "millions")
	s, f = View.progressText(-5, 100)
	eq(s, "0 / 100", "progress clamps below 0")
	close(f, 0, "progress clamps below 0 fraction")
	s, f = View.progressText(150, 100)
	eq(s, "100 / 100", "progress clamps to goal")
	close(f, 1, "progress clamps to goal fraction")
	s, f = View.progressText(37.5, 100)
	eq(s, "37 / 100", "progress floors the display")
	close(f, 0.375, "progress fraction keeps the fraction")
	s, f = View.progressText(0 / 0, 100)
	eq(s, "0 / 0", "progress NaN")
	close(f, 0, "progress NaN fraction")
	s, f = View.progressText(37, 0 / 0)
	eq(s, "0 / 0", "progress NaN goal")
	s, f = View.progressText(37, math.huge)
	eq(s, "0 / 0", "progress inf goal")
	s, f = View.progressText(37, 0)
	eq(s, "0 / 0", "progress zero goal")
	s, f = View.progressText(37, -3)
	eq(s, "0 / 0", "progress negative goal")
end

-- resetIn (daily)
do
	eq(View.resetIn(67680, "daily"), "5h 12m", "daily 5h 12m")
	eq(View.resetIn(86400, "daily"), "1d 0h", "daily exactly at midnight -> a full day")
	eq(View.resetIn(86399, "daily"), "< 1m", "daily one second before midnight")
	eq(View.resetIn(0, "daily"), "1d 0h", "daily at the epoch (midnight)")
	eq(View.resetIn(3600, "daily"), "23h 0m", "daily one hour after midnight")
end

-- resetIn (weekly)
do
	-- 1970-01-05 was a Monday (epoch day 4).
	eq(View.resetIn(4 * 86400, "weekly"), "7d 0h", "weekly exactly at Monday midnight -> a full week")
	eq(View.resetIn(3 * 86400 + 86399, "weekly"), "< 1m", "weekly one second before Monday midnight")
	eq(View.resetIn(0, "weekly"), "4d 0h", "weekly from the epoch (a Thursday)")
	eq(View.resetIn(4 * 86400 + 43200, "weekly"), "6d 12h", "weekly Monday noon")
	eq(View.resetIn(763200, "weekly"), "2d 4h", "weekly 2 days 4 hours left")
end

-- achievementRows + badgeCount
do
	local tracks = {
		{
			id = "runs",
			name = "Launches",
			category = "skill",
			stat = "totalRuns",
			tiers = {
				{ goal = 10, reward = { coins = 100 } },
				{ goal = 50, reward = { coins = 500, potions = { Luck1 = 2 } } },
			},
		},
		{
			id = "collection",
			name = "Collection",
			category = "collection",
			stat = "collectionPercent",
			derived = true,
			tiers = {
				{ goal = 100, reward = { title = "Null Walker" } },
			},
		},
		{
			id = "coins",
			name = "Coins Earned",
			category = "skill",
			stat = "coinsEarned",
			tiers = {
				{ goal = 1000, reward = { coins = 500, essence = 8 } },
			},
		},
	}

	local achievements = {
		runs = { progress = 5, claimed = 0 },
		coins = { progress = 1500, claimed = 0 },
	}
	local derived = { collectionPercent = 42 }

	-- category filter: only "skill" tracks, no "collection"
	local rows = View.achievementRows(tracks, achievements, derived, "skill")
	eq(#rows, 2, "skill category has two rows")
	-- coins is claimable, runs in progress -> coins sorts first
	eq(rows[1].id, "coins", "claimable row sorts first")
	eq(rows[1].state, "claim", "coins is claimable")
	eq(rows[1].tierIndex, 1, "coins tier index 1")
	eq(rows[1].rewardText, "500 coins + 8 essence", "coins reward text")
	eq(rows[1].progressText, "1K / 1K", "coins progress text")
	close(rows[1].fraction, 1, "coins fraction")
	eq(rows[2].id, "runs", "in-progress row after claimable")
	eq(rows[2].state, "progress", "runs is in progress")
	eq(rows[2].tierIndex, 1, "runs tier index 1")
	eq(rows[2].progressText, "5 / 10", "runs progress text")
	close(rows[2].fraction, 0.5, "runs fraction")
	eq(rows[2].rewardText, "100 coins", "runs reward text")
	eq(rows[2].tierCount, 2, "runs tier count")

	-- derived: the collection track reads derived.collectionPercent instead of achievements
	local collection = View.achievementRows(tracks, achievements, derived, "collection")
	eq(#collection, 1, "collection category has one row")
	eq(collection[1].state, "progress", "collection in progress")
	eq(collection[1].progressText, "42 / 100", "collection derived progress")
	close(collection[1].fraction, 0.42, "collection derived fraction")
	eq(collection[1].rewardText, 'Title "Null Walker"', "collection title reward")

	-- derived that reaches the goal becomes claimable
	local collectionClaim = View.achievementRows(tracks, achievements, { collectionPercent = 120 }, "collection")
	eq(collectionClaim[1].state, "claim", "collection claimable when derived reaches the goal")

	-- a track at tier 1 in progress shows the tier-1 goal, and claims the first tier
	local partial = View.achievementRows(tracks, {
		runs = { progress = 20, claimed = 1 },
		coins = { progress = 0, claimed = 0 },
	}, derived, "skill")
	eq(partial[1].id, "runs", "runs (progress, tier 2) before coins")
	eq(partial[1].state, "progress", "runs tier 2 in progress")
	eq(partial[1].tierIndex, 2, "runs tier index 2")
	eq(partial[1].progressText, "20 / 50", "runs tier 2 progress")
	eq(partial[1].rewardText, "500 coins + 2x Luck Potion I", "runs tier 2 reward")

	-- all done
	local allDone = View.achievementRows(tracks, {
		runs = { progress = 100, claimed = 2 },
		coins = { progress = 5000, claimed = 1 },
	}, derived, "skill")
	eq(#allDone, 2, "all done keeps both rows")
	for _, r in allDone do
		eq(r.state, "done", r.id .. " is done")
	end

	-- empty config
	eq(#View.achievementRows({}, {}, {}, "skill"), 0, "empty config -> empty rows")

	-- badgeCount counts claimable rows across every category (dedupe by id)
	eq(View.badgeCount(tracks, achievements, derived), 1, "badge count one claimable")
	eq(View.badgeCount(tracks, {}, derived), 0, "badge count none claimable")
	local dup = { tracks[3], tracks[3], tracks[3] }
	eq(View.badgeCount(dup, { coins = { progress = 1500, claimed = 0 } }, {}), 1, "badge count dedupes duplicate ids")
end

-- rows: second-tier claim and junk `claimed`
do
	local t = {
		{
			id = "runs",
			name = "Runs",
			category = "Skill",
			stat = "launch",
			tiers = {
				{ goal = 10, reward = { coins = 100 } },
				{ goal = 50, reward = { coins = 500, potions = { Luck1 = 2 } } },
			},
		},
	}
	local function one(entry: any): any
		return View.achievementRows(t, { runs = entry }, {}, "Skill")[1]
	end
	local r = one({ progress = 60, claimed = 1 })
	eq(r.state, "claim", "tier 2 claimable")
	eq(r.tierIndex, 2, "tier 2 index")
	eq(r.rewardText, "500 coins + 2x Luck Potion I", "tier 2 reward")
	eq(one({ progress = 60, claimed = 99 }).state, "done", "claimed past the end -> done")
	eq(one({ progress = 60, claimed = 0 / 0 }).tierIndex, 1, "NaN claimed -> tier 1")
	eq(one({ progress = 5, claimed = -2 }).state, "progress", "negative claimed -> in progress")
	local empty = View.achievementRows(
		{ { id = "e", name = "E", category = "Skill", stat = "x", tiers = {} } },
		{},
		{},
		"Skill"
	)[1]
	eq(empty.state, "done", "no tiers -> done")
end

-- streakTiles(rewards, rewardDay, claimedToday)
do
	local rewards: { any } = {
		{ coins = 50 },
		{ coins = 100 },
		{ coins = 150 },
		{ essence = 5 },
		{ potions = { Coin = 1 } },
		{ coins = 1000 },
		{ potions = { Luck1 = 1 } },
	}

	local function states(tiles: any): string
		local out = {}
		for _, t in tiles do
			table.insert(out, t.state)
		end
		return table.concat(out, ",")
	end

	local tiles = View.streakTiles(rewards, 4, false)
	eq(#tiles, 7, "streak tiles count")
	eq(states(tiles), "claimed,claimed,claimed,today,locked,locked,locked", "day 4 not claimed yet")
	eq(tiles[4].day, 4, "today tile day")
	eq(tiles[4].rewardText, "5 essence", "today tile reward")
	eq(tiles[7].rewardText, "Luck Potion I", "day 7 reward shown")
	eq(
		states(View.streakTiles(rewards, 4, true)),
		"claimed,claimed,claimed,claimed,locked,locked,locked",
		"day 4 claimed"
	)
	eq(states(View.streakTiles(rewards, 1, false)), "today,locked,locked,locked,locked,locked,locked", "fresh day 1")
	eq(
		states(View.streakTiles(rewards, 7, true)),
		"claimed,claimed,claimed,claimed,claimed,claimed,claimed",
		"full cycle"
	)
	eq(
		states(View.streakTiles(rewards, 0 / 0, false)),
		"today,locked,locked,locked,locked,locked,locked",
		"junk day -> 1"
	)
	eq(
		states(View.streakTiles(rewards, 12, false)),
		"claimed,claimed,claimed,claimed,claimed,claimed,today",
		"day clamps to 7"
	)
	local empty = View.streakTiles({}, 3, false)
	eq(#empty, 7, "empty rewards still gives 7 tiles")
	eq(empty[1].rewardText, "", "empty reward text")
end

do
	eq(View.streakText(1, true), "Day 1. Claim your reward!", "day 1 unclaimed")
	eq(View.streakText(1, false), "Day 1. Come back tomorrow!", "day 1 claimed")
	eq(View.streakText(5, true), "5 days in a row!", "day 5 unclaimed")
	eq(View.streakText(5, false), "5 days in a row!", "day 5 claimed")
	eq(View.streakText(nil, true), "Day 1. Claim your reward!", "nil is day 1")
	eq(View.streakText(0, false), "Day 1. Come back tomorrow!", "0 is day 1")
	eq(View.streakText(1.5, true), "Day 1. Claim your reward!", "1.5 is day 1")
	eq(View.streakText(0 / 0, true), "Day 1. Claim your reward!", "NaN is day 1")
	eq(View.streakText(3.9, false), "3 days in a row!", "fraction floors")
end

print(("Stage10View: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
