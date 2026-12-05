--!strict
-- Unit tests for Shared/RiftSkyPalette (Stage 11 #536, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftSkyPalette.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftSkyPalette = mock.require(mock.Shared.RiftSkyPalette)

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

local nan = 0 / 0

local function rgb(r: number, g: number, b: number)
	return { r = r, g = g, b = b }
end

local function eq(c: any, r: number, g: number, b: number): boolean
	return type(c) == "table" and near(c.r, r) and near(c.g, g) and near(c.b, b)
end

-- every tier 1..9 has a palette with every channel in 0..255
do
	for i = 1, 9 do
		local p = RiftSkyPalette.get(i)
		check(p ~= nil, ("tier %d has a palette"):format(i))
		if p ~= nil then
			for _, name in { "top", "mid", "bottom", "cloud", "accent" } do
				local c = p[name]
				check(
					type(c) == "table"
						and c.r >= 0
						and c.r <= 255
						and c.g >= 0
						and c.g <= 255
						and c.b >= 0
						and c.b <= 255,
					("tier %d %s channels in 0..255"):format(i, name)
				)
			end
		end
	end
end

-- cloud vs mid luma rule holds on every tier
do
	for i = 1, 9 do
		local p = RiftSkyPalette.get(i)
		if p ~= nil then
			local gap = math.abs(RiftSkyPalette.luma(p.cloud) - RiftSkyPalette.luma(p.mid))
			check(gap >= 40, ("tier %d cloud/mid luma gap %.1f >= 40"):format(i, gap))
		end
	end
end

-- get: bad index -> nil
do
	check(RiftSkyPalette.get(0) == nil, "index 0 -> nil")
	check(RiftSkyPalette.get(10) == nil, "index 10 -> nil")
	check(RiftSkyPalette.get(-1) == nil, "index -1 -> nil")
	check(RiftSkyPalette.get(1.5) == nil, "fractional index -> nil")
	check(RiftSkyPalette.get(nil) == nil, "nil index -> nil")
	check(RiftSkyPalette.get(nan) == nil, "NaN index -> nil")
	check(RiftSkyPalette.get(math.huge) == nil, "infinite index -> nil")
	check(RiftSkyPalette.get("1" :: any) == nil, "string index -> nil")
	check(RiftSkyPalette.get({} :: any) == nil, "table index -> nil")
end

-- lerp at 0, 0.5 and 1
do
	local a = rgb(0, 0, 0)
	local b = rgb(100, 200, 255)
	check(eq(RiftSkyPalette.lerp(a, b, 0), 0, 0, 0), "lerp alpha 0 -> a")
	check(eq(RiftSkyPalette.lerp(a, b, 0.5), 50, 100, 127.5), "lerp alpha 0.5 -> midpoint")
	check(eq(RiftSkyPalette.lerp(a, b, 1), 100, 200, 255), "lerp alpha 1 -> b")
end

-- lerp clamps alpha outside 0..1
do
	local a = rgb(10, 20, 30)
	local b = rgb(110, 220, 250)
	check(eq(RiftSkyPalette.lerp(a, b, -1), 10, 20, 30), "alpha -1 clamps to 0")
	check(eq(RiftSkyPalette.lerp(a, b, 2), 110, 220, 250), "alpha 2 clamps to 1")
	check(eq(RiftSkyPalette.lerp(a, b, 5), 110, 220, 250), "alpha 5 clamps to 1")
end

-- lerp bad input
do
	local a = rgb(10, 20, 30)
	local b = rgb(100, 200, 255)
	check(eq(RiftSkyPalette.lerp(nil, b, 0.5), 0, 0, 0), "bad a -> black")
	check(eq(RiftSkyPalette.lerp("x" :: any, b, 0.5), 0, 0, 0), "string a -> black")
	check(eq(RiftSkyPalette.lerp(a, nil, 0.5), 10, 20, 30), "bad b -> a")
	check(eq(RiftSkyPalette.lerp(a, { r = 1, g = nan, b = 2 }, 0.5), 10, 20, 30), "NaN channel in b -> a")
	check(eq(RiftSkyPalette.lerp(a, b, nil), 10, 20, 30), "nil alpha -> a")
	check(eq(RiftSkyPalette.lerp(a, b, nan), 10, 20, 30), "NaN alpha -> a")
	check(eq(RiftSkyPalette.lerp(a, b, "0.5" :: any), 10, 20, 30), "string alpha -> a")
end

-- blend: from -> tier at 0, 0.5, 1
do
	local from: any = {
		top = rgb(10, 10, 10),
		mid = rgb(20, 20, 20),
		bottom = rgb(30, 30, 30),
		cloud = rgb(40, 40, 40),
		accent = rgb(50, 50, 50),
	}
	local target = RiftSkyPalette.get(1)
	check(target ~= nil, "tier 1 exists for blend")

	local full = RiftSkyPalette.blend(from, 1, 0)
	check(full ~= nil and eq(full.top, 10, 10, 10), "blend alpha 0 -> from (top)")
	check(full ~= nil and eq(full.accent, 50, 50, 50), "blend alpha 0 -> from (accent)")

	local at1 = RiftSkyPalette.blend(from, 1, 1)
	check(at1 ~= nil and eq(at1.top, target.top.r, target.top.g, target.top.b), "blend alpha 1 -> tier top")
	check(at1 ~= nil and eq(at1.mid, target.mid.r, target.mid.g, target.mid.b), "blend alpha 1 -> tier mid")

	local half = RiftSkyPalette.blend(from, 1, 0.5)
	check(
		half ~= nil and eq(half.top, (10 + target.top.r) / 2, (10 + target.top.g) / 2, (10 + target.top.b) / 2),
		"blend alpha 0.5 -> midpoint top"
	)
end

-- blend bad input
do
	local from: any =
		{ top = rgb(1, 2, 3), mid = rgb(1, 2, 3), bottom = rgb(1, 2, 3), cloud = rgb(1, 2, 3), accent = rgb(1, 2, 3) }
	check(RiftSkyPalette.blend(from, 0, 0.5) == nil, "blend bad index -> nil")
	check(RiftSkyPalette.blend(from, 10, 0.5) == nil, "blend out of range index -> nil")
	check(RiftSkyPalette.blend(from, nan, 0.5) == nil, "blend NaN index -> nil")
	check(RiftSkyPalette.blend(nil, 1, 0.5) == nil, "blend nil from -> nil")
	check(RiftSkyPalette.blend("x" :: any, 1, 0.5) == nil, "blend string from -> nil")
end

-- weight: before, during fade-in, middle, during fade-out, after
do
	check(RiftSkyPalette.weight(5, 10, 20, 2, 2) == 0, "before openAt -> 0")
	check(RiftSkyPalette.weight(10, 10, 20, 2, 2) == 0, "at openAt -> 0")
	check(near(RiftSkyPalette.weight(11, 10, 20, 2, 2), 0.5), "mid fade-in -> 0.5")
	check(near(RiftSkyPalette.weight(12, 10, 20, 2, 2), 1), "end of fade-in -> 1")
	check(RiftSkyPalette.weight(15, 10, 20, 2, 2) == 1, "middle -> 1")
	check(near(RiftSkyPalette.weight(19, 10, 20, 2, 2), 0.5), "mid fade-out -> 0.5")
	check(RiftSkyPalette.weight(20, 10, 20, 2, 2) == 0, "at closeAt -> 0")
	check(RiftSkyPalette.weight(21, 10, 20, 2, 2) == 0, "after closeAt -> 0")
end

-- weight: smoothstep shape (ease-in then ease-out, not linear)
do
	check(RiftSkyPalette.weight(10.5, 10, 20, 2, 2) < 0.5, "fade-in eases in (below linear at 1/4)")
	check(RiftSkyPalette.weight(19.5, 10, 20, 2, 2) < 0.5, "fade-out eases out (below linear at 3/4)")
end

-- weight: zero-length fades act as a step
do
	check(RiftSkyPalette.weight(11, 10, 20, 0, 0) == 1, "instant fades -> 1 in the middle")
	check(RiftSkyPalette.weight(10, 10, 20, 0, 0) == 0, "instant fade: at openAt -> 0")
	check(RiftSkyPalette.weight(20, 10, 20, 0, 0) == 0, "instant fade: at closeAt -> 0")
end

-- weight bad input
do
	check(RiftSkyPalette.weight(nil, 10, 20, 2, 2) == 0, "nil now -> 0")
	check(RiftSkyPalette.weight(nan, 10, 20, 2, 2) == 0, "NaN now -> 0")
	check(RiftSkyPalette.weight(math.huge, 10, 20, 2, 2) == 0, "infinite now -> 0")
	check(RiftSkyPalette.weight(15, nil, 20, 2, 2) == 0, "nil openAt -> 0")
	check(RiftSkyPalette.weight(15, 10, nil, 2, 2) == 0, "nil closeAt -> 0")
	check(RiftSkyPalette.weight(15, 10, 20, nil, 2) == 0, "nil fadeIn -> 0")
	check(RiftSkyPalette.weight(15, 10, 20, 2, nil) == 0, "nil fadeOut -> 0")
	check(RiftSkyPalette.weight(15, 10, 20, -1, 2) == 0, "negative fadeIn -> 0")
	check(RiftSkyPalette.weight(15, 10, 20, 2, -1) == 0, "negative fadeOut -> 0")
	check(RiftSkyPalette.weight(15, 20, 10, 2, 2) == 0, "closeAt <= openAt -> 0")
	check(RiftSkyPalette.weight("x" :: any, 10, 20, 2, 2) == 0, "string now -> 0")
end

-- luma
do
	check(RiftSkyPalette.luma(rgb(0, 0, 0)) == 0, "luma of black -> 0")
	check(near(RiftSkyPalette.luma(rgb(255, 255, 255)), 255), "luma of white -> 255")
	check(near(RiftSkyPalette.luma(rgb(0, 255, 0)), 0.7152 * 255), "luma of pure green")
	check(near(RiftSkyPalette.luma(rgb(100, 100, 100)), 100), "luma of grey 100 -> 100")
	check(RiftSkyPalette.luma(nil) == 0, "luma nil -> 0")
	check(RiftSkyPalette.luma({ r = nan, g = 0, b = 0 }) == 0, "luma NaN -> 0")
	check(RiftSkyPalette.luma("x" :: any) == 0, "luma string -> 0")
end

if failures > 0 then
	print(("RiftSkyPalette: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("RiftSkyPalette: %d passed"):format(passed))
