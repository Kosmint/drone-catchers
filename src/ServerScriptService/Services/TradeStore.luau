--!strict
-- TradeStore (Stage 7.5 #306): the trade journal DataStore and the two flows that use it.
-- The only DataStore access besides DataService (plan/00_GAME_DESIGN.md §12d). UpdateAsync (and
-- RemoveAsync for finished keys) with DataRetry's backoff. Value transforms are the pure helpers in
-- Shared/TradeJournal.
--
-- Store "TradeJournal_v1" ("_studio" suffix in Studio):
--   <tradeId>          entry (TradeRules.journalEntry + state + gift + per-side applied/failed),
--                      written only if absent; removed once cancelled or both sides applied
--   pending_<userId>   tradeIds that user still has to apply (deduped, <= MAX_PENDING; kept as {} when empty)
--   failed_<userId>    sides recovery refused ({ id, reason, at }), for a human (`tradefailed`)
--
-- Every function takes the store, so DataStressService can drive the same code against its own
-- store with fake users. TradeService passes TradeStore.live().
--
-- COMMIT (TradeStore.commit; both players on this server, their profiles loaded here):
--   1. shape (trade: both sides non-empty; gift: one creature, nothing back), same profile tables
--      still loaded + caller's checks (beforeApply), TradeRules.journalEntry on the live profiles
--      (gift: gifts left too). Nothing is written before this passes.
--   2. write the journal entry as "prepared"; on failure nothing changed -> refuse
--   3. add the tradeId to pending_<A> and pending_<B> (a full list refuses); on failure cancel -> refuse
--   4. promote prepared -> committed; fails if a recovery elsewhere cancelled it -> refuse
--   5. after those yields: the step 1 checks again with identical snapshots, and a dry run of both
--      applySides on copies. Any difference cancels the entry; a failing cancel is retried with
--      backoff until it lands or a recovery claimed a side (then the trade stands and is finished
--      here for every party still loaded: apply, gift count, afterApply, save, mark).
--   6. TradeRules.applySide on A and B in memory (gift: + recordGift on the sender), afterApply
--   7. save A, B; after each successful save mark that side applied and remove it from pending
-- RECOVERY (TradeStore.recover, run by DataService on load before Loaded fires):
--   for each pending id: read the entry; prepared -> cancel it only while still prepared (a commit
--   still in flight then fails its promote; if its promote landed first the entry is committed and
--   handled as such, never cancelled); committed + this side not applied -> claim the side, then applySide (idempotent;
--   gift sender: recordGift if it is still the same UTC day); save the profile once if anything
--   changed; then mark applied / failed and drop from pending (a mark on an entry that is no
--   longer committed is logged loudly and listed in failed_<userId>). A refusal is marked failed and listed
--   in failed_<userId>. Any store read / write failure or a failed save sets `incomplete`: DataService
--   then refuses the load (the ids stay pending and are retried on the next join).

local RunService = game:GetService("RunService")
local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local TradeRules = require(Shared.TradeRules)
local TradeJournal = require(Shared.TradeJournal)
local DataRetry = require(script.Parent.DataRetry)

local STORE_NAME = if RunService:IsStudio() then "TradeJournal_v1_studio" else "TradeJournal_v1"
local ATTEMPTS = 4
local UNDO_MAX_WAIT = 60 -- seconds between cancel retries of a committed entry that must not apply
local SECONDS_PER_DAY = 86400

local TradeStore = {}
TradeStore.STORE_NAME = STORE_NAME

local liveStore: DataStore? = nil

-- The real journal store, or nil when DataStores are unavailable (then trading and loading are
-- refused). A failure is not cached: the next call tries again.
function TradeStore.live(): DataStore?
	if liveStore == nil then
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

local function removeKey(st: DataStore, key: string): boolean
	return (
		DataRetry.withRetry(ATTEMPTS, "[TradeStore] remove " .. key, function()
			st:RemoveAsync(key)
			return nil
		end)
	)
end

-- "ok" written (or an earlier attempt of this same write landed), "exists" another entry with this
-- id was already there (nothing written), "error".
function TradeStore.writeEntry(st: DataStore, entry: any): "ok" | "exists" | "error"
	local exists = false
	local ok = update(st, entry.id, "write", function(old: any)
		exists = old ~= nil and not TradeJournal.sameEntry(old, entry)
		if old ~= nil then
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

-- "ok", "full" (MAX_PENDING ids already waiting: refused, nothing written) or "error".
function TradeStore.addPending(st: DataStore, userId: number, tradeId: string): "ok" | "full" | "error"
	local full = false
	local ok = update(st, TradeJournal.pendingKey(userId), "add", function(old: any)
		local list = TradeJournal.addPending(old, tradeId)
		full = list == nil
		return list
	end)
	if not ok then
		return "error"
	end
	return if full then "full" else "ok"
end

-- Drops tradeId from the list. An empty list is kept as {}: RemoveAsync can't be conditional, so
-- deleting the key could also delete an id another server added between the two calls.
function TradeStore.removePending(st: DataStore, userId: number, tradeId: string): boolean
	return (
		update(st, TradeJournal.pendingKey(userId), "remove", function(raw: any)
			if raw == nil then
				return nil
			end
			local list, changed = TradeJournal.cleanPending(raw)
			local i = table.find(list, tradeId)
			if i then
				table.remove(list, i)
				changed = true
			end
			return if changed then list else nil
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

function TradeStore.addFailed(st: DataStore, userId: number, tradeId: string, reason: string, at: number): boolean
	return (
		update(st, TradeJournal.failedKey(userId), "failed", function(old: any)
			return TradeJournal.addFailed(old, tradeId, reason, at)
		end)
	)
end

-- (true, clean list) or (false, {}).
function TradeStore.readFailed(st: DataStore, userId: number): (boolean, { any })
	local ok, raw = update(st, TradeJournal.failedKey(userId), "read failed", function()
		return nil
	end)
	return ok, if ok then TradeJournal.cleanFailed(raw) else {}
end

-- Mark userId's side applied / failed. Removes the entry once it is finished (both sides applied).
-- "ok" = the stored side now carries that status; "not_committed" = the stored entry is not committed
-- (cancelled, missing or not this user's): nothing written, the caller must log it loudly (review L1:
-- a side applied against a cancelled entry is a duplication); "error" = store failure.
function TradeStore.markSide(
	st: DataStore,
	tradeId: string,
	userId: number,
	status: string,
	reason: string?
): "ok" | "not_committed" | "error"
	local after: any = nil
	local ok = update(st, tradeId, "mark", function(old: any)
		local nextValue = TradeJournal.markSide(old, userId, status, reason)
		after = nextValue or old
		return nextValue
	end)
	if not ok then
		return "error"
	end
	if not TradeJournal.sideMarked(after, userId, status) then
		return "not_committed"
	end
	if TradeJournal.finished(after) then
		removeKey(st, tradeId)
	end
	return "ok"
end

-- A side was applied (or refused) here but its journal entry is no longer committed. Should never
-- happen; logged loudly and listed in failed_<userId> so a human can check the profile.
local function reportNotCommitted(st: DataStore, tradeId: string, userId: number, status: string, now: number)
	warn(
		`[TradeStore] !!! trade {tradeId}: side of {userId} was {status} here but the journal entry is not`
			.. " committed (cancelled elsewhere?). Possible duplicate; check this profile."
	)
	TradeStore.addFailed(st, userId, tradeId, "not_committed_" .. status, now)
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

-- Recovery's cancel: acts only while the entry is still "prepared" (review L1). "cancelled" (now or
-- already, or missing), "kept" (it is committed: the promote landed first, so it is claimed and
-- applied like any committed entry), "error" (store failure).
function TradeStore.cancelPrepared(st: DataStore, tradeId: string): "cancelled" | "kept" | "error"
	local after: any = nil
	local ok = update(st, tradeId, "cancel prepared", function(old: any)
		local nextValue = TradeJournal.cancelPrepared(old)
		after = nextValue or old
		return nextValue
	end)
	if not ok then
		return "error"
	end
	if after == nil or not TradeJournal.validEntry(after) or after.state == "cancelled" then
		return "cancelled"
	end
	return "kept"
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

-- A cancelled entry is final: drop it from both pending lists, then remove it.
local function dropCancelled(st: DataStore, tradeId: string, userIdA: number, userIdB: number)
	TradeStore.removePending(st, userIdA, tradeId)
	TradeStore.removePending(st, userIdB, tradeId)
	removeKey(st, tradeId)
end

-- The gift sender's daily count, applied with the trade (commit, "stands" path and recovery). A gift
-- recovered on a later UTC day is not counted against today.
local function countGift(data: any, entry: any, key: string, now: number)
	if
		entry.gift == true
		and key == "a"
		and math.floor(entry.at / SECONDS_PER_DAY) == math.floor(now / SECONDS_PER_DAY)
	then
		TradeRules.recordGift(data, now)
	end
end

----------------------------------------------------------------------------
-- recovery
----------------------------------------------------------------------------
-- incomplete = something could not be read or written (or the save failed): the load must be refused
export type RecoveryReport = {
	applied: number,
	failed: number,
	kept: number,
	dropped: number,
	incomplete: boolean,
}

-- Applies every committed trade still pending for userId to `data` (in place). A prepared entry (a
-- commit that never finished) is cancelled first; if it can't be cancelled because the trade stands,
-- it is applied like a committed one. Each side is claimed before it is applied. `save` persists the
-- profile (returns true on success); it runs once, only if something changed, before the journal is
-- marked. Never errors on corrupt store values; never invents or deletes creatures to "fix" a trade.
function TradeStore.recover(st: DataStore, userId: number, data: any, save: () -> boolean, now: number): RecoveryReport
	local report: RecoveryReport = { applied = 0, failed = 0, kept = 0, dropped = 0, incomplete = false }
	local okList, ids = TradeStore.readPending(st, userId)
	if not okList then
		warn(`[TradeStore] recovery: pending list of {userId} unreadable; load refused`)
		report.incomplete = true
		return report
	end
	local marks: { { id: string, status: string, reason: string? } } = {}
	local changed = false
	local function keep()
		report.kept += 1 -- stays pending, retried on the next load
		report.incomplete = true
	end
	for _, tradeId in ids do
		local okRead, entry = TradeStore.readEntry(st, tradeId)
		if not okRead then
			keep()
			continue
		end
		local action, side = TradeJournal.recoveryAction(entry, userId)
		if action == "prepared" then
			-- only cancels while still prepared: if the commit's promote landed first, the entry is
			-- committed and is claimed + applied below (never cancelled under the committing server)
			local result = TradeStore.cancelPrepared(st, tradeId)
			if result == "error" then
				keep()
				continue
			elseif result == "cancelled" then
				action = "drop"
				removeKey(st, tradeId)
			else
				okRead, entry = TradeStore.readEntry(st, tradeId)
				if not okRead then
					keep()
					continue
				end
				action, side = TradeJournal.recoveryAction(entry, userId)
				if action == "prepared" then
					keep() -- still prepared but not cancellable: leave it for the next load
					continue
				end
			end
		end
		if action == "apply" then
			local okClaim, after = TradeStore.claim(st, tradeId, userId)
			if not okClaim then
				keep()
				continue
			end
			entry = after
			action, side = TradeJournal.recoveryAction(entry, userId)
		end
		if action ~= "apply" or side == nil then
			if not TradeJournal.validEntry(entry) then
				warn(`[TradeStore] recovery: journal entry {tradeId} missing or corrupt; dropped from pending`)
			elseif TradeJournal.finished(entry) then
				removeKey(st, tradeId)
			end
			report.dropped += 1
			TradeStore.removePending(st, userId, tradeId)
			continue
		end
		local already = typeof(data.appliedTrades) == "table" and data.appliedTrades[tradeId] ~= nil
		local ok, reason = TradeRules.applySide(data, tradeId, side.gave, side.got, side.partner, entry.at, now)
		if ok then
			if not already then
				changed = true
				countGift(data, entry, TradeJournal.sideOf(entry, userId) or "", now)
			end
			report.applied += 1
			table.insert(marks, { id = tradeId, status = "applied" })
		else
			warn(`[TradeStore] recovery: trade {tradeId} refused for {userId}: {reason}; kept for a human`)
			report.failed += 1
			table.insert(marks, { id = tradeId, status = "failed", reason = reason })
		end
	end
	if changed and not save() then
		-- not marked: the ids stay pending; the next load replays them (a no-op if the save did land)
		warn(`[TradeStore] recovery: profile save for {userId} failed; journal left pending, load refused`)
		report.kept += #marks
		report.incomplete = true
		return report
	end
	for _, m in marks do
		local marked = TradeStore.markSide(st, m.id, userId, m.status, m.reason)
		if marked == "ok" then
			if m.status == "failed" then
				TradeStore.addFailed(st, userId, m.id, m.reason or "unknown", now)
			end
			TradeStore.removePending(st, userId, m.id)
		elseif marked == "not_committed" then
			-- claimed above, so this can't be a cancel; logged for a human anyway
			reportNotCommitted(st, m.id, userId, m.status, now)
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
	-- live checks before the first store write and again after the writes (session still open,
	-- nobody in a run); a reason refuses
	beforeApply: (() -> string?)?,
	-- runs right after an in-memory apply, before the saves (replication); either profile may be nil
	-- in the "stands" path when that party isn't loaded here
	afterApply: ((any, any) -> ())?,
	-- called with "a" / "b" for a side whose in-memory apply errored after the commit (it stays
	-- pending for recovery); the caller must make that player rejoin so recovery runs (review L2)
	onNotApplied: ((string) -> ())?,
	-- DataStressService only: stop early to simulate a crash ("prepared" = after step 3 with the
	-- entry still prepared, "pending" = after the promote, "saveA" = after A's save + mark,
	-- "applyFailA" / "applyFailB" = that side's in-memory apply throws)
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

local function finishSide(st: DataStore, tradeId: string, party: Party, now: number)
	if party.save() then
		local marked = TradeStore.markSide(st, tradeId, party.userId, "applied")
		if marked == "ok" then
			TradeStore.removePending(st, party.userId, tradeId)
		elseif marked == "not_committed" then
			reportNotCommitted(st, tradeId, party.userId, "applied", now)
		end
	else
		warn(`[TradeStore] save after trade {tradeId} failed for {party.userId}; recovery finishes it`)
	end
end

-- A side whose in-memory apply errored after the trade committed (review L2): the entry stays
-- committed + pending for that player, who still holds what they gave. The caller must keep them from
-- selling / trading those creatures until recovery has run (TradeService kicks them, so it runs on
-- rejoin).
local function notApplied(args: CommitArgs, key: string)
	local cb = args.onNotApplied
	if cb then
		local ok, err = pcall(function()
			cb(key)
		end)
		if not ok then
			warn(`[TradeStore] trade {args.tradeId}: onNotApplied({key}) errored: {err}`)
		end
	end
end

-- The trade stands (a side was claimed by a recovery elsewhere): apply it here for every party
-- still loaded with the same profile table; the rest recovers on load.
local function finishStanding(st: DataStore, args: CommitArgs, entry: any, loaded: { [string]: any })
	warn(`[TradeStore] trade {args.tradeId} stands (a side was claimed elsewhere); finishing loaded sides`)
	local done: { [string]: any } = {}
	local parties: { [string]: Party } = { a = args.a, b = args.b }
	for _, key in { "a", "b" } do
		local data = loaded[key]
		if data ~= nil and parties[key].get() == data then
			local side = entry[key]
			local already = typeof(data.appliedTrades) == "table" and data.appliedTrades[args.tradeId] ~= nil
			local okCall, okApply, why = pcall(function(): (boolean, string?)
				return TradeRules.applySide(data, args.tradeId, side.gave, side.got, side.partner, args.now)
			end)
			if not okCall then
				-- stays committed + pending: recovery applies it at that player's next join (review L2)
				warn(`[TradeStore] trade {args.tradeId} stands; side {key} errored here: {okApply}`)
				notApplied(args, key)
			elseif okApply then
				if not already then
					countGift(data, entry, key, args.now)
				end
				done[key] = data
			else
				-- the partner's side moves anyway: hand this one to a human now, not at the next join
				local reason = why or "unknown"
				warn(`[TradeStore] trade {args.tradeId} stands but refused for {side.userId}: {reason}`)
				local marked = TradeStore.markSide(st, args.tradeId, side.userId, "failed", reason)
				if marked == "ok" then
					TradeStore.addFailed(st, side.userId, args.tradeId, reason, args.now)
					TradeStore.removePending(st, side.userId, args.tradeId)
				elseif marked == "not_committed" then
					reportNotCommitted(st, args.tradeId, side.userId, "failed", args.now)
				end
			end
		end
	end
	local after = args.afterApply
	if (done.a ~= nil or done.b ~= nil) and after then
		local okAfter, afterErr = pcall(function()
			after(done.a, done.b)
		end)
		if not okAfter then
			warn(`[TradeStore] trade {args.tradeId} stands; afterApply errored: {afterErr}`)
		end
	end
	for _, key in { "a", "b" } do
		if done[key] ~= nil then
			finishSide(st, args.tradeId, parties[key], args.now)
		end
	end
end

-- The last checks failed but the entry is committed. Cancel it; a store error is retried with
-- backoff (never given up: a committed entry left behind would be applied by recovery) until the
-- cancel lands or a recovery claimed a side. Returns (true, "stands") when the trade went through.
local function undoCommitted(
	st: DataStore,
	args: CommitArgs,
	entry: any,
	loaded: { [string]: any },
	why: string
): (boolean, string?)
	local waitTime = 2
	while true do
		local result = TradeStore.cancel(st, args.tradeId)
		if result == "cancelled" then
			dropCancelled(st, args.tradeId, args.a.userId, args.b.userId)
			return false, why
		elseif result == "stands" then
			-- it went through: report that even if finishing here errors (recovery covers the rest)
			local okFinish, finishErr = pcall(function()
				finishStanding(st, args, entry, loaded)
			end)
			if not okFinish then
				warn(`[TradeStore] trade {args.tradeId} stands; finishing it here errored: {finishErr}`)
			end
			return true, "stands"
		end
		warn(`[TradeStore] could not cancel trade {args.tradeId} ({why}); retrying in {waitTime} s`)
		task.wait(waitTime)
		waitTime = math.min(waitTime * 2, UNDO_MAX_WAIT)
	end
end

-- (ok, reason). ok = the trade is applied in memory (the saves may still have failed: recovery
-- covers that). On refusal nothing changed in either profile.
function TradeStore.commit(st: DataStore, args: CommitArgs): (boolean, string?)
	local tradeId = args.tradeId
	if args.gift then
		if #args.giveA ~= 1 or #args.giveB ~= 0 then
			return false, "bad_gift"
		end
	elseif #args.giveA == 0 or #args.giveB == 0 then
		return false, "empty_side" -- one-sided transfers go through the gift flow and its daily limit
	end
	local dataA, dataB = args.a.get(), args.b.get()
	if dataA == nil or dataB == nil then
		return false, "left"
	end
	-- same profiles still loaded here, and the caller's live checks
	local function live(): string?
		if args.a.get() ~= dataA or args.b.get() ~= dataB then
			return "left"
		end
		if args.beforeApply then
			return args.beforeApply()
		end
		return nil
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
		if args.gift then
			entry.gift = true
		end
		return nil, entry
	end
	-- 1. live checks + validate against the live profiles; nothing written yet
	local early = live()
	if early then
		return false, early
	end
	local why, entry = validate()
	if why or entry == nil then
		return false, why or "invalid"
	end
	-- 2. journal entry (prepared)
	local written = TradeStore.writeEntry(st, entry)
	if written == "exists" then
		return false, "duplicate_id"
	elseif written == "error" then
		-- an attempt may have landed with no pending id pointing at it: cancel + remove it once
		if TradeStore.cancel(st, tradeId) == "cancelled" then
			removeKey(st, tradeId)
		end
		return false, "store_error"
	end
	-- 3. pending index for both players
	local addA = TradeStore.addPending(st, args.a.userId, tradeId)
	local addB = if addA == "ok" then TradeStore.addPending(st, args.b.userId, tradeId) else "error"
	if addA ~= "ok" or addB ~= "ok" then
		if TradeStore.cancel(st, tradeId) == "cancelled" then
			dropCancelled(st, tradeId, args.a.userId, args.b.userId)
		end
		return false, if addA == "full" or addB == "full" then "pending_full" else "store_error"
	end
	if args.stopAfter == "prepared" then
		return true, "stopped"
	end
	-- 4. prepared -> committed. Fails if a recovery elsewhere cancelled it (a player left + rejoined).
	if not TradeStore.promote(st, tradeId) then
		-- cancelled elsewhere, or a store failure where a promote attempt may still have landed:
		-- the same path as a failed last check (cancel with retries, or finish if it stands)
		return undoCommitted(st, args, entry, { a = args.a.get(), b = args.b.get() }, "cancelled")
	end
	if args.stopAfter == "pending" then
		return true, "stopped"
	end
	-- 5. the writes yielded: re-check everything before touching the profiles. No yield from here
	-- until the saves, so nothing can change between this check and the apply. An error here (a
	-- malformed profile, a throwing live check) is a refusal like any other: the committed entry is
	-- cancelled, or the trade is finished if a recovery already claimed it.
	local okCheck, checked = pcall(function(): string?
		local reason: string? = live()
		if reason == nil then
			local reasonAgain, again = validate()
			if reasonAgain or again == nil then
				reason = reasonAgain or "invalid"
			elseif not (deepEqual(again.a.got, entry.a.got) and deepEqual(again.b.got, entry.b.got)) then
				reason = "changed"
			end
		end
		-- dry run on copies: both sides must apply before either real profile changes
		if reason == nil then
			local okDryA, rDryA =
				TradeRules.applySide(deepCopy(dataA), tradeId, entry.a.gave, entry.a.got, entry.a.partner, args.now)
			local okDryB, rDryB =
				TradeRules.applySide(deepCopy(dataB), tradeId, entry.b.gave, entry.b.got, entry.b.partner, args.now)
			if not (okDryA and okDryB) then
				reason = rDryA or rDryB or "invalid"
			end
		end
		return reason
	end)
	local last: string? = if okCheck then checked else "error"
	if not okCheck then
		warn(`[TradeStore] trade {tradeId}: last checks errored, cancelling: {checked}`)
	end
	if last then
		return undoCommitted(st, args, entry, { a = args.a.get(), b = args.b.get() }, last)
	end
	-- 6. apply in memory (both dry-ran ok just now, same tables, no yield in between). From here on
	-- the trade counts as done: the entry is committed. Each side is applied on its own; only a side
	-- that really applied is saved + marked applied below. A side that errored stays committed and
	-- pending, so recovery applies it (or marks it failed for a human) at that player's next join;
	-- onNotApplied makes that player rejoin, so they can't use what they gave in the meantime.
	local function applyOne(key: string, data: any): boolean
		local side = entry[key]
		local okCall, okSide = pcall(function(): boolean
			if args.stopAfter == "applyFail" .. string.upper(key) then
				error("stress: simulated apply error")
			end
			return (TradeRules.applySide(data, tradeId, side.gave, side.got, side.partner, args.now))
		end)
		local applied = okCall
			and okSide == true
			and typeof(data.appliedTrades) == "table"
			and data.appliedTrades[tradeId] ~= nil
		if not applied then
			warn(`[TradeStore] trade {tradeId}: side {key} did not apply here, left for recovery: {okSide}`)
			notApplied(args, key)
		end
		return applied
	end
	local appliedA = applyOne("a", dataA)
	local appliedB = applyOne("b", dataB)
	local okAfter, afterErr = pcall(function()
		if args.gift and appliedA then
			TradeRules.recordGift(dataA, args.now)
		end
		if args.afterApply then
			args.afterApply(if appliedA then dataA else nil, if appliedB then dataB else nil)
		end
	end)
	if not okAfter then
		warn(`[TradeStore] trade {tradeId}: error after the apply (the trade stands): {afterErr}`)
	end
	-- 7. save each applied side, then mark it applied
	if appliedA then
		local okFinishA, finishErrA = pcall(function()
			finishSide(st, tradeId, args.a, args.now)
		end)
		if not okFinishA then
			warn(`[TradeStore] trade {tradeId}: finishing side A errored (recovery covers it): {finishErrA}`)
		end
	end
	if args.stopAfter == "saveA" then
		return true, "stopped"
	end
	if appliedB then
		local okFinishB, finishErrB = pcall(function()
			finishSide(st, tradeId, args.b, args.now)
		end)
		if not okFinishB then
			warn(`[TradeStore] trade {tradeId}: finishing side B errored (recovery covers it): {finishErrB}`)
		end
	end
	return true, nil
end

return TradeStore
