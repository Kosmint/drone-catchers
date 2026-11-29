--!strict
-- Unit tests for Shared/CreatureIdle (run with lune).
-- Run from the repo root:  lune run scripts/tests/CreatureIdle.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local CreatureIdle = mock.require(mock.Shared.CreatureIdle)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local MOVING = {
	"Fin",
	"Wing",
	"Flipper",
	"Dorsal",
	"TailTop",
	"TailBot",
	"Tail",
	"TailFan",
	"Fluke",
	"Ribbon",
	"Tendril",
	"Antenna",
	"Wing2",
	"Tendril_3",
	"Antenna1",
}
local STILL = { "Body", "Root", "Head", "Eye", "Finale", "Wingspan", "Tailor", "Belly", "Sparkle", "" }

-- 1. angles bounded for every moving part, many times and phases
local bounded = true
for _, name in MOVING do
	check(CreatureIdle.kindOf(name) ~= nil, name .. " has a kind")
	for i = 0, 400 do
		local a = CreatureIdle.angleAt(name, i * 0.037, (i % 17) * 0.4)
		if math.abs(a) > CreatureIdle.MAX_ANGLE + 1e-9 then
			bounded = false
		end
	end
end
check(bounded, "angles stay within MAX_ANGLE")

-- 2. motion is not zero (it actually moves)
for _, name in MOVING do
	local peak = 0
	for i = 0, 300 do
		peak = math.max(peak, math.abs(CreatureIdle.angleAt(name, i * 0.02, 0)))
	end
	check(peak > math.rad(5), name .. " moves visibly")
end

-- 3. unknown names do not move
for _, name in STILL do
	check(CreatureIdle.kindOf(name) == nil, "'" .. name .. "' has no kind")
	check(CreatureIdle.angleAt(name, 1.234, 0.5) == 0, "'" .. name .. "' stays still")
end

-- 4. phases differ by uid, are deterministic and in range
local seen: { [number]: boolean } = {}
local distinct = 0
for i = 1, 20 do
	local p = CreatureIdle.phaseFor("uid-" .. i)
	check(p >= 0 and p < 2 * math.pi + 0.01, "phase in range")
	check(p == CreatureIdle.phaseFor("uid-" .. i), "phase is deterministic")
	if not seen[p] then
		seen[p] = true
		distinct += 1
	end
end
check(distinct >= 15, "uids give mostly different phases")
check(CreatureIdle.angleAt("Fin", 0.3, 0) ~= CreatureIdle.angleAt("Fin", 0.3, 1.5), "phase shifts the angle")

-- 5. bad input is safe
check(CreatureIdle.angleAt("Fin", 0 / 0, 0) == 0, "NaN time is a no-op")
check(CreatureIdle.angleAt("Fin", 0, 0 / 0) == 0, "NaN phase is a no-op")

-- 6. wings and flippers mirror; tails do not
check(CreatureIdle.mirrors("Wing") and CreatureIdle.mirrors("Flipper"), "paired parts mirror")
check(not CreatureIdle.mirrors("TailTop"), "tails do not mirror")

if failures > 0 then
	print(("CreatureIdle: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("CreatureIdle: %d passed"):format(passed))
