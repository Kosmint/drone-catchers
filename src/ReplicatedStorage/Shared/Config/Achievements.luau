--!strict
-- Achievement Board (Stage 10 contract #463, plan/00_GAME_DESIGN.md §12b). Data only.
-- Each track has tiers; a player claims them in order (data.achievements[trackId].claimed = the
-- highest tier index claimed). Rules: Shared/AchievementRules; server: AchievementService.
--   stat     : a ProgressEvents stat (catch, launch, sell, tech, hazardSurvived, ...) that adds to
--              data.achievements[id].progress, or, with derived = true, a value read from the
--              profile (derivedStats below; ProgressDataRules.derivedValues computes them)
--   filter   : optional; every key must equal the same key in the event's info (subset match)
--   reward   : { coins?, essence?, potions? = { [potionId] = n }, title? } (Rewards.grant)
-- Reward sizes are first guesses; the balance simulation (#468) tunes them.

local Tech = require(script.Parent.Tech)
local Modifiers = require(script.Parent.Modifiers)
local Rifts = require(script.Parent.Rifts)

export type Reward = { coins: number?, essence: number?, potions: { [string]: number }?, title: string? }
export type Tier = { goal: number, reward: Reward }
export type Track = {
	id: string,
	category: string,
	name: string,
	stat: string,
	filter: { [string]: any }?,
	derived: boolean?,
	tiers: { Tier },
}
export type Title = { id: string, name: string }

local Achievements = {}

Achievements.categories = { "Rocket", "Collection", "Rarity", "Rifts", "Skill", "Economy" }

-- stats read from the profile instead of counted from events
Achievements.derivedStats = {
	engineLevel = true, -- data.rocket.engine
	collectionCount = true, -- Collection Book entries
	modifiersFound = true, -- StationRules.foundModifiers count
	coinsEarned = true, -- data.stats.coinsEarned
	totalCatches = true, -- data.stats.totalCatches
} :: { [string]: boolean }

-- titles a track can give (top tiers); data.titles.owned / equipped hold these ids
Achievements.titles = {
	{ id = "RocketAce", name = "Rocket Ace" },
	{ id = "MasterCatcher", name = "Master Catcher" },
	{ id = "PrismHunter", name = "Prism Hunter" },
	{ id = "NullWalker", name = "Null Walker" },
} :: { Title }

local tracks: { Track } = {
	-- Rocket
	{
		id = "EngineLevel",
		category = "Rocket",
		name = "Engine Tuner",
		stat = "engineLevel",
		derived = true,
		tiers = {
			{ goal = 1, reward = { coins = 100 } },
			{ goal = 5, reward = { coins = 2_000 } },
			{ goal = 10, reward = { coins = 25_000, potions = { Luck1 = 1 } } },
			{ goal = 20, reward = { coins = 150_000, title = "RocketAce" } },
		},
	},
	-- one track per propulsion tech is added below (stat "tech")

	-- Collection
	{
		id = "Catches",
		category = "Collection",
		name = "Sky Catcher",
		stat = "totalCatches",
		derived = true,
		tiers = {
			{ goal = 10, reward = { coins = 200 } },
			{ goal = 100, reward = { coins = 2_500, essence = 10 } },
			{ goal = 1_000, reward = { coins = 30_000, potions = { Luck1 = 1 } } },
			{ goal = 10_000, reward = { coins = 300_000, essence = 100, title = "MasterCatcher" } },
		},
	},
	{
		-- the last tier needs every modifier, rift-only ones included (Stage 11 rifts)
		id = "Modifiers",
		category = "Collection",
		name = "Modifier Hunter",
		stat = "modifiersFound",
		derived = true,
		tiers = {
			{ goal = 3, reward = { coins = 1_000, potions = { Modifier = 1 } } },
			{ goal = 7, reward = { coins = 20_000, essence = 20 } },
			{ goal = #Modifiers.list, reward = { coins = 500_000, title = "PrismHunter" } },
		},
	},

	-- Rarity (first catch of each)
	{
		id = "FirstRare",
		category = "Rarity",
		name = "First Rare",
		stat = "catch",
		filter = { rarity = "Rare" },
		tiers = { { goal = 1, reward = { coins = 300 } } },
	},
	{
		id = "FirstEpic",
		category = "Rarity",
		name = "First Epic",
		stat = "catch",
		filter = { rarity = "Epic" },
		tiers = { { goal = 1, reward = { coins = 1_500, essence = 5 } } },
	},
	{
		id = "FirstLegendary",
		category = "Rarity",
		name = "First Legendary",
		stat = "catch",
		filter = { rarity = "Legendary" },
		tiers = { { goal = 1, reward = { coins = 10_000, potions = { Luck1 = 1 } } } },
	},
	{
		id = "FirstMythic",
		category = "Rarity",
		name = "First Mythic",
		stat = "catch",
		filter = { rarity = "Mythic" },
		tiers = { { goal = 1, reward = { coins = 100_000, potions = { Luck2 = 1 } } } },
	},

	-- Rifts: "Rift Walker" (any rift) here; one first-entry track per rift tier is added below.
	-- No "Rift Hunter" (catch rift creatures): a filter is an equality subset (MissionRules.matches),
	-- and only rift catches carry riftId, so "any riftId" cannot be written.
	{
		id = "RiftWalker",
		category = "Rifts",
		name = "Rift Walker",
		stat = "rift",
		tiers = {
			{ goal = 1, reward = { coins = 10_000 } },
			{ goal = 5, reward = { coins = 100_000, essence = 25 } },
			{ goal = 25, reward = { coins = 1_000_000, essence = 100, potions = { Luck2 = 1 } } },
		},
	},

	-- Skill
	{
		id = "PerfectLaunches",
		category = "Skill",
		name = "Perfect Pilot",
		stat = "launch",
		filter = { perfect = true },
		tiers = {
			{ goal = 10, reward = { coins = 1_000 } },
			{ goal = 100, reward = { coins = 25_000, potions = { Luck1 = 1 } } },
		},
	},
	{
		id = "EventSurvivor",
		category = "Skill",
		name = "Storm Rider",
		stat = "hazardSurvived",
		tiers = { { goal = 1, reward = { coins = 1_500 } } },
	},

	-- Economy
	{
		id = "CoinsEarned",
		category = "Economy",
		name = "Coin Collector",
		stat = "coinsEarned",
		derived = true,
		tiers = {
			{ goal = 1_000, reward = { coins = 100 } },
			{ goal = 1_000_000, reward = { coins = 20_000, essence = 20 } },
			{ goal = 1_000_000_000, reward = { coins = 5_000_000, potions = { Coin = 1 } } },
		},
	},
	{
		id = "HighDemandSale",
		category = "Economy",
		name = "Good Timing",
		stat = "sell",
		filter = { highDemand = true },
		tiers = { { goal = 1, reward = { coins = 500 } } },
	},
}

-- Rocket: one track per propulsion tech (Config/Tech), right after the engine track
for i, t in Tech.list do
	table.insert(tracks, 1 + i, {
		id = "Tech_" .. t.id,
		category = "Rocket",
		name = t.name,
		stat = "tech",
		filter = { techId = t.id },
		tiers = { { goal = 1, reward = { coins = 50_000 * t.chapter, potions = { Luck1 = 1 } } } },
	})
end

-- Rifts: the first entry into each rift tier (R1 ... R9), after the Rift Walker track. Rewards
-- grow steeply with the tier; the Null Rift (R9) is the biggest in the game and gives the title.
local riftTracks: { { name: string, reward: Reward } } = {
	{ name = "Anomaly Found", reward = { coins = 5_000, potions = { Luck1 = 1 } } },
	{ name = "Flicker Seen", reward = { coins = 15_000, potions = { Luck1 = 1 } } },
	{ name = "Static Heard", reward = { coins = 40_000, essence = 10, potions = { Modifier = 1 } } },
	{ name = "Echo Answered", reward = { coins = 100_000, essence = 25, potions = { Luck1 = 2 } } },
	{ name = "Mirage Chased", reward = { coins = 300_000, essence = 50, potions = { Luck2 = 1 } } },
	{ name = "Prism Split", reward = { coins = 900_000, essence = 100, potions = { Luck2 = 1, Modifier = 1 } } },
	{ name = "Abyss Gazed", reward = { coins = 3_000_000, essence = 200, potions = { Luck2 = 2 } } },
	{ name = "Hollow Entered", reward = { coins = 10_000_000, essence = 400, potions = { Luck2 = 2, Coin = 1 } } },
	{
		name = "Null Walker",
		reward = { coins = 50_000_000, essence = 1_000, potions = { Luck2 = 3, Coin = 2 }, title = "NullWalker" },
	},
}
local riftAt = 0
for i, t in tracks do
	if t.id == "RiftWalker" then
		riftAt = i
	end
end
for i, rift in Rifts.list do
	local def = riftTracks[i]
	assert(def ~= nil, "Achievements: no rift track for " .. rift.id)
	table.insert(tracks, riftAt + i, {
		id = "Rift_" .. rift.id,
		category = "Rifts",
		name = def.name,
		stat = "rift",
		filter = { riftId = rift.id },
		tiers = { { goal = 1, reward = def.reward } },
	})
end

Achievements.tracks = tracks

Achievements.byId = {} :: { [string]: Track }
for _, track in tracks do
	Achievements.byId[track.id] = track
end

Achievements.titleById = {} :: { [string]: Title }
for _, title in Achievements.titles do
	Achievements.titleById[title.id] = title
end

return Achievements
