--!strict
-- Unit tests for Shared/SkyEventWatch (Stage 8): poll logic behind the sky event chip and toast.
-- Run from the repo root:  lune run scripts/tests/SkyEventWatch.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Watch = mock.require(Shared.SkyEventWatch)

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function occ(id: string, startsAt: number, endsAt: number, window: number)
	return { id = id, chapter = 1, zone = "EdgeOfSpace", startsAt = startsAt, endsAt = endsAt, window = window }
end

local a = occ("StarShower", 1000, 1360, 5)
local aCopy = occ("StarShower", 1000, 1360, 5)
local b = occ("AuroraNight", 5000, 5300, 9)

-- newStart
check(Watch.newStart(nil, a, false), "event appears after a quiet poll -> toast")
check(not Watch.newStart(nil, a, true), "first poll: running event is no news")
check(not Watch.newStart(a, aCopy, false), "same occurrence on the next poll -> no toast")
check(Watch.newStart(a, b, false), "a different occurrence -> toast")
check(not Watch.newStart(a, nil, false), "event ended -> no toast")
check(not Watch.newStart(nil, nil, false), "nothing -> nothing")

-- toastText
check(Watch.toastText(a) == "Star Shower in Edge of Space for 6 min!", "toast text: " .. tostring(Watch.toastText(a)))
check(Watch.toastText(nil) == nil, "toast text nil for nil")
check(Watch.toastText(occ("Nope", 0, 60, 1)) == nil, "toast text nil for unknown id")

-- chipMode
check(Watch.chipMode(a, b, 1100, true) == "active", "active wins")
check(Watch.chipMode(a, nil, 1100, false) == "active", "active in flight")
check(Watch.chipMode(nil, b, 5000 - 600, true) == "next", "next within an hour at base")
check(Watch.chipMode(nil, b, 5000 - 3601, true) == "hidden", "next more than 60 min away is hidden")
check(Watch.chipMode(nil, b, 5000 - 600, false) == "hidden", "no 'next' in flight")
check(Watch.chipMode(nil, nil, 0, true) == "hidden", "nothing to show")
check(Watch.chipMode(a, nil, 1360, true) == "hidden", "ended event is not active")

print(("SkyEventWatch: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
