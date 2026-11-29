--!strict
-- Unit tests for Shared/BoostRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/BoostRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local BoostRules = mock.require(mock.Shared.BoostRules)
local Boosts = mock.require(mock.Shared.Config.Boosts)
local Balance = mock.require(mock.Shared.Config.Balance)
local Creatures = mock.require(mock.Shared.Config.Creatures)
local Evolution = mock.require(mock.Shared.Config.Evolution)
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
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end

-- every creature boost stat is known to Config/Boosts
for _, c in Creatures.list do
	check(c.boost ~= nil and Boosts.stats[c.boost.stat] ~= nil, c.id .. " boost stat is in Config/Boosts")
	check(c.boost.family == Boosts.stats[c.boost.stat].family, c.id .. " boost family matches its stat")
end

-- pick a creature per stat for the tests
local byStat: { [string]: string } = {}
for _, c in Creatures.list do
	byStat[c.boost.stat] = byStat[c.boost.stat] or c.id
end
local incomeId = byStat.income
local incomeAmt = Creatures.byId[incomeId].boost.amount

-- validPlaced: unknown, duplicate and over-the-slots uids are dropped
local creatures =
	{ a = { id = incomeId, stage = 1 }, b = { id = incomeId, stage = 2 }, c = { id = incomeId, stage = 3 } }
local vp = BoostRules.validPlaced(creatures, { "a", "x", "a", "b", "c" }, 2)
check(#vp == 2 and vp[1] == "a" and vp[2] == "b", "validPlaced drops unknown/duplicates and trims to the slots")
check(#BoostRules.validPlaced(creatures, nil, 5) == 0, "nil placed -> empty")

-- boostOf with stage multipliers (matches Config/Evolution.boostMult: x1, x1.5, x2.5)
local s1, a1 = BoostRules.boostOf(creatures.a)
local _, a2 = BoostRules.boostOf(creatures.b)
local _, a3 = BoostRules.boostOf(creatures.c)
check(s1 == "income" and near(a1, incomeAmt), "stage 1 boost = config amount")
check(
	near(a2, incomeAmt * Evolution.boostMult[2]) and near(a3, incomeAmt * Evolution.boostMult[3]),
	"stage multipliers match Config/Evolution"
)
check(near(a2, incomeAmt * Boosts.stageMult[2]) and near(a3, incomeAmt * Boosts.stageMult[3]), "stage multipliers")
local _, aBad = BoostRules.boostOf({ id = incomeId, stage = 0 / 0 })
check(near(aBad, incomeAmt), "NaN stage falls back to stage 1 boost")
check(BoostRules.boostOf({ id = "Nope" }) == nil, "unknown creature has no boost")

-- totals: summed, only placed, capped
local t = BoostRules.totals(creatures, { "a", "b" }, 10)
check(near(t.income, incomeAmt * (1 + Boosts.stageMult[2])), "totals sum placed creatures")
check(BoostRules.totals(creatures, {}, 10).income == nil, "nothing placed -> no boost")
local many = {}
local placed = {}
for i = 1, 200 do
	many["u" .. i] = { id = incomeId, stage = 4 }
	table.insert(placed, "u" .. i)
end
check(near(BoostRules.totals(many, placed, 200).income, Boosts.stats.income.cap), "totals are capped")

-- appliers
check(near(BoostRules.incomeMult({ income = 0.2 }), 1.2) and near(BoostRules.incomeMult({}), 1), "income x(1+sum)")
check(near(BoostRules.sellMult({ sellPrice = 0.1 }), 1.1), "sell x(1+sum)")
check(near(BoostRules.offlineCapSeconds({ offlineCap = 0.5 }), Balance.economy.offlineCapSeconds * 1.5), "offline cap")
check(
	near(BoostRules.launchCooldown({ launchCooldown = 0.25 }), Balance.launch.cooldownSeconds * 0.75),
	"cooldown x(1-sum)"
)
check(BoostRules.launchCooldown({ launchCooldown = 5 }) >= 0, "cooldown never negative")
check(near(BoostRules.evolveTimeMult({ evolveTime = 0.2 }), 0.8), "evolve time")
local ds = BoostRules.droneStats(
	{ speed = 1, scanner = 60, armor = 2, battery = 90 },
	{ droneSpeed = 0.1, scannerRange = 0.5, armor = 0.25 }
)
check(
	near(ds.speed, 1.1) and near(ds.scanner, 90) and ds.armor == 4 and ds.battery == 90,
	"drone stats with boosts (armor +1 per 10 %)"
)

-- luck
check(near(BoostRules.luck(0, {}), 1), "no luck = x1")
check(near(BoostRules.luck(10, {}), 1.5), "reactor +5 % per level")
check(near(BoostRules.luck(10, { luck = 0.2 }), 1.5 * 1.2), "creature luck multiplies")
check(BoostRules.luck(1e6, { luck = 2 }) == Balance.luck.cap, "luck capped")
local w = BoostRules.rarityWeights({ Common = 60, Rare = 10, Epic = 4 }, 2)
check(w.Common == 60 and w.Rare == 20 and w.Epic == 8, "luck boosts Rare and rarer only")

-- modifier chance
check(near(BoostRules.modifierChance(0), Modifiers.BASE_CHANCE), "base modifier chance")
check(near(BoostRules.modifierChance(10), Modifiers.BASE_CHANCE * 1.4), "+4 % per infuser level")
check(BoostRules.modifierChance(1e6) == Modifiers.MAX_CHANCE, "modifier chance capped")
check(near(BoostRules.modifierChance(0, 0 / 0), Modifiers.BASE_CHANCE), "NaN multiplier ignored")
check(near(BoostRules.modifierChance(0, -3), Modifiers.BASE_CHANCE), "negative multiplier ignored")

-- describe
local lines = BoostRules.describe({ income = 0.06, armor = 0.2, launchCooldown = 0.03 })
check(#lines == 3, "three lines")
check(table.find(lines, "+6% income") ~= nil and table.find(lines, "+2 hull") ~= nil, "describe more / hits")
check(table.find(lines, "-3% launch cooldown") ~= nil, "describe less")

if failures > 0 then
	print(("BoostRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("BoostRules: %d passed"):format(passed))
