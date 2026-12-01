--!strict
-- UpgradeService (Stage 5 contract): buying drone (Hangar), rocket (Workshop) and base (Storage
-- etc.) upgrades. The server prices and applies every level; the client only asks.
--
-- Remote:
--   BuyUpgrade(category: "drone" | "rocket" | "base", id: string)
--     -> { ok, level?, cost?, reason? }   level = the new level after buying
--   Reasons: "bad" (types), "no_data", "unknown" (not in Config/Base.forSale), "max", "coins",
--   "locked" (station not unlocked yet), "busy" (mid-run), "not_on_plot" (#278).
--   One level per call. Upgrades are refused during a run (stats are snapshotted at launch).
--   The Workshop's rocket upgrades need its station unlocked (Config/Base: unlock "firstRun");
--   luckReactor / modifierInfuser need the Luck Reactor / Modifier Infuser (unlock "edgeOfSpace").
--
-- Data: drone.<id>, rocket.<id>, upgrades.<id> (base); see EconomyRules.levelOf.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local EconomyRules = require(Shared.EconomyRules)
local Base = require(Shared.Config.Base)
local StationRules = require(Shared.StationRules)
local DataService = require(script.Parent.DataService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local BaseService = require(script.Parent.BaseService)

local UpgradeService = {}

type BuyResult = { ok: boolean, level: number?, cost: number?, reason: string? }

local CATEGORIES: { [string]: string } = { drone = "drone", rocket = "rocket", base = "upgrades" }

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
	if not BaseService.onOwnPlot(player) then
		return { ok = false, reason = "not_on_plot" } -- #278: stations work at home only
	end
	local forSale = Base.forSale[cat]
	if not (forSale and forSale[upgradeId]) then
		return { ok = false, reason = "unknown" }
	end
	-- the station that sells it (Config/Base `sells` / `upgrades`); its unlock rule gates the buy
	local station = StationRules.stationFor(cat, upgradeId)
	if station and not BaseService.stationUnlocked(data, station) then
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
	if cat == "rocket" and upgradeId == "engine" then
		BaseService.refreshEngine(player)
	end
	return { ok = true, level = q.level + 1, cost = q.cost }
end

function UpgradeService.init()
	Net.on("BuyUpgrade", onBuyUpgrade)
end

return UpgradeService
