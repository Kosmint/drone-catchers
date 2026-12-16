--!strict
-- Unit tests for Shared/EvolutionGroups (run with lune).
-- Run from the repo root:  lune run scripts/tests/EvolutionGroups.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local EvolutionGroups = mock.require(mock.Shared.EvolutionGroups)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function item(uid: string, over: any?): any
	local t: any = {
		uid = uid,
		id = "star_krill",
		stage = 1,
		size = "Normal",
		modifiers = {},
		buddy = false,
		habitat = false,
		evolving = false,
	}
	if over then
		for k, v in over do
			t[k] = v
		end
	end
	return t
end

-- 27 equal -> 1 group of 27, lowest uid, stable
local items: { any } = {}
for i = 27, 1, -1 do
	table.insert(items, item(string.format("u%03d", i)))
end
local groups = EvolutionGroups.group(items)
check(#groups == 1, "27 equal -> 1 group")
check(groups[1].count == 27, "count 27")
check(groups[1].uid == "u001", "representative is the lowest uid")
check(groups[1].rep.uid == "u001", "rep item is the lowest uid")
check(groups[1].uids[1] == "u001" and groups[1].uids[27] == "u027", "uids ascending")
local reversed: { any } = {}
for i = #items, 1, -1 do
	table.insert(reversed, items[i])
end
check(EvolutionGroups.group(reversed)[1].uid == "u001", "stable under input order")

-- differences split groups
local variants: { any } = {
	item("a1"),
	item("a2"),
	item("b1", { modifiers = { "golden" } }),
	item("b2", { buddy = true }),
	item("b3", { habitat = true }),
	item("b4", { stage = 2 }),
	item("b5", { size = "Tiny" }),
	item("b6", { evolving = true }),
	item("b7", { id = "other" }),
}
local g2 = EvolutionGroups.group(variants)
check(#g2 == 8, "each difference is its own group (got " .. #g2 .. ")")
check(g2[1].count == 2 and g2[1].uid == "a1", "equal pair stays grouped")

-- modifiers compared as a set
local g3 = EvolutionGroups.group({
	item("m1", { modifiers = { "golden", "giant" } }),
	item("m2", { modifiers = { "giant", "golden" } }),
})
check(#g3 == 1 and g3[1].count == 2, "modifier order does not matter")

-- empty
check(#EvolutionGroups.group({}) == 0, "empty input")

print(string.format("EvolutionGroups: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
