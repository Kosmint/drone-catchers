--!strict
-- CodeList (Stage 12 #623): the redeem codes. Server-only on purpose: it lives under
-- ServerScriptService, never in ReplicatedStorage, so clients can't read unreleased codes.
-- Entry: { code, reward (Rewards format), expires? (unix), incomeCoins? }. `incomeCoins` adds coins
-- worth `seconds` of the player's base income, at least `minCoins` (RetentionService computes it
-- with the coinPack formula). Codes are A-Z0-9, at most 20 chars (Shared/CodeRules).

local RunService = game:GetService("RunService")

export type Entry = {
	code: string,
	reward: { [string]: any },
	expires: number?,
	incomeCoins: { seconds: number, minCoins: number }?,
}

local list: { Entry } = {
	-- first code (decided 2026-12-07, #609): 1 Luck Potion I + 30 min of income, at least 500
	{
		code = "LIFTOFF",
		reward = { potions = { Luck1 = 1 } },
		incomeCoins = { seconds = 30 * 60, minCoins = 500 },
	},
}

-- Studio-only test code: never exists on live servers
if RunService:IsStudio() then
	table.insert(list, { code = "STUDIOTEST", reward = { coins = 100 } })
end

return list
