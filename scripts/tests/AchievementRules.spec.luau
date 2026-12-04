--!strict
-- Unit tests for Shared/AchievementRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/AchievementRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local AchievementRules = mock.require(mock.Shared.AchievementRules)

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

local counterTrack = {
	id = "catches",
	stat = "totalCatches",
	tiers = { { goal = 10 }, { goal = 100 }, { goal = 1000 } },
}
local engineTrack = {
	id = "engine",
	stat = "engineLevel",
	derived = true,
	tiers = { { goal = 5 }, { goal = 10 }, { goal = 20 } },
}
local counterNamedLikeDerived = {
	id = "engineCounter",
	stat = "engineLevel",
	tiers = { { goal = 5 } },
}

-- progressOf: counter stats read entry.progress; derived stats read derived[stat]
check(AchievementRules.progressOf(counterTrack, { progress = 42 }, nil) == 42, "counter progress from entry")
check(AchievementRules.progressOf(counterTrack, nil, nil) == 0, "missing entry -> 0")
check(AchievementRules.progressOf(counterTrack, { progress = nan }, nil) == 0, "NaN counter progress -> 0")
check(AchievementRules.progressOf(counterTrack, { progress = -7 }, nil) == 0, "negative counter progress -> 0")
check(AchievementRules.progressOf(counterTrack, { progress = 2.9 }, nil) == 2, "fractional progress floored")
check(AchievementRules.progressOf(engineTrack, nil, { engineLevel = 12 }) == 12, "derived progress from derived[stat]")
check(AchievementRules.progressOf(engineTrack, { progress = 999 }, nil) == 0, "derived ignores entry.progress")
check(AchievementRules.progressOf(engineTrack, nil, {}) == 0, "derived missing -> 0")
check(AchievementRules.progressOf(engineTrack, nil, { engineLevel = inf }) == 0, "derived inf -> 0")
check(
	AchievementRules.progressOf(counterNamedLikeDerived, { progress = 42 }, { engineLevel = 12 }) == 42,
	"non-derived track named like a derived stat still reads entry.progress"
)

-- claimableTier: the next tier whose goal is met and not yet claimed
check(AchievementRules.claimableTier(counterTrack, { progress = 50, claimed = 0 }, nil) == 1, "tier 1 claimable")
check(AchievementRules.claimableTier(counterTrack, { progress = 150, claimed = 1 }, nil) == 2, "tier 2 next")
check(
	AchievementRules.claimableTier(counterTrack, { progress = 150, claimed = 2 }, nil) == nil,
	"tier 3 goal not met -> nil"
)
check(
	AchievementRules.claimableTier(counterTrack, { progress = 2000, claimed = 3 }, nil) == nil,
	"all tiers claimed -> nil"
)
check(AchievementRules.claimableTier(counterTrack, { progress = 2000 }, nil) == 1, "no claimed -> 0 (tier 1)")
check(AchievementRules.claimableTier(counterTrack, nil, nil) == nil, "missing entry -> nil")
check(AchievementRules.claimableTier(counterTrack, { progress = 5, claimed = 0 }, nil) == nil, "goal not met -> nil")
check(
	AchievementRules.claimableTier(engineTrack, { claimed = 2 }, { engineLevel = 12 }) == nil,
	"derived: tier 3 not met"
)
check(
	AchievementRules.claimableTier(engineTrack, { claimed = 0 }, { engineLevel = 12 }) == 1,
	"derived: first claimable is tier 1"
)
check(
	AchievementRules.claimableTier(engineTrack, { claimed = 1 }, { engineLevel = 12 }) == 2,
	"derived: next after tier 1 is 2"
)
check(AchievementRules.claimableTier({ id = "x", stat = "y", tiers = {} }, {}, nil) == nil, "empty tiers -> nil")
check(AchievementRules.claimableTier(nil, { progress = 5 }, nil) == nil, "nil track -> nil")

-- addProgress: whole numbers only, NaN/inf/negative add 0, capped at 2^31
local e = { progress = 0 }
check(AchievementRules.addProgress(e, 5) == e and e.progress == 5, "addProgress adds and returns the entry")
check(AchievementRules.addProgress(e, 3.9).progress == 8, "fractional amount floored")
check(AchievementRules.addProgress(e, nan).progress == 8, "NaN amount adds 0")
check(AchievementRules.addProgress(e, inf).progress == 8, "inf amount adds 0")
check(AchievementRules.addProgress(e, -inf).progress == 8, "-inf amount adds 0")
check(AchievementRules.addProgress(e, -100).progress == 8, "negative amount adds 0")
local big = AchievementRules.addProgress({ progress = 0 }, 3e9)
check(big.progress == 2 ^ 31, "progress capped at 2^31")
check(AchievementRules.addProgress({ progress = 2 ^ 31 - 1 }, 1).progress == 2 ^ 31, "cap is inclusive")
check(AchievementRules.addProgress({ progress = 2 ^ 31 }, 1).progress == 2 ^ 31, "already at cap stays")
check(AchievementRules.addProgress({ progress = nan }, 10).progress == 10, "junk stored progress treated as 0")

-- readyCount: the number of tracks with a claimable tier (the "!" badge)
local tracks = { counterTrack, engineTrack }
local achievements = { catches = { progress = 150, claimed = 0 } }
local derived = { engineLevel = 12 }
check(AchievementRules.readyCount(tracks, achievements, derived) == 2, "two tracks claimable")
achievements.catches.claimed = 1
check(
	AchievementRules.readyCount(tracks, achievements, derived) == 2,
	"still two (tier 2 of catches + tier 2 of engine)"
)
achievements.catches.claimed = 2
check(AchievementRules.readyCount(tracks, achievements, derived) == 1, "one track claimable")
check(AchievementRules.readyCount({}, achievements, derived) == 0, "no tracks -> 0")
check(AchievementRules.readyCount(tracks, nil, nil) == 0, "no achievements -> 0")

-- junk or out-of-range `claimed` never skips or repeats a tier
local counter = { id = "c", stat = "catch", tiers = { { goal = 1 }, { goal = 5 } } }
check(AchievementRules.claimableTier(counter, { progress = 9, claimed = 0 / 0 }, nil) == 1, "NaN claimed -> 0")
check(AchievementRules.claimableTier(counter, { progress = 9, claimed = -3 }, nil) == 1, "negative claimed -> 0")
check(AchievementRules.claimableTier(counter, { progress = 9, claimed = 1.5 }, nil) == 2, "fractional claimed floors")
check(AchievementRules.claimableTier(counter, { progress = 9, claimed = 99 }, nil) == nil, "claimed past the last tier")
check(AchievementRules.claimableTier(counter, { progress = 9, claimed = 2 }, nil) == nil, "all tiers claimed")

if failures > 0 then
	print(("AchievementRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("AchievementRules: %d passed"):format(passed))
