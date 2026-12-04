--!strict
-- StreakRules (Stage 10 #464): pure rules for the daily login streak and its rewards. "Days" are
-- UTC day numbers (whole numbers; see contract #463). No Roblox services, no remotes; the caller
-- passes every day and streak value in. Covered by scripts/tests/StreakRules.spec.luau.
--
--   onLogin(lastLoginDay, streak, today)  -> (newStreak, newLastLoginDay)
--       Same day: no change. Next day: +1. A gap or the first login: 1. Clock backwards: no change.
--   canClaim(lastRewardDay, today)        -> boolean (true until the reward for `today` is claimed)
--   rewardIndex(streak, length)           -> 1..length
--
-- rewardIndex: a 7-day reward cycle that WRAPS. Day 7 is the Luck Potion; day 8 wraps back to the
-- day-1 reward so the best reward stays special instead of being handed out every day. Day 14 is
-- day 7 again, and so on.

local StreakRules = {}

-- A whole positive day number, or nil for junk (NaN, ±inf, <= 0, non-numbers).
local function dayNumber(n: any): number?
	if type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge and n > 0 then
		return math.floor(n)
	end
	return nil
end

-- A whole streak (>= 0); junk and negatives become 0.
local function streakNumber(n: any): number
	return dayNumber(n) or 0
end

function StreakRules.onLogin(lastLoginDay: number?, streak: number?, today: number?): (number, number?)
	local prev = dayNumber(lastLoginDay)
	local s = streakNumber(streak)
	local t = dayNumber(today)

	if t == nil then
		return s, prev -- today is unusable: change nothing
	end
	if prev == nil then
		return 1, t -- first login
	end
	if t == prev then
		return s, prev -- same day
	end
	if t < prev then
		return s, prev -- clock went backwards
	end
	if t == prev + 1 then
		return s + 1, t -- next day
	end
	return 1, t -- a gap
end

-- Whether the reward for `today` may still be claimed (not yet claimed today, and not a past day).
function StreakRules.canClaim(lastRewardDay: number?, today: number?): boolean
	local t = dayNumber(today)
	if t == nil then
		return false
	end
	local prev = dayNumber(lastRewardDay)
	if prev == nil then
		return true
	end
	return t > prev
end

-- The reward slot for a streak: 1..length, wrapping (streak 8 on a 7-length cycle -> 1).
function StreakRules.rewardIndex(streak: number?, length: number?): number
	local len = dayNumber(length) or 1
	local s = streakNumber(streak)
	if s < 1 then
		s = 1
	end
	return ((s - 1) % len) + 1
end

return StreakRules
