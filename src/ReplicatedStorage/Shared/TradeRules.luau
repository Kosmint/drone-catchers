--!strict
-- TradeRules (Stage 7.5 #300): pure offer / gift validation and the atomic swap, shared by the future
-- TradeService and the trade UI. No services, remotes or DataStore: plain tables plus `now`.
-- Covered by scripts/tests/TradeRules.spec.luau.
--   * gateReason: server kill switch (Config/Trade.enabled), TradeCancel always allowed.
--   * policyAllows: Roblox paid-item trading rule, fails closed.
--   * lockedUids / canOffer / canReceive: what may move and whether the receiver has room.
--   * giftsLeft / recordGift: daily gift counter (UTC day).
--   * cooldownLeft: whole seconds left on the after-trade cooldown.
--   * applyTrade: validates BOTH sides first, then mutates; idempotent per tradeId. A gift is a trade
--     with an empty giveB.

local Shared = script.Parent
local EconomyRules = require(Shared.EconomyRules)
local EvolutionRules = require(Shared.EvolutionRules)
local StationRules = require(Shared.StationRules)
local Trade = require(Shared.Config.Trade)

local TradeRules = {}

-- Never tradable, by design (they are numbers on the profile, not creatures). Explicit so nobody adds
-- one to an offer format by accident: coins, potions, research, expansions, Brewery essence.
TradeRules.NOT_TRADABLE = { "coins", "potions", "research", "expansions", "essence" } :: { string }

local SECONDS_PER_DAY = 86400

-- appliedTrades (the replay guard) keeps every id younger than this, even past Trade.appliedKept
TradeRules.APPLIED_MIN_AGE = 30 * SECONDS_PER_DAY
-- hard size ceiling for appliedTrades (profile size); past it the oldest go regardless of age
TradeRules.APPLIED_MAX = 5000

-- Server kill switch (Config/Trade.enabled). Returns the refusal reason, or nil when `action` may run.
-- TradeCancel always passes so nothing can get stuck open. Anything but `true` counts as off.
function TradeRules.gateReason(enabled: unknown, action: string): string?
	if action == "TradeCancel" or enabled == true then
		return nil
	end
	return "disabled"
end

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

local function sentToday(data: any, now: number): number
	local t = if typeof(data) == "table" then data.trade else nil
	if typeof(t) == "table" and t.giftsDay == utcDay(now) and typeof(t.giftsSent) == "number" then
		local sent = t.giftsSent
		if sent ~= sent then
			return 0 -- NaN
		end
		return math.clamp(sent, 0, Trade.giftsPerDay)
	end
	return 0
end

-- Read-only. A missing `data.trade` counts as 0 sent; a new UTC day resets the counter. A corrupt
-- giftsSent (negative / NaN) is clamped to 0..giftsPerDay so a broken save can't grant extra gifts.
function TradeRules.giftsLeft(data: any, now: number): number
	return Trade.giftsPerDay - sentToday(data, now)
end

-- Whole seconds (rounded up) until `untilAt`; 0 when there is no cooldown, it is over, or either
-- value is not a finite number. Used for the after-trade cooldown (Trade.afterTradeCooldown).
function TradeRules.cooldownLeft(untilAt: number?, now: number): number
	if untilAt == nil or untilAt ~= untilAt or now ~= now or math.abs(untilAt) == math.huge then
		return 0
	end
	local left = untilAt - now
	if left <= 0 or left == math.huge then
		return 0
	end
	return math.ceil(left)
end

-- Counts one sent gift against today's limit (call after a successful gift). Returns false at the limit.
function TradeRules.recordGift(data: any, now: number): boolean
	if TradeRules.giftsLeft(data, now) <= 0 then
		return false
	end
	local sent = sentToday(data, now)
	if typeof(data.trade) ~= "table" then
		data.trade = {}
	end
	data.trade.giftsDay = utcDay(now)
	data.trade.giftsSent = sent + 1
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
	-- applied ids outlive the visible records (Trade.appliedKept) so an old replay is still recognised.
	-- Beyond appliedKept the oldest go, but never one younger than APPLIED_MIN_AGE (review L3: a side
	-- left pending while its player keeps trading must still be recognised when it replays at the next
	-- join), unless the map is past the APPLIED_MAX size ceiling.
	local count = #ids
	if count > Trade.appliedKept then
		table.sort(ids, function(a, b)
			if applied[a] ~= applied[b] then
				return applied[a] < applied[b]
			end
			return a < b
		end)
		local cutoff = now - TradeRules.APPLIED_MIN_AGE
		for _, id in ids do
			if count <= Trade.appliedKept then
				break
			end
			if applied[id] >= cutoff and count <= TradeRules.APPLIED_MAX then
				break -- sorted oldest first: everything after this one is young too
			end
			if id ~= tradeId then
				applied[id] = nil
				count -= 1
			end
		end
	end
end

local function copyList(list: { string }): { string }
	return table.clone(list)
end

local function deepCopy(v: any): any
	if typeof(v) ~= "table" then
		return v
	end
	local out = {}
	for k, x in v do
		out[k] = deepCopy(x)
	end
	return out
end

local function sortedKeys(map: { [string]: any }): { string }
	local keys: { string } = {}
	for uid in map do
		table.insert(keys, uid)
	end
	table.sort(keys)
	return keys
end

-- One side of a trade on ONE profile. Used by applyTrade (twice) and by journal recovery, where the
-- partner may be offline or on another server. `gotCreatures` holds the full creature tables (the
-- receiving server can't read the giver's profile). Idempotent via appliedTrades[tradeId]. Validates
-- first, then mutates: every `gave` uid must exist, no `got` uid may. Locks and storage are not
-- re-checked (the trade is already committed). `now` is the trade's time (the visible record);
-- `appliedAt` (default `now`) stamps the replay guard: recovery passes the real apply time, so an old
-- trade recovered today is kept APPLIED_MIN_AGE from today.
function TradeRules.applySide(
	data: any,
	tradeId: string,
	gaveUids: { string },
	gotCreatures: { [string]: any },
	partnerUserId: number,
	now: number,
	appliedAt: number?
): (boolean, string?)
	if typeof(tradeId) ~= "string" or tradeId == "" then
		return false, "bad_trade_id"
	end
	if typeof(data) ~= "table" or typeof(data.creatures) ~= "table" then
		return false, "bad_profile"
	end
	if typeof(data.appliedTrades) == "table" and data.appliedTrades[tradeId] ~= nil then
		return true, nil
	end
	if typeof(gaveUids) ~= "table" or typeof(gotCreatures) ~= "table" then
		return false, "bad_offer"
	end
	local ok, reason = checkOwned(data, gaveUids)
	if not ok then
		return false, reason
	end
	for uid, c in gotCreatures do
		if typeof(uid) ~= "string" or typeof(c) ~= "table" then
			return false, "bad_offer"
		end
		if data.creatures[uid] ~= nil then
			return false, "uid_collision"
		end
	end
	-- all checks passed: mutate
	for _, uid in gaveUids do
		data.creatures[uid] = nil
	end
	for uid, c in gotCreatures do
		data.creatures[uid] = deepCopy(c)
		-- the Modifier Infuser remembers a traded-in modifier even if it is traded away again (#421)
		StationRules.noteModifiers(data, c.modifiers)
	end
	pushRecord(
		data,
		{ id = tradeId, partner = partnerUserId, gave = copyList(gaveUids), got = sortedKeys(gotCreatures), at = now },
		tradeId,
		appliedAt or now
	)
	return true, nil
end

-- Shared by applyTrade and journalEntry. Returns (ok, reason, alreadyDone); alreadyDone = both profiles
-- already hold the tradeId.
local function validateTrade(
	dataA: any,
	dataB: any,
	tradeId: string,
	giveA: { string },
	giveB: { string }
): (boolean, string?, boolean)
	if typeof(tradeId) ~= "string" or tradeId == "" then
		return false, "bad_trade_id", false
	end
	if typeof(dataA) ~= "table" or typeof(dataB) ~= "table" or dataA == dataB then
		return false, "bad_profile", false
	end
	local doneA = typeof(dataA.appliedTrades) == "table" and dataA.appliedTrades[tradeId] ~= nil
	local doneB = typeof(dataB.appliedTrades) == "table" and dataB.appliedTrades[tradeId] ~= nil
	if doneA and doneB then
		return true, nil, true
	elseif doneA or doneB then
		return false, "half_applied", false
	end

	if typeof(giveA) ~= "table" or typeof(giveB) ~= "table" then
		return false, "bad_offer", false
	end
	if #giveA == 0 and #giveB == 0 then
		return false, "empty_trade", false
	end
	if #giveA > Trade.maxOfferItems or #giveB > Trade.maxOfferItems then
		return false, "too_many", false
	end
	for _, side in { { dataA, giveA }, { dataB, giveB } } do
		local data, uids = side[1], side[2]
		local ok, reason = checkOwned(data, uids)
		if not ok then
			return false, reason, false
		end
		local locked = TradeRules.lockedUids(data, nil)
		for _, uid in uids do
			if locked[uid] then
				return false, locked[uid], false
			end
		end
	end
	for _, uid in giveA do
		if dataB.creatures[uid] ~= nil then
			return false, "uid_collision", false
		end
	end
	for _, uid in giveB do
		if dataA.creatures[uid] ~= nil then
			return false, "uid_collision", false
		end
	end
	local okB, reasonB = TradeRules.canReceive(dataB, #giveA, #giveB)
	if not okB then
		return false, reasonB, false
	end
	local okA, reasonA = TradeRules.canReceive(dataA, #giveB, #giveA)
	if not okA then
		return false, reasonA, false
	end
	return true, nil, false
end

local function snapshot(data: any, uids: { string }): { [string]: any }
	local out: { [string]: any } = {}
	for _, uid in uids do
		out[uid] = deepCopy(data.creatures[uid])
	end
	return out
end

-- Committed-journal payload (both sides' full creature snapshots), built after the same validation as
-- applyTrade. Does not mutate. Returns (ok, reason, entry). `a` / `b` are what each side feeds to
-- applySide: gave = uids leaving, got = creature tables arriving, partner = the other userId.
function TradeRules.journalEntry(
	dataA: any,
	dataB: any,
	tradeId: string,
	giveA: { string },
	giveB: { string },
	userIdA: number,
	userIdB: number,
	now: number
): (boolean, string?, any?)
	local ok, reason, done = validateTrade(dataA, dataB, tradeId, giveA, giveB)
	if not ok then
		return false, reason, nil
	end
	if done then
		return false, "already_applied", nil
	end
	local entry = {
		id = tradeId,
		at = now,
		a = { userId = userIdA, partner = userIdB, gave = copyList(giveA), got = snapshot(dataB, giveB) },
		b = { userId = userIdB, partner = userIdA, gave = copyList(giveB), got = snapshot(dataA, giveA) },
	}
	return true, nil, entry
end

-- Moves giveA creatures A -> B and giveB creatures B -> A, unchanged (same uid, stage, modifiers, size,
-- caughtAt, origin). Everything is validated before anything mutates; on refusal nothing changes.
-- Single mutate path: two applySide calls.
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
	local ok, reason, done = validateTrade(dataA, dataB, tradeId, giveA, giveB)
	if not ok then
		return false, reason
	end
	if done then
		return true, nil
	end
	local toA = snapshot(dataB, giveB)
	local toB = snapshot(dataA, giveA)
	local okA, reasonA = TradeRules.applySide(dataA, tradeId, giveA, toA, userIdB, now)
	if not okA then
		return false, reasonA
	end
	local okB, reasonB = TradeRules.applySide(dataB, tradeId, giveB, toB, userIdA, now)
	if not okB then
		return false, reasonB
	end
	return true, nil
end

return TradeRules
