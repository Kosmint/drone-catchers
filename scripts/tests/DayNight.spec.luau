--!strict
-- Unit tests for Shared/DayNight (run with lune).
-- Run from the repo root:  lune run scripts/tests/DayNight.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local DayNight = mock.require(mock.Shared.DayNight)
local Config = mock.require(mock.Shared.Config.DayNight)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end
local function near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) <= (eps or 1e-6)
end

-- keys: start at 0, end at 1, ordered, the cycle closes (last = first, 24 h later)
local keys = Config.keys
check(keys[1].at == 0 and keys[#keys].at == 1, "keys span 0..1")
for i = 2, #keys do
	check(keys[i].at > keys[i - 1].at, "keys are ordered")
	check(keys[i].hours >= keys[i - 1].hours, "the clock never runs backwards")
end
check(near(keys[#keys].hours - keys[1].hours, 24), "one cycle = one day")
check(keys[#keys].brightness == keys[1].brightness, "the cycle closes on the day look")

-- phase from server time
local C = Config.cycleSeconds
check(near(DayNight.phaseAt(0), 0) and near(DayNight.phaseAt(C / 2), 0.5), "phase from time")
check(near(DayNight.phaseAt(C * 7 + C / 4), 0.25), "phase wraps every cycle")

-- samples: at a key we get the key; the seam (1 -> 0) is continuous
local s0 = DayNight.sample(0)
check(near(s0.clockTime, keys[1].hours % 24) and near(s0.brightness, keys[1].brightness), "sample at 0 = first key")
local s1 = DayNight.sample(0.999999)
check(near(s1.brightness, s0.brightness, 1e-3) and near(s1.clockTime, s0.clockTime, 1e-3), "no jump at the seam")

-- the clock moves forward smoothly and stays in 0..24; light stays in sane ranges
local prev = s0
local minB, maxNight = math.huge, 0
for i = 1, 1000 do
	local s = DayNight.sample(i / 1000)
	check(s.clockTime >= 0 and s.clockTime < 24, "ClockTime in 0..24")
	local dt = (s.clockTime - prev.clockTime) % 24
	check(dt < 0.5, "the sun never jumps")
	check(s.brightness >= 0.9 and s.brightness <= 2.7, "brightness in range (night stays readable)")
	check(s.night >= 0 and s.night <= 1, "night 0..1")
	minB = math.min(minB, s.brightness)
	maxNight = math.max(maxNight, s.night)
	prev = s
end
check(maxNight == 1 and minB <= 1.0, "there is a real night")

-- mostly day: at least half the cycle is full day
local dayCount = 0
for i = 0, 999 do
	if DayNight.sample(i / 1000).night == 0 then
		dayCount += 1
	end
end
check(dayCount >= 500, "at least half of the cycle is day")

if failures > 0 then
	print(("DayNight: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("DayNight: %d passed"):format(passed))
