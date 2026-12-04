--!strict
-- Rewards (Stage 10 contract #463): the one path that pays achievement, quest, mission and daily
-- rewards. A reward is { coins?, essence?, potions? = { [potionId] = n }, title? } and comes only
-- from Config (never from a client value).
--   Rewards.grant(player, reward, source) -> boolean
-- The whole reward is checked first (unknown keys, counts that are not whole, finite and > 0,
-- unknown potions, a title that is not an achievement title): one bad field = nothing is paid.
-- Coins go through DataService.addCoins, so reward coins count as coins earned (stats.coinsEarned
-- and the "coinsEarned" event) and toward coin goals; that is intended (#463). Essence into
-- data.essence, potions through PotionRules.give, titles into data.titles.owned.
-- `source` (e.g. "achievement:Catches:2") is printed in Studio only.

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Guard = require(Shared.Util.Guard)
local Potions = require(Shared.Config.Potions)
local Achievements = require(Shared.Config.Achievements)
local PotionRules = require(Shared.PotionRules)
local BreweryRules = require(Shared.BreweryRules)
local DataService = require(script.Parent.DataService)

local Rewards = {}

local MAX_AMOUNT = 1e12 -- far above any Config reward: a typo can't print money
local KEYS: { [string]: boolean } = { coins = true, essence = true, potions = true, title = true }

local function count(v: any): boolean
	return Guard.int(v, 1, MAX_AMOUNT)
end

-- true when every field of the reward is valid (and there is at least one)
function Rewards.valid(reward: any): boolean
	if type(reward) ~= "table" then
		return false
	end
	local any = false
	for k, v in reward do
		if type(k) ~= "string" or not KEYS[k] then
			return false
		end
		if k == "potions" then
			if type(v) ~= "table" then
				return false
			end
			for id, n in v do
				if type(id) ~= "string" or not Potions.byId[id] or not count(n) then
					return false
				end
			end
		elseif k == "title" then
			if type(v) ~= "string" or not Achievements.titleById[v] then
				return false
			end
		elseif not count(v) then
			return false
		end
		any = true
	end
	return any
end

function Rewards.grant(player: Player, reward: any, source: string): boolean
	local data: any = DataService.get(player)
	if not data or not Rewards.valid(reward) then
		if RunService:IsStudio() then
			warn(`[Rewards] refused {tostring(source)} for {player.Name}`)
		end
		return false
	end
	if reward.potions and (type(data.potions) ~= "table" or type(data.potions.owned) ~= "table") then
		return false
	end
	if reward.coins then
		DataService.addCoins(player, reward.coins) -- fires "coins" and "stats"
	end
	if reward.essence then
		data.essence = BreweryRules.essenceOf(data) + reward.essence
		DataService.changed(player, "essence")
	end
	if reward.potions then
		for id, n in reward.potions do
			PotionRules.give(data.potions, id, n)
		end
		DataService.changed(player, "potions")
	end
	if reward.title then
		if type(data.titles) ~= "table" then
			data.titles = { owned = {}, equipped = "" }
		end
		if type(data.titles.owned) ~= "table" then
			data.titles.owned = {}
		end
		data.titles.owned[reward.title] = true
		DataService.changed(player, "titles")
	end
	if RunService:IsStudio() then
		print(`[Rewards] {player.Name} <- {tostring(source)}`)
	end
	return true
end

return Rewards
