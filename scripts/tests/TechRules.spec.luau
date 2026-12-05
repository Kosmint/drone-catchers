--!strict
-- Unit tests for Shared/TechRules (Stage 9 #337, run with lune).
-- Run from the repo root:  lune run scripts/tests/TechRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local TechRules = mock.require(mock.Shared.TechRules)
local Tech = mock.require(mock.Shared.Config.Tech)
local Chapters = mock.require(mock.Shared.Config.Chapters)
local Upgrades = mock.require(mock.Shared.Config.Upgrades)
local CollectionRules = mock.require(mock.Shared.CollectionRules)
local Stats = mock.require(mock.Shared.Stats)
local Rocket = mock.require(mock.Shared.Config.Rocket)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local OB = Tech.byId.OrbitalBooster
local ENGINE_MAX = Upgrades.rocket.engine.maxLevel

-- config: every tech opens a real chapter whose `tech` matches, and its prerequisite exists
for _, t in Tech.list do
	local ch = Chapters.list[t.chapter]
	check(ch ~= nil and ch.tech == t.id, t.id .. ": opens a chapter with the same tech id")
	check(t.requires == Tech.starter or Tech.byId[t.requires] ~= nil, t.id .. ": prerequisite exists")
	check(Chapters.list[t.collectionChapter] ~= nil, t.id .. ": collection chapter exists")
	check(t.cost > 0 and t.cost == math.floor(t.cost), t.id .. ": whole positive cost")
	check(t.collectionPct > 0 and t.collectionPct <= 1, t.id .. ": collection % in (0, 1]")
end
check(OB ~= nil and OB.chapter == 2 and OB.requires == "Chemical", "Orbital Booster opens Chapter 2")
check(OB.collectionPct == 0.6, "Orbital Booster needs 60 % of Chapter 1")
check(Tech.cinematic.seconds > 0 and Tech.cinematic.swapAt < Tech.cinematic.seconds, "cinematic timing")

-- Chapter 1 creature ids that count for the book, sorted the way the Collection Book shows them
-- (a Secret has a card but never counts toward completion, #602)
local ch1: { string } = {}
for _, z in CollectionRules.chapterSummary(1, {}).zones do
	for _, c in z.creatures do
		if c.rarity ~= "Secret" then
			table.insert(ch1, c.id)
		end
	end
end
local TOTAL = #ch1
check(TOTAL > 0, "Chapter 1 has creatures")

local function collectionOf(n: number): { [string]: any }
	local out = {}
	for i = 1, n do
		out[ch1[i]] = { caught = 1, maxStage = 1, firstCaughtAt = 1 }
	end
	return out
end

local function save(opts: { engine: number?, coins: number?, caught: number?, tech: string? }): any
	return {
		coins = opts.coins or OB.cost,
		rocket = { engine = opts.engine or ENGINE_MAX, fuel = 1, tech = opts.tech or "Chemical" },
		collection = collectionOf(opts.caught or TOTAL),
	}
end

-- needFor: exact edges, no float error
check(TechRules.needFor(10, 0.6) == 6, "60 % of 10 = 6")
check(TechRules.needFor(5, 0.6) == 3, "60 % of 5 = 3 (5 * 0.6 = 3.0000000000000004)")
check(TechRules.needFor(15, 0.6) == 9, "60 % of 15 = 9 (15 * 0.6 = 9.000000000000002)")
check(TechRules.needFor(18, 0.6) == 11, "60 % of 18 = 10.8 -> 11")
check(TechRules.needFor(0, 0.6) == 0, "empty chapter needs 0")
for total = 1, 60 do
	local need = TechRules.needFor(total, 0.6)
	check(
		need / total >= 0.6 - 1e-12 and (need - 1) / total < 0.6,
		"needFor is the smallest count >= 60 % of " .. total
	)
end

local NEED = TechRules.needFor(TOTAL, OB.collectionPct)

-- everything met -> ok
local q = TechRules.quote(save({}), "OrbitalBooster")
check(q.ok == true and q.reason == nil, "all met -> ok")
check(q.cost == OB.cost, "cost = Config/Tech cost")
check(q.missing.engine == 0 and q.missing.coins == 0 and q.missing.collection == 0, "nothing missing")
check(q.total == TOTAL and q.caught == TOTAL and q.need == NEED, "collection numbers")

-- the exact 60 % edge
q = TechRules.quote(save({ caught = NEED }), "OrbitalBooster")
check(q.ok == true, "exactly the needed count is enough")
check(q.caught / q.total >= 0.6, "the needed count is at least 60 %")
q = TechRules.quote(save({ caught = NEED - 1 }), "OrbitalBooster")
check(q.ok == false and q.reason == "collection", "one short of 60 % -> collection")
check(q.missing.collection == 1, "missing.collection = 1")
check((NEED - 1) / TOTAL < 0.6, "one short is below 60 %")

-- engine
q = TechRules.quote(save({ engine = ENGINE_MAX - 1 }), "OrbitalBooster")
check(q.ok == false and q.reason == "engine" and q.missing.engine == 1, "engine one short")
q = TechRules.quote(save({ engine = 1 }), "OrbitalBooster")
check(q.reason == "engine" and q.missing.engine == ENGINE_MAX - 1, "engine 1")

-- coins
q = TechRules.quote(save({ coins = OB.cost - 1 }), "OrbitalBooster")
check(q.ok == false and q.reason == "coins" and q.missing.coins == 1, "one coin short")
q = TechRules.quote(save({ coins = OB.cost + 500 }), "OrbitalBooster")
check(q.ok == true and q.missing.coins == 0, "more coins than needed is fine")

-- all three missing: reason = engine first, every piece listed
q = TechRules.quote(save({ engine = 3, coins = 100, caught = 0 }), "OrbitalBooster")
check(q.ok == false and q.reason == "engine", "engine is reported first")
check(q.missing.engine == ENGINE_MAX - 3, "all missing: engine")
check(q.missing.coins == OB.cost - 100, "all missing: coins")
check(q.missing.collection == NEED, "all missing: collection")
q = TechRules.quote(save({ coins = 0, caught = 0 }), "OrbitalBooster")
check(q.reason == "collection" and q.missing.coins == OB.cost, "collection before coins")

-- owned / order / unknown
q = TechRules.quote(save({ tech = "OrbitalBooster" }), "OrbitalBooster")
check(q.ok == false and q.reason == "owned", "already owned")
check(Stats.maxChapter(save({ tech = "OrbitalBooster" })) == 2, "owning it opens Chapter 2")
q = TechRules.quote(save({ tech = "SomethingOdd" }), "OrbitalBooster")
check(q.ok == false and q.reason == "order", "an unknown current tech is not Chemical")
q = TechRules.quote(save({}), "WarpDrive")
check(q.ok == false and q.reason == "unknown", "unknown tech id")
q = TechRules.quote(save({}), "Chemical")
check(q.ok == false and q.reason == "unknown", "the starter tech is not for sale")

-- bad / partial data never errors and never says ok
local bad: { any } = {
	{},
	{ coins = 0 / 0, rocket = { engine = 0 / 0 } },
	{ coins = math.huge, rocket = { engine = math.huge, tech = "Chemical" }, collection = collectionOf(TOTAL) },
	{ coins = OB.cost, rocket = "x", collection = "y" },
	{ coins = -5, rocket = { engine = -3 }, collection = { [ch1[1]] = { caught = 0 / 0 } } },
}
for i, d in bad do
	local ok, res = pcall(TechRules.quote, d, "OrbitalBooster")
	check(ok, "bad data " .. i .. " does not error")
	if ok then
		check(res.ok == false, "bad data " .. i .. " is not ok")
	end
end
local okNil, resNil = pcall(TechRules.quote, nil, "OrbitalBooster")
check(okNil and resNil.ok == false and resNil.reason == "engine", "nil data -> engine missing")

-- nextTech
check(TechRules.nextTech(save({})) == OB, "Chemical -> Orbital Booster next")
check(TechRules.nextTech({}) == OB, "no rocket -> starter -> Orbital Booster")
check(TechRules.nextTech(save({ tech = "OrbitalBooster" })) == nil, "nothing after Orbital Booster yet")

-- install: tech set, engine back to Lv 1; Chapter 1 stays at full altitude, Chapter 2 starts low
do
	local Balance = mock.require(mock.Shared.Config.Balance)
	local r1, r2 = Balance.rocket.altitude[1], Balance.rocket.altitude[2]
	local d = save({})
	check(Stats.maxAltitude(d, 1) == r1.max, "before install: Chapter 1 at max altitude")
	TechRules.install(d, "OrbitalBooster")
	check(d.rocket.tech == "OrbitalBooster" and d.rocket.engine == 1, "install sets the tech and engine 1")
	check(d.rocket.fuel == 1, "install keeps the other rocket fields")
	check(Stats.maxChapter(d) == 2, "after install: max chapter 2")
	check(Stats.maxAltitude(d, 1) == r1.max, "after install: Chapter 1 keeps full max altitude")
	check(Stats.maxAltitude(d, 2) == r2.min, "after install: Chapter 2 starts at min altitude")
	d.rocket.engine = ENGINE_MAX
	check(Stats.maxAltitude(d, 2) == r2.max, "after install: Chapter 2 engine max = r2.max")
	check(TechRules.quote(d, "OrbitalBooster").reason == "owned", "after install: owned")
	local empty: any = {}
	TechRules.install(empty, "OrbitalBooster")
	check(empty.rocket.tech == "OrbitalBooster" and empty.rocket.engine == 1, "install creates a missing rocket")
	check(pcall(TechRules.install, nil, "OrbitalBooster"), "install(nil) does not error")
end

-- rocket tiers: a tech's own tier (T3) beats the engine level; no tech = engine tiers only
check(Rocket.tierFor(1, "OrbitalBooster").id == "T3", "Orbital Booster, engine 1 = T3")
check(Rocket.tierFor(30, "OrbitalBooster").id == "T3", "Orbital Booster, engine 30 = T3")
check(Rocket.tierFor(30, "Chemical").id == "T2", "Chemical, engine 30 = T2")
check(Rocket.tierFor(30).id == "T2", "no tech, engine 30 = T2 (never T3)")
check(Rocket.tierFor(1, "Chemical").id == "T1", "Chemical, engine 1 = T1")
check(Rocket.tierFor(30, "NoSuchTech").id == "T2", "unknown tech falls back to the engine tier")
for _, t in Tech.list do
	local hasTier = false
	for _, r in Rocket.tiers do
		hasTier = hasTier or (r.fromTech == t.id and r.model == t.rocketModel)
	end
	check(hasTier, t.id .. " has a Rocket tier with its rocketModel")
end

print(string.format("TechRules.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
