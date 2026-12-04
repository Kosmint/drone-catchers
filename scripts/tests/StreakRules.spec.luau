--!strict
-- Unit tests for Shared/StreakRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/StreakRules.spec.luau
--
-- rewardIndex picks WRAP: a 7-day cycle where day 7 is the best reward and day 8 wraps to 1, so the
-- Luck Potion stays a once-a-week reward instead of being handed out every day after a week.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local StreakRules = mock.require(mock.Shared.StreakRules)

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

-- onLogin: first login, same day, next day, gap, clock backwards
local function login(lastDay: number?, streak: number?, today: number?): (number, number?)
	return StreakRules.onLogin(lastDay, streak, today)
end

local s, d = login(nil, 0, 20000)
check(s == 1 and d == 20000, "first login -> streak 1, today recorded")
s, d = login(0, 3, 20000)
check(s == 1 and d == 20000, "day 0 counts as first login")
s, d = login(20000, 5, 20000)
check(s == 5 and d == 20000, "same day -> no change")
s, d = login(20000, 5, 20001)
check(s == 6 and d == 20001, "next day -> +1")
s, d = login(20000, 5, 20002)
check(s == 1 and d == 20002, "2-day gap -> reset to 1")
s, d = login(20000, 5, 19999)
check(s == 5 and d == 20000, "clock backwards -> no change")
s, d = login(20000, 5, 19950)
check(s == 5 and d == 20000, "clock far backwards -> no change")
s, d = login(20000, 5, nan)
check(s == 5 and d == 20000, "NaN today -> no change")
s, d = login(nan, 5, 20001)
check(s == 1 and d == 20001, "NaN lastLoginDay -> first login")
s, d = login(20000, nan, 20001)
check(s == 1 and d == 20001, "NaN streak -> treated as 0, +1 day -> 1")

-- canClaim: only true before today's reward is claimed
check(StreakRules.canClaim(nil, 20000) == true, "never claimed -> can claim")
check(StreakRules.canClaim(0, 20000) == true, "day 0 -> can claim")
check(StreakRules.canClaim(19999, 20000) == true, "last claim yesterday -> can claim")
check(StreakRules.canClaim(20000, 20000) == false, "already claimed today -> cannot")
check(StreakRules.canClaim(20001, 20000) == false, "clock backwards -> cannot")
check(StreakRules.canClaim(19999, nan) == false, "NaN today -> cannot")

-- rewardIndex: 1..length, wrapping on a 7-day cycle
check(StreakRules.rewardIndex(1, 7) == 1, "day 1 -> 1")
check(StreakRules.rewardIndex(7, 7) == 7, "day 7 -> 7")
check(StreakRules.rewardIndex(8, 7) == 1, "day 8 wraps to 1")
check(StreakRules.rewardIndex(13, 7) == 6, "day 13 -> 6")
check(StreakRules.rewardIndex(14, 7) == 7, "day 14 -> 7")
check(StreakRules.rewardIndex(0, 7) == 1, "streak 0 -> 1")
check(StreakRules.rewardIndex(nil, 7) == 1, "nil streak -> 1")
check(StreakRules.rewardIndex(-3, 7) == 1, "negative streak -> 1")
check(StreakRules.rewardIndex(nan, 7) == 1, "NaN streak -> 1")
check(StreakRules.rewardIndex(8, 1) == 1, "length 1 -> always 1")
check(StreakRules.rewardIndex(8, 0) == 1, "length 0 -> treated as 1")
check(StreakRules.rewardIndex(8, nan) == 1, "NaN length -> treated as 1")

-- resetTo (Config/DailyRewards.missedResetsTo) and big streaks
check(select(1, StreakRules.onLogin(20000, 5, 20002, 2)) == 2, "gap resets to resetTo")
check(select(1, StreakRules.onLogin(nil, 0, 20002, 3)) == 3, "first login uses resetTo")
check(select(1, StreakRules.onLogin(20000, 5, 20002, 0)) == 1, "resetTo below 1 -> 1")
check(StreakRules.rewardIndex(1e300, 7) >= 1 and StreakRules.rewardIndex(1e300, 7) <= 7, "huge streak stays in 1..7")

if failures > 0 then
	print(("StreakRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("StreakRules: %d passed"):format(passed))
