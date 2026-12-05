--!strict
-- Unit tests for Shared/RiftOddsView (Stage 11 #510, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftOddsView.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftOddsView = mock.require(mock.Shared.RiftOddsView)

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

-- oneIn: the example strings
do
	check(RiftOddsView.oneIn(500) == "1 in 500", "oneIn 500")
	check(RiftOddsView.oneIn(2500) == "1 in 2.5K", "oneIn 2500")
	check(RiftOddsView.oneIn(10000) == "1 in 10K", "oneIn 10000")
	check(RiftOddsView.oneIn(1e6) == "1 in 1M", "oneIn 1e6")
	check(RiftOddsView.oneIn(1e9) == "1 in 1B", "oneIn 1e9")
	check(RiftOddsView.oneIn(math.huge) == "never", "oneIn math.huge")
end

-- oneIn: the boundaries and the rest of the ladder
do
	check(RiftOddsView.oneIn(999) == "1 in 999", "oneIn 999 (no suffix)")
	check(RiftOddsView.oneIn(1000) == "1 in 1K", "oneIn 1000")
	check(RiftOddsView.oneIn(999999) == "1 in 1M", "oneIn 999999 rounds up to 1M")
	check(RiftOddsView.oneIn(50000) == "1 in 50K", "oneIn 50000")
	check(RiftOddsView.oneIn(250000) == "1 in 250K", "oneIn 250000")
	check(RiftOddsView.oneIn(1e7) == "1 in 10M", "oneIn 1e7")
	check(RiftOddsView.oneIn(1e8) == "1 in 100M", "oneIn 1e8")
	check(RiftOddsView.oneIn(2.5) == "1 in 3", "oneIn 2.5 rounds to a whole number under 1000")
	check(RiftOddsView.oneIn(208.5) == "1 in 209", "oneIn 208.5 -> 209")
	check(RiftOddsView.oneIn(212.766) == "1 in 213", "oneIn 212.766 rounds to a whole number")
	check(RiftOddsView.oneIn(999.6) == "1 in 1K", "oneIn 999.6 carries to 1K")
	check(RiftOddsView.oneIn(0.4) == "1 in 1", "oneIn below 1 stays 1")
end

-- oneIn: junk input
do
	check(RiftOddsView.oneIn(nil) == "never", "oneIn nil")
	check(RiftOddsView.oneIn(nan) == "never", "oneIn NaN")
	check(RiftOddsView.oneIn(0) == "never", "oneIn 0")
	check(RiftOddsView.oneIn(-500) == "never", "oneIn negative")
	check(RiftOddsView.oneIn("x" :: any) == "never", "oneIn string")
	check(RiftOddsView.oneIn({} :: any) == "never", "oneIn table")
end

-- percent: example strings and the ladder
do
	check(RiftOddsView.percent(500) == "0.20%", "percent 500")
	check(RiftOddsView.percent(1e9) == "0.00000010%", "percent 1e9")
	check(RiftOddsView.percent(math.huge) == "0%", "percent math.huge")
	check(RiftOddsView.percent(2500) == "0.040%", "percent 2500")
	check(RiftOddsView.percent(10000) == "0.010%", "percent 10000")
	check(RiftOddsView.percent(250000) == "0.00040%", "percent 250000")
	check(RiftOddsView.percent(1e6) == "0.00010%", "percent 1e6")
	check(RiftOddsView.percent(999) == "0.10%", "percent 999")
	check(RiftOddsView.percent(1000) == "0.10%", "percent 1000")
end

-- percent: junk input
do
	check(RiftOddsView.percent(nil) == "0%", "percent nil")
	check(RiftOddsView.percent(nan) == "0%", "percent NaN")
	check(RiftOddsView.percent(0) == "0%", "percent 0")
	check(RiftOddsView.percent(-500) == "0%", "percent negative")
	check(RiftOddsView.percent("x" :: any) == "0%", "percent string")
	check(RiftOddsView.percent({} :: any) == "0%", "percent table")
end

-- luckText: example strings and trailing-zero removal
do
	check(RiftOddsView.luckText(2) == "Luck ×2", "luckText 2")
	check(RiftOddsView.luckText(2.5) == "Luck ×2.5", "luckText 2.5")
	check(RiftOddsView.luckText(2.35) == "Luck ×2.35", "luckText 2.35")
	check(RiftOddsView.luckText(2.0) == "Luck ×2", "luckText 2.0 drops the zero")
	check(RiftOddsView.luckText(50) == "Luck ×50", "luckText 50")
	check(RiftOddsView.luckText(1) == "Luck ×1", "luckText 1")
	check(RiftOddsView.luckText(2.356) == "Luck ×2.36", "luckText rounds to two decimals")
end

-- luckText: bad luck -> ×1
do
	check(RiftOddsView.luckText(nil) == "Luck ×1", "luckText nil")
	check(RiftOddsView.luckText(nan) == "Luck ×1", "luckText NaN")
	check(RiftOddsView.luckText(0) == "Luck ×1", "luckText 0")
	check(RiftOddsView.luckText(-2) == "Luck ×1", "luckText negative")
	check(RiftOddsView.luckText(math.huge) == "Luck ×1", "luckText infinite")
	check(RiftOddsView.luckText("x" :: any) == "Luck ×1", "luckText string")
	check(RiftOddsView.luckText({} :: any) == "Luck ×1", "luckText table")
end

-- rows: base/now/better/available at luck 1
do
	local rows = RiftOddsView.rows({
		{ id = "Anomaly", name = "Anomaly", index = 1, odds = 500, creatures = { "GlitchMoth" } },
		{ id = "Null", name = "Null Rift", index = 9, odds = 1e9, creatures = {} },
	}, 1, 2)
	check(#rows == 2, "two tiers -> two rows")

	local r1 = rows[1]
	check(r1.id == "Anomaly" and r1.name == "Anomaly" and r1.index == 1, "row 1 identity")
	check(r1.base == "1 in 500", "row 1 base")
	check(r1.now == "1 in 500", "row 1 now at luck 1")
	check(r1.better == false, "row 1 not better at luck 1")
	check(r1.available == true, "row 1 available (has creatures)")

	local r2 = rows[2]
	check(r2.base == "1 in 1B", "row 2 base")
	check(r2.now == "1 in 1B", "row 2 now at luck 1")
	check(r2.better == false, "row 2 not better at luck 1")
	check(r2.available == false, "row 2 unavailable (empty creatures)")
end

-- rows: luck 2.5 makes a tier likelier
do
	local rows = RiftOddsView.rows({
		{ id = "Anomaly", name = "Anomaly", index = 1, odds = 500, creatures = {} },
	}, 2.5, 2)
	local r = rows[1]
	check(r.base == "1 in 500", "base unchanged at luck 2.5")
	check(r.now == "1 in 200", "500 / 2.5 -> 200")
	check(r.better == true, "luck 2.5 made it likelier")
end

-- rows: luck 50 and the minOdds floor
do
	local rows = RiftOddsView.rows({
		{ id = "X", name = "X", index = 1, odds = 100, creatures = {} },
	}, 50, 2)
	check(rows[1].now == "1 in 2", "100 / 50 = 2, floor does not lift")
	check(rows[1].better == true, "better even at the floor")

	local floored = RiftOddsView.rows({
		{ id = "Y", name = "Y", index = 1, odds = 50, creatures = {} },
	}, 50, 2)
	check(floored[1].now == "1 in 2", "50 / 50 = 1 is floored to 2")

	local lifted = RiftOddsView.rows({
		{ id = "Z", name = "Z", index = 1, odds = 10, creatures = {} },
	}, 1, 20)
	check(lifted[1].now == "1 in 20", "custom minOdds 20 lifts 10")
	check(lifted[1].better == false, "custom minOdds does not count as luck")
end

-- rows: junk input and bad tier entries
do
	check(#RiftOddsView.rows(nil, 1, 2) == 0, "nil tiers -> empty")
	check(#RiftOddsView.rows({} :: any, 1, 2) == 0, "empty tiers -> empty")
	check(#RiftOddsView.rows({ "junk", 123, nil, { name = "no id" } }, 1, 2) == 0, "bad entries skipped")

	local rows = RiftOddsView.rows({ { id = "X", odds = nil } }, 1, 2)
	check(#rows == 1, "tier with a string id is kept")
	check(rows[1].name == "X", "missing name falls back to id")
	check(rows[1].index == 0, "missing index defaults to 0")
	check(rows[1].base == "never" and rows[1].now == "never", "junk odds -> never / never")
	check(rows[1].better == false, "junk odds -> not better")
	check(rows[1].available == false, "junk creatures -> not available")
end

if failures > 0 then
	print(("RiftOddsView: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("RiftOddsView: %d passed"):format(passed))
