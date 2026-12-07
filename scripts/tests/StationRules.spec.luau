--!strict
-- Unit tests for Shared/StationRules (Stage 6 #237: Modifier Infuser + Luck Reactor).
-- Run from the repo root:  lune run scripts/tests/StationRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local StationRules = mock.require(mock.Shared.StationRules)
local Base = mock.require(mock.Shared.Config.Base)
local Upgrades = mock.require(mock.Shared.Config.Upgrades)
local Modifiers = mock.require(mock.Shared.Config.Modifiers)
local Balance = mock.require(mock.Shared.Config.Balance)
local EconomyRules = mock.require(mock.Shared.EconomyRules)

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

-- stations exist, are unlocked late in Ch1 and their upgrades are for sale
for _, id in { "ModifierInfuser", "LuckReactor" } do
	local s = Base.stationById[id]
	check(s ~= nil, id .. " station exists")
	check(s and s.unlock == "edgeOfSpace", id .. " unlocks at Edge of Space")
end
check(Base.forSale.base.luckReactor == true, "luckReactor for sale")
check(Base.forSale.base.modifierInfuser == true, "modifierInfuser for sale")
check(Base.forSale.base.storage == true, "storage still for sale")

-- unlock rule: best altitude (km) reaches the bottom of the Edge of Space (70 km)
local km = StationRules.edgeOfSpaceKm
check(km == 70, "Edge of Space starts at 70 km, got " .. tostring(km))
local function data(best: any): any
	return { stats = { bestAltitude = best, totalRuns = 3, totalCatches = 5 } }
end
for _, id in { "ModifierInfuser", "LuckReactor" } do
	check(not StationRules.unlocked(data(0), id), id .. " locked for a new player")
	check(not StationRules.unlocked(data(69.9), id), id .. " locked just below the zone")
	check(StationRules.unlocked(data(70), id), id .. " unlocks at the zone bottom")
	check(StationRules.unlocked(data(250), id), id .. " stays unlocked higher (Ch2 km)")
	check(not StationRules.unlocked(data(0 / 0), id), id .. " NaN altitude stays locked")
	check(not StationRules.unlocked(data("999"), id), id .. " string altitude stays locked")
	check(not StationRules.unlocked(nil, id), id .. " no data stays locked")
	check(not StationRules.unlocked({}, id), id .. " no stats stays locked")
	check(StationRules.lockedHint(id) == "Unlocks at Edge of Space", id .. " hint")
end
-- the old rules still work through the shared helper
check(StationRules.unlocked(nil, "Hangar"), "start stations always open")
check(not StationRules.unlocked({ stats = { totalRuns = 0 } }, "Workshop"), "Workshop locked before a run")
check(StationRules.unlocked({ stats = { totalRuns = 1 } }, "Workshop"), "Workshop open after a run")
check(not StationRules.unlocked(data(999), "Nope"), "unknown station never unlocked")

-- routing: each upgrade is gated by its own station
check(StationRules.stationFor("base", "luckReactor") == "LuckReactor", "luckReactor -> LuckReactor")
check(StationRules.stationFor("base", "modifierInfuser") == "ModifierInfuser", "modifierInfuser -> Infuser")
check(StationRules.stationFor("base", "storage") == "Storage", "storage -> Storage")
check(StationRules.stationFor("drone", "speed") == "Hangar", "drone -> Hangar")
check(StationRules.stationFor("rocket", "engine") == "Workshop", "rocket -> Workshop")

-- cost curve (plan/02_CONTENT.md §3): first level costs the base price, then x growth
local lr, mi = Upgrades.base.luckReactor, Upgrades.base.modifierInfuser
check(lr.maxLevel == 50 and mi.maxLevel == 40, "max levels 50 / 40")
local function quoteAt(id: string, level: number): any
	return EconomyRules.quote({ coins = 1e300, upgrades = { [id] = level } }, "base", id)
end
check(quoteAt("luckReactor", 0).cost == 500, "reactor Lv 0 -> 1 costs 500")
check(quoteAt("luckReactor", 1).cost == math.floor(500 * 1.45), "reactor Lv 1 -> 2 costs 500 x 1.45")
check(quoteAt("modifierInfuser", 0).cost == 800, "infuser Lv 0 -> 1 costs 800")
check(quoteAt("modifierInfuser", 1).cost == 1200, "infuser Lv 1 -> 2 costs 1200")
check(quoteAt("luckReactor", 50).reason == "max", "reactor max at 50")
check(quoteAt("modifierInfuser", 40).reason == "max", "infuser max at 40")
local prev = 0
for l = 0, lr.maxLevel - 1 do
	local c = quoteAt("luckReactor", l).cost
	check(c > prev, "reactor cost rises at Lv " .. l)
	prev = c
end

-- luck / modifier chance shown in the panels match BoostRules (what the server uses)
local l0, l1 = StationRules.luck({ upgrades = { luckReactor = 0 } })
check(near(l0, 1) and near(l1, 1.05), "luck x1 -> x1.05")
local l10, l11 = StationRules.luck({ upgrades = { luckReactor = 10 } })
check(near(l10, 1.5) and near(l11, 1.55), "luck x1.5 at Lv 10")
check(near(lr.value(10), l10), "Upgrades value matches luck")
local lmax = StationRules.luck({ upgrades = { luckReactor = 1e9 } })
check(lmax <= Balance.luck.cap, "luck capped")
local c0, c1 = StationRules.modifierChance({ upgrades = { modifierInfuser = 0 } })
check(near(c0, Modifiers.BASE_CHANCE) and near(c1, Modifiers.BASE_CHANCE * 1.04), "chance 1/25 -> x1.04")
local c40 = StationRules.modifierChance({ upgrades = { modifierInfuser = 40 } })
check(near(c40, Modifiers.BASE_CHANCE * 2.6), "chance x2.6 at max level")
check(near(mi.value(40), 2.6), "Upgrades value = x2.6 at max level")
local cbad = StationRules.modifierChance({ upgrades = { modifierInfuser = "x" } })
check(near(cbad, Modifiers.BASE_CHANCE), "bad level counts as 0")
local ln = StationRules.luck(nil)
check(near(ln, 1), "no data = luck x1")

-- found modifiers: from owned creatures, Config order, no duplicates, junk ignored
local found = StationRules.foundModifiers({
	creatures = {
		a = { id = "CloudPuff", modifiers = { "Golden" } },
		b = { id = "CloudPuff", modifiers = { "Glossy", "Golden" } },
		c = { id = "CloudPuff" },
		d = { id = "CloudPuff", modifiers = { "NotAModifier", 5 } },
		e = "junk",
	},
})
check(#found == 2 and found[1] == "Glossy" and found[2] == "Golden", "found = Glossy, Golden")
check(#StationRules.foundModifiers(nil) == 0, "nil data = none")
check(#StationRules.foundModifiers({}) == 0, "no creatures, no history = none")

-- #421: the history keeps modifiers after the creature is gone
do
	local prof: any = { creatures = { a = { id = "CloudPuff", modifiers = { "Golden" } } } }
	StationRules.backfillModifiers(prof) -- load-time migration
	check(prof.modifiersFound and prof.modifiersFound.Golden == true, "backfill: owned modifier joins the history")
	prof.creatures.a = nil -- sold
	local f = StationRules.foundModifiers(prof)
	check(#f == 1 and f[1] == "Golden", "sold creature's modifier is still found")

	-- noteModifiers: additive, known ids only, junk-safe
	StationRules.noteModifiers(prof, { "Glossy", "NotAModifier", 7 })
	check(prof.modifiersFound.Glossy == true, "note: catch adds Glossy")
	check(prof.modifiersFound.NotAModifier == nil and prof.modifiersFound[7] == nil, "note: unknown ids ignored")
	StationRules.noteModifiers(prof, nil)
	StationRules.noteModifiers(nil, { "Glossy" })
	check(prof.modifiersFound.Golden == true and prof.modifiersFound.Glossy == true, "note: nothing is removed")
	f = StationRules.foundModifiers(prof)
	check(#f == 2 and f[1] == "Glossy" and f[2] == "Golden", "history in Config order")

	-- backfill is idempotent and never removes
	StationRules.backfillModifiers(prof)
	StationRules.backfillModifiers(prof)
	local n = 0
	for _ in prof.modifiersFound do
		n += 1
	end
	check(n == 2, "backfill twice: still 2 entries")

	-- junk history values and a missing table are safe
	local junk: any = { modifiersFound = { Golden = "yes", Glossy = true, [3] = true }, creatures = "x" }
	f = StationRules.foundModifiers(junk)
	check(#f == 1 and f[1] == "Glossy", "only `true` string entries count")
	local fresh: any = { creatures = { a = { modifiers = { "Golden" } } } }
	StationRules.noteModifiers(fresh, { "Glossy" })
	check(type(fresh.modifiersFound) == "table" and fresh.modifiersFound.Glossy == true, "note creates the table")
	local arr: any = { modifiersFound = { "Golden" }, creatures = { a = { modifiers = { "Glossy" } } } }
	StationRules.backfillModifiers(arr)
	check(#arr.modifiersFound == 0 and arr.modifiersFound.Glossy == true, "an array history is replaced by a map")
	StationRules.backfillModifiers({ creatures = "junk" })
	StationRules.backfillModifiers(nil)
end

print(("StationRules: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
