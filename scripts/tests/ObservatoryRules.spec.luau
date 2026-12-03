--!strict
-- Unit tests for Shared/ObservatoryRules (Stage 8 #286).
-- Run from the repo root:  lune run scripts/tests/ObservatoryRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Rules = mock.require(Shared.ObservatoryRules)
local Schedule = mock.require(Shared.SkyEventSchedule)
local SkyEvents = mock.require(Shared.Config.SkyEvents)
local Base = mock.require(Shared.Config.Base)

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- countdown format
check(Rules.countdown(0) == "0s", "0s")
check(Rules.countdown(-5) == "0s", "negative clamps")
check(Rules.countdown(45.2) == "46s", "rounds up")
check(Rules.countdown(245) == "4m 05s", "minutes")
check(Rules.countdown(3720) == "1h 02m", "hours")
check(Rules.countdown(0 / 0) == "0s", "NaN is safe")

-- zone rows: top zone first, one row per zone
local rows = Rules.zoneRows(1, SkyEvents.schedule.epoch)
check(#rows == 3, "three zones")
check(rows[1] and rows[1].zoneId == "EdgeOfSpace", "top zone first")
check(rows[3] and rows[3].zoneId == "LowSky", "bottom zone last")
check(#Rules.zoneRows(99, 0) == 0, "unknown chapter = no rows")

-- scan a day: active event shows on exactly its zone; upcoming never includes started events
local epoch = SkyEvents.schedule.epoch
local sawActive, sawHint = false, false
for t = epoch, epoch + 24 * 3600, 97 do
	local active = Schedule.active(1, t)
	local marked = 0
	for _, r in Rules.zoneRows(1, t) do
		if r.active then
			marked += 1
			check(active ~= nil and r.zoneId == active.zone, "active row is the event zone")
		end
	end
	check(marked == (if active then 1 else 0), "one marked row iff an event is on")
	if active then
		sawActive = true
	end
	local list = Rules.upcomingList(1, t)
	check(#list <= SkyEvents.upcomingCount, "at most upcomingCount listed")
	local prev = t
	for _, o in list do
		check(o.startsAt > t and o.startsAt >= prev, "upcoming starts in the future, in order")
		prev = o.startsAt
	end
	local hint = Rules.rareHint(1, t)
	if hint then
		sawHint = true
		check(hint.startsAt <= t + Rules.hintHorizon, "hint is inside the horizon")
	end
end
check(sawActive, "an event was active during the day")
check(sawHint, "a rare sighting hint appeared during the day")
check(Rules.rareHint(1, 0 / 0) == nil, "NaN time = no hint")

-- station entry
local s = Base.stationById.Observatory
check(s ~= nil and s.unlock == "firstRun" and s.prompt == "Stargaze", "Observatory station entry")

print(("ObservatoryRules: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
