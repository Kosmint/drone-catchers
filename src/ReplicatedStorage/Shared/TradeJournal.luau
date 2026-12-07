--!strict
-- TradeJournal (Stage 7.5 #306): pure helpers for the trade journal stored by TradeStore. No
-- DataStore calls here, only the value transforms TradeStore runs inside UpdateAsync, so they can be
-- unit tested (scripts/tests/TradeJournal.spec.luau).
--
-- Journal entry (key = tradeId): TradeRules.journalEntry payload plus
--   state = "prepared" | "committed" | "cancelled", gift = true? (a is the sender)
--   a / b = { userId, partner, gave = {uid}, got = {[uid] = creature}, applied = boolean,
--             claimed = true? (recovery is applying it), failed = reason? }
-- Pending index (key = "pending_<userId>"): list of tradeIds that user still has to apply.
-- Failed index (key = "failed_<userId>"): { id, reason, at } of sides recovery refused, for a human.

local TradeJournal = {}

TradeJournal.MAX_ID_LENGTH = 64
-- a user never has more than a handful; at the cap new trades are refused (never evicted)
TradeJournal.MAX_PENDING = 100
TradeJournal.MAX_FAILED = 50 -- oldest dropped first; each one is also in the server log

function TradeJournal.pendingKey(userId: number): string
	return "pending_" .. tostring(userId)
end

function TradeJournal.failedKey(userId: number): string
	return "failed_" .. tostring(userId)
end

local function validId(v: any): boolean
	return typeof(v) == "string" and v ~= "" and #v <= TradeJournal.MAX_ID_LENGTH
end
TradeJournal.validId = validId

local function finite(v: any): boolean
	return typeof(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- A stored pending list, repaired: unique valid ids in order, capped. `changed` = the stored value
-- differs from the result (corrupt / duplicate entries, or not a list at all).
function TradeJournal.cleanPending(raw: any): ({ string }, boolean)
	local out: { string } = {}
	if typeof(raw) ~= "table" then
		return out, raw ~= nil
	end
	-- only the array part counts; any other key (a dictionary, holes) marks the list as changed
	local seen: { [string]: boolean } = {}
	local n = #raw
	local count = 0
	for _ in raw do
		count += 1
	end
	for i = 1, n do
		local id = raw[i]
		if validId(id) and not seen[id] and #out < TradeJournal.MAX_PENDING then
			seen[id] = true
			table.insert(out, id)
		end
	end
	return out, count ~= n or #out ~= n
end

-- The list to write, or nil when it is already at MAX_PENDING without tradeId. A full list is
-- refused, never trimmed: an evicted committed id could never be recovered.
function TradeJournal.addPending(raw: any, tradeId: string): { string }?
	local list = TradeJournal.cleanPending(raw)
	if table.find(list, tradeId) then
		return list
	end
	if #list >= TradeJournal.MAX_PENDING then
		return nil
	end
	table.insert(list, tradeId)
	return list
end

function TradeJournal.removePending(raw: any, tradeId: string): { string }
	local list = TradeJournal.cleanPending(raw)
	local i = table.find(list, tradeId)
	if i then
		table.remove(list, i)
	end
	return list
end

local function validSide(side: any): boolean
	if typeof(side) ~= "table" or not finite(side.userId) or not finite(side.partner) then
		return false
	end
	if typeof(side.gave) ~= "table" or typeof(side.got) ~= "table" then
		return false
	end
	for k, uid in side.gave do
		if typeof(k) ~= "number" or typeof(uid) ~= "string" then
			return false
		end
	end
	for uid, c in side.got do
		if typeof(uid) ~= "string" or typeof(c) ~= "table" then
			return false
		end
	end
	return true
end

-- Shape check for a value read back from the journal (never trust stored data blindly).
function TradeJournal.validEntry(entry: any): boolean
	return typeof(entry) == "table"
		and validId(entry.id)
		and finite(entry.at)
		and (entry.state == "prepared" or entry.state == "committed" or entry.state == "cancelled")
		and (entry.gift == nil or typeof(entry.gift) == "boolean")
		and validSide(entry.a)
		and validSide(entry.b)
end

-- The stored value is this very entry (same id, time and parties): a writeEntry retry whose first
-- attempt landed counts as written.
function TradeJournal.sameEntry(stored: any, entry: any): boolean
	return TradeJournal.validEntry(stored)
		and stored.id == entry.id
		and stored.at == entry.at
		and stored.a.userId == entry.a.userId
		and stored.b.userId == entry.b.userId
end

-- Nothing left to do with this entry: cancelled, or both sides applied. It can be removed from the
-- store (a failed side keeps it for a human).
function TradeJournal.finished(entry: any): boolean
	if not TradeJournal.validEntry(entry) then
		return false
	end
	return entry.state == "cancelled"
		or (entry.state == "committed" and entry.a.applied == true and entry.b.applied == true)
end

-- A stored failed list, repaired: only { id, reason, at } records with valid fields.
function TradeJournal.cleanFailed(raw: any): { { id: string, reason: string, at: number } }
	local out: { { id: string, reason: string, at: number } } = {}
	if typeof(raw) ~= "table" then
		return out
	end
	for i = 1, #raw do
		local r = raw[i]
		if
			typeof(r) == "table"
			and validId(r.id)
			and typeof(r.reason) == "string"
			and #r.reason <= TradeJournal.MAX_ID_LENGTH
			and finite(r.at)
		then
			table.insert(out, { id = r.id, reason = r.reason, at = r.at })
		end
	end
	return out
end

-- UpdateAsync transform: add a refused side (deduped by id), oldest dropped past MAX_FAILED.
function TradeJournal.addFailed(raw: any, tradeId: string, reason: string, at: number): any
	local list = TradeJournal.cleanFailed(raw)
	for _, r in list do
		if r.id == tradeId then
			return list
		end
	end
	table.insert(list, { id = tradeId, reason = string.sub(reason, 1, TradeJournal.MAX_ID_LENGTH), at = at })
	while #list > TradeJournal.MAX_FAILED do
		table.remove(list, 1)
	end
	return list
end

-- The value written first for a new trade: the journalEntry payload, "prepared", nothing applied.
-- Two phases: the committing server switches it to "committed" (promote) only after its last
-- checks; recovery never applies a prepared entry, it cancels it (so a commit still in flight loses
-- the promote and aborts).
function TradeJournal.prepared(entry: any): any
	local out = table.clone(entry)
	out.state = "prepared"
	out.a = table.clone(entry.a)
	out.b = table.clone(entry.b)
	out.a.applied = false
	out.b.applied = false
	return out
end

-- "a" | "b" | nil: which side of the entry belongs to userId.
function TradeJournal.sideOf(entry: any, userId: number): string?
	if typeof(entry) ~= "table" then
		return nil
	end
	if typeof(entry.a) == "table" and entry.a.userId == userId then
		return "a"
	end
	if typeof(entry.b) == "table" and entry.b.userId == userId then
		return "b"
	end
	return nil
end

local function touched(entry: any): boolean
	for _, key in { "a", "b" } do
		local side = entry[key]
		if side.applied == true or side.claimed == true or side.failed ~= nil then
			return true
		end
	end
	return false
end

-- UpdateAsync transform: prepared -> committed. nil = don't write (missing, cancelled, or not prepared).
function TradeJournal.promote(entry: any): any?
	if not TradeJournal.validEntry(entry) or entry.state ~= "prepared" then
		return nil
	end
	entry.state = "committed"
	return entry
end

-- UpdateAsync transform: recovery claims userId's side of a committed entry before applying it, so a
-- later cancel can't undo a trade one side already holds. nil = don't write (not committed, not this
-- user's, already claimed / applied / failed).
function TradeJournal.claim(entry: any, userId: number): any?
	if not TradeJournal.validEntry(entry) or entry.state ~= "committed" then
		return nil
	end
	local key = TradeJournal.sideOf(entry, userId)
	if not key then
		return nil
	end
	local side = entry[key]
	if side.claimed == true or side.applied == true or side.failed ~= nil then
		return nil
	end
	side.claimed = true
	return entry
end

-- UpdateAsync transform: mark userId's side applied (status "applied") or failed (status "failed",
-- reason kept for a human). Committed entries only. Returns nil (= don't write) when the entry is
-- missing/invalid/not committed, the user isn't in it, or nothing would change.
function TradeJournal.markSide(entry: any, userId: number, status: string, reason: string?): any?
	if not TradeJournal.validEntry(entry) or entry.state ~= "committed" then
		return nil
	end
	local key = TradeJournal.sideOf(entry, userId)
	if not key then
		return nil
	end
	local side = entry[key]
	if status == "applied" then
		if side.applied == true then
			return nil
		end
		side.applied = true
		side.failed = nil
	else
		if side.applied == true or side.failed ~= nil then
			return nil
		end
		side.failed = reason or "unknown"
	end
	return entry
end

-- UpdateAsync transform: cancel a prepared or committed entry nobody claimed, applied or failed yet.
-- nil = don't write (missing, already cancelled, or a side is touched: then the trade stands and
-- recovery finishes it).
function TradeJournal.cancel(entry: any): any?
	if not TradeJournal.validEntry(entry) or entry.state == "cancelled" then
		return nil
	end
	if touched(entry) then
		return nil
	end
	entry.state = "cancelled"
	return entry
end

-- UpdateAsync transform for recovery: cancel the entry only while it is still "prepared" (and
-- untouched). nil = don't write; a committed entry is left alone, so a commit whose promote landed
-- just before this call is claimed and applied, never cancelled under a server that is applying it
-- (review L1).
function TradeJournal.cancelPrepared(entry: any): any?
	if not TradeJournal.validEntry(entry) or entry.state ~= "prepared" then
		return nil
	end
	return TradeJournal.cancel(entry)
end

-- The stored side of userId was marked with status: committed entry, side applied (status "applied")
-- or failed (status "failed"). Anything else (cancelled, missing, not this user's) is false.
function TradeJournal.sideMarked(entry: any, userId: number, status: string): boolean
	if not TradeJournal.validEntry(entry) or entry.state ~= "committed" then
		return false
	end
	local key = TradeJournal.sideOf(entry, userId)
	if not key then
		return false
	end
	local side = entry[key]
	if status == "applied" then
		return side.applied == true
	end
	return side.failed ~= nil and side.applied ~= true
end

-- What recovery does with one pending id for userId, given the stored entry:
--   "apply"     claim, then run TradeRules.applySide with the returned side
--   "prepared"  a commit that never finished (or is still running elsewhere): cancel it first
--   "drop"      remove the id from pending without touching the profile (missing / corrupt entry,
--               cancelled, not this user's, already applied, or already marked failed)
function TradeJournal.recoveryAction(entry: any, userId: number): (string, any?)
	if not TradeJournal.validEntry(entry) then
		return "drop", nil
	end
	local key = TradeJournal.sideOf(entry, userId)
	if not key then
		return "drop", nil
	end
	if entry.state == "prepared" then
		return "prepared", nil
	end
	if entry.state ~= "committed" then
		return "drop", nil
	end
	local side = entry[key]
	if side.applied == true or side.failed ~= nil then
		return "drop", nil
	end
	return "apply", side
end

return TradeJournal
