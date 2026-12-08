--!strict
-- Unit tests for Config/Brewery + Shared/BreweryRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/BreweryRules.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Brewery = mock.require(Shared.Config.Brewery)
local Potions = mock.require(Shared.Config.Potions)
local Creatures = mock.require(Shared.Config.Creatures)
local Rarities = mock.require(Shared.Config.Rarities)
local StationRules = mock.require(Shared.StationRules)
local BreweryRules = mock.require(Shared.BreweryRules)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local NOW = 10000
local function profile(coins: number, essence: number, job: any?, unlocked: boolean?): any
	return {
		coins = coins,
		essence = essence,
		brewery = { job = job or false },
		stats = { bestAltitude = if unlocked == false then 0 else StationRules.edgeOfSpaceKm },
	}
end

-- config: recipes are for available potions only, no Evolution / Research potion
for _, r in Brewery.recipes do
	local def = Potions.byId[r.potionId]
	check(def ~= nil and def.available, r.potionId .. " is an available potion")
	check(r.coins > 0 and r.essence > 0 and r.seconds > 0, r.potionId .. " has positive cost and time")
end
check(
	Brewery.byId.Evolution == nil and Brewery.byId.Research == nil,
	"no recipe yet for the one-shot potions (recipes: a later Issue)"
)
check(#Brewery.recipes == 7, "seven recipes")
for _, d in Potions.list do
	if d.available and not d.once then
		check(Brewery.byId[d.id] ~= nil, d.id .. " has a recipe")
	end
end

-- essence per rarity
check(BreweryRules.essenceFor("Common") == 1, "Common gives 1")
check(BreweryRules.essenceFor("Uncommon") == 3, "Uncommon gives 3")
check(BreweryRules.essenceFor("Rare") == 10, "Rare gives 10")
check(BreweryRules.essenceFor("Epic") == 30, "Epic gives 30")
check(BreweryRules.essenceFor("Legendary") == 100, "Legendary gives 100")
check(BreweryRules.essenceFor("Mythic") == 300, "Mythic gives 300")
check(BreweryRules.essenceFor("Nonsense") == 0, "unknown rarity gives 0")
for id in Brewery.essencePerRarity do
	check(Rarities.byId[id] ~= nil, id .. " is a real rarity")
end
local c = Creatures.list[1]
check(BreweryRules.essenceForCreature(c.id) == BreweryRules.essenceFor(c.rarity), "creature essence = its rarity's")
check(BreweryRules.essenceForCreature("NoSuchCreature") == 0, "unknown creature gives 0")

-- validateStart: every refusal and the happy path
local luck = Brewery.byId.Luck1
local ok = BreweryRules.validateStart(profile(luck.coins, luck.essence), "Luck1", NOW)
check(ok.ok and ok.recipe == luck, "enough coins and essence starts")
check(BreweryRules.validateStart(profile(1e9, 1e9), "Nope", NOW).reason == "unknown", "unknown potion")
check(
	BreweryRules.validateStart(profile(1e9, 1e9), "Evolution", NOW).reason == "unknown",
	"unavailable potion has no recipe"
)
check(BreweryRules.validateStart(profile(1e9, 1e9, nil, false), "Luck1", NOW).reason == "locked", "locked station")
check(BreweryRules.validateStart(profile(luck.coins - 1, 1e9), "Luck1", NOW).reason == "coins", "one coin short")
check(BreweryRules.validateStart(profile(1e9, luck.essence - 1), "Luck1", NOW).reason == "essence", "one essence short")
local running = { potionId = "Speed", startedAt = NOW - 10, endsAt = NOW + 100 }
check(BreweryRules.validateStart(profile(1e9, 1e9, running), "Luck1", NOW).reason == "busy", "a running job blocks")
local done = { potionId = "Speed", startedAt = NOW - 1000, endsAt = NOW - 1 }
check(BreweryRules.validateStart(profile(1e9, 1e9, done), "Luck1", NOW).reason == "busy", "an unclaimed job blocks")
check(BreweryRules.validateStart(nil, "Luck1", NOW).ok == false, "no data never starts")
check(BreweryRules.validateStart(profile(1e9, 1e9), "Luck1", NOW).ok, "rich player starts")

-- timers
check(BreweryRules.remaining(profile(0, 0, running), NOW) == 100, "remaining counts down")
check(BreweryRules.remaining(profile(0, 0, done), NOW) == 0, "remaining never negative")
check(BreweryRules.remaining(profile(0, 0), NOW) == 0, "no job = 0 remaining")
check(not BreweryRules.isFinished(profile(0, 0, running), NOW), "running is not finished")
check(BreweryRules.isFinished(profile(0, 0, done), NOW), "past endsAt is finished")
check(BreweryRules.isFinished(profile(0, 0, running), NOW + 100), "finished exactly at endsAt")
check(not BreweryRules.isFinished(profile(0, 0), NOW), "no job is not finished")

-- reconcile: junk jobs and essence
local function junk(job: any, essence: any): any
	return { essence = essence, brewery = { job = job } }
end
local d = junk({ potionId = "Nope", endsAt = NOW }, 5)
check(BreweryRules.reconcile(d) and d.brewery.job == false, "unknown potion job dropped")
d = junk("junk", 5)
check(BreweryRules.reconcile(d) and d.brewery.job == false, "string job dropped")
d = junk({ potionId = "Luck1", endsAt = "soon" }, 5)
check(BreweryRules.reconcile(d) and d.brewery.job == false, "job with bad endsAt dropped")
d = junk({ potionId = "Luck1", startedAt = 1, endsAt = 2 }, 5)
check(not BreweryRules.reconcile(d) and d.brewery.job ~= false, "a valid job is kept")
d = junk(false, -3)
check(BreweryRules.reconcile(d) and d.essence == 0, "negative essence reset")
d = junk(false, 0 / 0)
check(BreweryRules.reconcile(d) and d.essence == 0, "NaN essence reset")
d = junk(false, 2.7)
check(BreweryRules.reconcile(d) and d.essence == 2, "fractional essence floored")
d = { brewery = 7 }
check(BreweryRules.reconcile(d) and d.brewery.job == false and d.essence == 0, "missing fields filled")
d = {}
check(BreweryRules.reconcile(d) and d.brewery.job == false, "empty profile repaired")

do
	local cs = { a = { id = c.id }, b = { id = c.id }, junk = 5 }
	local per = BreweryRules.essenceForCreature(c.id)
	check(BreweryRules.fusionEssence(cs, { "a", "b" }) == math.floor(2 * per * Brewery.fusionShare), "fusion essence")
	check(BreweryRules.fusionEssence(cs, { "junk", "ghost" }) == 0, "unknown uids give 0")
	check(BreweryRules.fusionEssence(nil, { "a" }) == 0, "no creatures gives 0")
end

print(string.format("BreweryRules.spec: %s", if failures == 0 then "ok" else failures .. " failed"))
if failures > 0 then
	process.exit(1)
end
