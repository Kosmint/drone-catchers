--!strict
-- Unit tests for Shared/FusionPick (run with lune).
-- Run from the repo root:  lune run scripts/tests/FusionPick.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local FusionPick = mock.require(mock.Shared.FusionPick)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function data(): any
	return {
		creatures = {
			p1 = { id = "GravityPearl" }, -- buddy
			p2 = { id = "GravityPearl" }, -- buddy
			s1 = { id = "Skyhorn" }, -- free: the "third Legendary"
			s2 = { id = "Skyhorn", inCargo = true },
			s3 = { id = "Skyhorn" }, -- aquarium
			s4 = { id = "Skyhorn" }, -- evolving
			s5 = { id = "Skyhorn", modifiers = { "Golden" }, size = "Big" },
			c1 = { id = "Skyhorn", stage = 2 },
		},
		companions = { slots = 2, equipped = { "p1", "p2" } },
		habitat = { slots = 2, placed = { "s3" } },
		lab = { evolutions = { { uid = "s4" } }, fusions = {} },
	}
end

local r = FusionPick.candidates(data(), "Legendary")
check(#r.free == 3, "free: s1, s5, c1 (got " .. #r.free .. ")")
check(r.counts.companion == 2, "2 buddies")
check(r.counts.cargo == 1, "1 in cargo")
check(r.counts.habitat == 1, "1 in aquarium")
check(r.counts.evolving == 1, "1 evolving")
check(#r.locked == 5, "5 locked entries")
check(r.free[1] == "s1", "least precious first (plain s1)")
check(r.free[#r.free] == "c1", "evolved stage last")
check(r.locked[1].id == "GravityPearl" and r.locked[1].why == "companion", "locked sorted by name, reason set")

-- every Legendary is counted exactly once, free or locked
local d = data()
local total = 0
for _ in d.creatures do
	total += 1
end
check(#r.free + #r.locked == total, "free + locked = all creatures of the rarity")

-- a creature with two reasons is counted once
local d2 = data()
d2.habitat.placed = { "p1" }
local r2 = FusionPick.candidates(d2, "Legendary")
check(r2.counts.companion == 2 and r2.counts.habitat == nil, "first reason only, no double count")
check(#r2.free + #r2.locked == 8 and #r2.locked == 4, "two-reason creature counted once")

-- other rarity, junk data
check(#FusionPick.candidates(data(), "Common").free == 0, "no creatures of another rarity")
check(#FusionPick.candidates(nil, "Legendary").free == 0, "nil data")
check(
	#FusionPick.candidates({ creatures = { x = { id = "Nope" }, y = 5 } }, "Legendary").free == 0,
	"junk entries skipped"
)

print(string.format("FusionPick: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
