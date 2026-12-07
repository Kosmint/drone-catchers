--!strict
-- Daily login rewards (Stage 10 contract #463, plan/00_GAME_DESIGN.md §12). Data only.
-- A 7-day streak: reward n is for streak day n; day 7 is a Luck Potion. Missing a UTC day resets
-- the streak to `missedResetsTo` (Shared/StreakRules). One claim per UTC day (RetentionService).
-- Rewards are { coins?, essence?, potions? = { [potionId] = n }, title? } (Rewards.grant).
-- Reward sizes are first guesses; the balance simulation (#468) tunes them.

export type Reward = { coins: number?, essence: number?, potions: { [string]: number }?, title: string? }

local DailyRewards = {}

DailyRewards.missedResetsTo = 1

DailyRewards.rewards = {
	{ coins = 200 },
	{ coins = 400 },
	{ coins = 600, essence = 3 },
	{ coins = 800 },
	{ coins = 1_200, essence = 5 },
	{ coins = 1_600 },
	{ potions = { Luck1 = 1 } }, -- day 7: a Luck Potion
} :: { Reward }

return DailyRewards
