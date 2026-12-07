--!strict
-- Unit tests for Shared/TradeJournal (trade journal value transforms, #306; run with lune).
-- Run from the repo root:  lune run scripts/tests/TradeJournal.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local TradeJournal = mock.require(mock.Shared.TradeJournal)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function preparedEntry(): any
	return TradeJournal.prepared({
		id = "trade-1",
		at = 100,
		a = { userId = 1, partner = 2, gave = { "ua" }, got = { ub = { id = "Wisp" } } },
		b = { userId = 2, partner = 1, gave = { "ub" }, got = { ua = { id = "Puff" } } },
	})
end

local function entry(): any
	return TradeJournal.promote(preparedEntry())
end

-- pending lists
check(TradeJournal.pendingKey(42) == "pending_42", "pending key")
local clean, changed = TradeJournal.cleanPending(nil)
check(#clean == 0 and not changed, "missing list = empty, unchanged")
clean, changed = TradeJournal.cleanPending("junk")
check(#clean == 0 and changed, "string list = empty, changed")
clean, changed = TradeJournal.cleanPending({ "a", "b" })
check(#clean == 2 and not changed, "valid list unchanged")
clean, changed = TradeJournal.cleanPending({ "a", 1, {}, "a", "", string.rep("x", 65), "b" })
check(#clean == 2 and clean[1] == "a" and clean[2] == "b" and changed, "junk / duplicate / long ids dropped")
clean, changed = TradeJournal.cleanPending({ a = "x" })
check(#clean == 0 and changed, "dictionary list = empty, changed")
local big = {}
for i = 1, TradeJournal.MAX_PENDING + 5 do
	big[i] = "id" .. i
end
clean = TradeJournal.cleanPending(big)
check(#clean == TradeJournal.MAX_PENDING, "list capped")
local added = TradeJournal.addPending({ "a" }, "b")
check(added ~= nil and #added == 2 and added[2] == "b", "add appends")
added = TradeJournal.addPending(added, "b")
check(added ~= nil and #added == 2, "add is deduped")
added = TradeJournal.addPending("junk", "c")
check(added ~= nil and #added == 1 and added[1] == "c", "add repairs a corrupt list")
local full = {}
for i = 1, TradeJournal.MAX_PENDING do
	full[i] = "id" .. i
end
check(TradeJournal.addPending(full, "new") == nil, "full list: new id refused, nothing evicted")
local again = TradeJournal.addPending(full, "id1")
check(again ~= nil and #again == TradeJournal.MAX_PENDING, "full list: an id already in it is fine")

-- failed list
check(TradeJournal.failedKey(42) == "failed_42", "failed key")
local fl = TradeJournal.addFailed(nil, "t1", "unknown_creature", 5)
check(#fl == 1 and fl[1].id == "t1" and fl[1].reason == "unknown_creature" and fl[1].at == 5, "failed add")
fl = TradeJournal.addFailed(fl, "t1", "other", 6)
check(#fl == 1 and fl[1].reason == "unknown_creature", "failed add is deduped")
check(#TradeJournal.cleanFailed({ { id = 1 }, "x", { id = "t", reason = "r", at = 1 } }) == 1, "failed junk dropped")
local many = nil
for i = 1, TradeJournal.MAX_FAILED + 3 do
	many = TradeJournal.addFailed(many, "t" .. i, "r", i)
end
check(#many == TradeJournal.MAX_FAILED and many[1].id == "t4", "failed list capped, oldest dropped")
local removed = TradeJournal.removePending({ "a", "b", "c" }, "b")
check(#removed == 2 and removed[1] == "a" and removed[2] == "c", "remove")
removed = TradeJournal.removePending({ "a" }, "zzz")
check(#removed == 1, "remove of a missing id is a no-op")

-- two phases: prepared -> committed
local p0 = preparedEntry()
check(TradeJournal.validEntry(p0) and p0.state == "prepared", "new entry is prepared")
check(p0.a.applied == false and p0.b.applied == false, "prepared: nothing applied")
check((TradeJournal.recoveryAction(p0, 1)) == "prepared", "recovery sees a prepared entry")
check(TradeJournal.markSide(preparedEntry(), 1, "applied") == nil, "can't mark a prepared entry")
check(TradeJournal.claim(preparedEntry(), 1) == nil, "can't claim a prepared entry")
local pc = TradeJournal.cancel(preparedEntry())
check(pc ~= nil and pc.state == "cancelled", "recovery can cancel a prepared entry")
check(TradeJournal.promote(pc) == nil, "a cancelled entry can't be promoted (in-flight commit aborts)")
check(TradeJournal.promote(entry()) == nil, "promote twice = no write")

-- entries
local e = entry()
check(TradeJournal.validEntry(e), "committed entry is valid")
check(
	e ~= nil and e.state == "committed" and e.a.applied == false and e.b.applied == false,
	"committed: nothing applied"
)
check(not TradeJournal.validEntry(nil), "nil invalid")
check(not TradeJournal.validEntry({ id = "x" }), "partial invalid")
local bad = entry()
bad.a.gave = { 5 }
check(not TradeJournal.validEntry(bad), "non-string gave invalid")
bad = entry()
bad.b.got = { ua = "x" }
check(not TradeJournal.validEntry(bad), "non-table got invalid")
bad = entry()
bad.state = "weird"
check(not TradeJournal.validEntry(bad), "unknown state invalid")
bad = entry()
bad.at = 0 / 0
check(not TradeJournal.validEntry(bad), "NaN time invalid")

check(TradeJournal.sideOf(e, 1) == "a" and TradeJournal.sideOf(e, 2) == "b", "sideOf")
check(TradeJournal.sideOf(e, 3) == nil, "sideOf stranger")

-- recovery decisions
local action, side = TradeJournal.recoveryAction(e, 1)
check(action == "apply" and side ~= nil and side.gave[1] == "ua", "committed side -> apply")
check((TradeJournal.recoveryAction(e, 3)) == "drop", "stranger -> drop")
check((TradeJournal.recoveryAction(nil, 1)) == "drop", "missing entry -> drop")
check((TradeJournal.recoveryAction("junk", 1)) == "drop", "corrupt entry -> drop")

-- markSide
local m = TradeJournal.markSide(entry(), 1, "applied")
check(m ~= nil and m.a.applied == true and m.b.applied == false, "mark a applied")
check(TradeJournal.markSide(m, 1, "applied") == nil, "mark twice = no write")
check((TradeJournal.recoveryAction(m, 1)) == "drop", "applied side -> drop")
check((TradeJournal.recoveryAction(m, 2)) == "apply", "other side still applies")
local f = TradeJournal.markSide(entry(), 2, "failed", "unknown_creature")
check(f ~= nil and f.b.failed == "unknown_creature" and f.b.applied == false, "mark b failed with reason")
check((TradeJournal.recoveryAction(f, 2)) == "drop", "failed side -> drop (kept for a human)")
check(TradeJournal.markSide(entry(), 9, "applied") == nil, "mark stranger = no write")
check(TradeJournal.markSide(nil, 1, "applied") == nil, "mark missing = no write")

-- claim
local cl = TradeJournal.claim(entry(), 1)
check(cl ~= nil and cl.a.claimed == true and cl.b.claimed == nil, "claim a")
check(TradeJournal.claim(cl, 1) == nil, "claim twice = no write")
check((TradeJournal.recoveryAction(cl, 1)) == "apply", "claimed side still applies (idempotent)")
check(TradeJournal.cancel(cl) == nil, "can't cancel once a side is claimed")
check(TradeJournal.claim(entry(), 7) == nil, "claim stranger = no write")

-- cancel
local c = TradeJournal.cancel(entry())
check(c ~= nil and c.state == "cancelled", "cancel committed")
check((TradeJournal.recoveryAction(c, 1)) == "drop", "cancelled -> drop")
check(TradeJournal.cancel(c) == nil, "cancel twice = no write")
check(TradeJournal.cancel(TradeJournal.markSide(entry(), 1, "applied")) == nil, "can't cancel once a side applied")
check(TradeJournal.cancel(nil) == nil, "cancel missing = no write")

-- review L1: recovery's cancel only acts on a prepared entry
local cp = TradeJournal.cancelPrepared(preparedEntry())
check(cp ~= nil and cp.state == "cancelled", "cancelPrepared cancels a prepared entry")
check(TradeJournal.cancelPrepared(entry()) == nil, "cancelPrepared leaves a committed entry alone")
check(TradeJournal.cancelPrepared(cp) == nil, "cancelPrepared on cancelled = no write")
check(TradeJournal.cancelPrepared(nil) == nil, "cancelPrepared missing = no write")
-- a promote that lands between recovery's read and its cancel: the entry stays committed + applicable
local raced = TradeJournal.promote(preparedEntry())
check(
	TradeJournal.cancelPrepared(raced) == nil and (TradeJournal.recoveryAction(raced, 1)) == "apply",
	"promote before recovery's cancel: still committed, recovery applies it"
)

-- sideMarked: what markSide's caller checks after the write
local ma = TradeJournal.markSide(entry(), 1, "applied")
check(TradeJournal.sideMarked(ma, 1, "applied"), "sideMarked applied")
check(not TradeJournal.sideMarked(ma, 2, "applied"), "other side not marked")
local mf = TradeJournal.markSide(entry(), 2, "failed", "unknown_creature")
check(TradeJournal.sideMarked(mf, 2, "failed"), "sideMarked failed")
check(not TradeJournal.sideMarked(c, 1, "applied"), "cancelled entry: not marked (not committed)")
check(TradeJournal.markSide(c, 1, "applied") == nil, "markSide on a cancelled entry = no write")
check(not TradeJournal.sideMarked(nil, 1, "applied"), "missing entry: not marked")
check(not TradeJournal.sideMarked(preparedEntry(), 1, "applied"), "prepared entry: not marked")

-- gift flag, sameEntry, finished
local g = entry()
g.gift = true
check(TradeJournal.validEntry(g), "gift = true valid")
g.gift = "yes"
check(not TradeJournal.validEntry(g), "non-boolean gift invalid")
local raw = {
	id = "trade-1",
	at = 100,
	a = { userId = 1, partner = 2, gave = { "ua" }, got = {} },
	b = { userId = 2, partner = 1, gave = {}, got = {} },
}
check(TradeJournal.sameEntry(preparedEntry(), raw), "sameEntry: own earlier write")
local other = table.clone(raw)
other.at = 101
check(not TradeJournal.sameEntry(preparedEntry(), other), "sameEntry: different time")
check(not TradeJournal.sameEntry(nil, raw), "sameEntry: nothing stored")
check(TradeJournal.finished(TradeJournal.cancel(entry())), "finished: cancelled")
check(not TradeJournal.finished(entry()), "finished: committed, nothing applied")
local both = TradeJournal.markSide(TradeJournal.markSide(entry(), 1, "applied"), 2, "applied")
check(TradeJournal.finished(both), "finished: both applied")
check(not TradeJournal.finished(f), "finished: a failed side is kept")
check(not TradeJournal.finished(preparedEntry()), "finished: prepared is not")

print(string.format("TradeJournal.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
