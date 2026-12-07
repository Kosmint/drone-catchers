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
-- a stat no system reads (live = false) says "(soon)"; all Chapter 2 stats are live since #428
for _, stat in { "sunlightRegen", "ascentSpeed", "researchTime", "creaturesPerZone" } do
	check(Boosts.stats[stat].live ~= false, stat .. " is live")
end
Boosts.stats.ascentSpeed.live = false
Boosts.stats.researchTime.live = false
local soonLines = BoostRules.describe({ ascentSpeed = 0.05, researchTime = 0.1, income = 0.06 })
check(table.find(soonLines, "+5% ascent speed (soon)") ~= nil, "unwired 'more' stat says (soon)")
check(table.find(soonLines, "-10% research time (soon)") ~= nil, "unwired 'less' stat says (soon)")
check(table.find(soonLines, "+6% income") ~= nil, "live stat has no (soon)")
Boosts.stats.ascentSpeed.live = nil
Boosts.stats.researchTime.live = nil

-- companions (#229): bonus by rarity, family -> stat, slots, caps shared with the aquarium
local Companions = mock.require(mock.Shared.Config.Companions)
local Chapters = mock.require(mock.Shared.Config.Chapters)
local function firstOf(pred: (any) -> boolean): any
	for _, c in Creatures.list do
		if pred(c) then
			return c
		end
	end
	return nil
end
local common = firstOf(function(c)
	return c.rarity == "Common" and c.boost.family == "Money"
end)
local legendary = firstOf(function(c)
	return c.rarity == "Legendary"
end)
local luckOne = firstOf(function(c)
	return c.boost.family == "Luck"
end)
local speedOne = firstOf(function(c)
	return c.boost.family == "Speed"
end)
local protOne = firstOf(function(c)
	return c.boost.family == "Protection"
end)
check(common ~= nil and legendary ~= nil and luckOne and speedOne and protOne, "test creatures exist")
local cs, ca = BoostRules.companionBonusOf({ id = common.id })
check(cs == "income" and near(ca, 0.01), "Common Money companion = +1% income")
local _, la = BoostRules.companionBonusOf({ id = legendary.id })
check(near(la, 0.03), "Legendary companion = +3%")
local ls = BoostRules.companionBonusOf({ id = luckOne.id })
check(ls == "luck", "Luck family companion -> luck")
local ps = BoostRules.companionBonusOf({ id = protOne.id })
check(ps == "batteryOnCatch", "Protection family companion -> battery")
local ss = BoostRules.companionBonusOf({ id = speedOne.id })
check(ss == "income", "other family companion -> coins (income)")
local _, ra = BoostRules.companionBonusOf({ id = common.id, origin = "robux" })
check(near(ra, Companions.robuxBonus), "robux pet bonus")
check(BoostRules.companionBonusOf({ id = "Nope" }) == nil, "unknown creature: no companion bonus")
for _, c in Creatures.list do
	local _, amt = BoostRules.companionBonusOf({ id = c.id })
	check(amt >= 0.01 - 1e-9 and amt <= 0.03 + 1e-9, c.id .. " companion bonus within 1..3 %")
end
-- stage does not change the companion bonus
local _, st4 = BoostRules.companionBonusOf({ id = common.id, stage = 4 })
check(near(st4, 0.01), "companion bonus ignores stage")

-- totalsWith: aquarium + companion, then capped
local mix = { p = { id = incomeId, stage = 1 }, q = { id = common.id, stage = 1 } }
local tw = BoostRules.totalsWith(mix, { "p" }, 10, { "q" }, 1)
check(near(tw.income, incomeAmt + 0.01), "companion adds onto the aquarium income")
check(near(BoostRules.totalsWith(mix, { "p" }, 10, nil, 1).income, incomeAmt), "no companion = aquarium only")
local same = BoostRules.totalsWith(mix, { "q" }, 10, { "q" }, 1)
check(near(same.income, common.boost.amount + 0.01), "the same creature may be placed and a companion")
local tw0 = BoostRules.totalsWith(mix, {}, 10, { "q", "p" }, 1)
check(near(tw0.income, 0.01), "companions trimmed to the companion slots")
-- full aquarium already at the cap: a companion never pushes past it
many.cmp = { id = common.id, stage = 1 }
local capped = BoostRules.totalsWith(many, placed, 200, { "cmp" }, 3)
check(near(capped.income, Boosts.stats.income.cap), "companion + full aquarium stays at the income cap")
check(BoostRules.totalsWith(many, placed, 200, { "cmp" }, 3).income <= Boosts.stats.income.cap, "never above cap")
local batt = { b1 = { id = protOne.id, stage = 4 } }
local bp: { string } = {}
for i = 1, 30 do
	batt["b" .. i] = { id = protOne.id, stage = 4 }
	table.insert(bp, "b" .. i)
end
batt.c1 = { id = protOne.id, stage = 1 }
check(
	BoostRules.totalsWith(batt, bp, 30, { "c1" }, 3).batteryOnCatch <= Boosts.stats.batteryOnCatch.cap + 1e-9,
	"battery cap holds with a companion"
)
-- totalsWith with no companions equals totals
local a, b = BoostRules.totals(creatures, { "a", "b" }, 10), BoostRules.totalsWith(creatures, { "a", "b" }, 10, {}, 1)
check(near(a.income, b.income), "totalsWith without companions = totals")

-- companion slots: 1, +1 with the Chapter 1 book complete, + extra, max 3
check(BoostRules.companionSlots({}) == 1, "start with 1 slot")
check(BoostRules.companionSlots(nil) == 1, "nil collection -> 1 slot")
local full: { [string]: any } = {}
for _, zone in Chapters.get(Companions.slots.collectionChapter).zones do
	for _, c in Creatures.byZone[zone.id] or {} do
		full[c.id] = { caught = 1, maxStage = 1, firstCaughtAt = 1 }
	end
end
check(BoostRules.companionSlots(full) == 2, "complete Chapter 1 book -> 2 slots")
local almost = table.clone(full)
almost[common.id] = nil
check(BoostRules.companionSlots(almost) == 1, "one missing -> still 1 slot")
check(BoostRules.companionSlots(full, 1) == 3, "gamepass -> 3 slots")
check(BoostRules.companionSlots(full, 5) == Companions.slots.max, "never above max")
check(BoostRules.companionSlots({}, 0 / 0) == 1, "NaN extra ignored")

-- Chapter 2 stats (#428): cap reached, junk input and 0 = unchanged
do
	local nan = 0 / 0
	local cases = {
		{ "researchTimeMult", "researchTime", 1, -1 },
		{ "ascentSpeedMult", "ascentSpeed", 1, 1 },
		{ "sunlightDrainMult", "sunlightRegen", 1, -1 },
		{ "creaturesPerZoneMult", "creaturesPerZone", 1, 1 },
	}
	for _, c in cases do
		local fn, stat, base, sign = c[1], c[2], c[3], c[4]
		local f = (BoostRules :: any)[fn]
		local cap = Boosts.stats[stat].cap
		check(Boosts.stats[stat].live ~= false, stat .. " is live")
		check(f({}) == base, fn .. ": 0 = unchanged")
		check(near(f({ [stat] = cap / 2 }), base + sign * cap / 2), fn .. ": half the cap")
		check(near(f({ [stat] = cap }), base + sign * cap), fn .. ": cap reached")
		check(near(f({ [stat] = cap * 10 }), base + sign * cap), fn .. ": never past the cap")
		check(f({ [stat] = nan }) == base, fn .. ": NaN = unchanged")
		check(f({ [stat] = -0.5 }) == base, fn .. ": negative = unchanged")
		check(f({ [stat] = math.huge }) == base + sign * cap, fn .. ": inf = cap")
		check(f({ [stat] = "x" :: any }) == base, fn .. ": junk type = unchanged")
	end
end

-- Stage 12 pass hooks
do
	local none: any = {}
	local cdBase = Balance.launch.cooldownSeconds
	check(near(BoostRules.luck(3, none), BoostRules.luck(3, none, nil, nil)), "luck: no extra = unchanged")
	check(near(BoostRules.luck(3, none, nil, 1), BoostRules.luck(3, none)), "luck: extra 1 = unchanged")
	check(near(BoostRules.luck(0, none, nil, 1.5), 1.5), "luck: extra 1.5 alone")
	check(near(BoostRules.luck(0, none, 1.2, 1.5), 1.8), "luck: potion x pass multiply")
	check(near(BoostRules.luck(0, none, nil, 100), Balance.luck.cap), "luck: extra clamped to the cap")
	for _, bad in { 0 / 0, -3, 0.5, 0 } do
		check(
			near(BoostRules.luck(2, none, nil, bad), BoostRules.luck(2, none)),
			"luck: junk extra ignored " .. tostring(bad)
		)
	end
	check(near(BoostRules.launchCooldown(none), cdBase), "cooldown: no pass unchanged")
	check(near(BoostRules.launchCooldown(none, 1), cdBase), "cooldown: pass mult 1 unchanged")
	check(near(BoostRules.launchCooldown(none, 0.5), cdBase * 0.5), "cooldown: pass halves it")
	local capBoosts: any = { launchCooldown = 0.5 }
	check(
		near(BoostRules.launchCooldown(capBoosts, 0.5), BoostRules.launchCooldown(capBoosts) * 0.5),
		"cooldown: after the boost"
	)
	check(near(BoostRules.launchCooldown(none, 0 / 0), cdBase), "cooldown: NaN mult ignored")
	check(near(BoostRules.launchCooldown(none, 3), cdBase), "cooldown: a pass never lengthens it")
	check(near(BoostRules.launchCooldown(none, 0.25), cdBase * 0.25), "cooldown: floor mult 0.25")
	check(near(BoostRules.launchCooldown(none, 0), cdBase * 0.25), "cooldown: 0 mult floors at 0.25")
	check(near(BoostRules.launchCooldown(none, 0.1), cdBase * 0.25), "cooldown: 0.1 mult floors at 0.25")
	-- companion slots
	check(BoostRules.companionSlots({}, nil) == 1, "slots: no extra = start")
	check(BoostRules.companionSlots({}, 1) == 2, "slots: +1")
	check(BoostRules.companionSlots({}, 2) == 3, "slots: +2")
	check(BoostRules.companionSlots({}, 50) == 3, "slots: max stays 3")
	check(BoostRules.companionSlots({}, -4) == 1, "slots: negative ignored")
	check(BoostRules.companionSlots({}, 0 / 0) == 1, "slots: NaN ignored")
end

-- companionSlotsOf: the PetSlot gamepass adds a slot (#681)
do
	local pet = { passes = { PetSlot = 1 } }
	check(BoostRules.companionSlotsOf({ collection = {} }) == 1, "slotsOf: no pass = 1")
	check(BoostRules.companionSlotsOf({ collection = {}, passes = pet.passes }) == 2, "slotsOf: pass -> 2")
	check(BoostRules.companionSlotsOf({ collection = full, passes = pet.passes }) == 3, "slotsOf: book + pass -> 3")
	check(BoostRules.companionSlotsOf({ collection = full }) == 2, "slotsOf: book only -> 2")
	check(
		BoostRules.companionSlotsOf({ collection = {}, passes = { PetSlot = "x" } }) == 1,
		"slotsOf: string pass value doesn't count"
	)
	check(BoostRules.companionSlotsOf({}) == 1, "slotsOf: empty data = 1")
	check(
		BoostRules.companionSlotsOf({ collection = full, passes = { PetSlot = 1, Other = 1 } }) <= Companions.slots.max,
		"slotsOf: never above max"
	)
end

if failures > 0 then
	print(("BoostRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("BoostRules: %d passed"):format(passed))
