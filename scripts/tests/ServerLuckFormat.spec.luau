--!strict
-- Unit tests for Shared/ServerLuckFormat (#770). Run: lune run scripts/tests/ServerLuckFormat.spec.luau
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local F = mock.require(mock.Shared.ServerLuckFormat)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

check(F.announce("muhammet842", 2, 900) == "muhammet842 gave everyone 2x Luck for 15 min!", "announce")
check(F.announce(nil, 2, 900) == "Someone gave everyone 2x Luck for 15 min!", "nil name")
check(F.cleanName(string.rep("a", 50)) == string.rep("a", 20), "name capped")
check(F.cleanName("  \n ") == "Someone", "blank name")
check(F.cleanName("a\nb") == "ab", "control chars dropped")
check(F.cleanName(42) == "Someone", "non-string name")
check(F.multText(1.5) == "1.5", "1.5")
check(F.multText(2) == "2", "2")
check(F.multText(1e9) == "99", "mult clamped")
check(F.multText(0 / 0) == "1", "NaN mult")
check(F.minutes(0) == 1, "min 1 minute")
check(F.minutes(900) == 15, "15 min")
check(F.minutes(math.huge) == 1, "inf seconds")
check(F.clock(872) == "14:32", "clock 14:32")
check(F.clock(5) == "0:05", "clock 0:05")
check(F.clock(3725) == "1:02:05", "clock hours")
check(F.clock(-3) == "0:00", "negative")
check(F.chipText(2, 1000 + 872, 1000) == "2x Luck 14:32", "chip text")
check(F.chipText(2, 1000, 1000) == nil, "ended")
check(F.chipText(1, 2000, 1000) == nil, "mult 1")
check(F.chipText(2, 0, 1000) == nil, "no endsAt")

if failures > 0 then
	print(`{failures} failed, {passed} passed`)
	process.exit(1)
end
print(`ServerLuckFormat: {passed} checks passed`)
