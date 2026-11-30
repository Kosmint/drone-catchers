--!strict
-- TradeStore (Stage 7.5 #306): the trade journal DataStore and the two flows that use it.
-- The only DataStore access besides DataService (plan/00_GAME_DESIGN.md §12d). UpdateAsync only,
-- with DataRetry's backoff. Value transforms are the pure helpers in Shared/TradeJournal.
--
-- Store "TradeJournal_v1" ("_studio" suffix in Studio):
--   <tradeId>          committed entry (TradeRules.journalEntry + state + per-side applied/failed),
--                      written only if absent
--   pending_<userId>   tradeIds that user still has to apply (deduped list)
--
-- Every function takes the store, so DataStressService can drive the same code against its own
-- store with fake users. TradeService passes TradeStore.live().
--
-- COMMIT (TradeStore.commit; both players on this server, their profiles loaded here):
--   1. re-validate with TradeRules.journalEntry on the live profiles (gift: gifts left too)
--   2. write the journal entry as "prepared"; on failure nothing changed -> refuse
--   3. add the tradeId to pending_<A> and pending_<B>; on failure cancel the entry -> refuse
--   4. promote prepared -> committed; fails if a recovery elsewhere cancelled it -> refuse
--   5. after those yields: same profile tables still loaded, caller's checks (beforeApply),
--      journalEntry again with identical snapshots, and a dry run of both applySides on copies.
--      Any difference cancels the entry (unless a side was already claimed elsewhere) -> refuse
--   6. TradeRules.applySide on A and B in memory (gift: + recordGift on the sender), afterApply
--   7. save A, B; after each successful save mark that side applied and remove it from pending
-- RECOVERY (TradeStore.recover, run by DataService on load before Loaded fires):
--   for each pending id: read the entry; prepared -> cancel it (a commit still in flight then fails
--   its promote); committed + this side not applied -> claim the side, then applySide (idempotent);
--   save the profile once if anything changed; then mark applied / failed and drop from pending.
--   A failed read keeps the id pending (retried next load); a refusal is marked failed for a human.

local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local TradeRules = require(Shared.TradeRules)
local TradeJournal = require(Shared.TradeJournal)
local DataRetry = require(script.Parent.DataRetry)

local STORE_NAME = if RunService:IsStudio() then "TradeJournal_v1_studio" else "TradeJournal_v1"
local ATTEMPTS = 4

local TradeStore = {}
TradeStore.STORE_NAME = STORE_NAME

local liveStore: DataStore? = nil
local liveTried = false

-- The real journal store, or nil when DataStores are unavailable (then trading is refused).
function TradeStore.live(): DataStore?
	if not liveTried then
		liveTried = true
		local ok, result = pcall(function()
			return DataStoreService:GetDataStore(STORE_NAME)
		end)
		if ok then
			liveStore = result
		else
			warn("[TradeStore] journal DataStore unavailable: " .. tostring(result))
		end
	end
	return liveStore
end

----------------------------------------------------------------------------
-- store primitives (each one UpdateAsync with retries)
----------------------------------------------------------------------------
local function update(st: DataStore, key: string, label: string, transform: (any) -> any?): (boolean, any)
	local seen: any = nil
	local ok, err = DataRetry.withRetry(ATTEMPTS, "[TradeStore] " .. label .. " " .. key, function()
		st:UpdateAsync(key, function(old: any)
			seen = old
			return transform(old)
		end)
		return nil
	end)
	if not ok then
		return false, err
	end
	return true, seen
end

-- "ok" written, "exists" an entry with this id was already there (nothing written), "error".
function TradeStore.writeEntry(st: DataStore, entry: any): "ok" | "exists" | "error"
	local exists = false
	local ok = update(st, entry.id, "write", function(old: any)
		exists = old ~= nil
		if exists then
			return nil
		end
		return TradeJournal.prepared(entry)
	end)
	if not ok then
		return "error"
	end
	return if exists then "exists" else "ok"
end

-- (true, entry or nil) or (false, err). Reads through UpdateAsync without writing.
function TradeStore.readEntry(st: DataStore, tradeId: string): (boolean, any)
	return update(st, tradeId, "read", function()
		return nil
	end)
end

function TradeStore.addPending(st: DataStore, userId: number, tradeId: string): boolean
	return (
		update(st, TradeJournal.pendingKey(userId), "add", function(old: any)
			return TradeJournal.addPending(old, tradeId)
		end)
	)
end

function TradeStore.removePending(st: DataStore, userId: number, tradeId: string): boolean
	return (
		update(st, TradeJournal.pendingKey(userId), "remove", function(old: any)
			if old == nil then
				return nil
			end
			return TradeJournal.removePending(old, tradeId)
		end)
	)
end

-- (true, clean list) or (false, {}). A corrupt stored list is rewritten clean in the same call.
function TradeStore.readPending(st: DataStore, userId: number): (boolean, { string })
	local list: { string } = {}
	local ok = update(st, TradeJournal.pendingKey(userId), "pending", function(old: any)
		local clean, changed = TradeJournal.cleanPending(old)
		list = clean
		if changed then
			warn(`[TradeStore] repaired pending list of {userId}`)
			return clean
		end
		return nil
	end)
	return ok, if ok then list else {}
end

function TradeStore.markSide(st: DataStore, tradeId: string, userId: number, status: string, reason: string?): boolean
	return (
		update(st, tradeId, "mark", function(old: any)
			return TradeJournal.markSide(old, userId, status, reason)
		end)
	)
end

-- prepared -> committed. true only when this call (or an earlier retry of it) left it committed.
function TradeStore.promote(st: DataStore, tradeId: string): boolean
	local after: any = nil
	local ok = update(st, tradeId, "promote", function(old: any)
		local nextValue = TradeJournal.promote(old)
		after = nextValue or old
		return nextValue
	end)
	return ok and typeof(after) == "table" and after.state == "committed"
end

-- Cancel an entry nobody claimed / applied. "cancelled" (now or already, or missing), "stands" (a side
-- was claimed or applied: the trade goes through, recovery finishes it), "error" (store failure).
function TradeStore.cancel(st: DataStore, tradeId: string): "cancelled" | "stands" | "error"
	local after: any = nil
	local ok = update(st, tradeId, "cancel", function(old: any)
		local nextValue = TradeJournal.cancel(old)
		after = nextValue or old
		return nextValue
	end)
	if not ok then
		return "error"
	end
	if after == nil or not TradeJournal.validEntry(after) or after.state == "cancelled" then
		return "cancelled"
	end
	return "stands"
end

-- Claim userId's side before recovery applies it. (ok, entry after the call).
function TradeStore.claim(st: DataStore, tradeId: string, userId: number): (boolean, any)
	local after: any = nil
	local ok = update(st, tradeId, "claim", function(old: any)
		local nextValue = TradeJournal.claim(old, userId)
		after = nextValue or old
		return nextValue
	end)
	return ok, after
end

----------------------------------------------------------------------------
-- recovery
----------------------------------------------------------------------------
export type RecoveryReport = { applied: number, failed: number, kept: number, dropped: number }

-- Applies every committed trade still pending for userId to `data` (in place). A prepared entry (a
-- commit that never finished) is cancelled first; if it can't be cancelled because the trade stands,
-- it is applied like a committed one. Each side is claimed before it is applied. `save` persists the
-- profile (returns true on success); it runs once, only if something changed, before the journal is
-- marked. Never errors on corrupt store values; never invents or deletes creatures to "fix" a trade.
function TradeStore.recover(st: DataStore, userId: number, data: any, save: () -> boolean): RecoveryReport
	local report: RecoveryReport = { applied = 0, failed = 0, kept = 0, dropped = 0 }
	local okList, ids = TradeStore.readPending(st, userId)
	if not okList then
		warn(`[TradeStore] recovery: pending list of {userId} unreadable; retried next load`)
		return report
	end
	local marks: { { id: string, status: string, reason: string? } } = {}
	local changed = false
	for _, tradeId in ids do
		local okRead, entry = TradeStore.readEntry(st, tradeId)
		if not okRead then
			report.kept += 1 -- stays pending, retried on the next load
			continue
		end
		local action, side = TradeJournal.recoveryAction(entry, userId)
		if action == "prepared" then
			local result = TradeStore.cancel(st, tradeId)
			if result == "error" then
				report.kept += 1
				continue
			elseif result == "cancelled" then
				action = "drop"
			else
				okRead, entry = TradeStore.readEntry(st, tradeId)
				if not okRead then
					report.kept += 1
					continue
				end
				action, side = TradeJournal.recoveryAction(entry, userId)
			end
		end
		if action == "apply" then
			local okClaim, after = TradeStore.claim(st, tradeId, userId)
			if not okClaim then
				report.kept += 1
				continue
			end
			entry = after
			action, side = TradeJournal.recoveryAction(entry, userId)
		end
		if action ~= "apply" or side == nil then
			if not TradeJournal.validEntry(entry) then
				warn(`[TradeStore] recovery: journal entry {tradeId} missing or corrupt; dropped from pending`)
			end
			report.dropped += 1
			TradeStore.removePending(st, userId, tradeId)
			continue
		end
		local already = typeof(data.appliedTrades) == "table" and data.appliedTrades[tradeId] ~= nil
		local ok, reason = TradeRules.applySide(data, tradeId, side.gave, side.got, side.partner, entry.at)
		if ok then
			changed = changed or not already
			report.applied += 1
			table.insert(marks, { id = tradeId, status = "applied" })
		else
			warn(`[TradeStore] recovery: trade {tradeId} refused for {userId}: {reason}; kept for a human`)
			report.failed += 1
			table.insert(marks, { id = tradeId, status = "failed", reason = reason })
		end
	end
	if changed and not save() then
		-- in memory it is applied (idempotent); the ids stay pending and are marked on the next load
		warn(`[TradeStore] recovery: profile save for {userId} failed; journal left pending`)
		report.kept += #marks
		return report
	end
	for _, m in marks do
		if TradeStore.markSide(st, m.id, userId, m.status, m.reason) then
			TradeStore.removePending(st, userId, m.id)
		end
	end
	return report
end

----------------------------------------------------------------------------
-- commit
----------------------------------------------------------------------------
export type Party = {
	userId: number,
	get: () -> any?, -- the live profile table, or nil when unloaded
	save: () -> boolean,
}

export type CommitArgs = {
	tradeId: string,
	a: Party, -- giver of giveA (the gift sender)
	b: Party,
	giveA: { string },
	giveB: { string }, -- {} for a gift
	gift: boolean,
	now: number,
	-- live checks after the store writes (session still open, nobody in a run); a reason refuses
	beforeApply: (() -> string?)?,
	-- runs right after the in-memory apply, before the saves (replication)
	afterApply: ((any, any) -> ())?,
	-- DataStressService only: stop early to simulate a crash ("prepared" = after step 3 with the
	-- entry still prepared, "pending" = after the promote, "saveA" = after A's save + mark)
	stopAfter: string?,
}

local function deepEqual(x: any, y: any): boolean
	if typeof(x) ~= typeof(y) then
		return false
	end
	if typeof(x) ~= "table" then
		return x == y
	end
	for k, v in x do
		if not deepEqual(v, y[k]) then
			return false
		end
	end
	for k in y do
		if x[k] == nil then
			return false
		end
	end
	return true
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

local function dropPending(st: DataStore, args: CommitArgs)
	TradeStore.removePending(st, args.a.userId, args.tradeId)
	TradeStore.removePending(st, args.b.userId, args.tradeId)
end

local function finishSide(st: DataStore, tradeId: string, party: Party)
	if party.save() then
		if TradeStore.markSide(st, tradeId, party.userId, "applied") then
			TradeStore.removePending(st, party.userId, tradeId)
		end
	else
		warn(`[TradeStore] save after trade {tradeId} failed for {party.userId}; recovery finishes it`)
	end
end

-- The last checks failed but the entry is committed. Cancel it; if a side was already claimed by a
-- recovery elsewhere the trade stands: apply it here for every party still loaded with the same
-- profile, the rest recovers on load.
local function undoCommitted(st: DataStore, args: CommitArgs, entry: any, loaded: { [string]: any }, why: string)
	local result = TradeStore.cancel(st, args.tradeId)
	if result == "cancelled" then
		dropPending(st, args)
		return
	end
	if result == "error" then
		warn(`[TradeStore] could not cancel trade {args.tradeId} ({why}); recovery decides it on the next loads`)
		return
	end
	warn(`[TradeStore] trade {args.tradeId} stands (a side was claimed elsewhere); finishing loaded sides`)
	local sides: { { key: string, party: Party } } = { { key = "a", party = args.a }, { key = "b", party = args.b } }
	for _, item in sides do
		local key, party = item.key, item.party
		local data = loaded[key]
		if data ~= nil and party.get() == data then
			local side = entry[key]
			if TradeRules.applySide(data, args.tradeId, side.gave, side.got, side.partner, args.now) then
				finishSide(st, args.tradeId, party)
			end
		end
	end
end

-- (ok, reason). ok = the trade is applied in memory (the saves may still have failed: recovery
-- covers that). On refusal nothing changed in either profile.
function TradeStore.commit(st: DataStore, args: CommitArgs): (boolean, string?)
	local tradeId = args.tradeId
	local dataA, dataB = args.a.get(), args.b.get()
	if dataA == nil or dataB == nil then
		return false, "left"
	end
	local function validate(): (string?, any?)
		if args.gift and TradeRules.giftsLeft(dataA, args.now) <= 0 then
			return "gift_limit", nil
		end
		local ok, reason, entry = TradeRules.journalEntry(
			dataA,
			dataB,
			tradeId,
			args.giveA,
			args.giveB,
			args.a.userId,
			args.b.userId,
			args.now
		)
		if not ok or entry == nil then
			return reason or "invalid", nil
		end
		return nil, entry
	end
	-- 1. validate against the live profiles
	local why, entry = validate()
	if why or entry == nil then
		return false, why or "invalid"
	end
	-- 2. journal entry (prepared)
	local written = TradeStore.writeEntry(st, entry)
	if written ~= "ok" then
		return false, if written == "exists" then "duplicate_id" else "store_error"
	end
	-- 3. pending index for both players
	local okA = TradeStore.addPending(st, args.a.userId, tradeId)
	local okB = okA and TradeStore.addPending(st, args.b.userId, tradeId)
	if not (okA and okB) then
		if TradeStore.cancel(st, tradeId) == "cancelled" then
			dropPending(st, args)
		end
		return false, "store_error"
	end
	if args.stopAfter == "prepared" then
		return true, "stopped"
	end
	-- 4. prepared -> committed. Fails if a recovery elsewhere cancelled it (a player left + rejoined).
	if not TradeStore.promote(st, tradeId) then
		if TradeStore.cancel(st, tradeId) == "cancelled" then
			dropPending(st, args)
		end
		return false, "cancelled"
	end
	if args.stopAfter == "pending" then
		return true, "stopped"
	end
	-- 5. the writes yielded: re-check everything before touching the profiles. No yield from here
	-- until the saves, so nothing can change between this check and the apply.
	local last: string? = nil
	if args.a.get() ~= dataA or args.b.get() ~= dataB then
		last = "left"
	end
	if last == nil and args.beforeApply then
		last = args.beforeApply()
	end
	if last == nil then
		local reasonAgain, again = validate()
		if reasonAgain or again == nil then
			last = reasonAgain or "invalid"
		elseif not (deepEqual(again.a.got, entry.a.got) and deepEqual(again.b.got, entry.b.got)) then
			last = "changed"
		end
	end
	-- dry run on copies: both sides must apply before either real profile changes
	if last == nil then
		local okDryA, rDryA =
			TradeRules.applySide(deepCopy(dataA), tradeId, entry.a.gave, entry.a.got, entry.a.partner, args.now)
		local okDryB, rDryB =
			TradeRules.applySide(deepCopy(dataB), tradeId, entry.b.gave, entry.b.got, entry.b.partner, args.now)
		if not (okDryA and okDryB) then
			last = rDryA or rDryB or "invalid"
		end
	end
	if last then
		undoCommitted(st, args, entry, { a = args.a.get(), b = args.b.get() }, last)
		return false, last
	end
	-- 6. apply in memory (both dry-ran ok just now, same tables, no yield in between)
	TradeRules.applySide(dataA, tradeId, entry.a.gave, entry.a.got, entry.a.partner, args.now)
	TradeRules.applySide(dataB, tradeId, entry.b.gave, entry.b.got, entry.b.partner, args.now)
	if args.gift then
		TradeRules.recordGift(dataA, args.now)
	end
	if args.afterApply then
		args.afterApply(dataA, dataB)
	end
	-- 7. save both, then mark each side applied
	finishSide(st, tradeId, args.a)
	if args.stopAfter == "saveA" then
		return true, "stopped"
	end
	finishSide(st, tradeId, args.b)
	return true, nil
end

return TradeStore
