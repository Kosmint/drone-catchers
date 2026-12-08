--!strict
-- Unit tests for Shared/Util/NumberFormat (run with lune).
-- Run from the repo root:  lune run scripts/tests/NumberFormat.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local NumberFormat = mock.require(mock.Shared.Util.NumberFormat)

local failures = 0

local function eq(actual: any, expected: any, msg: string)
	if actual ~= expected then
		failures += 1
		print(("FAIL: %s (expected %q, got %q)"):format(msg, tostring(expected), tostring(actual)))
	end
end

-- short
do
	eq(NumberFormat.short(0), "0", "short 0")
	eq(NumberFormat.short(5), "5", "short 5")
	eq(NumberFormat.short(999), "999", "short 999")
	eq(NumberFormat.short(999.9), "999", "short 999.9 rounds down")
	eq(NumberFormat.short(1000), "1K", "short 1000")
	eq(NumberFormat.short(1500), "1.5K", "short 1500")
	eq(NumberFormat.short(12345), "12.3K", "short 12345")
	eq(NumberFormat.short(123456), "123K", "short 123456")
	eq(NumberFormat.short(999999), "999K", "short 999999 rounds down, never 1M")
	eq(NumberFormat.short(1e6), "1M", "short 1e6")
	eq(NumberFormat.short(3.4e6), "3.4M", "short 3.4e6")
	eq(NumberFormat.short(1e9), "1B", "short 1e9")
	eq(NumberFormat.short(1e12), "1T", "short 1e12")
	eq(NumberFormat.short(1e15), "1Qa", "short 1e15")
	eq(NumberFormat.short(1e33), "1Dc", "short 1e33 (last named suffix)")
	eq(NumberFormat.short(1e36), "1aa", "short 1e36 (first letter suffix)")
	eq(NumberFormat.short(1e39), "1ab", "short 1e39 (second letter suffix)")
	eq(NumberFormat.short(-5), "-5", "short -5")
	eq(NumberFormat.short(-1500), "-1.5K", "short -1500")
	eq(NumberFormat.short(-1e6), "-1M", "short -1e6")
	eq(NumberFormat.short(0 / 0), "0", "short NaN")
end

-- commas
do
	eq(NumberFormat.commas(0), "0", "commas 0")
	eq(NumberFormat.commas(999), "999", "commas 999")
	eq(NumberFormat.commas(1000), "1,000", "commas 1000")
	eq(NumberFormat.commas(100000), "100,000", "commas 100000 (no leading comma)")
	eq(NumberFormat.commas(1234567), "1,234,567", "commas 1234567")
	eq(NumberFormat.commas(-1234), "-1,234", "commas -1234")
	eq(NumberFormat.commas(1234.9), "1,234", "commas floors the fraction")
end

-- odds
do
	eq(NumberFormat.odds(1000000), "1 in 1,000,000", "odds 1e6")
	eq(NumberFormat.odds(0), "1 in 1", "odds clamps to 1")
end

-- duration
do
	eq(NumberFormat.duration(0), "0s", "duration 0")
	eq(NumberFormat.duration(59), "59s", "duration 59")
	eq(NumberFormat.duration(60), "1m 0s", "duration 60")
	eq(NumberFormat.duration(95), "1m 35s", "duration 95")
	eq(NumberFormat.duration(3599), "59m 59s", "duration 3599")
	eq(NumberFormat.duration(3600), "1h 0m", "duration 3600")
	eq(NumberFormat.duration(3725), "1h 2m", "duration 3725")
	eq(NumberFormat.duration(-5), "0s", "duration negative clamps to 0")
	eq(NumberFormat.duration(59.9), "59s", "duration floors fractions")
end

-- count / coins / bonusPercent
do
	eq(NumberFormat.count(1, "creature"), "1 creature", "count singular")
	eq(NumberFormat.count(0, "creature"), "0 creatures", "count zero plural")
	eq(NumberFormat.count(2, "creature"), "2 creatures", "count plural")
	eq(NumberFormat.count(2, "mouse", "mice"), "2 mice", "count custom plural")
	eq(NumberFormat.coins(1), "1 coin", "coins singular")
	eq(NumberFormat.coins(1, true), "1 COIN", "coins singular upper")
	eq(NumberFormat.coins(0, true), "0 COINS", "coins zero upper")
	eq(NumberFormat.coins(1500), "1.5K coins", "coins short plural")
	eq(NumberFormat.bonusPercent(1), "+0%", "bonusPercent base")
	eq(NumberFormat.bonusPercent(1.025), "+2.5%", "bonusPercent 2.5")
	eq(NumberFormat.bonusPercent(1.08), "+8%", "bonusPercent 8")
	eq(NumberFormat.bonusPercent(1.6), "+60%", "bonusPercent 60")
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("NumberFormat: all tests passed")
