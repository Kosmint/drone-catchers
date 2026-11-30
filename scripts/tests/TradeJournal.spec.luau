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

local function entry(): any
	return TradeJournal.committed({
		id = "trade-1",
		at = 100,
		a = { userId = 1, partner = 2, gave = { "ua" }, got = { ub = { id = "Wisp" } } },
		b = { userId = 2, partner = 1, gave = { "ub" }, got = { ua = { id = "Puff" } } },
	})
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
check(#added == 2 and added[2] == "b", "add appends")
added = TradeJournal.addPending(added, "b")
check(#added == 2, "add is deduped")
added = TradeJournal.addPending("junk", "c")
check(#added == 1 and added[1] == "c", "add repairs a corrupt list")
local removed = TradeJournal.removePending({ "a", "b", "c" }, "b")
check(#removed == 2 and removed[1] == "a" and removed[2] == "c", "remove")
removed = TradeJournal.removePending({ "a" }, "zzz")
check(#removed == 1, "remove of a missing id is a no-op")

-- entries
local e = entry()
check(TradeJournal.validEntry(e), "committed entry is valid")
check(e.state == "committed" and e.a.applied == false and e.b.applied == false, "committed: nothing applied")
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

-- cancel
local c = TradeJournal.cancel(entry())
check(c ~= nil and c.state == "cancelled", "cancel committed")
check((TradeJournal.recoveryAction(c, 1)) == "drop", "cancelled -> drop")
check(TradeJournal.cancel(c) == nil, "cancel twice = no write")
check(TradeJournal.cancel(TradeJournal.markSide(entry(), 1, "applied")) == nil, "can't cancel once a side applied")
check(TradeJournal.cancel(nil) == nil, "cancel missing = no write")

print(string.format("TradeJournal.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
