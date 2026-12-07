--!strict
-- Unit tests for Shared/EconomyRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/EconomyRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local EconomyRules = mock.require(mock.Shared.EconomyRules)
local Evolution = mock.require(mock.Shared.Config.Evolution)
local Market = mock.require(mock.Shared.Config.Market)
local Balance = mock.require(mock.Shared.Config.Balance)
local Stats = mock.require(mock.Shared.Stats)
local Upgrades = mock.require(mock.Shared.Config.Upgrades)
local Creatures = mock.require(mock.Shared.Config.Creatures)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- rotation slots
local R = Market.rotationSeconds
check(EconomyRules.slotAt(0) == 0 and EconomyRules.slotAt(R - 1) == 0, "first slot")
check(EconomyRules.slotAt(R) == 1, "next slot at the rotation boundary")
check(EconomyRules.slotEndsAt(4) == 5 * R, "slot end = next boundary")

-- the board: deterministic, distinct entries, bonuses on the step grid
local kinds = { creature = 0, rarity = 0, modifier = 0 }
for slot = 1, 300 do
	local a = EconomyRules.demandBoard(slot)
	local b = EconomyRules.demandBoard(slot)
	check(#a == Market.slots, "board has Market.slots entries")
	local seen = {}
	for i, e in a do
		check(e.kind == b[i].kind and e.key == b[i].key and e.bonus == b[i].bonus, "same board for the same slot")
		local tag = e.kind .. ":" .. e.key
		check(not seen[tag], "entries are distinct")
		seen[tag] = true
		check(e.bonus >= Market.bonus.min - 1e-9 and e.bonus <= Market.bonus.max + 1e-9, "bonus in range")
		local steps = (e.bonus - Market.bonus.min) / Market.bonus.step
		check(math.abs(steps - math.floor(steps + 0.5)) < 1e-9, "bonus on the step grid")
		kinds[e.kind] += 1
	end
end
check(kinds.creature > 0 and kinds.rarity > 0 and kinds.modifier > 0, "all three kinds appear")
local differ = false
local b1, b2 = EconomyRules.demandBoard(10), EconomyRules.demandBoard(11)
for i = 1, #b1 do
	if b1[i].key ~= b2[i].key or b1[i].bonus ~= b2[i].bonus then
		differ = true
	end
end
check(differ, "the board changes between slots")

-- demand bonus: biggest match, no stacking
local puff = { id = "CloudPuff", stage = 1, modifiers = { "Glossy" }, size = "Normal" }
local board = {
	{ kind = "creature", key = "CloudPuff", bonus = 0.5 },
	{ kind = "rarity", key = "Common", bonus = 1.0 },
	{ kind = "modifier", key = "Glossy", bonus = 0.75 },
}
check(EconomyRules.demandBonus(puff, board) == 1.0, "biggest matching bonus")
check(EconomyRules.demandBonus({ id = "CloudPuff" }, { board[3] }) == 0, "no modifiers -> no modifier match")
check(EconomyRules.demandBonus({ id = "Nope" }, board) == 0, "unknown creature -> 0")

-- sell price
local base = Stats.creatureValue("CloudPuff", { "Glossy" }, "Normal", 1)
check(EconomyRules.sellPrice(puff, {}) == base, "no board = plain value")
check(EconomyRules.sellPrice(puff, board) == math.floor(base * 2 + 0.5), "x(1 + bonus)")
check(EconomyRules.sellPrice(puff, board, 1.1) == math.floor(base * 2 * 1.1 + 0.5), "sell multiplier")
check(EconomyRules.sellPrice({ id = "Nope" }, board) == 0, "unknown creature sells for 0")

-- income (and stage income multipliers from Config/Evolution: x1, x2.5, x6)
local E = Balance.economy
local owned = { a = puff, b = puff }
local one = base / E.incomeDivisor
check(math.abs(EconomyRules.incomePerSecond(owned) - 2 * one) < 1e-9, "income = value / divisor")
check(math.abs(EconomyRules.incomePerSecond(owned, { "a" }) - (one * E.boostSlotIncomeMult + one)) < 1e-9, "habitat x2")
check(EconomyRules.incomePerSecond({}) == 0, "no creatures, no income")
local puffS2 = { id = "CloudPuff", stage = 2, modifiers = { "Glossy" }, size = "Normal" }
local puffS3 = { id = "CloudPuff", stage = 3, modifiers = { "Glossy" }, size = "Normal" }
check(math.abs(EconomyRules.stageIncomeMult(1) - Evolution.incomeMult[1]) < 1e-9, "stage 1 income mult")
check(math.abs(EconomyRules.stageIncomeMult(2) - Evolution.incomeMult[2]) < 1e-9, "stage 2 income mult (x2.5)")
check(math.abs(EconomyRules.stageIncomeMult(3) - Evolution.incomeMult[3]) < 1e-9, "stage 3 income mult (x6)")
check(math.abs(EconomyRules.stageIncomeMult(0 / 0) - 1) < 1e-9, "NaN stage falls back to x1")
check(
	math.abs(EconomyRules.creatureIncomePerSecond(puffS2, false) - one * Evolution.incomeMult[2]) < 1e-9,
	"stage 2 income = stage 1 x 2.5 (no double-multiply)"
)
check(
	math.abs(EconomyRules.creatureIncomePerSecond(puffS3, true) - one * Evolution.incomeMult[3] * E.boostSlotIncomeMult)
		< 1e-9,
	"stage 3 habitat income = stage 1 x 6 x 2"
)
check(
	math.abs(EconomyRules.incomePerSecond({ s2 = puffS2, s3 = puffS3 }, { "s3" }) - (one * 2.5 + one * 6 * 2)) < 1e-9,
	"incomePerSecond sums staged + habitat creatures"
)

-- offline
check(EconomyRules.offlineEarnings(100, 2) == math.floor(100 * 2 * E.offlineRate), "offline = t x ips x rate")
check(EconomyRules.offlineEarnings(1e9, 1) == math.floor(E.offlineCapSeconds * E.offlineRate), "offline capped")
check(EconomyRules.offlineEarnings(-5, 1) == 0 and EconomyRules.offlineEarnings(0 / 0, 1) == 0, "bad time -> 0")
check(EconomyRules.offlineEarnings(100, 0) == 0, "no income -> 0")

-- upgrade quotes
local data = {
	coins = 1000,
	drone = { battery = 1 },
	rocket = { engine = 1, heatShield = 0 },
	upgrades = { storage = 0 },
}
local q = EconomyRules.quote(data, "drone", "battery")
check(q.ok and q.level == 1 and q.cost == Upgrades.cost(Upgrades.drone.battery, 1), "battery 1 -> 2 quote")
local hs = EconomyRules.quote(data, "rocket", "heatShield")
check(hs.level == 0 and hs.cost == Upgrades.cost(Upgrades.rocket.heatShield, 1), "0 -> 1 costs the base price")
local hs2 = EconomyRules.quote({ coins = 1e9, rocket = { heatShield = 1 } }, "rocket", "heatShield")
check(hs2.cost == Upgrades.cost(Upgrades.rocket.heatShield, 2), "0-start: 1 -> 2 is one growth step up")
local st = EconomyRules.quote({ coins = 1e9, upgrades = { storage = 0 } }, "base", "storage")
local st2 = EconomyRules.quote({ coins = 1e9, upgrades = { storage = 1 } }, "base", "storage")
check(st.cost == Upgrades.base.storage.baseCost and st2.cost > st.cost, "storage 0->1 base price, 1->2 more")
check(
	EconomyRules.startLevel("drone", "battery") == 1 and EconomyRules.startLevel("base", "storage") == 0,
	"start levels"
)
check(EconomyRules.quote(data, "drone", "nope").reason == "unknown", "unknown upgrade")
check(EconomyRules.quote(data, "weird", "battery").reason == "unknown", "unknown category")
check(EconomyRules.quote({ coins = 0, drone = { battery = 1 } }, "drone", "battery").reason == "coins", "too poor")
local maxed = { coins = 1e12, drone = { battery = Upgrades.drone.battery.maxLevel } }
check(EconomyRules.quote(maxed, "drone", "battery").reason == "max", "max level")
check(EconomyRules.levelOf(data, "base", "storage") == 0, "base levels live in data.upgrades")

-- upgradeTotal (#376): the engine re-buy shown in the Propulsion Tech confirm
local engineMax = Upgrades.rocket.engine.maxLevel
local engineTotal = EconomyRules.upgradeTotal("rocket", "engine", 1, engineMax)
check(engineTotal == 98391, "engine 1 -> 30 costs 98,391 (got " .. tostring(engineTotal) .. ")")
local stepSum = 0
for l = 1, engineMax - 1 do
	stepSum += EconomyRules.quote({ coins = 1e12, rocket = { engine = l } }, "rocket", "engine").cost
end
check(engineTotal == stepSum, "upgradeTotal = the sum of the quotes paid level by level")
check(EconomyRules.upgradeTotal("rocket", "engine", 5, 5) == 0, "from = to -> 0")
check(EconomyRules.upgradeTotal("rocket", "engine", 10, 5) == 0, "from > to -> 0")
check(
	EconomyRules.upgradeTotal("rocket", "engine", 1, 2) == Upgrades.cost(Upgrades.rocket.engine, 1),
	"one step = one quote"
)
check(EconomyRules.upgradeTotal("rocket", "engine", 1, 999) == engineTotal, "toLevel clamped to maxLevel")
check(
	EconomyRules.upgradeTotal("base", "storage", 0, 2)
		== Upgrades.base.storage.baseCost
			+ EconomyRules.quote({ coins = 1e12, upgrades = { storage = 1 } }, "base", "storage").cost,
	"0-start upgrades priced like quote"
)
check(EconomyRules.upgradeTotal("rocket", "nope", 1, 30) == 0, "unknown id -> 0")
check(EconomyRules.upgradeTotal("weird", "engine", 1, 30) == 0, "unknown category -> 0")
check(EconomyRules.upgradeTotal("rocket", "engine", 0 / 0, 30) == 0, "NaN -> 0")
check(EconomyRules.upgradeTotal("rocket", "engine", -math.huge, 30) == 0, "-inf -> 0")
check(EconomyRules.upgradeTotal("rocket", "engine", nil :: any, 30) == 0, "nil -> 0")
check(EconomyRules.upgradeTotal("rocket", "engine", 1, "30" :: any) == 0, "string -> 0")

-- engine price scales with the tech (#400; growth 1.2 and x350 since the 2026-12-04 balance decision)
local ob = { coins = 1e12, rocket = { tech = "OrbitalBooster", engine = 1 } }
check(
	EconomyRules.quote({ coins = 1e12, rocket = { tech = "Chemical", engine = 1 } }, "rocket", "engine").cost == 100,
	"Chemical Lv 1 = 100"
)
check(
	EconomyRules.quote({ coins = 1e12, rocket = { engine = 1 } }, "rocket", "engine").cost == 100,
	"no tech = Chemical price"
)
check(EconomyRules.quote(ob, "rocket", "engine").cost == 35000, "OrbitalBooster Lv 1 = 35,000")
check(
	EconomyRules.upgradeTotal("rocket", "engine", 1, engineMax, "OrbitalBooster") == 34436850,
	"OrbitalBooster total 34,436,850"
)
check(EconomyRules.upgradeTotal("rocket", "engine", 1, engineMax, "Chemical") == 98391, "Chemical total unchanged")
local obSum = 0
for l = 1, engineMax - 1 do
	obSum += EconomyRules.quote({ coins = 1e12, rocket = { tech = "OrbitalBooster", engine = l } }, "rocket", "engine").cost
end
check(obSum == 34436850, "OrbitalBooster quotes sum to the confirm total")
check(
	EconomyRules.quote({ coins = 1e12, rocket = { tech = "OrbitalBooster" } }, "rocket", "fuel").cost
		== EconomyRules.quote({ coins = 1e12, rocket = {} }, "rocket", "fuel").cost,
	"other upgrades do not scale"
)

-- bulk plan (#400)
local p10 = EconomyRules.bulkPlan({ coins = 1e12, rocket = { engine = 1 } }, "rocket", "engine", 10)
check(p10.levels == 10 and p10.level == 11 and p10.reason == nil, "x10 buys 10 levels")
check(p10.spent == EconomyRules.upgradeTotal("rocket", "engine", 1, 11), "x10 = sum of the single steps")
local pMax = EconomyRules.bulkPlan({ coins = 1e12, rocket = { engine = 1 } }, "rocket", "engine", math.huge)
check(pMax.levels == engineMax - 1 and pMax.level == engineMax and pMax.spent == 98391, "Max stops at the cap")
check(pMax.reason == "max", "Max reports max")
local poor = EconomyRules.bulkPlan({ coins = 1000, rocket = { engine = 1 } }, "rocket", "engine", math.huge)
check(poor.spent <= 1000 and poor.reason == "coins", "Max stops at the coins")
check(
	EconomyRules.quote({ coins = 1000 - poor.spent, rocket = { engine = poor.level } }, "rocket", "engine").ok == false,
	"the next level is not affordable after Max"
)
local pobMax = EconomyRules.bulkPlan(ob, "rocket", "engine", math.huge)
check(pobMax.spent == 34436850, "Max with OrbitalBooster pays the scaled total")
check(
	EconomyRules.bulkPlan({ coins = 5, rocket = { engine = 1 } }, "rocket", "engine", 10).levels == 0,
	"no coins -> 0 levels"
)
check(EconomyRules.bulkPlan(ob, "rocket", "engine", 0 / 0).reason == "bad", "NaN count is bad")

-- storage
check(EconomyRules.storageCap(data) == Upgrades.base.storage.value(0), "storage cap at level 0")
check(EconomyRules.storageCap({ upgrades = { storage = 30 } }) == 500, "storage cap at max = 500")
check(EconomyRules.creatureCount(owned) == 2 and EconomyRules.creatureCount({}) == 0, "count")

-- overall boost cap (#288)
do
	local cap = Balance.economy.maxBoostMult
	check(cap == 4, "maxBoostMult is 4")
	check(
		EconomyRules.capBoost(2) == 2 and EconomyRules.capBoost(9) == cap and EconomyRules.capBoost(0 / 0) == 1,
		"capBoost"
	)
	local cid = Creatures.list[1].id
	local mine = { id = cid, stage = 1 }
	local none: { any } = {}
	local basePrice = EconomyRules.sellPrice(mine, none, 1)
	check(
		EconomyRules.sellPrice(mine, none, 10) == EconomyRules.sellPrice(mine, none, cap),
		"sellMult above the cap is cut"
	)
	check(EconomyRules.sellPrice(mine, none, cap) == math.floor(basePrice * cap + 0.5), "x4 is paid in full")
	-- every factor at its max (aquarium 1.5 x research x coin potion) still tops out at x4
	check(
		EconomyRules.sellPrice(mine, none, 1.5 * 2 * 2) == EconomyRules.sellPrice(mine, none, cap),
		"factors at max capped"
	)
	-- High Demand comes on top of the cap
	local demandOne = { { kind = "creature", key = cid, bonus = 0.5 } }
	local boosted = EconomyRules.sellPrice(mine, demandOne, 50)
	check(boosted == math.floor(basePrice * cap * 1.5 + 0.5), "demand bonus on top of the capped mult")
end

-- config sanity
check(#Creatures.list > 0 and Market.slots >= 1 and Market.maxPerSale >= 1, "market config")

-- Stage 12 pass hooks
do
	local plain: any = { upgrades = {}, base = { expansions = {} } }
	local baseCap = EconomyRules.storageCap(plain)
	plain.passes = {}
	check(EconomyRules.storageCap(plain) == baseCap, "storage: no pass unchanged")
	plain.passes = { BiggerStorage = 1 }
	check(EconomyRules.storageCap(plain) == baseCap + 100, "storage: pass +100")
	plain.passes = { BiggerStorage = 1, DoubleCoins = 1, LuckyDrone = 1 }
	check(EconomyRules.storageCap(plain) == baseCap + 100, "storage: other passes add nothing")
	plain.passes = { BiggerStorage = "x" }
	check(EconomyRules.storageCap(plain) == baseCap, "storage: junk value ignored")

	-- coins: after the cap
	local cap = Balance.economy.maxBoostMult
	check(EconomyRules.withCoinPass(2, { passes = {} }) == 2, "coins: no pass unchanged")
	check(EconomyRules.withCoinPass(2, {}) == 2, "coins: no passes field unchanged")
	check(EconomyRules.withCoinPass(2, { passes = { DoubleCoins = 1 } }) == 4, "coins: 2x pass doubles")
	check(
		EconomyRules.withCoinPass(100, { passes = { DoubleCoins = 1 } }) == cap * 2,
		"coins: pass applies ABOVE the cap"
	)
	check(EconomyRules.withCoinPass(100, { passes = {} }) == cap, "coins: capped without pass")
	check(math.abs(EconomyRules.withCoinPass(2, { passes = { VIP = 1 } }) - 2.2) < 1e-9, "coins: VIP alone +10%")
	check(
		math.abs(EconomyRules.withCoinPass(100, { passes = { DoubleCoins = 1, VIP = 1 } }) - cap * 2.1) < 1e-9,
		"coins: Double + VIP combine additively"
	)
	check(EconomyRules.withCoinPass(0 / 0, { passes = { DoubleCoins = 1 } }) == 2, "coins: NaN raw -> 1 x pass")

	-- sellPrice
	local sold = { id = Creatures.list[1].id }
	local noBoard = {}
	local p1 = EconomyRules.sellPrice(sold, noBoard, 1)
	check(EconomyRules.sellPrice(sold, noBoard, 1, nil) == p1, "sell: no pass arg unchanged")
	check(EconomyRules.sellPrice(sold, noBoard, 1, 1) == p1, "sell: pass 1 unchanged")
	local p2 = EconomyRules.sellPrice(sold, noBoard, 1, 2)
	check(math.abs(p2 - p1 * 2) <= 1, "sell: 2x pass doubles")
	local capped = EconomyRules.sellPrice(sold, noBoard, 100)
	local cappedPass = EconomyRules.sellPrice(sold, noBoard, 100, 2)
	check(math.abs(cappedPass - capped * 2) <= 1, "sell: pass above the cap")
	check(EconomyRules.sellPrice(sold, noBoard, 1, 0 / 0) == p1, "sell: NaN pass ignored")
	check(EconomyRules.sellPrice(sold, noBoard, 1, 0.1) == p1, "sell: a pass never lowers the price")
end

if failures > 0 then
	print(("EconomyRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("EconomyRules: %d passed"):format(passed))
