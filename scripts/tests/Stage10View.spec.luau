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
		View.rewardText({ coins = 500, potions = { { id = "Luck1", name = "Luck", count = 2 } } }),
		"500 coins + 2 Luck potions",
		"reward coins + potions"
	)
	eq(
		View.rewardText({ potions = { { id = "Luck1", name = "Luck", count = 1 } } }),
		"1 Luck potion",
		"reward singular potion"
	)
	-- order: coins, essence, potions sorted by id, then title
	eq(
		View.rewardText({
			title = "Null Walker",
			essence = 8,
			potions = {
				{ id = "Coin", name = "Coin", count = 1 },
				{ id = "Luck1", name = "Luck", count = 2 },
			},
			coins = 500,
		}),
		'500 coins + 8 essence + 1 Coin potion + 2 Luck potions + Title "Null Walker"',
		"reward full ordering (potions sorted by id)"
	)
	-- invalid fields are skipped
	eq(View.rewardText({ coins = 0 / 0 }), "", "reward NaN coins")
	eq(View.rewardText({ coins = -5 }), "", "reward negative coins")
	eq(View.rewardText({ potions = { { id = "Luck1", count = 0 } } }), "", "reward zero potion count")
	eq(View.rewardText({ potions = { { id = 3, count = 2 } } }), "", "reward junk potion id")
	eq(View.rewardText({ title = "" }), "", "reward empty title")
	-- missing potion name falls back to the id
	eq(
		View.rewardText({ potions = { { id = "Luck1", count = 2 } } }),
		"2 Luck1 potions",
		"reward potion without name falls back to id"
	)
end

-- progressText
do
	local s: string
	local f: number
	s, f = View.progressText(37, 100)
	eq(s, "37 / 100", "progress text")
	close(f, 0.37, "progress fraction")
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
				{ goal = 50, reward = { coins = 500, potions = { { id = "Luck1", name = "Luck", count = 2 } } } },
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
		runs = { progress = 5, claimedTier = 0 },
		coins = { progress = 1500, claimedTier = 0 },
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
	eq(rows[1].progressText, "1000 / 1000", "coins progress text")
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
		runs = { progress = 20, claimedTier = 1 },
		coins = { progress = 0, claimedTier = 0 },
	}, derived, "skill")
	eq(partial[1].id, "runs", "runs (progress, tier 2) before coins")
	eq(partial[1].state, "progress", "runs tier 2 in progress")
	eq(partial[1].tierIndex, 2, "runs tier index 2")
	eq(partial[1].progressText, "20 / 50", "runs tier 2 progress")
	eq(partial[1].rewardText, "500 coins + 2 Luck potions", "runs tier 2 reward")

	-- all done
	local allDone = View.achievementRows(tracks, {
		runs = { progress = 100, claimedTier = 2 },
		coins = { progress = 5000, claimedTier = 1 },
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
	eq(
		View.badgeCount(dup, { coins = { progress = 1500, claimedTier = 0 } }, {}),
		1,
		"badge count dedupes duplicate ids"
	)
end

-- streakTiles
do
	local rewards: { any } = {
		{ coins = 50 },
		{ coins = 100 },
		{ coins = 150 },
		{ essence = 5 },
		{ potions = { { id = "Coin", name = "Coin", count = 1 } } },
		{ coins = 1000 },
		{ potions = { { id = "Luck1", name = "Luck", count = 1 } } },
	}
	local today = 20000

	local function states(tiles: any): string
		local out = {}
		for _, t in tiles do
			table.insert(out, t.state)
		end
		return table.concat(out, ",")
	end

	-- streak 3, last reward yesterday -> days 1-3 claimed, day 4 today
	local tiles = View.streakTiles(rewards, 3, today - 1, today)
	eq(#tiles, 7, "streak tiles count")
	eq(states(tiles), "claimed,claimed,claimed,today,locked,locked,locked", "streak 3 continues")
	eq(tiles[4].day, 4, "today tile day")
	eq(tiles[4].rewardText, "5 essence", "today tile reward")
	eq(tiles[7].rewardText, "1 Luck potion", "day 7 reward shown")
	eq(tiles[7].state, "locked", "day 7 locked")

	-- streak 7, last reward yesterday -> the cycle wraps: day 1 is today, rest locked
	local wrap = View.streakTiles(rewards, 7, today - 1, today)
	eq(states(wrap), "today,locked,locked,locked,locked,locked,locked", "streak 7 wraps to a fresh day 1")

	-- streak 1, already claimed today -> day 1 claimed, nothing today
	local claimed = View.streakTiles(rewards, 1, today, today)
	eq(states(claimed), "claimed,locked,locked,locked,locked,locked,locked", "already claimed today")

	-- streak 7, just claimed day 7 today -> the whole cycle is claimed
	local full = View.streakTiles(rewards, 7, today, today)
	eq(states(full), "claimed,claimed,claimed,claimed,claimed,claimed,claimed", "full cycle claimed")

	-- broken streak -> fresh day 1
	local broken = View.streakTiles(rewards, 0, today - 5, today)
	eq(states(broken), "today,locked,locked,locked,locked,locked,locked", "broken streak resets to day 1")

	-- empty rewards -> empty reward text, tiles still present
	local empty = View.streakTiles({}, 3, today - 1, today)
	eq(#empty, 7, "empty rewards still gives 7 tiles")
	eq(empty[1].rewardText, "", "empty reward text")
end

print(("Stage10View: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
