--!strict
-- Unit tests for Config/Trade and Shared/TradeRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/TradeRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Trade = mock.require(mock.Shared.Config.Trade)
local TradeRules = mock.require(mock.Shared.TradeRules)
local EconomyRules = mock.require(mock.Shared.EconomyRules)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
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

local function deepEq(a: any, b: any): boolean
	if typeof(a) ~= typeof(b) then
		return false
	end
	if typeof(a) ~= "table" then
		return a == b
	end
	for k, v in a do
		if not deepEq(v, b[k]) then
			return false
		end
	end
	for k in b do
		if a[k] == nil then
			return false
		end
	end
	return true
end

local function creature(extra: any?): any
	local c: any = { id = "x", stage = 1, caughtAt = 100, modifiers = {}, size = "Normal" }
	if extra then
		for k, v in extra do
			c[k] = v
		end
	end
	return c
end

local function profile(creatures: any): any
	return {
		creatures = creatures,
		companions = { equipped = {} },
		habitat = { placed = {} },
		lab = { evolutions = {} },
	}
end

-- policyAllows
check(TradeRules.policyAllows({ IsPaidItemTradingAllowed = true }) == true, "policy true")
check(TradeRules.policyAllows({ IsPaidItemTradingAllowed = false }) == false, "policy false")
check(TradeRules.policyAllows(nil) == false, "policy nil")
check(TradeRules.policyAllows("error") == false, "policy error string")
check(TradeRules.policyAllows({}) == false, "policy empty table")
check(TradeRules.policyAllows({ IsPaidItemTradingAllowed = "true" }) == false, "policy string true")

-- locks
local data = profile({
	free = creature(),
	evo = creature(),
	comp = creature(),
	hab = creature(),
	cargo = creature({ inCargo = true }),
	rbx = creature({ origin = "robux" }),
	off = creature(),
})
data.lab.evolutions = { { uid = "evo" } }
data.companions.equipped = { "comp" }
data.habitat.placed = { "hab" }
local extra = { off = true }
for uid, reason in
	{ evo = "evolving", comp = "companion", hab = "habitat", cargo = "cargo", rbx = "robux", off = "offered" }
do
	local ok, why = TradeRules.canOffer(data, { uid }, extra, false)
	check(ok == false and why == reason, "lock " .. reason)
end
check(TradeRules.canOffer(data, { "free" }, extra, false) == true, "free creature passes")
local okRun, whyRun = TradeRules.canOffer(data, { "free" }, nil, true)
check(okRun == false and whyRun == "in_run", "refused in run")
local okDup, whyDup = TradeRules.canOffer(data, { "free", "free" }, nil, false)
check(okDup == false and whyDup == "duplicate", "duplicate refused")
local okUnk, whyUnk = TradeRules.canOffer(data, { "nope" }, nil, false)
check(okUnk == false and whyUnk == "unknown_creature", "unknown refused")
local many: { string } = {}
for i = 1, Trade.maxOfferItems + 1 do
	many[i] = "u" .. i
