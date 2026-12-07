--!strict
-- Sanity checks for the Stage 10 configs (contract #463): Achievements, Quests, Missions,
-- DailyRewards and Tutorial. Every reward is valid, filters only use real ids, quest NPCs exist,
-- chain steps exist and belong to the same NPC, ids are unique.
-- Run from the repo root:  lune run scripts/tests/Stage10Config.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Achievements = mock.require(mock.Shared.Config.Achievements)
local Quests = mock.require(mock.Shared.Config.Quests)
local Missions = mock.require(mock.Shared.Config.Missions)
local DailyRewards = mock.require(mock.Shared.Config.DailyRewards)
local Tutorial = mock.require(mock.Shared.Config.Tutorial)
local Potions = mock.require(mock.Shared.Config.Potions)
local Rarities = mock.require(mock.Shared.Config.Rarities)
local Modifiers = mock.require(mock.Shared.Config.Modifiers)
local SkyEvents = mock.require(mock.Shared.Config.SkyEvents)
local Chapters = mock.require(mock.Shared.Config.Chapters)
local Creatures = mock.require(mock.Shared.Config.Creatures)
local Expansions = mock.require(mock.Shared.Config.Expansions)
local Tech = mock.require(mock.Shared.Config.Tech)
local Rifts = mock.require(mock.Shared.Config.Rifts)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- the ProgressEvents stats (ServerScriptService/Services/ProgressEvents.luau; server-only, so listed here)
local STATS: { [string]: boolean } = {
	catch = true,
	launch = true,
	recall = true,
	hazardSurvived = true,
	sell = true,
	coinsEarned = true,
	place = true,
	upgrade = true,
	tech = true,
	evolve = true,
	fuse = true,
	expansion = true,
	rift = true,
}

local function wholePositive(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v >= 1 and math.floor(v) == v
end

local REWARD_KEYS = { coins = true, essence = true, potions = true, title = true }
local function validReward(r: any, where: string)
	check(type(r) == "table" and next(r) ~= nil, where .. ": reward is a non-empty table")
	if type(r) ~= "table" then
		return
	end
	for k, v in r do
		check(REWARD_KEYS[k] == true, where .. ": known reward key " .. tostring(k))
		if k == "coins" or k == "essence" then
			check(wholePositive(v), where .. ": " .. k .. " is a whole number > 0")
		elseif k == "potions" then
			check(type(v) == "table" and next(v) ~= nil, where .. ": potions is a non-empty table")
			for id, n in v do
				check(Potions.byId[id] ~= nil, where .. ": real potion id " .. tostring(id))
				check(wholePositive(n), where .. ": potion count is a whole number > 0")
			end
		elseif k == "title" then
			check(Achievements.titleById[v] ~= nil, where .. ": title " .. tostring(v) .. " is an achievement title")
		end
	end
end

local zoneIds: { [string]: boolean } = {}
for _, ch in Chapters.list do
	for _, z in ch.zones do
		zoneIds[z.id] = true
	end
end

-- filter keys and the ids they must name
local FILTERS: { [string]: (any) -> boolean } = {
	rarity = function(v)
		return Rarities.byId[v] ~= nil
	end,
	modifier = function(v)
		return Modifiers.byId[v] ~= nil
	end,
	skyEvent = function(v)
		return SkyEvents.byId[v] ~= nil
	end,
	zone = function(v)
		return zoneIds[v] == true
	end,
	creatureId = function(v)
		return Creatures.byId[v] ~= nil
	end,
	techId = function(v)
		return Tech.byId[v] ~= nil
	end,
	id = function(v)
		return Expansions.byId[v] ~= nil
	end,
	perfect = function(v)
		return type(v) == "boolean"
	end,
	highDemand = function(v)
		return type(v) == "boolean"
	end,
	modified = function(v)
		return type(v) == "boolean"
	end,
	chapter = function(v)
		return Chapters.list[v] ~= nil
	end,
	riftId = function(v)
		return Rifts.byId[v] ~= nil
	end,
}
local function validFilter(f: any, where: string)
	if f == nil then
		return
	end
	check(type(f) == "table", where .. ": filter is a table")
	if type(f) ~= "table" then
		return
	end
	for k, v in f do
		local test = FILTERS[k]
		check(test ~= nil, where .. ": known filter key " .. tostring(k))
		check(test ~= nil and test(v), where .. ": filter " .. tostring(k) .. " = " .. tostring(v) .. " is real")
	end
end

-- Achievements
do
	local categories: { [string]: boolean } = {}
	for _, c in Achievements.categories do
		categories[c] = true
	end
	for _, c in { "Rocket", "Collection", "Rarity", "Rifts", "Skill", "Economy" } do
		check(categories[c] == true, "category " .. c)
	end
	local seen: { [string]: boolean } = {}
	local titlesGiven: { [string]: number } = {}
	for _, t in Achievements.tracks do
		local where = "achievement " .. tostring(t.id)
		check(type(t.id) == "string" and not seen[t.id], where .. ": unique id")
		seen[t.id] = true
		check(Achievements.byId[t.id] == t, where .. ": in byId")
		check(categories[t.category] == true, where .. ": real category")
		check(type(t.name) == "string" and #t.name > 0, where .. ": has a name")
		if t.derived then
			check(Achievements.derivedStats[t.stat] == true, where .. ": derived stat " .. tostring(t.stat))
			check(t.filter == nil, where .. ": derived track has no filter")
		else
			check(STATS[t.stat] == true, where .. ": ProgressEvents stat " .. tostring(t.stat))
		end
		validFilter(t.filter, where)
		check(type(t.tiers) == "table" and #t.tiers >= 1, where .. ": has tiers")
		local last = 0
		for i, tier in t.tiers do
			check(wholePositive(tier.goal) and tier.goal > last, where .. " tier " .. i .. ": goals rise")
			last = tier.goal
			validReward(tier.reward, where .. " tier " .. i)
			if tier.reward.title then
				titlesGiven[tier.reward.title] = (titlesGiven[tier.reward.title] or 0) + 1
			end
		end
	end
	for _, tech in Tech.list do
		check(Achievements.byId["Tech_" .. tech.id] ~= nil, "a track for tech " .. tech.id)
	end
	for _, r in { "Rare", "Epic", "Legendary", "Mythic" } do
		local t = Achievements.byId["First" .. r]
		check(t ~= nil and t.filter.rarity == r and t.tiers[1].goal == 1, "first " .. r .. " track")
	end
	check(Achievements.byId.RiftWalker ~= nil and Achievements.byId.RiftWalker.stat == "rift", "Rift Walker track")
	for _, rift in Rifts.list do
		local t = Achievements.byId["Rift_" .. rift.id]
		check(t ~= nil and t.filter.riftId == rift.id and #t.tiers == 1, "first-entry track for rift " .. rift.id)
	end
	check(Achievements.byId.Rift_Null.tiers[1].reward.title == "NullWalker", "the Null rift gives Null Walker")
	check(
		Achievements.byId.Modifiers.tiers[#Achievements.byId.Modifiers.tiers].goal == #Modifiers.list,
		"the last modifier tier needs every modifier"
	)
	local titleSeen: { [string]: boolean } = {}
	for _, title in Achievements.titles do
		check(not titleSeen[title.id], "unique title " .. title.id)
		titleSeen[title.id] = true
		check(titlesGiven[title.id] == 1, "title " .. title.id .. " is given by exactly one tier")
		check(type(title.name) == "string" and #title.name > 0, "title " .. title.id .. " has a name")
	end
end

-- Quests
do
	local npcCount = 0
	for npcId, npc in Quests.npcs do
		npcCount += 1
		check(npc.home == nil or Expansions.byId[npc.home] ~= nil, "npc " .. npcId .. ": home is a real expansion")
		check(table.find(Quests.npcOrder, npcId) ~= nil, "npc " .. npcId .. " is in npcOrder")
		-- greetings for the quest dialog (#471): 3 short lines, each fits the card (<= 64 chars)
		check(type(npc.lines) == "table" and #npc.lines == 3, "npc " .. npcId .. ": 3 greeting lines")
		for i, line in npc.lines or {} do
			check(type(line) == "string" and #line > 0 and #line <= 64, ("npc %s line %d: 1-64 chars"):format(npcId, i))
		end
	end
	check(npcCount == #Quests.npcOrder, "npcOrder lists every npc once")
	check(Quests.npcs.Collector.home == "SkyGarden" and Quests.npcs.Engineer.home == "LabWing", "npc homes (#463)")
	check(Quests.npcs.Astronomer.home == nil and Quests.npcs.Merchant.home == nil, "always-there npcs")
	local perNpc: { [string]: number } = {}
	for id, q in Quests.quests do
		local where = "quest " .. id
		check(Quests.npcs[q.npc] ~= nil, where .. ": real npc")
		perNpc[q.npc] = (perNpc[q.npc] or 0) + 1
		check(STATS[q.stat] == true, where .. ": ProgressEvents stat")
		validFilter(q.filter, where)
		check(wholePositive(q.goal), where .. ": goal is a whole number > 0")
		check(type(q.text) == "string" and #q.text > 0, where .. ": has text")
		validReward(q.reward, where)
	end
	for npcId in Quests.npcs do
		check((perNpc[npcId] or 0) >= 1, "npc " .. npcId .. " has quests")
	end
	local chainsPerNpc: { [string]: number } = {}
	for id, c in Quests.chains do
		local where = "chain " .. id
		check(Quests.npcs[c.npc] ~= nil, where .. ": real npc")
		chainsPerNpc[c.npc] = (chainsPerNpc[c.npc] or 0) + 1
		check(#c.steps >= 1, where .. ": has steps")
		local stepSeen: { [string]: boolean } = {}
		for _, step in c.steps do
			local q = Quests.quests[step]
			check(q ~= nil, where .. ": step " .. step .. " exists")
			check(q ~= nil and q.npc == c.npc, where .. ": step " .. step .. " belongs to " .. c.npc)
			check(not stepSeen[step], where .. ": step " .. step .. " listed once")
			stepSeen[step] = true
		end
		validReward(c.reward, where)
		check(Quests.quests[id] == nil, where .. ": id not also a quest id")
	end
	for npcId in Quests.npcs do
		check(chainsPerNpc[npcId] == 1, "npc " .. npcId .. " has one chain")
	end
end

-- Missions
do
	check(Missions.perDay == 3 and Missions.perWeek == 3, "3 missions a day and a week")
	check(#Missions.daily >= Missions.perDay, "daily pool has enough missions")
	check(#Missions.weekly >= Missions.perWeek, "weekly pool has enough missions")
	local seen: { [string]: boolean } = {}
	for kind, pool in { daily = Missions.daily, weekly = Missions.weekly } do
		for _, m in pool do
			local where = kind .. " mission " .. tostring(m.id)
			check(type(m.id) == "string" and not seen[m.id], where .. ": unique id (both pools)")
			seen[m.id] = true
			check(STATS[m.stat] == true, where .. ": ProgressEvents stat")
			validFilter(m.filter, where)
			check(wholePositive(m.goal), where .. ": goal is a whole number > 0")
			check(type(m.text) == "string" and #m.text > 0, where .. ": has text")
			validReward(m.reward, where)
		end
	end
end

-- Daily rewards
do
	check(#DailyRewards.rewards == 7, "7 daily rewards")
	for i, r in DailyRewards.rewards do
		validReward(r, "daily reward " .. i)
	end
	local day7 = DailyRewards.rewards[7]
	check(day7.potions ~= nil and day7.potions.Luck1 == 1, "day 7 is a Luck potion")
	check(Potions.byId.Luck1 ~= nil and Potions.byId.Luck1.stat == "luck", "Luck1 is a luck potion")
	check(DailyRewards.missedResetsTo == 1, "a missed day resets the streak to 1")
end

-- Tutorial
do
	local order = { "WalkToConsole", "Launch", "Catch3", "Recall", "SellOne", "PlaceOne", "BuyDroneUpgrade" }
	check(#Tutorial.steps == #order, "7 tutorial steps")
	for i, id in order do
		local step = Tutorial.steps[i]
		check(step ~= nil and step.id == id, "tutorial step " .. i .. " is " .. id)
		check(step ~= nil and type(step.text) == "string" and #step.text > 0 and #step.text <= 80, id .. ": short text")
		check(step ~= nil and (step.client == true) == (id == "WalkToConsole"), id .. ": client step flag")
	end
end

print(string.format("Stage10Config.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
