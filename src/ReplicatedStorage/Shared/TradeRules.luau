--!strict
-- TradeRules (Stage 7.5 #300): pure offer / gift validation and the atomic swap, shared by the future
-- TradeService and the trade UI. No services, remotes or DataStore: plain tables plus `now`.
-- Covered by scripts/tests/TradeRules.spec.luau.
--   * policyAllows: Roblox paid-item trading rule, fails closed.
--   * lockedUids / canOffer / canReceive: what may move and whether the receiver has room.
--   * giftsLeft / recordGift: daily gift counter (UTC day).
--   * applyTrade: validates BOTH sides first, then mutates; idempotent per tradeId. A gift is a trade
--     with an empty giveB.

local Shared = script.Parent
local EconomyRules = require(Shared.EconomyRules)
local EvolutionRules = require(Shared.EvolutionRules)
local Trade = require(Shared.Config.Trade)

local TradeRules = {}

-- Never tradable, by design (they are numbers on the profile, not creatures). Explicit so nobody adds
-- one to an offer format by accident: coins, potions, research, expansions, Brewery essence.
TradeRules.NOT_TRADABLE = { "coins", "potions", "research", "expansions", "essence" } :: { string }

local SECONDS_PER_DAY = 86400

function TradeRules.policyAllows(info: any): boolean
	return typeof(info) == "table" and info.IsPaidItemTradingAllowed == true
end

-- uid -> reason. Priority when several apply: evolving, companion, habitat, cargo, robux, offered.
function TradeRules.lockedUids(data: any, extraLocked: { [string]: boolean }?): { [string]: string }
	local locked: { [string]: string } = {}
	local function add(uid: string, reason: string)
		if locked[uid] == nil then
			locked[uid] = reason
		end
	end
	if typeof(data) == "table" and typeof(data.creatures) == "table" then
		for uid in EvolutionRules.evolvingUidSet(data) do
			add(uid, "evolving")
		end
		for uid in EvolutionRules.equippedCompanionSet(data) do
			add(uid, "companion")
		end
		for uid in EvolutionRules.habitatSet(data) do
			add(uid, "habitat")
		end
		for uid, owned in data.creatures do
			if typeof(uid) == "string" and typeof(owned) == "table" then
				if owned.inCargo == true then
					add(uid, "cargo")
				end
				if owned.origin == "robux" then
					add(uid, "robux")
				end
			end
		end
	end
	if extraLocked then
		for uid, on in extraLocked do
			if on then
				add(uid, "offered")
			end
		end
	end
	return locked
end

-- Shared by canOffer and applyTrade: uid list must be distinct strings of creatures the profile owns.
local function checkOwned(data: any, uids: any): (boolean, string?)
	if typeof(uids) ~= "table" then
		return false, "bad_offer"
	end
	local creatures = if typeof(data) == "table" then data.creatures else nil
	if typeof(creatures) ~= "table" then
		return false, "unknown_creature"
	end
	local seen: { [string]: boolean } = {}
	for _, uid in uids do
		if typeof(uid) ~= "string" then
			return false, "bad_offer"
		end
		if seen[uid] then
			return false, "duplicate"
		end
		seen[uid] = true
		if typeof(creatures[uid]) ~= "table" then
			return false, "unknown_creature"
		end
	end
	return true, nil
end

function TradeRules.canOffer(
	data: any,
	uids: { string },
	extraLocked: { [string]: boolean }?,
	inRun: boolean
): (boolean, string?)
	if inRun then
		return false, "in_run"
	end
	if typeof(uids) ~= "table" then
		return false, "bad_offer"
	end
	if #uids > Trade.maxOfferItems then
		return false, "too_many"
	end
	local ok, reason = checkOwned(data, uids)
	if not ok then
		return false, reason
	end
	local locked = TradeRules.lockedUids(data, extraLocked)
	for _, uid in uids do
		if locked[uid] then
			return false, locked[uid]
		end
	end
	return true, nil
end

-- Room = cap - (owned - outgoing). A full receiver is refused; nothing is ever auto-sold.
function TradeRules.canReceive(data: any, incomingCount: number, outgoingCount: number): (boolean, string?)
	local creatures = if typeof(data) == "table" and typeof(data.creatures) == "table" then data.creatures else {}
	local owned = EconomyRules.creatureCount(creatures)
	local room = EconomyRules.storageCap(data) - (owned - outgoingCount)
	if incomingCount > room then
		return false, "storage_full"
	end
	return true, nil
end

local function utcDay(now: number): number
	return math.floor(now / SECONDS_PER_DAY)
end

-- Read-only. A missing `data.trade` counts as 0 sent; a new UTC day resets the counter.
function TradeRules.giftsLeft(data: any, now: number): number
	local t = if typeof(data) == "table" then data.trade else nil
	local sent = 0
	if typeof(t) == "table" and t.giftsDay == utcDay(now) and typeof(t.giftsSent) == "number" then
		sent = t.giftsSent
	end
	return math.max(0, Trade.giftsPerDay - sent)
end

-- Counts one sent gift against today's limit (call after a successful gift). Returns false at the limit.
function TradeRules.recordGift(data: any, now: number): boolean
	if TradeRules.giftsLeft(data, now) <= 0 then
		return false
	end
	if typeof(data.trade) ~= "table" then
		data.trade = {}
	end
	local day = utcDay(now)
	if data.trade.giftsDay ~= day then
		data.trade.giftsDay = day
		data.trade.giftsSent = 0
	end
	data.trade.giftsSent = (data.trade.giftsSent or 0) + 1
	return true
end

local function appliedOf(data: any): { [string]: number }
	if typeof(data.appliedTrades) ~= "table" then
		data.appliedTrades = {}
	end
	return data.appliedTrades
end

local function pushRecord(data: any, record: any, tradeId: string, now: number)
	if typeof(data.tradeRecords) ~= "table" then
		data.tradeRecords = {}
	end
	table.insert(data.tradeRecords, record)
	while #data.tradeRecords > Trade.recordsKept do
		table.remove(data.tradeRecords, 1)
	end
	local applied = appliedOf(data)
	applied[tradeId] = now
	local ids: { string } = {}
	for id in applied do
		table.insert(ids, id)
	end
	if #ids > Trade.recordsKept then
		table.sort(ids, function(a, b)
			if applied[a] ~= applied[b] then
				return applied[a] < applied[b]
			end
			return a < b
		end)
		for i = 1, #ids - Trade.recordsKept do
			if ids[i] ~= tradeId then
				applied[ids[i]] = nil
			end
		end
	end
end

local function copyList(list: { string }): { string }
	return table.clone(list)
end

-- Moves giveA creatures A -> B and giveB creatures B -> A, unchanged (same uid, stage, modifiers, size,
-- caughtAt, origin). Everything is validated before anything mutates; on refusal nothing changes.
function TradeRules.applyTrade(
	dataA: any,
	dataB: any,
	tradeId: string,
	giveA: { string },
	giveB: { string },
	now: number,
	userIdA: number,
	userIdB: number
): (boolean, string?)
	if typeof(tradeId) ~= "string" or tradeId == "" then
		return false, "bad_trade_id"
	end
	if typeof(dataA) ~= "table" or typeof(dataB) ~= "table" or dataA == dataB then
		return false, "bad_profile"
	end
	local doneA = typeof(dataA.appliedTrades) == "table" and dataA.appliedTrades[tradeId] ~= nil
	local doneB = typeof(dataB.appliedTrades) == "table" and dataB.appliedTrades[tradeId] ~= nil
	if doneA and doneB then
		return true, nil
	elseif doneA or doneB then
		return false, "half_applied"
	end

	if typeof(giveA) ~= "table" or typeof(giveB) ~= "table" then
		return false, "bad_offer"
	end
	if #giveA == 0 and #giveB == 0 then
		return false, "empty_trade"
	end
	if #giveA > Trade.maxOfferItems or #giveB > Trade.maxOfferItems then
		return false, "too_many"
	end
	for _, side in { { dataA, giveA }, { dataB, giveB } } do
		local data, uids = side[1], side[2]
		local ok, reason = checkOwned(data, uids)
		if not ok then
			return false, reason
		end
		local locked = TradeRules.lockedUids(data, nil)
		for _, uid in uids do
			if locked[uid] then
				return false, locked[uid]
			end
		end
	end
	for _, uid in giveA do
		if dataB.creatures[uid] ~= nil then
			return false, "uid_collision"
		end
	end
	for _, uid in giveB do
		if dataA.creatures[uid] ~= nil then
			return false, "uid_collision"
		end
	end
	local okB, reasonB = TradeRules.canReceive(dataB, #giveA, #giveB)
	if not okB then
		return false, reasonB
	end
	local okA, reasonA = TradeRules.canReceive(dataA, #giveB, #giveA)
	if not okA then
		return false, reasonA
	end

	-- all checks passed: mutate
	local moveA: { [string]: any } = {}
	local moveB: { [string]: any } = {}
	for _, uid in giveA do
		moveA[uid] = dataA.creatures[uid]
		dataA.creatures[uid] = nil
	end
	for _, uid in giveB do
		moveB[uid] = dataB.creatures[uid]
		dataB.creatures[uid] = nil
	end
	for uid, c in moveA do
		dataB.creatures[uid] = c
	end
	for uid, c in moveB do
		dataA.creatures[uid] = c
	end
	pushRecord(
		dataA,
		{ id = tradeId, partner = userIdB, gave = copyList(giveA), got = copyList(giveB), at = now },
		tradeId,
		now
	)
	pushRecord(
		dataB,
		{ id = tradeId, partner = userIdA, gave = copyList(giveB), got = copyList(giveA), at = now },
		tradeId,
		now
	)
	return true, nil
end

return TradeRules
