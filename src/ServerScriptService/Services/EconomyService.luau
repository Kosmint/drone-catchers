--!strict
-- EconomyService (Stage 5 contract): selling creatures at the Market, and (helper Issues) online
-- income ticks, offline earnings on join and storage overflow.
--
-- Remote (contract, done here):
--   SellCreatures(uids: { string }) -> { ok, coins?, sold?, reason? }
--     Sells owned creatures at EconomyRules.sellPrice with the High Demand board of the current
--     rotation slot (server clock). Every uid is checked: string, owned, listed once; at most
--     Market.maxPerSale. All-or-nothing: one bad uid rejects the whole sale. Sold creatures also
--     leave the habitat. Refused during a run (sell at the base). Reasons: "bad", "no_data",
--     "too_many", "not_owned", "busy".
--
-- API for other services (contract):
--   EconomyService.sellValue(player, uid) -> number?   price the server would pay right now
--   EconomyService.board() -> { DemandEntry }          the current High Demand board
--   EconomyService.autoSell(player, uids) -> number    sells without the remote's checks (storage
--                                                       overflow, Base.overflow = "autoSell")
--
-- TODO (helper Issues): income tick every Base.incomeTickSeconds (EconomyRules.incomePerSecond),
-- offline earnings on join (EconomyRules.offlineEarnings from data.lastOnline) + an
-- "OfflineEarnings" event for the Welcome back card, storage overflow after a run.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Market = require(Shared.Config.Market)
local EconomyRules = require(Shared.EconomyRules)
local DataService = require(script.Parent.DataService)
local ExpeditionService = require(script.Parent.ExpeditionService)

local EconomyService = {}

type SellResult = { ok: boolean, coins: number?, sold: number?, reason: string? }

function EconomyService.board(): { EconomyRules.DemandEntry }
	return EconomyRules.demandBoard(EconomyRules.slotAt(workspace:GetServerTimeNow()))
end

function EconomyService.sellValue(player: Player, uid: string): number?
	local data = DataService.get(player)
	local owned = data and data.creatures[uid]
	if not owned then
		return nil
	end
	return EconomyRules.sellPrice(owned, EconomyService.board())
end

-- Removes the creatures and pays for them. Caller has validated the uids.
local function sell(player: Player, data: any, uids: { string }): number
	local board = EconomyService.board()
	local total = 0
	local removed: { [string]: boolean } = {}
	for _, uid in uids do
		local owned = data.creatures[uid]
		if owned then
			total += EconomyRules.sellPrice(owned, board)
			data.creatures[uid] = nil
			removed[uid] = true
		end
	end
	-- sold creatures leave the habitat too
	local placed = data.habitat and data.habitat.placed
	local habitatChanged = false
	if placed then
		for i = #placed, 1, -1 do
			if removed[placed[i]] then
				table.remove(placed, i)
				habitatChanged = true
			end
		end
	end
	DataService.changed(player, "creatures")
	if habitatChanged then
		DataService.changed(player, "habitat")
	end
	if total > 0 then
		DataService.addCoins(player, total)
	end
	return total
end

function EconomyService.autoSell(player: Player, uids: { string }): number
	local data = DataService.get(player)
	if not data then
		return 0
	end
	return sell(player, data, uids)
end

local function onSellCreatures(player: Player, uids: unknown): SellResult
	if type(uids) ~= "table" then
		return { ok = false, reason = "bad" }
	end
	local list = uids :: { any }
	local n = #list
	if n == 0 then
		return { ok = false, reason = "bad" }
	end
	if n > Market.maxPerSale then
		return { ok = false, reason = "too_many" }
	end
	-- only an array of strings: no holes, no extra keys
	local count = 0
	for _ in list do
		count += 1
	end
	if count ~= n then
		return { ok = false, reason = "bad" }
	end
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "busy" }
	end
	local seen: { [string]: boolean } = {}
	local clean: { string } = {}
	for i = 1, n do
		local uid = list[i]
		if type(uid) ~= "string" or #uid > 64 or seen[uid] then
			return { ok = false, reason = "bad" }
		end
		if not data.creatures[uid] then
			return { ok = false, reason = "not_owned" }
		end
		seen[uid] = true
		table.insert(clean, uid)
	end
	local coins = sell(player, data, clean)
	return { ok = true, coins = coins, sold = #clean }
end

function EconomyService.init()
	Net.on("SellCreatures", onSellCreatures)
end

return EconomyService