end
local okMany, whyMany = TradeRules.canOffer(data, many, nil, false)
check(okMany == false and whyMany == "too_many", "too many refused")
check(#TradeRules.NOT_TRADABLE == 5, "NOT_TRADABLE list")

-- applyTrade: stage-3 creature with modifier
local A =
	profile({ star = creature({ stage = 3, modifiers = { "Golden" }, size = "Big", caughtAt = 7 }), a2 = creature() })
local B = profile({ b1 = creature() })
local before = deepCopy(A.creatures.star)
local ok = TradeRules.applyTrade(A, B, "t1", { "star" }, { "b1" }, 1000, 1, 2)
check(ok == true, "trade ok")
check(A.creatures.star == nil and deepEq(B.creatures.star, before), "creature moved unchanged")
check(A.creatures.b1 ~= nil and B.creatures.b1 == nil, "other side moved")
check(#A.tradeRecords == 1 and A.tradeRecords[1].partner == 2 and A.tradeRecords[1].got[1] == "b1", "record A")
check(#B.tradeRecords == 1 and B.tradeRecords[1].partner == 1 and B.tradeRecords[1].gave[1] == "b1", "record B")

-- idempotent
local snapA, snapB = deepCopy(A), deepCopy(B)
local ok2 = TradeRules.applyTrade(A, B, "t1", { "star" }, { "b1" }, 2000, 1, 2)
check(ok2 == true and deepEq(A, snapA) and deepEq(B, snapB), "second apply is a no-op")

-- missing uid: nothing changes on either side
local C = profile({ c1 = creature() })
local D = profile({ d1 = creature() })
local snapC, snapD = deepCopy(C), deepCopy(D)
local okM, whyM = TradeRules.applyTrade(C, D, "t2", { "c1" }, { "ghost" }, 1, 1, 2)
check(
	okM == false and whyM == "unknown_creature" and deepEq(C, snapC) and deepEq(D, snapD),
	"missing uid changes nothing"
)
D.habitat.placed = { "d1" }
snapD = deepCopy(D)
local okL, whyL = TradeRules.applyTrade(C, D, "t3", { "c1" }, { "d1" }, 1, 1, 2)
check(okL == false and whyL == "habitat" and deepEq(C, snapC) and deepEq(D, snapD), "locked uid changes nothing")

-- gift = empty giveB
local G1, G2 = profile({ g = creature() }), profile({})
check(TradeRules.applyTrade(G1, G2, "gift1", { "g" }, {}, 1, 1, 2) == true and G2.creatures.g ~= nil, "gift works")
check(TradeRules.applyTrade(G1, G2, "gift2", {}, {}, 1, 1, 2) == false, "empty trade refused")

-- storage
local cap = EconomyRules.storageCap(profile({}))
local full: any = {}
for i = 1, cap do
	full["f" .. i] = creature()
end
local recv = profile(full)
local okF, whyF = TradeRules.canReceive(recv, 1, 0)
check(okF == false and whyF == "storage_full", "full receiver refused")
check(TradeRules.canReceive(recv, 1, 1) == true, "full receiver giving 1 for 1 ok")
local sender = profile({ s1 = creature() })
local snapR = deepCopy(recv)
local okS, whyS = TradeRules.applyTrade(sender, recv, "t4", { "s1" }, {}, 1, 1, 2)
check(okS == false and whyS == "storage_full" and deepEq(recv, snapR), "applyTrade refuses full receiver")
check(TradeRules.applyTrade(sender, recv, "t5", { "s1" }, { "f1" }, 1, 1, 2) == true, "swap into full receiver ok")

-- gift counter
local g = profile({})
local day0 = 5 * 86400 + 100
check(TradeRules.giftsLeft(g, day0) == Trade.giftsPerDay, "no data.trade = full allowance")
for i = 1, Trade.giftsPerDay do
	check(TradeRules.recordGift(g, day0 + i) == true, "gift " .. i)
end
check(TradeRules.giftsLeft(g, day0) == 0, "no gifts left")
check(TradeRules.recordGift(g, day0) == false, "6th gift refused")
check(TradeRules.giftsLeft(g, day0 + 86400) == Trade.giftsPerDay, "next UTC day resets")
check(
	TradeRules.recordGift(g, day0 + 86400) == true and TradeRules.giftsLeft(g, day0 + 86400) == Trade.giftsPerDay - 1,
	"counts on new day"
)

-- records capped
local R1, R2 = profile({}), profile({})
for i = 1, Trade.recordsKept + 5 do
	R1.creatures["p" .. i] = creature()
	check(TradeRules.applyTrade(R1, R2, "r" .. i, { "p" .. i }, {}, i, 1, 2) == true, "bulk trade " .. i)
end
check(#R1.tradeRecords == Trade.recordsKept and #R2.tradeRecords == Trade.recordsKept, "records capped")
local n = 0
for _ in R1.appliedTrades do
	n += 1
end
check(n == Trade.recordsKept + 5, "applied ids outlive records")

-- appliedTrades retention: 25 trades, replay #1 is still a no-op ok
local P1, P2 = profile({}), profile({})
for i = 1, 25 do
	P1.creatures["q" .. i] = creature()
	TradeRules.applyTrade(P1, P2, "q" .. i, { "q" .. i }, {}, i, 1, 2)
end
local snapP1, snapP2 = deepCopy(P1), deepCopy(P2)
check(TradeRules.applyTrade(P1, P2, "q1", { "q1" }, {}, 99, 1, 2) == true, "replay of old trade ok")
check(deepEq(P1, snapP1) and deepEq(P2, snapP2), "replay changes nothing")
for i = 1, Trade.appliedKept + 5 do
	P1.creatures["z" .. i] = creature()
	TradeRules.applyTrade(P1, P2, "z" .. i, { "z" .. i }, {}, 100 + i, 1, 2)
	P2.creatures["z" .. i] = nil -- keep the receiver under its storage cap
end
local function countApplied(p: any): number
	local count = 0
	for _ in p.appliedTrades do
		count += 1
	end
	return count
end
-- review L3: all of them are younger than APPLIED_MIN_AGE, so none is evicted and q1 still replays as
-- a no-op (a pending side must stay recognised however many trades follow it)
check(countApplied(P1) == 25 + Trade.appliedKept + 5, "ids younger than APPLIED_MIN_AGE are never evicted")
local snapL3 = deepCopy(P1)
check(TradeRules.applySide(P1, "q1", { "q1" }, {}, 2, 400) == true, "young replay past appliedKept ok")
check(deepEq(P1, snapL3), "young replay past appliedKept changes nothing")
-- one more trade past APPLIED_MIN_AGE: the old ids beyond appliedKept go now
P1.creatures.late = creature()
TradeRules.applyTrade(P1, P2, "late", { "late" }, {}, 400 + TradeRules.APPLIED_MIN_AGE, 1, 2)
check(countApplied(P1) == Trade.appliedKept, "old applied ids capped at appliedKept")
check(P1.appliedTrades.late ~= nil and P1.appliedTrades.q1 == nil, "newest kept, oldest evicted")
-- recovery stamps the replay guard with the apply time, the record keeps the trade time
local P4 = profile({})
P4.creatures.old1 = creature()
check(TradeRules.applySide(P4, "oldTrade", { "old1" }, {}, 2, 10, 5000000) == true, "late recovery applies")
check(P4.appliedTrades.oldTrade == 5000000, "replay guard stamped with appliedAt")
check(P4.tradeRecords[#P4.tradeRecords].at == 10, "record keeps the trade time")
-- the size ceiling evicts even young ids
local P3 = profile({})
P3.appliedTrades = {}
for i = 1, TradeRules.APPLIED_MAX + 3 do
	P3.appliedTrades["y" .. i] = 1000 + i
end
P3.creatures.y0 = creature()
TradeRules.applySide(P3, "ynew", { "y0" }, {}, 2, 2000)
check(countApplied(P3) == TradeRules.APPLIED_MAX, "applied ids capped at APPLIED_MAX")
check(P3.appliedTrades.ynew ~= nil and P3.appliedTrades.y1 == nil, "ceiling keeps the newest")

-- after-trade cooldown (TradeService: Trade.afterTradeCooldown for both players after a finished trade)
check(Trade.afterTradeCooldown == 20, "after-trade cooldown is 20 s")
check(TradeRules.cooldownLeft(nil, 100) == 0, "no cooldown = 0")
check(TradeRules.cooldownLeft(100 + Trade.afterTradeCooldown, 100) == 20, "fresh cooldown = full wait")
check(TradeRules.cooldownLeft(120, 100.2) == 20, "partial second rounds up")
check(TradeRules.cooldownLeft(120, 119.9) == 1, "last fraction still waits 1 s")
check(TradeRules.cooldownLeft(120, 120) == 0, "over at the deadline")
check(TradeRules.cooldownLeft(120, 500) == 0, "past the deadline = 0")
check(TradeRules.cooldownLeft(0 / 0, 100) == 0, "NaN deadline = 0")
check(TradeRules.cooldownLeft(math.huge, 100) == 0, "inf deadline = 0")
check(TradeRules.cooldownLeft(120, 0 / 0) == 0, "NaN now = 0")

-- corrupt gift counter is clamped
local bad = profile({})
bad.trade = { giftsDay = 0, giftsSent = -50 }
check(TradeRules.giftsLeft(bad, 10) == Trade.giftsPerDay, "negative giftsSent clamped")
bad.trade.giftsSent = 0 / 0
check(TradeRules.giftsLeft(bad, 10) == Trade.giftsPerDay, "NaN giftsSent clamped")
bad.trade.giftsSent = 999
check(TradeRules.giftsLeft(bad, 10) == 0, "huge giftsSent clamped")

-- journalEntry / applySide
local JA = profile({ a1 = creature({ stage = 3, modifiers = { "Golden" } }) })
local JB = profile({ b1 = creature() })
local refA, refB = deepCopy(JA), deepCopy(JB)
local jok, jwhy, entry = TradeRules.journalEntry(JA, JB, "j1", { "a1" }, { "b1" }, 1, 2, 500)
check(jok == true and jwhy == nil and entry ~= nil, "journalEntry ok")
check(deepEq(JA, refA) and deepEq(JB, refB), "journalEntry does not mutate")
check(entry.b.got.a1.stage == 3 and entry.a.got.b1 ~= nil and entry.a.gave[1] == "a1", "journal carries snapshots")
check(entry.a.got.b1 ~= JB.creatures.b1, "journal snapshot is a copy")
check((TradeRules.journalEntry(JA, JB, "j2", { "nope" }, {}, 1, 2, 500)) == false, "journalEntry validates")

-- recovery applies to B alone; a second recovery is a no-op
local okR = TradeRules.applySide(JB, "j1", entry.b.gave, entry.b.got, entry.b.partner, 500)
check(okR == true and JB.creatures.a1 ~= nil and JB.creatures.b1 == nil, "recovery applies to B alone")
check(JA.creatures.a1 ~= nil, "A untouched by B recovery")
local afterB = deepCopy(JB)
check(TradeRules.applySide(JB, "j1", entry.b.gave, entry.b.got, entry.b.partner, 600) == true, "second recovery ok")
check(deepEq(JB, afterB), "second recovery is a no-op")
-- A applied, B recovered earlier: same result as applyTrade
TradeRules.applySide(JA, "j1", entry.a.gave, entry.a.got, entry.a.partner, 500)
local FA, FB = deepCopy(refA), deepCopy(refB)
TradeRules.applyTrade(FA, FB, "j1", { "a1" }, { "b1" }, 500, 1, 2)
check(deepEq(JA, FA) and deepEq(JB, FB), "side-by-side equals applyTrade")

-- got uid collision / missing gave refused with no change
local CA = profile({ a1 = creature() })
local snapCA = deepCopy(CA)
local okC, whyC = TradeRules.applySide(CA, "c1", {}, { a1 = creature() }, 2, 1)
check(okC == false and whyC == "uid_collision" and deepEq(CA, snapCA), "got collision refused, no change")
local okG, whyG = TradeRules.applySide(CA, "c2", { "ghost" }, {}, 2, 1)
check(okG == false and whyG == "unknown_creature" and deepEq(CA, snapCA), "missing gave refused, no change")

-- received modifiers join modifiersFound (#421) and stay after the creature is traded away again
local MA = profile({ a1 = creature() })
MA.modifiersFound = { Glossy = true }
check(
	TradeRules.applySide(MA, "m1", {}, { r1 = creature({ modifiers = { "Blazing", "bogus" } }) }, 2, 1) == true,
	"mod receive ok"
)
check(MA.modifiersFound.Blazing == true and MA.modifiersFound.Glossy == true, "received modifier noted, old kept")
check(MA.modifiersFound.bogus == nil, "unknown modifier id ignored")
check(TradeRules.applySide(MA, "m2", { "r1" }, {}, 2, 2) == true, "mod give away ok")
check(MA.modifiersFound.Blazing == true, "modifier kept after trading the creature away")

-- Stage 11/12 profile fields survive a trade, a gift and a recovery-side apply untouched
local function withNewFields(p: any): any
	p.passes = { VIP = 1 }
	p.rifts = { seen = { R1 = 2 }, best = "R3", goalCards = 2 }
	p.skins = { owned = { Default = true, Comet = true }, equipped = { rocket = "Comet", drone = "Default" } }
	p.purchases = { processedReceiptIds = { r1 = 5 } }
	return p
end
local NA = withNewFields(profile({ na = creature() }))
local NB = withNewFields(profile({ nb = creature() }))
local NC = withNewFields(profile({}))
local newBefore = deepCopy({ NA.passes, NA.rifts, NA.skins, NA.purchases })
check(TradeRules.applyTrade(NA, NB, "n1", { "na" }, { "nb" }, 1, 1, 2) == true, "new-fields trade ok")
check(TradeRules.applyTrade(NB, NC, "n2", { "na" }, {}, 2, 2, 3) == true, "new-fields gift ok")
check(TradeRules.applySide(NA, "n3", { "nb" }, { nr = creature() }, 2, 3) == true, "new-fields recovery side ok")
for _, p in { NA, NB, NC } do
	check(
		deepEq({ p.passes, p.rifts, p.skins, p.purchases }, newBefore),
		"passes / rifts / skins / purchases untouched"
	)
end

-- robux creatures are never tradable: offer, gift and the commit-time check all refuse
local RA = profile({ rb = creature({ origin = "robux" }), ok = creature() })
local RB = profile({ b = creature() })
check(TradeRules.canOffer(RA, { "rb" }, nil, false) == false, "robux creature offer refused")
check(TradeRules.applyTrade(RA, RB, "r1", { "rb" }, { "b" }, 1, 1, 2) == false, "robux trade refused at commit")
check(TradeRules.applyTrade(RA, RB, "r2", { "rb" }, {}, 1, 1, 2) == false, "robux gift refused at commit")
check(RA.creatures.rb ~= nil and RB.creatures.rb == nil, "robux creature stays with its owner")

-- server kill switch: off refuses every action but TradeCancel; on changes nothing
for _, action in { "TradeRequest", "TradeRespond", "TradeSetOffer", "TradeConfirm", "GiftOffer", "GiftRespond" } do
	check(TradeRules.gateReason(false, action) == "disabled", "gate off refuses " .. action)
	check(TradeRules.gateReason(nil, action) == "disabled", "gate unset refuses " .. action)
	check(TradeRules.gateReason("yes", action) == "disabled", "gate non-boolean refuses " .. action)
	check(TradeRules.gateReason(true, action) == nil, "gate on allows " .. action)
end
check(TradeRules.gateReason(false, "TradeCancel") == nil, "TradeCancel allowed while off")
check(TradeRules.gateReason(true, "TradeCancel") == nil, "TradeCancel allowed while on")
check(Trade.enabled == false, "Trade.enabled ships off")

if failures > 0 then
	print(("TradeRules: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("TradeRules: %d passed"):format(passed))
