--!strict
-- Daily and weekly missions (Stage 10 contract #463, plan/00_GAME_DESIGN.md §12). Data only.
-- Each UTC day the player gets `perDay` missions from `daily`, each week (Monday start, see #463)
-- `perWeek` from `weekly`, rolled with a seed from the user id (Shared/MissionRules).
--   { id, stat, filter?, goal, reward, text }: stat = a ProgressEvents stat; filter = every key
--   must equal the same key in the event's info (subset match)
-- Rewards are { coins?, essence?, potions? = { [potionId] = n }, title? } (Rewards.grant).
-- Reward sizes are first guesses; the balance simulation (#468) tunes them.

export type Reward = { coins: number?, essence: number?, potions: { [string]: number }?, title: string? }
export type Mission = {
	id: string,
	stat: string,
	filter: { [string]: any }?,
	goal: number,
	reward: Reward,
	text: string,
}

local Missions = {}

Missions.perDay = 3
Missions.perWeek = 3

Missions.daily = {
	{ id = "DailyCatch", stat = "catch", goal = 20, reward = { coins = 500 }, text = "Catch 20 creatures" },
	{
		id = "DailyRare",
		stat = "catch",
		filter = { rarity = "Rare" },
		goal = 1,
		reward = { coins = 800 },
		text = "Catch a Rare creature",
	},
	{
		id = "DailyModified",
		stat = "catch",
		filter = { modified = true },
		goal = 1,
		reward = { coins = 600, essence = 3 },
		text = "Catch a creature with a modifier",
	},
	{ id = "DailyLaunch", stat = "launch", goal = 5, reward = { coins = 400 }, text = "Launch 5 times" },
	{
		id = "DailyPerfect",
		stat = "launch",
		filter = { perfect = true },
		goal = 1,
		reward = { coins = 500 },
		text = "Get a Perfect launch",
	},
	{ id = "DailySell", stat = "sell", goal = 10, reward = { coins = 500 }, text = "Sell 10 creatures" },
	{
		id = "DailyPlace",
		stat = "place",
		goal = 1,
		reward = { coins = 300 },
		text = "Put a creature in the Galaxy Aquarium",
	},
	{ id = "DailyUpgrade", stat = "upgrade", goal = 2, reward = { coins = 600 }, text = "Buy 2 upgrades" },
} :: { Mission }

Missions.weekly = {
	{
		id = "WeeklyCatch",
		stat = "catch",
		goal = 200,
		reward = { coins = 5_000, potions = { Luck1 = 1 } },
		text = "Catch 200 creatures",
	},
	{
		id = "WeeklyEpic",
		stat = "catch",
		filter = { rarity = "Epic" },
		goal = 1,
		reward = { coins = 4_000, essence = 10 },
		text = "Catch an Epic creature",
	},
	{
		id = "WeeklyPerfect",
		stat = "launch",
		filter = { perfect = true },
		goal = 10,
		reward = { coins = 4_000 },
		text = "Get 10 Perfect launches",
	},
	{
		id = "WeeklyDemand",
		stat = "sell",
		filter = { highDemand = true },
		goal = 25,
		reward = { coins = 5_000 },
		text = "Sell 25 creatures during High Demand",
	},
	{
		id = "WeeklyCoins",
		stat = "coinsEarned",
		goal = 50_000,
		reward = { coins = 5_000, potions = { Coin = 1 } },
		text = "Earn 50,000 coins",
	},
	{ id = "WeeklyRuns", stat = "recall", goal = 30, reward = { coins = 4_000 }, text = "Fly 30 runs" },
} :: { Mission }

return Missions
