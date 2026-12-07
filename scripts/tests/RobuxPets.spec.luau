--!strict
-- Robux pets Nimbus, Comet, Luna (Stage 12 #668): they exist as creatures, never spawn, never count
-- in any collection number, and the Robux rules (trade / fuse / evolve / sell) refuse them.
-- Run from the repo root:  lune run scripts/tests/RobuxPets.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Creatures = mock.require(mock.Shared.Config.Creatures)
local Rarities = mock.require(mock.Shared.Config.Rarities)
local Chapters = mock.require(mock.Shared.Config.Chapters)
local Monetization = mock.require(mock.Shared.Config.Monetization)
local Fusion = mock.require(mock.Shared.Config.Fusion)
local Companions = mock.require(mock.Shared.Config.Companions)
local BoostRules = mock.require(mock.Shared.BoostRules)
local CollectionRules = mock.require(mock.Shared.CollectionRules)
local TradeRules = mock.require(mock.Shared.TradeRules)
local FusionRules = mock.require(mock.Shared.FusionRules)
local EvolutionRules = mock.require(mock.Shared.EvolutionRules)
local SpawnGen = mock.require(mock.Shared.SpawnGen)
local EventSpawns = mock.require(mock.Shared.EventSpawns)
local Hazards = mock.require(mock.Shared.Config.Hazards)
local LeaderboardRules = mock.require(mock.Shared.LeaderboardRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local PETS = {
	{ key = "Pet1", id = "PetNimbus", stat = "income" },
	{ key = "Pet2", id = "PetComet", stat = "luck" },
	{ key = "Pet3", id = "PetLuna", stat = "batteryOnCatch" },
}

-- config
local petCount = 0
for _, c in Creatures.list do
	if c.pet then
		petCount += 1
	end
end
check(petCount == #PETS, "exactly the three pets are flagged pet = true")
check(Rarities.byId.Special ~= nil, "Special rarity exists")
check((Rarities.spawnWeights :: any).Special == nil, "Special has no spawn weight")
check(Rarities.byId.Special.rift == nil, "Special is not a rift rarity")
check(LeaderboardRules.RARITY_NUMBER.Special == nil, "Special has no leaderboard number")

local function owned(id: string): any
	return { id = id, stage = 1, caughtAt = 1, modifiers = {}, size = "Normal", origin = "robux" }
end

local creatures: { [string]: any } = {}
local collection: { [string]: any } = {}
for _, p in PETS do
	local def = Creatures.byId[p.id]
	check(def ~= nil and def.pet == true, p.id .. " exists with pet = true")
	if not def then
		continue
	end
	check(def.rarity == "Special", p.id .. " is Special")
	check(
		Chapters.zoneById[def.zone] == nil and Chapters.zoneChapter[def.zone] == nil,
		p.id .. " zone is in no chapter"
	)
	check(Creatures.chapterOf(p.id) == nil, p.id .. " has no chapter")
	for ch = 1, 3 do
		for _, c in Creatures.upTo(ch) do
			check(c.id ~= p.id, p.id .. " not in upTo(" .. ch .. ")")
		end
		for _, c in Creatures.inChapter(ch) do
			check(c.id ~= p.id, p.id .. " not in inChapter(" .. ch .. ")")
		end
	end

	-- Monetization effect points at it
	local entry = Monetization.byKey[p.key]
	check(
		entry ~= nil and #entry.effects == 1 and entry.effects[1].kind == "pet" and entry.effects[1].id == p.id,
		p.key .. " grants " .. p.id
	)

	-- companion bonus: the right stat, +5 %
	local stat, amount = BoostRules.companionBonusOf(owned(p.id))
	check(stat == p.stat, p.id .. " companion stat is " .. p.stat .. " (got " .. tostring(stat) .. ")")
	check(amount == Companions.robuxBonus and amount == 0.05, p.id .. " companion bonus is 0.05")

	creatures["uid_" .. p.id] = owned(p.id)
	collection[p.id] = { caught = 1, maxStage = 1, firstCaughtAt = 1 }
end

-- collection, chapter completion, leaderboard ignore a profile that owns (and even "caught") all three
for _, ch in Chapters.list do
	local without = CollectionRules.chapterSummary(ch.id, {})
	local withPets = CollectionRules.chapterSummary(ch.id, collection)
	check(
		withPets.caught == without.caught and withPets.total == without.total,
		"chapter " .. ch.id .. " summary ignores the pets"
	)
end
check(LeaderboardRules.bestFind(collection) == 0, "Rarest Find ignores the pets")

-- locked for trade
local data: any = { creatures = creatures, companions = {}, habitat = {} }
local locked = TradeRules.lockedUids(data, nil)
for _, p in PETS do
	check(locked["uid_" .. p.id] == "robux", p.id .. " is trade-locked (robux)")
end

-- fusion / evolution refuse them
for _, p in PETS do
	local uid = "uid_" .. p.id
	local ids: { string } = {}
	for i = 1, Fusion.counts[1] do
		creatures[uid .. i] = owned(p.id)
		table.insert(ids, uid .. i)
	end
	local f = FusionRules.validateStart(data, ids, 0, false)
	check(f.ok == false and f.reason == "robux", p.id .. " cannot be fused (" .. tostring(f.reason) .. ")")
	creatures[uid .. "dup"] = owned(p.id)
	local e = EvolutionRules.validateStart(data, uid, { uid .. "dup" }, nil, false)
	check(e.ok == false and e.reason == "robux", p.id .. " cannot be evolved (" .. tostring(e.reason) .. ")")
end

-- never in a spawn plan: every chapter (whole sky) and every sky event, fixed seeds
check(FusionRules.outputRarity("Null") == nil, "Special is never a fusion output")
for _, ch in Chapters.list do
	local top = ch.zones[#ch.zones].to
	for seed = 1, 5 do
		local plan = SpawnGen.build(seed, ch.id, top, nil, nil, nil, nil)
		local seen = 0
		for _, sp in plan.byId do
			seen += 1
			local def = Creatures.byId[sp.creature]
			check(def ~= nil and not def.pet, "chapter " .. ch.id .. " seed " .. seed .. ": no pet in the plan")
		end
		check(seen > 0, "chapter " .. ch.id .. " seed " .. seed .. " plan is not empty")
		for _, h in Hazards.list do
			local events: { any } = {}
			for i = 1, 4 do
				events[i] = {
					id = i,
					kind = h.id,
					t0 = 20 * i,
					t1 = 20 * i + 15,
					warnAt = 20 * i - 3,
					x = 0,
					y = (h.bandFrom + h.bandTo) / 2,
					dirX = 0,
					dirY = 0,
					damage = 1,
				}
			end
			for _, es in EventSpawns.build(plan, events).list do
				local def = Creatures.byId[es.spawn.creature]
				check(def ~= nil and not def.pet, "event " .. h.id .. " seed " .. seed .. ": no pet event spawn")
			end
		end
	end
end

if failures > 0 then
	print(("RobuxPets: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print("RobuxPets: all tests passed (" .. passed .. " checks)")
