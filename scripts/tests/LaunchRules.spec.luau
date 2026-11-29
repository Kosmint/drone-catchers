--!strict
-- Unit tests for Shared/LaunchRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/LaunchRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local LaunchRules = mock.require(mock.Shared.LaunchRules)
local Rocket = mock.require(mock.Shared.Config.Rocket)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end

local M = Rocket.minigame
local p1 = LaunchRules.params(1)
local p3 = LaunchRules.params(3)

-- params: speed grows per chapter, timeout from config
check(near(p1.speed, M.baseSpeed), "chapter 1 speed = baseSpeed")
check(near(p3.speed, M.baseSpeed + 2 * M.perChapter), "chapter 3 speed grows")
check(p1.timeout == M.timeout, "timeout from config")

-- barPosition: triangle wave 0 -> 1 -> 0
local s = 1 -- 1 cycle/s
check(near(LaunchRules.barPosition(0, s), 0), "starts at 0")
check(near(LaunchRules.barPosition(0.25, s), 0.5), "quarter cycle = middle")
check(near(LaunchRules.barPosition(0.5, s), 1), "half cycle = end")
check(near(LaunchRules.barPosition(0.75, s), 0.5), "back to the middle")
check(near(LaunchRules.barPosition(1, s), 0), "full cycle = 0")
check(near(LaunchRules.barPosition(-3, s), 0), "negative time clamps to 0")
for t = 0, 4, 0.037 do
	local pos = LaunchRules.barPosition(t, p3.speed)
	check(pos >= 0 and pos <= 1, "position in 0..1 at t=" .. t)
end

-- gradeAt: Perfect in the middle, Good around it, Bad at the ends
check(LaunchRules.gradeAt(0.5) == "Perfect", "middle = Perfect")
check(LaunchRules.gradeAt(0.5 + M.sweetWidth / 2 - 1e-6) == "Perfect", "sweet edge inside = Perfect")
check(LaunchRules.gradeAt(0.5 + M.sweetWidth / 2 + 1e-6) == "Good", "just outside sweet = Good")
check(LaunchRules.gradeAt(0.5 - M.goodWidth / 2 + 1e-6) == "Good", "good edge inside = Good")
check(LaunchRules.gradeAt(0.5 - M.goodWidth / 2 - 1e-6) == "Bad", "outside good = Bad")
check(LaunchRules.gradeAt(0) == "Bad" and LaunchRules.gradeAt(1) == "Bad", "ends = Bad")

-- serverGrade: grades the press when plausible, clamps everything else to Good
local tPerfect = 0.25 / p1.speed -- marker in the middle
check(LaunchRules.serverGrade(tPerfect, tPerfect + 0.1, p1) == "Perfect", "honest perfect press")
local badT = 1 / p1.speed -- marker back at 0 (a full cycle)
check(LaunchRules.serverGrade(badT, badT + 0.05, p1) == "Bad", "honest bad press")
check(LaunchRules.serverGrade(nil, 2, p1) == "Good", "no press = Good")
check(LaunchRules.serverGrade(0.05, 0.1, p1) == "Good", "faster than minPress = Good")
check(LaunchRules.serverGrade(p1.timeout + 0.1, p1.timeout + 0.2, p1) == "Good", "after timeout = Good")
check(LaunchRules.serverGrade(tPerfect, tPerfect + 3, p1) == "Good", "report far from the server clock = Good")
check(LaunchRules.serverGrade(tPerfect, tPerfect - 0.5, p1) == "Good", "report before the press happened = Good")
check(LaunchRules.serverGrade(0 / 0, 1, p1) == "Good", "NaN = Good")
check(LaunchRules.serverGrade("x" :: any, 1, p1) == "Good", "non-number = Good")

-- tiers + visual stages
check(Rocket.tierFor(1).id == "T1", "engine 1 = T1")
check(Rocket.tierFor(9).id == "T1", "engine 9 = T1")
check(Rocket.tierFor(10).id == "T2", "engine 10 = T2")
check(Rocket.tierFor(25).id == "T2", "engine 25 = T2")
check(Rocket.visualStage(1) == 1 and Rocket.visualStage(5) == 2, "stages 1/2")
check(Rocket.visualStage(20) == 4 and Rocket.visualStage(0) == 1, "stage 4 / min 1")

if failures > 0 then
	print(("LaunchRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("LaunchRules: %d passed"):format(passed))
