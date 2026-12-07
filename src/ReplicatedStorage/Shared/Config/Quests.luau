--!strict
-- Quest NPCs (Stage 10 contract #463, plan/00_GAME_DESIGN.md §12c). Data only.
-- Each NPC offers one quest a day (rolled per UTC day, data.quests.offers[npcId]); an unfinished
-- chain offers its next step instead. Rules: Shared/QuestRules; server: QuestService.
--   npcs   : home = Config/Expansions id the NPC lives on (only there when that land is owned);
--            no home = always there (Astronomer: Observatory, Merchant: next to the Market);
--            lines = greetings the quest dialog picks from (QuestDialogController, #471)
--   quests : { npc, stat, filter?, goal, reward, text }; stat = a ProgressEvents stat, filter =
--            every key must equal the same key in the event's info (subset match)
--   chains : { npc, steps = { questId, ... } (same npc), reward } given when the last step is claimed
-- Rewards are { coins?, essence?, potions? = { [potionId] = n }, title? } (Rewards.grant).
-- Reward sizes are first guesses; the balance simulation (#468) tunes them.

export type Reward = { coins: number?, essence: number?, potions: { [string]: number }?, title: string? }
export type Npc = { name: string, home: string?, lines: { string } }
export type Quest = {
	npc: string,
	stat: string,
	filter: { [string]: any }?,
	goal: number,
	reward: Reward,
	text: string,
}
export type Chain = { npc: string, steps: { string }, reward: Reward }

local Quests = {}

Quests.npcs = {
	Collector = {
		name = "the Collector",
		home = "SkyGarden",
		lines = {
			"Oh, a visitor! Mind the jars, they're full of sky critters.",
			"Every shelf needs a shiny new friend. Can you help?",
			"I heard a rare one hums in the clouds today!",
		},
	},
	Engineer = {
		name = "the Engineer",
		home = "LabWing",
		lines = {
			"Hey, pilot! My wrench and I have a job for you.",
			"A good rocket needs a good flyer. Let's test you!",
			"Careful, that bench is still warm from my last build.",
		},
	},
	Astronomer = {
		name = "the Astronomer",
		lines = {
			"The stars are talking tonight. Want to listen with me?",
			"I map the sky, and you catch what lives in it!",
			"Look up! Something sparkly is coming soon.",
		},
	},
	Merchant = {
		name = "the Merchant",
		lines = {
			"Welcome, welcome! Business is buzzing today.",
			"Sell smart, earn big. I'll show you how!",
			"Psst, the market loves a good deal. Got one for me?",
		},
	},
} :: { [string]: Npc }

-- stable order for rolls and UI lists
Quests.npcOrder = { "Collector", "Engineer", "Astronomer", "Merchant" }

Quests.quests = {
	-- the Collector
	CollectorGlossy = {
		npc = "Collector",
		stat = "catch",
		filter = { modifier = "Glossy" },
		goal = 2,
		reward = { coins = 2_000, essence = 5 },
		text = "Bring me 2 Glossy creatures, any kind!",
	},
	CollectorRare = {
		npc = "Collector",
		stat = "catch",
		filter = { rarity = "Rare" },
		goal = 2,
		reward = { coins = 1_500 },
		text = "I need 2 Rare creatures for my shelves.",
	},
	CollectorSunset = {
		npc = "Collector",
		stat = "catch",
		filter = { zone = "SunsetHeights" },
		goal = 15,
		reward = { coins = 1_200 },
		text = "Catch 15 creatures in Sunset Heights.",
	},
	-- the Engineer
	EngineerStorm = {
		npc = "Engineer",
		stat = "hazardSurvived",
		filter = { skyEvent = "Thunderstorm" },
		goal = 1,
		reward = { coins = 3_000 },
		text = "Fly through a Thunderstorm without a single hit.",
	},
	EngineerPerfect = {
		npc = "Engineer",
		stat = "launch",
		filter = { perfect = true },
		goal = 3,
		reward = { coins = 1_500 },
		text = "Show me 3 Perfect launches!",
	},
	EngineerUpgrade = {
		npc = "Engineer",
		stat = "upgrade",
		goal = 3,
		reward = { coins = 1_000, essence = 5 },
		text = "Buy 3 upgrades for your drone or rocket.",
	},
	-- the Astronomer
	AstronomerAurora = {
		npc = "Astronomer",
		stat = "catch",
		filter = { skyEvent = "AuroraNight" },
		goal = 1,
		reward = { potions = { Luck1 = 1 } },
		text = "Catch a creature during an Aurora Night.",
	},
	AstronomerStars = {
		npc = "Astronomer",
		stat = "catch",
		filter = { skyEvent = "StarShower" },
		goal = 3,
		reward = { coins = 2_500 },
		text = "Catch 3 creatures during a Star Shower.",
	},
	AstronomerEdge = {
		npc = "Astronomer",
		stat = "catch",
		filter = { zone = "EdgeOfSpace" },
		goal = 10,
		reward = { coins = 3_000 },
		text = "Catch 10 creatures at the Edge of Space.",
	},
	-- the Merchant
	MerchantDemand = {
		npc = "Merchant",
		stat = "sell",
		filter = { highDemand = true },
		goal = 10,
		reward = { coins = 3_000 },
		text = "Sell 10 creatures during High Demand.",
	},
	MerchantSell = {
		npc = "Merchant",
		stat = "sell",
		goal = 25,
		reward = { coins = 1_500 },
		text = "Sell 25 creatures at the Market.",
	},
	MerchantCoins = {
		npc = "Merchant",
		stat = "coinsEarned",
		goal = 10_000,
		reward = { coins = 2_000, essence = 5 },
		text = "Earn 10,000 coins.",
	},
} :: { [string]: Quest }

Quests.chains = {
	CollectorShelf = {
		npc = "Collector",
		steps = { "CollectorRare", "CollectorSunset", "CollectorGlossy" },
		reward = { coins = 10_000, potions = { Modifier = 1 } },
	},
	EngineerWorkshop = {
		npc = "Engineer",
		steps = { "EngineerUpgrade", "EngineerPerfect", "EngineerStorm" },
		reward = { coins = 12_000, potions = { Speed = 1 } },
	},
	AstronomerSkyMap = {
		npc = "Astronomer",
		steps = { "AstronomerEdge", "AstronomerStars", "AstronomerAurora" },
		reward = { coins = 12_000, potions = { Luck1 = 1 } },
	},
	MerchantDeal = {
		npc = "Merchant",
		steps = { "MerchantSell", "MerchantCoins", "MerchantDemand" },
		reward = { coins = 15_000, potions = { Coin = 1 } },
	},
} :: { [string]: Chain }

return Quests
