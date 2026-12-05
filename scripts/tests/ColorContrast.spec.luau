--!strict
-- Unit tests for Shared/ColorContrast (Stage 11 #583, run with lune).
-- Run from the repo root:  lune run scripts/tests/ColorContrast.spec.luau

local process = require("@lune/process")
local roblox = require("@lune/roblox")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local ColorContrast = mock.require(mock.Shared.ColorContrast)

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

local function nearColor(a: any, b: any): boolean
	return math.abs(a.R - b.R) < 1e-9 and math.abs(a.G - b.G) < 1e-9 and math.abs(a.B - b.B) < 1e-9
end

local black = roblox.Color3.new(0, 0, 0)
local white = roblox.Color3.new(1, 1, 1)
local midGray = roblox.Color3.fromRGB(128, 128, 128)

-- luminance endpoints and monotonicity
do
	check(near(ColorContrast.luminance(black), 0), "black luminance is 0")
	check(near(ColorContrast.luminance(white), 1), "white luminance is 1")
	check(
		ColorContrast.luminance(midGray) > 0 and ColorContrast.luminance(midGray) < 1,
		"mid grey luminance is between 0 and 1"
	)
	check(ColorContrast.luminance(black) < ColorContrast.luminance(midGray), "luminance rises from black to grey")
end

-- ratio endpoints, identity and symmetry
do
	check(near(ColorContrast.ratio(black, white), 21), "black vs white is 21")
	check(near(ColorContrast.ratio(black, black), 1), "black vs black is 1")
	check(near(ColorContrast.ratio(white, white), 1), "white vs white is 1")
	check(near(ColorContrast.ratio(midGray, midGray), 1), "mid grey vs itself is 1")

	local a = roblox.Color3.fromRGB(120, 255, 140)
	local b = roblox.Color3.fromRGB(140, 200, 150)
	local rab = ColorContrast.ratio(a, b)
	check(near(rab, ColorContrast.ratio(b, a)), "ratio is symmetric")
	check(rab >= 1 and rab <= 21, "ratio stays in 1..21")
end

-- known pair: pale green vs Anomaly-like green is a low ratio (under 1.6)
do
	local pale = roblox.Color3.fromRGB(120, 255, 140)
	local anomaly = roblox.Color3.fromRGB(140, 200, 150)
	local r = ColorContrast.ratio(pale, anomaly)
	check(r < 1.6, string.format("pale green vs Anomaly green is low (got %.4f, want < 1.6)", r))
	check(r >= 1, "low ratio is still at least 1")
end

-- best: light, dark and mixed backgrounds
do
	local nearBlack = roblox.Color3.fromRGB(15, 12, 30)

	-- light background: near-black stands out far more than white
	local lightC, lightR = ColorContrast.best({ nearBlack, white }, { white })
	check(rawequal(lightC, nearBlack), "light background picks near-black")
	check(near(lightR, ColorContrast.ratio(nearBlack, white)), "light background returns near-black's ratio")

	-- dark background: white stands out far more than near-black
	local darkC, darkR = ColorContrast.best({ nearBlack, white }, { black })
	check(rawequal(darkC, white), "dark background picks white")
	check(near(darkR, ColorContrast.ratio(white, black)), "dark background returns white's ratio")

	-- mixed backgrounds: white is invisible on the white sky, so near-black wins overall
	local mixC, mixR = ColorContrast.best({ nearBlack, white }, { black, white })
	check(rawequal(mixC, nearBlack), "mixed backgrounds pick near-black")
	check(near(mixR, ColorContrast.ratio(nearBlack, black)), "mixed backgrounds return near-black's worst ratio")
end

-- ties keep the earlier candidate
do
	local grayA = roblox.Color3.fromRGB(128, 128, 128)
	local grayB = roblox.Color3.fromRGB(128, 128, 128)
	local c, r = ColorContrast.best({ grayA, grayB }, { white })
	check(rawequal(c, grayA), "tie keeps the first candidate")
	check(near(r, ColorContrast.ratio(grayA, white)), "tie returns the shared lowest ratio")
end

-- outline: near-black for a pale sky, white for a near-black sky
do
	local nearBlack = roblox.Color3.fromRGB(15, 12, 30)
	local paleSky = roblox.Color3.fromRGB(180, 230, 255)
	local darkSky = roblox.Color3.fromRGB(8, 10, 30)

	check(nearColor(ColorContrast.outline({ paleSky }), nearBlack), "pale sky -> near-black outline")
	check(nearColor(ColorContrast.outline({ darkSky }), white), "near-black sky -> white outline")
	check(
		nearColor(ColorContrast.outline({ paleSky, darkSky }), white),
		"mixed sky -> white (near-black hides on the dark sky)"
	)
end

-- junk input never errors and follows the contract
do
	local nearBlack = roblox.Color3.fromRGB(15, 12, 30)
	local ok, err = pcall(function()
		local c0, r0 = ColorContrast.best(nil :: any, { white })
		check(c0 == nil and r0 == 0, "nil candidates -> nil, 0")
		local c1, r1 = ColorContrast.best({ white }, nil :: any)
		check(c1 == nil and r1 == 0, "nil backgrounds -> nil, 0")
		local c2, r2 = ColorContrast.best({}, { white })
		check(c2 == nil and r2 == 0, "empty candidates -> nil, 0")
		local c3, r3 = ColorContrast.best({ white }, {})
		check(c3 == nil and r3 == 0, "empty backgrounds -> nil, 0")
		local c4, r4 = ColorContrast.best({ "junk" } :: any, { white })
		check(c4 == nil and r4 == 0, "no Color3 candidates -> nil, 0")
		local c5, r5 = ColorContrast.best({ white }, { "junk" } :: any)
		check(c5 == nil and r5 == 0, "no Color3 backgrounds -> nil, 0")
		local c6, r6 = ColorContrast.best({ "junk", white } :: any, { white })
		check(rawequal(c6, white) and r6 == 1, "junk entries are skipped")

		check(nearColor(ColorContrast.outline(nil :: any), nearBlack), "outline nil -> near-black")
		check(nearColor(ColorContrast.outline({}), nearBlack), "outline empty -> near-black")
		check(nearColor(ColorContrast.outline({ "junk" } :: any), nearBlack), "outline junk -> near-black")
	end)
	check(ok, "junk input never errors: " .. tostring(err))
end

print(string.format("ColorContrast: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
