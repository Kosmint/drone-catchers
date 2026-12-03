--!strict
-- Unit tests for Shared/TopbarFit (phone test E5): where the sky event chip goes in the top bar.
-- Run from the repo root:  lune run scripts/tests/TopbarFit.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local TopbarFit = mock.require(mock.Shared.TopbarFit)

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function eq(actual: any, expected: any, msg: string)
	check(actual == expected, ("%s (expected %s, got %s)"):format(msg, tostring(expected), tostring(actual)))
end

-- a phone: Roblox buttons end at 208, screen 667 wide (centre 333.5)
do
	local i, x = TopbarFit.choose(214, 661, 333.5, { 212, 120 })
	eq(i, 1, "wide free span: the full text")
	eq(x, 333.5, "wide free span: centred on the screen")
end

-- the full text fits but not centred: pushed right, clear of the Roblox buttons
do
	local i, x = TopbarFit.choose(300, 661, 333.5, { 212, 120 })
	eq(i, 1, "full text still fits")
	eq(x, 406, "pushed right so its left edge is at minX (300 + 212 / 2)")
end

-- too narrow for the full text: the short one
do
	local i, x = TopbarFit.choose(500, 661, 333.5, { 212, 120 })
	eq(i, 2, "narrow: the short text")
	eq(x, 560, "narrow: left edge at minX (500 + 120 / 2)")
end

-- too narrow for both: nil (the caller drops under the top bar)
do
	local i, x = TopbarFit.choose(600, 661, 333.5, { 212, 120 })
	eq(i, nil, "too narrow: no option")
	eq(x, nil, "too narrow: no x")
end

-- right side limited (e.g. buttons on the right too)
do
	local i, x = TopbarFit.choose(214, 400, 333.5, { 160 })
	eq(i, 1, "right-limited: fits")
	eq(x, 320, "right-limited: right edge at maxX (400 - 160 / 2)")
end

-- an exact fit at a fractional span (logical coords after / scale) never throws
do
	local minX, maxX = 214 / 0.65, 661 / 0.65
	local w = maxX - minX
	local ok, i, x = pcall(TopbarFit.choose, minX, maxX, 333.5 / 0.65, { w })
	check(ok, "exact fit: no error")
	eq(i, 1, "exact fit: fits")
	check(
		typeof(x) == "number" and math.abs((x :: number) - (minX + maxX) / 2) < 1e-6,
		"exact fit: centred in the span"
	)
end

-- bad input
do
	eq((TopbarFit.choose(661, 214, 333.5, { 10 })), nil, "maxX <= minX -> nil")
	eq((TopbarFit.choose(0 / 0, 400, 333.5, { 10 })), nil, "NaN minX -> nil")
	eq((TopbarFit.choose(0, 400, 200, { 0 / 0, 50 })), 2, "a NaN width is skipped")
	eq((TopbarFit.choose(0, 400, 200, { -5, 50 })), 2, "a negative width is skipped")
	eq((TopbarFit.choose(0, 400, 200, {})), nil, "no options -> nil")
end

print(("TopbarFit: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
