--!strict
-- Unit tests for SkyArt.riftLandmarks (Stage 11 #568, run with lune).
-- Run from the repo root:  lune run scripts/tests/SkyArtRiftLandmarks.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local SkyArt = mock.require(mock.Shared.Config.SkyArt)
local Rifts = mock.require(mock.Shared.Config.Rifts)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local ASSET_PATTERN = "^rbxassetid://%d+$"

local rl = SkyArt.riftLandmarks
check(rl ~= nil, "SkyArt.riftLandmarks exists")

check(isFinite(rl.pxW), "pxW is a finite number")
check(isFinite(rl.pxH), "pxH is a finite number")
check(isFinite(rl.heightFrac), "heightFrac is a finite number")
check(isFinite(rl.parallax), "parallax is a finite number")
check(isFinite(rl.topOffset), "topOffset is a finite number")
check(isFinite(rl.alpha), "alpha is a finite number")
check(rl.pxW > rl.pxH and rl.pxH > 0, "pxW > pxH > 0")
check(rl.heightFrac > 0 and rl.heightFrac <= 0.7, "0 < heightFrac <= 0.7")
check(rl.parallax >= 0 and rl.parallax < 1, "0 <= parallax < 1")
check(rl.alpha > 0 and rl.alpha <= 1, "0 < alpha <= 1")

check(type(rl.tiers) == "table", "tiers is a table")
check(#rl.tiers <= #Rifts.list, "no more landmark tiers than rift tiers")

local seen: { [string]: number } = {}
for i, t in rl.tiers do
	local where = ("tier %d"):format(i)
	check(type(t.image) == "string" and string.match(t.image, ASSET_PATTERN) ~= nil, where .. " image is an rbxassetid")
	check(t.anchor == "bottom" or t.anchor == "top", where .. " anchor is bottom or top")
	if t.heightFrac ~= nil then
		check(isFinite(t.heightFrac) and t.heightFrac > 0 and t.heightFrac <= 0.7, where .. " heightFrac in (0, 0.7]")
	end
	if t.alpha ~= nil then
		check(isFinite(t.alpha) and t.alpha > 0 and t.alpha <= 1, where .. " alpha in (0, 1]")
	end
	if t.pulse ~= nil then
		check(type(t.pulse) == "boolean", where .. " pulse is a boolean")
	end
	if type(t.image) == "string" then
		check(seen[t.image] == nil, where .. " image is not reused by another tier")
		seen[t.image] = i
	end
end

for i = 1, 5 do
	check(rl.tiers[i] ~= nil, ("tier %d has an entry"):format(i))
end

for i, t in rl.tiers do
	local hf = if t.heightFrac ~= nil then t.heightFrac else rl.heightFrac
	local h = 620 * hf
	local cardUnits = 4 * h * rl.pxW / rl.pxH
	check(cardUnits <= 6000, ("tier %d card %.0f units <= 6000"):format(i, cardUnits))
end

print("tier  anchor   heightFrac  alpha  pulse")
for i, t in rl.tiers do
	local hf = if t.heightFrac ~= nil then t.heightFrac else rl.heightFrac
	local al = if t.alpha ~= nil then t.alpha else rl.alpha
	local pulse = t.pulse == true
	print(("%-5d %-8s %-10.2f %-5.2f %s"):format(i, tostring(t.anchor), hf, al, tostring(pulse)))
end

print(("SkyArtRiftLandmarks: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
