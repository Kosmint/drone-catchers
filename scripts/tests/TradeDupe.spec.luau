--!strict
-- Trade dupe scenarios at the rule level (#669, part of #232). The Studio-free core of
-- `stress "trade"`: same uid in two trades, locked creatures, full receivers (with the kept
-- expansion storage), unchanged creature data, Robux pets, replayed journal entries.
-- Run from the repo root:  lune run scripts/tests/TradeDupe.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local TradeRules = mock.require(mock.Shared.TradeRules)
local TradeJournal = mock.require(mock.Shared.TradeJournal)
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
	for k, v in extra or {} do
		c[k] = v
	end
	return c
end

local function profile(creatures: any): any
	return {
		creatures = creatures,
		companions = { equipped = {} },
		habitat = { placed = {} },
		lab = { evolutions = {} },
		base = { expansions = {} },
	}
end

local function count(t: any): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

-- how many of the profiles hold `uid`
local function owners(uid: string, ...: any): number
	local n = 0
	for _, d in { ... } do
		if d.creatures[uid] ~= nil then
			n += 1
		end
	end
	return n
end

-- 1. two trades offering the same uid: the first commits, the second is refused; exactly one owner
do
	local A, B, C = profile({ dup = creature() }), profile({ b1 = creature() }), profile({ c1 = creature() })
	check(TradeRules.applyTrade(A, B, "t1", { "dup" }, { "b1" }, 1, 1, 2) == true, "1: first trade commits")
	local snapB, snapC = deepCopy(B), deepCopy(C)
	local ok, why = TradeRules.applyTrade(A, C, "t2", { "dup" }, { "c1" }, 2, 1, 3)
	check(
		ok == false and why == "unknown_creature",
		"1: second trade with the same uid refused (" .. tostring(why) .. ")"
	)
	check(deepEq(B, snapB) and deepEq(C, snapC), "1: refused trade changed neither profile")
	check(owners("dup", A, B, C) == 1 and B.creatures.dup ~= nil, "1: uid exists exactly once, with the first receiver")
	-- the offer-time guard: an uid already offered elsewhere is locked
	local D = profile({ u = creature() })
	local ok2, why2 = TradeRules.canOffer(D, { "u" }, { u = true }, false)
	check(ok2 == false and why2 == "offered", "1: a second offer of an offered uid refused")
	-- the same uid twice in one offer
	local ok3, why3 = TradeRules.canOffer(D, { "u", "u" }, nil, false)
	check(ok3 == false and why3 == "duplicate", "1: same uid twice in one offer refused")
	-- a uid the receiver already holds can't be delivered over it
	local E, F = profile({ same = creature() }), profile({ same = creature({ id = "y" }) })
	local ok4, why4 = TradeRules.applyTrade(E, F, "t3", { "same" }, {}, 1, 1, 2)
	check(ok4 == false and why4 == "uid_collision" and F.creatures.same.id == "y", "1: uid collision refused")
end

-- 2 + 3. creatures that gift / sell / aquarium / evolve / companion / habitat touch are locked at commit
do
	local cases = {
		{
			name = "evolving",
			set = function(d: any)
				d.lab.evolutions = { { uid = "u" } }
			end,
		},
		{
			name = "companion",
			set = function(d: any)
				d.companions.equipped = { "u" }
			end,
		},
		{
			name = "habitat",
			set = function(d: any)
				d.habitat.placed = { "u" }
			end,
		},
		{
			name = "cargo",
			set = function(d: any)
				d.creatures.u.inCargo = true
			end,
		},
	}
	for _, case in cases do
		-- locked before the offer: refused
		local A = profile({ u = creature() })
		case.set(A)
		local ok, why = TradeRules.canOffer(A, { "u" }, nil, false)
		check(ok == false and why == case.name, "3: " .. case.name .. " creature can't be offered")
		-- locked AFTER it was offered (the "other tab"): the commit re-validates and refuses
		local A2, B2 = profile({ u = creature() }), profile({ w = creature() })
		check(TradeRules.canOffer(A2, { "u" }, nil, false) == true, "3: " .. case.name .. " offer accepted while free")
		case.set(A2)
		local snapA, snapB = deepCopy(A2), deepCopy(B2)
		local ok2, why2 = TradeRules.applyTrade(A2, B2, "x-" .. case.name, { "u" }, { "w" }, 1, 1, 2)
		check(
			ok2 == false and why2 == case.name,
			"3: commit refuses a " .. case.name .. " creature (" .. tostring(why2) .. ")"
		)
		check(deepEq(A2, snapA) and deepEq(B2, snapB), "3: " .. case.name .. " refusal changed nothing")
		-- and a gift of it
		local ok3, why3 = TradeRules.applyTrade(A2, B2, "g-" .. case.name, { "u" }, {}, 1, 1, 2)
		check(ok3 == false and why3 == case.name, "2: gift of a " .. case.name .. " creature refused")
	end
end

-- 4. potions (Research / Coin) are numbers on the profile: no effect on a transfer
do
	local A, B = profile({ u = creature() }), profile({ w = creature() })
	A.coins, B.coins = 500, 123
	A.potions = { active = { { id = "Coin", endsAt = 9e9 }, { id = "Research", endsAt = 9e9 } } }
	B.potions = { active = { { id = "Research", endsAt = 8e9 }, { id = "Coin", endsAt = 8e9 } } }
	B.research = { active = { { id = "r1" } } }
	local potA, potB, resB = deepCopy(A.potions), deepCopy(B.potions), deepCopy(B.research)
	check(TradeRules.applyTrade(A, B, "p1", { "u" }, { "w" }, 1, 1, 2) == true, "4: trade with potions running commits")
	check(A.coins == 500 and B.coins == 123, "4: coins untouched")
	check(deepEq(A.potions, potA) and deepEq(B.potions, potB), "4: active potions untouched")
	check(deepEq(B.research, resB), "4: research untouched")
	check(#A.potions.active == 2 and #B.potions.active == 2, "4: both potions still active on both sides")
	check(A.creatures.u == nil and A.creatures.w ~= nil, "4: A gave u and got w")
	check(B.creatures.w == nil and B.creatures.u ~= nil, "4: B gave w and got u")
	check(count(A.creatures) == 1 and count(B.creatures) == 1, "4: creature counts unchanged")
end

-- 5. receiver at exactly full storage, including the kept expansion storage
do
	local base = EconomyRules.storageCap(profile({}))
	local function fullProfile(kept: number): any
		local d = profile({})
		if kept > 0 then
			d.base.expansions = { SkyGarden = true }
			d.base.skyGardenStorageKept = kept
		end
		local cap = EconomyRules.storageCap(d)
		for i = 1, cap do
			d.creatures["f" .. i] = creature()
		end
		return d
	end
	local plain, kept = fullProfile(0), fullProfile(10)
	check(EconomyRules.storageCap(kept) == base + 10, "5: kept expansion storage counts toward the cap")
	for label, recv in { plain = plain, kept = kept } do
		local sender = profile({ s1 = creature() })
		local snapR, snapS = deepCopy(recv), deepCopy(sender)
		local ok, why = TradeRules.applyTrade(sender, recv, "full-" .. label, { "s1" }, {}, 1, 1, 2)
		check(ok == false and why == "storage_full", "5: full receiver (" .. label .. ") refused")
		check(deepEq(recv, snapR) and deepEq(sender, snapS), "5: both sides unchanged (" .. label .. ")")
	end
	-- one free slot: exactly one creature fits, two do not
	kept.creatures["f1"] = nil
	local two = profile({ s1 = creature(), s2 = creature() })
	local ok, why = TradeRules.applyTrade(two, kept, "two", { "s1", "s2" }, {}, 1, 1, 2)
	check(ok == false and why == "storage_full" and count(two.creatures) == 2, "5: two into one free slot refused")
	check(TradeRules.applyTrade(two, kept, "one", { "s1" }, {}, 1, 1, 2) == true, "5: one into one free slot ok")
	check(count(kept.creatures) == EconomyRules.storageCap(kept), "5: receiver ends exactly at the cap")
end

-- 6. a stage-3 creature with modifiers arrives unchanged
do
	local rare = creature({
		id = "Rare",
		stage = 3,
		size = "Giant",
		modifiers = { "Shiny", "Golden" },
		caughtAt = 4242,
		origin = "catch",
	})
	local A, B = profile({ star = rare }), profile({ w = creature() })
	local before = deepCopy(rare)
	check(TradeRules.applyTrade(A, B, "s3", { "star" }, { "w" }, 1, 1, 2) == true, "6: stage-3 trade commits")
	check(deepEq(B.creatures.star, before), "6: stage, size, modifiers, caughtAt, origin unchanged")
	check(B.creatures.star ~= rare, "6: the receiver holds a copy, not the sender's table")
end

-- 7. Robux pet: refused as an offer, in a trade, as a gift, and in a replayed journal side
do
	local A, B = profile({ rb = creature({ origin = "robux" }) }), profile({ w = creature() })
	local ok, why = TradeRules.canOffer(A, { "rb" }, nil, false)
	check(ok == false and why == "robux", "7: robux pet can't be offered")
	local snapA, snapB = deepCopy(A), deepCopy(B)
	local okT, whyT = TradeRules.applyTrade(A, B, "r1", { "rb" }, { "w" }, 1, 1, 2)
	check(
		okT == false and whyT == "robux" and deepEq(A, snapA) and deepEq(B, snapB),
		"7: trade with a robux pet refused"
	)
	local okG, whyG = TradeRules.applyTrade(A, B, "r2", { "rb" }, {}, 1, 1, 2)
	check(okG == false and whyG == "robux", "7: gift of a robux pet refused")
	local okJ = TradeRules.journalEntry(A, B, "r3", { "rb" }, { "w" }, 1, 2, 1)
	check(okJ == false, "7: no journal entry is built for a robux pet")
end

-- 9. a journal entry applied twice (crash recovery, shutdown replay) changes nothing the second time
do
	local A, B = profile({ u = creature({ stage = 3 }) }), profile({ w = creature() })
	local okE, _, entry = TradeRules.journalEntry(A, B, "j1", { "u" }, { "w" }, 1, 2, 50)
	check(okE == true and entry ~= nil, "9: journal entry built")
	local e: any = entry
	local before = deepCopy(A)
	check(TradeRules.applySide(A, e.id, e.a.gave, e.a.got, e.a.partner, e.at) == true, "9: side A applies")
	check(TradeRules.applySide(B, e.id, e.b.gave, e.b.got, e.b.partner, e.at) == true, "9: side B applies")
	check(A.creatures.u == nil and A.creatures.w ~= nil and B.creatures.u ~= nil, "9: swapped once")
	local afterA, afterB = deepCopy(A), deepCopy(B)
	for i = 1, 3 do
		check(TradeRules.applySide(A, e.id, e.a.gave, e.a.got, e.a.partner, e.at) == true, "9: replay A " .. i)
		check(TradeRules.applySide(B, e.id, e.b.gave, e.b.got, e.b.partner, e.at + 99) == true, "9: replay B " .. i)
	end
	check(deepEq(A, afterA) and deepEq(B, afterB), "9: replays applied nothing new")
	check(owners("u", A, B) == 1 and owners("w", A, B) == 1, "9: each creature exists exactly once")
	check(#A.tradeRecords == 1 and #B.tradeRecords == 1, "9: one trade record per side after replays")
	-- an entry built after the trade is refused (already done on both)
	local okAgain, whyAgain = TradeRules.journalEntry(A, B, "j1", { "u" }, { "w" }, 1, 2, 60)
	check(okAgain == false and whyAgain == "already_applied", "9: no second journal entry for an applied id")
	check(before.creatures.u ~= nil, "9: (sanity) the snapshot was taken before the trade")
	check(TradeJournal ~= nil, "9: TradeJournal loads")
end

if failures > 0 then
	print(("TradeDupe: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("TradeDupe: %d passed"):format(passed))
