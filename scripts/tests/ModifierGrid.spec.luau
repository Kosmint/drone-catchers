--!strict
-- Unit tests for Shared/ModifierGrid (run with lune).
-- Run from the repo root:  lune run scripts/tests/ModifierGrid.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local ModifierGrid = mock.require(mock.Shared.ModifierGrid)
local Modifiers = mock.require(mock.Shared.Config.Modifiers)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end
local function nearColor(a: any, b: any): boolean
	return math.abs(a.R - b.R) < 1e-4 and math.abs(a.G - b.G) < 1e-4 and math.abs(a.B - b.B) < 1e-4
end
local function foundCount(cells: { any }): number
	local n = 0
	for _, cell in cells do
		if cell.found then
			n += 1
		end
	end
	return n
end

-- found = {} -> every modifier, none found, in config order
local empty = ModifierGrid.cells({})
check(#empty == #Modifiers.list and #empty == 14, "14 cells")
check(foundCount(empty) == 0, "none found with an empty list")
local orderOk = true
for i, cell in empty do
	local m = Modifiers.list[i]
	if
		cell.id ~= m.id
		or cell.name ~= m.name
		or typeof(cell.color) ~= "Color3"
		or not nearColor(cell.color, m.color)
	then
		orderOk = false
	end
end
check(orderOk, "cells match Config/Modifiers.list order and fields")

-- 1 found -> exactly that cell found
local one = ModifierGrid.cells({ "Golden" })
check(foundCount(one) == 1, "exactly one cell found")
local golden = nil
for _, cell in one do
	if cell.id == "Golden" then
		golden = cell
	end
end
check(golden ~= nil and golden.found, "the Golden cell is found")
check(one[1].id == Modifiers.list[1].id, "list order preserved when some are found")

-- unknown id and duplicates are ignored / counted once
local dup = ModifierGrid.cells({ "Nope", "Golden", "Golden", "Golden" })
check(foundCount(dup) == 1, "unknown id ignored, duplicates counted once")

-- counts
local f0, t0 = ModifierGrid.counts({})
check(f0 == 0 and t0 == 14, "counts({}) -> (0, 14)")
local f1, t1 = ModifierGrid.counts({ "Golden" })
check(f1 == 1 and t1 == 14, "counts one found -> (1, 14)")
local f2, t2 = ModifierGrid.counts({ "Nope", "Golden", "Golden", "Frosted" })
check(f2 == 2 and t2 == 14, "counts ignores unknown and duplicates -> (2, 14)")

if failures > 0 then
	print(("ModifierGrid: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("ModifierGrid: %d passed"):format(passed))
