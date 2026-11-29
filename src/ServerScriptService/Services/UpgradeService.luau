--!strict
-- UpgradeService (Stage 5 contract): buying drone (Hangar), rocket (Workshop) and base (Storage
-- etc.) upgrades. The server prices and applies every level; the client only asks.
--
-- Remote:
--   BuyUpgrade(category: "drone" | "rocket" | "base", id: string)
--     -> { ok, level?, cost?, reason? }   level = the new level after buying
--   Reasons: "bad" (types), "no_data", "unknown", "max", "coins", "locked", "busy" (mid-run).
--   One level per call. Upgrades are refused during a run (stats are snapshotted at launch).
--   The Workshop's rocket upgrades need its station unlocked (Config/Base: unlock "firstRun").
--
-- Data: drone.<id>, rocket.<id>, upgrades.<id> (base); see EconomyRules.levelOf.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local EconomyRules = require(Shared.EconomyRules)
local DataService = require(script.Parent.DataService)
local ExpeditionService = require(script.Parent.ExpeditionService)

local UpgradeService = {}

type BuyResult = { ok: boolean, level: number?, cost: number?, reason: string? }

local CATEGORIES: { [string]: string } = { drone = "drone", rocket = "rocket", base = "upgrades" }

-- the Workshop opens after the first run (Config/Base); until then rocket upgrades are locked
local function rocketUnlocked(data: any): boolean
	return (data.stats and (data.stats.totalRuns or 0) > 0) == true
end

local function onBuyUpgrade(player: Player, category: unknown, id: unknown): BuyResult
	if not Guard.oneOf(category, CATEGORIES) or not Guard.string(id, 32) then
		return { ok = false, reason = "bad" }
	end
	local cat = category :: string
	local upgradeId = id :: string
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "busy" }
	end
	if cat == "rocket" and not rocketUnlocked(data) then
		return { ok = false, reason = "locked" }
	end
	local q = EconomyRules.quote(data, cat, upgradeId)
	if not q.ok then
		return { ok = false, reason = q.reason, cost = q.cost }
	end
	if not DataService.addCoins(player, -q.cost) then
		return { ok = false, reason = "coins", cost = q.cost }
	end
	local key = CATEGORIES[cat]
	local bucket = (data :: any)[key]
	bucket[upgradeId] = q.level + 1
	DataService.changed(player, key)
	return { ok = true, level = q.level + 1, cost = q.cost }
end

function UpgradeService.init()
	Net.on("BuyUpgrade", onBuyUpgrade)
end

return UpgradeService
