--!strict
-- Unit tests for Shared/CatchRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/CatchRules.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local CatchRules = mock.require(mock.Shared.CatchRules)
local Creatures = mock.require(mock.Shared.Config.Creatures)
local Rarities = mock.require(mock.Shared.Config.Rarities)

local passed = 0
local failures = 0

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

local rarity = { resist = 4.0 }

-- no resistMult -> rarity.resist
do
	check(near(CatchRules.resistFor({}, rarity), rarity.resist), "empty table -> rarity.resist")
	check(near(CatchRules.resistFor({ id = "CloudPuff" }, rarity), rarity.resist), "missing resistMult -> resist")
end

-- positive resistMult -> multiplied
do
	check(near(CatchRules.resistFor({ resistMult = 1.5 }, rarity), rarity.resist * 1.5), "resistMult 1.5")
	check(near(CatchRules.resistFor({ resistMult = 2 }, rarity), rarity.resist * 2), "resistMult 2")
	check(near(CatchRules.resistFor({ resistMult = 0.5 }, rarity), rarity.resist * 0.5), "resistMult 0.5")
	check(near(CatchRules.resistFor({ resistMult = 0.1 }, rarity), rarity.resist * 0.1), "resistMult 0.1 floor")
end

-- resistMult = 0 or negative (or below 0.1) -> clamped to 0.1 * rarity.resist
do
	local floorVal = 0.1 * rarity.resist
	check(near(CatchRules.resistFor({ resistMult = 0 }, rarity), floorVal), "resistMult 0 -> clamped")
	check(near(CatchRules.resistFor({ resistMult = -1 }, rarity), floorVal), "resistMult -1 -> clamped")
	check(near(CatchRules.resistFor({ resistMult = -100 }, rarity), floorVal), "resistMult -100 -> clamped")
	check(near(CatchRules.resistFor({ resistMult = 0.05 }, rarity), floorVal), "resistMult 0.05 -> clamped")
end

-- creature not a table, or resistMult not a number -> multiplier 1
do
	check(near(CatchRules.resistFor(nil, rarity), rarity.resist), "creature nil -> mult 1")
	check(near(CatchRules.resistFor("CloudPuff", rarity), rarity.resist), "creature string -> mult 1")
	check(near(CatchRules.resistFor(123, rarity), rarity.resist), "creature number -> mult 1")
	check(near(CatchRules.resistFor(true, rarity), rarity.resist), "creature boolean -> mult 1")
	check(near(CatchRules.resistFor({ resistMult = "2" }, rarity), rarity.resist), "resistMult string -> mult 1")
	check(near(CatchRules.resistFor({ resistMult = true }, rarity), rarity.resist), "resistMult bool -> mult 1")
	check(near(CatchRules.resistFor({ resistMult = {} }, rarity), rarity.resist), "resistMult table -> mult 1")
end

-- real configs: every Heavy or Aggressive creature has resistFor > rarity.resist
do
	local heavyOrAggressiveCount = 0
	for _, c in Creatures.list do
		local r = Rarities.get(c.rarity)
		local resist = CatchRules.resistFor(c, r)
		check(resist > 0, ("creature %s has positive resist"):format(c.id))
		if c.behavior == "Heavy" or c.behavior == "Aggressive" then
			heavyOrAggressiveCount += 1
			check(
				resist > r.resist,
				("creature %s (%s) resistFor %.3f > rarity.resist %.3f"):format(c.id, c.behavior, resist, r.resist)
			)
		elseif c.resistMult == nil then
			check(near(resist, r.resist), ("creature %s without resistMult matches rarity.resist"):format(c.id))
		end
	end
	check(heavyOrAggressiveCount > 0, "Config/Creatures has at least one Heavy or Aggressive creature")
end

if failures > 0 then
	print(("CatchRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("CatchRules: %d passed"):format(passed))
