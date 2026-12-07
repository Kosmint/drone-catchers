--!strict
-- Unit tests for EconomyService's income and storage-overflow logic (#176; run with lune).
-- Run from the repo root:  lune run scripts/tests/EconomyService.spec.luau
-- EconomyService is a server module, so it is loaded here with stub DataService / Net / Players;
-- Shared modules (EconomyRules, Config) are the real ones via MockShared.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local EconomyRules = mock.require(mock.Shared.EconomyRules)
local Balance = mock.require(mock.Shared.Config.Balance)
local Base = mock.require(mock.Shared.Config.Base)
local Creatures = mock.require(mock.Shared.Config.Creatures)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

----------------------------------------------------------------------------
-- stubs
----------------------------------------------------------------------------
local fired: { { player: any, name: string, args: { any } } } = {}
local handlers: { [string]: (...any) -> ...any } = {}
local NetStub = {
	on = function(name: string, fn: (...any) -> ...any)
		handlers[name] = fn
	end,
	fire = function(player: any, name: string, ...: any)
		table.insert(fired, { player = player, name = name, args = { ... } })
	end,
}

local profiles: { [any]: any } = {}
local changedKeys: { string } = {}
local loadedHandlers: { (any, any) -> () } = {}
local DataStub = {
	get = function(player: any): any
		return profiles[player]
	end,
	changed = function(_player: any, key: string)
		table.insert(changedKeys, key)
	end,
	addCoins = function(player: any, amount: number): boolean
		local d = profiles[player]
		if not d or d.coins + amount < 0 then
			return false
		end
		d.coins += amount
		return true
	end,
	Loaded = {
		Connect = function(_self: any, fn: (any, any) -> ())
			table.insert(loadedHandlers, fn)
		end,
	},
}
local ExpeditionStub = {
	hasRun = function()
		return false
	end,
}

local onPlot = true -- #278: station remotes need the character on its own plot
local BaseStub = {
	onOwnPlot = function()
		return onPlot
	end,
}

local refreshed = 0
local CreatureStub = {
	refreshCompanions = function()
		refreshed += 1
	end,
}

-- nothing is in a trade in these tests (TradeLocks is bound by TradeService at runtime)
local TradeLocksStub = {
	REASON = "in_trade",
	isLocked = function()
		return false
	end,
}

-- ProgressEvents (#463): records what the service fires
local progress: { { player: any, stat: string, amount: number, info: any } } = {}
local ProgressStub = {
	fire = function(player: any, stat: string, amount: number, info: any)
		table.insert(progress, { player = player, stat = stat, amount = amount, info = info })
	end,
}

local stubNodes = {
	TradeLocks = { _stub = TradeLocksStub },
	DataService = { _stub = DataStub },
	ProgressEvents = { _stub = ProgressStub },
	CreatureService = { _stub = CreatureStub },
	ExpeditionService = { _stub = ExpeditionStub },
	BaseService = { _stub = BaseStub },
}
local PlayersStub = {
	GetPlayers = function()
		return {}
	end,
	PlayerRemoving = { Connect = function() end },
}

local function stubRequire(target: any): any
	if target == mock.Shared.Net then
		return NetStub
	elseif type(target) == "table" and target._stub then
		return target._stub
	end
	return mock.require(target)
end

local env = {
	game = {
		GetService = function(_self: any, name: string): any
			if name == "ReplicatedStorage" then
				return { Shared = mock.Shared }
			elseif name == "Players" then
				return PlayersStub
			end
			error("unexpected service " .. name)
		end,
	},
	workspace = {
		GetServerTimeNow = function()
			return 123456
		end,
	},
	script = { Parent = stubNodes },
	require = stubRequire,
	task = { wait = function() end },
	math = math,
	table = table,
	string = string,
	os = os,
	type = type,
	typeof = typeof,
	pairs = pairs,
	ipairs = ipairs,
	next = next,
	tostring = tostring,
	tonumber = tonumber,
	error = error,
	assert = assert,
	pcall = pcall,
	print = print,
	warn = print,
	setmetatable = setmetatable,
}

local path = "src/ServerScriptService/Services/EconomyService.luau"
if not fs.isFile(path) then
	path = "../../" .. path
end
local chunk = luau.load(luau.compile(fs.readFile(path)), {
	debugName = path,
	environment = env,
	injectGlobals = false,
})
local EconomyService = chunk()
EconomyService.init()

----------------------------------------------------------------------------
-- accrue: fraction carry
----------------------------------------------------------------------------
do
	local whole, carry = EconomyService.accrue(0, 0.3, 5)
	check(whole == 1 and math.abs(carry - 0.5) < 1e-9, "0.3/s for 5 s pays 1, carries 0.5")
	whole, carry = EconomyService.accrue(carry, 0.3, 5)
	check(whole == 2 and math.abs(carry) < 1e-9, "the carried half adds up: 0.5 + 1.5 = 2")

	-- a tiny income still pays over time
	local total, c = 0, 0
	for _ = 1, 100 do
		local w
		w, c = EconomyService.accrue(c, 0.01, 5) -- 0.05 per tick
		total += w
	end
	check(total == 5 and c < 1, "0.01/s for 500 s pays 5 coins in total")

	whole, carry = EconomyService.accrue(0.4, 0, 5)
	check(whole == 0 and carry == 0.4, "no income: nothing paid, carry kept")
	whole, carry = EconomyService.accrue(0.4, 2, -3)
	check(whole == 0 and carry == 0.4, "negative time pays nothing")
	whole, carry = EconomyService.accrue(0 / 0, 0 / 0, 5)
	check(whole == 0 and carry == 0, "NaN never pays")
	whole = EconomyService.accrue(0, math.huge, 5)
	check(whole == 0, "infinite income never pays")
	whole, carry = EconomyService.accrue(0, 3, 5)
	check(whole == 15 and carry == 0, "whole incomes have no carry")
end

----------------------------------------------------------------------------
-- overflowPick: order
----------------------------------------------------------------------------
do
	local entries = {
		{ uid = "a", price = 50, placed = false, caughtAt = 1 },
		{ uid = "b", price = 10, placed = false, caughtAt = 1 },
		{ uid = "c", price = 10, placed = true, caughtAt = 9 },
		{ uid = "d", price = 10, placed = false, caughtAt = 5 },
		{ uid = "e", price = 30, placed = false, caughtAt = 1 },
	}
	local pick = EconomyService.overflowPick(entries, 3)
	check(#pick == 3, "picks exactly `extra`")
	check(pick[1] == "d" and pick[2] == "b", "cheapest first; equal price: newest catch first")
	check(pick[3] == "e", "habitat creature is never picked: next non-habitat one instead")
	check(
		not table.find(EconomyService.overflowPick(entries, 99), "c"),
		"habitat creature never picked, even for a huge extra"
	)
	check(#EconomyService.overflowPick(entries, 0) == 0, "no extra, nothing sold")
	check(#EconomyService.overflowPick(entries, 99) == 4, "never more than the unplaced ones")
	local allPlaced = {
		{ uid = "p", price = 1, placed = true, caughtAt = 1 },
		{ uid = "q", price = 2, placed = true, caughtAt = 2 },
	}
	check(#EconomyService.overflowPick(allPlaced, 2) == 0, "all extras placed: nothing is sold")
	check(entries[1].uid == "a", "input list is not reordered")
	local again = EconomyService.overflowPick(entries, 3)
	check(again[1] == pick[1] and again[2] == pick[2] and again[3] == pick[3], "same pick every time")
end

----------------------------------------------------------------------------
-- enforceStorage: keeps the cap, sells the cheapest at full price, says so
----------------------------------------------------------------------------
-- the cheapest and the dearest creature (by sell price with an empty board)
local function anyCreatureIds(): (string, string)
	local function price(id: string): number
		return EconomyRules.sellPrice({ id = id }, {})
	end
	local lo, hi = Creatures.list[1].id, Creatures.list[1].id
	for _, c in Creatures.list do
		if price(c.id) < price(lo) then
			lo = c.id
		end
		if price(c.id) > price(hi) then
			hi = c.id
		end
	end
	return lo, hi
end

do
	local player = { Parent = true }
	local data = {
		coins = 0,
		creatures = {},
		habitat = { slots = 2, placed = {} },
		upgrades = { storage = 0 },
		lastOnline = 0,
	}
	profiles[player] = data
	local cap = EconomyRules.storageCap(data)
	local cheap, dear = anyCreatureIds()
	check(cheap ~= dear, "test needs two creatures with different values")
	for i = 1, cap do
		data.creatures["keep" .. i] = { id = dear, stage = 1, caughtAt = i }
	end
	for i = 1, 3 do
		data.creatures["cheap" .. i] = { id = cheap, stage = 1, caughtAt = i }
	end
	table.clear(fired)
	table.clear(changedKeys)
	local board = EconomyService.board()
	local expected = 0
	for i = 1, 3 do
		expected += EconomyRules.sellPrice(data.creatures["cheap" .. i], board)
	end
	local sold = EconomyService.enforceStorage(player)
	check(sold == 3, "3 extras sold")
	check(table.find(changedKeys, "creatures") ~= nil, "client told the creatures changed")
	check(EconomyRules.creatureCount(data.creatures) == cap, "count back at the cap")
	check(data.creatures.cheap1 == nil and data.creatures.keep1 ~= nil, "the cheap ones went")
	check(data.coins == expected, "paid the full sell price (High Demand included)")
	local note = fired[#fired]
	check(
		note and note.name == "Notify" and string.find(note.args[1], "3 creatures sold", 1, true) ~= nil,
		"toast says so"
	)

	table.clear(fired)
	check(EconomyService.enforceStorage(player) == 0 and #fired == 0, "under the cap: nothing sold, no toast")
end

-- Robux pets are never sold, auto-sold or overflow-sold (#634)
do
	local player = { Parent = true }
	local cheap = anyCreatureIds()
	local data = {
		coins = 0,
		creatures = {},
		habitat = { slots = 2, placed = {} },
		upgrades = { storage = 0 },
		lastOnline = 0,
	}
	profiles[player] = data
	local cap = EconomyRules.storageCap(data)
	data.creatures.pet = { id = cheap, stage = 1, caughtAt = 1, origin = "robux" }
	for i = 1, cap + 1 do
		data.creatures["c" .. i] = { id = cheap, stage = 1, caughtAt = i + 1, origin = "caught" }
	end
	local r = handlers.SellCreatures(player, { "pet" })
	check(r.ok == false and r.reason == "robux" and data.creatures.pet ~= nil, "Market refuses a robux pet")
	local mixed = handlers.SellCreatures(player, { "c1", "pet" })
	check(mixed.ok == false and data.creatures.c1 ~= nil, "a sale with a robux pet is refused whole")
	check(EconomyService.autoSell(player, { "pet" }) == 0 and data.creatures.pet ~= nil, "autoSell skips robux pet")
	-- overflow: the pet is the oldest and cheapest tie-loser candidate, still never picked
	EconomyService.enforceStorage(player)
	check(data.creatures.pet ~= nil, "enforceStorage keeps the robux pet")
	-- only robux pets over the cap: nothing sold
	for i = 1, cap + 1 do
		data.creatures["c" .. i] = nil
	end
	for i = 1, cap + 2 do
		data.creatures["p" .. i] = { id = cheap, stage = 1, caughtAt = i, origin = "robux" }
	end
	check(EconomyService.enforceStorage(player) == 0, "enforceStorage sells nothing when only robux pets are over")
end

-- #430 fail safe: a Sky Garden owner whose kept storage is not worked out yet loses nothing
do
	local player = { Parent = true }
	local data = {
		coins = 0,
		creatures = {},
		habitat = { slots = 2, placed = {} },
		upgrades = { storage = 0 },
		lastOnline = 0,
		base = { unlockedStations = {}, expansions = { EastTerrace = true, SkyGarden = true } },
	}
	profiles[player] = data
	local cap = EconomyRules.storageCap(data)
	local cheap = anyCreatureIds()
	for i = 1, cap + 4 do
		data.creatures["c" .. i] = { id = cheap, stage = 1, caughtAt = i }
	end
	check(EconomyService.enforceStorage(player) == 0, "kept storage not settled: nothing sold")
	check(EconomyRules.creatureCount(data.creatures) == cap + 4, "every creature still there")
	data.base.skyGardenStorageKept = 4
	check(EconomyService.enforceStorage(player) == 0, "settled with room for all: nothing sold")
	data.base.skyGardenStorageKept = 1
	check(EconomyService.enforceStorage(player) > 0, "settled: the usual overflow applies")
	check(EconomyRules.creatureCount(data.creatures) == cap + 1, "down to the cap with the kept storage")
end

----------------------------------------------------------------------------
-- offline earnings on load: paid once, capped, nothing for new players
----------------------------------------------------------------------------
do
	local onLoaded = loadedHandlers[1]
	check(onLoaded ~= nil, "EconomyService listens to DataService.Loaded")

	local player = { Parent = true }
	local away = 3 * 3600 -- longer than the cap
	local data = {
		coins = 0,
		creatures = { x = { id = Creatures.list[1].id, stage = 1 } },
		habitat = { slots = 2, placed = {} },
		upgrades = {},
		lastOnline = os.time() - away,
	}
	profiles[player] = data
	local ips = EconomyRules.incomePerSecond(data.creatures, data.habitat.placed)
	table.clear(fired)
	onLoaded(player, data)
	local expected = math.floor(Balance.economy.offlineCapSeconds * ips * Balance.economy.offlineRate)
	check(expected > 0 and data.coins == expected, "pays 50% of income up to the 2 h cap")
	check(#fired == 1 and fired[1].name == "OfflineEarnings" and fired[1].args[1] == expected, "card event sent")
	check(fired[1].args[2] >= away, "card gets the time away")
	check(os.time() - data.lastOnline <= 1, "lastOnline moved to now")
	onLoaded(player, data)
	check(data.coins == expected and #fired == 1, "no double pay in one session")

	local fresh = { Parent = true }
	local d2 = { coins = 0, creatures = data.creatures, habitat = { placed = {} }, upgrades = {}, lastOnline = 0 }
	profiles[fresh] = d2
	table.clear(fired)
	onLoaded(fresh, d2)
	check(d2.coins == 0 and #fired == 0, "new player (lastOnline 0): nothing")

	local skew = { Parent = true }
	local d3 = {
		coins = 0,
		creatures = data.creatures,
		habitat = { placed = {} },
		upgrades = {},
		lastOnline = os.time() + 500,
	}
	profiles[skew] = d3
	onLoaded(skew, d3)
	check(d3.coins == 0 and #fired == 0, "clock skew (lastOnline in the future): nothing")
end

----------------------------------------------------------------------------
-- aquarium boosts (#208): sell x sellMult, offline cap via offlineCapSeconds, placed list trimmed
----------------------------------------------------------------------------
local function creatureWithBoost(stat: string): string?
	for _, c in Creatures.list do
		if c.boost and c.boost.stat == stat and c.condition == nil then
			return c.id
		end
	end
	return nil
end

do
	local BoostRules = mock.require(mock.Shared.BoostRules)
	local seller = creatureWithBoost("sellPrice")
	check(seller ~= nil, "a creature with a sellPrice boost exists")
	local player = { Parent = true }
	local data = {
		coins = 0,
		creatures = { s = { id = seller :: string, stage = 1 }, x = { id = Creatures.list[1].id, stage = 1 } },
		habitat = { slots = 2, placed = {} },
		upgrades = {},
		lastOnline = 0,
	}
	profiles[player] = data
	local board = EconomyService.board()
	local plain = EconomyService.sellValue(player, "x")
	check(plain == EconomyRules.sellPrice(data.creatures.x, board), "no boost placed: plain price")
	data.habitat.placed = { "s" }
	local totals = BoostRules.totals(data.creatures, data.habitat.placed, 2)
	local mult = BoostRules.sellMult(totals)
	check(mult > 1, "the sellPrice creature raises the sell multiplier")
	check(
		EconomyService.sellValue(player, "x") == EconomyRules.sellPrice(data.creatures.x, board, mult),
		"placed sellPrice boost: price x sellMult"
	)
	data.habitat.slots = 0
	check(EconomyService.sellValue(player, "x") == plain, "no slots: the boost doesn't count")
end

-- #291: the shared preview helper equals what the service pays (boosters placed and sold, Coin potion, cap)
do
	local seller = creatureWithBoost("sellPrice")
	local _, dear = anyCreatureIds()
	local function setup(): (any, any)
		local player = { Parent = true }
		local data = {
			coins = 0,
			creatures = {
				s1 = { id = seller :: string, stage = 1 },
				s2 = { id = seller :: string, stage = 1 },
				x = { id = dear, stage = 1 },
			},
			habitat = { slots = 3, placed = { "s1", "s2" } },
			upgrades = {},
			lastOnline = 0,
			research = { active = false, done = { MarketContacts = true } },
			potions = { owned = {}, active = { Coin = { endsAt = os.time() + 600 } } },
		}
		profiles[player] = data
		return player, data
	end

	-- a placed booster is sold alone: its own bonus doesn't count
	local player, data = setup()
	local board = EconomyService.board()
	local now = os.time()
	local expectOne =
		EconomyRules.sellPrice(data.creatures.s1, board, EconomyRules.sellMultFor(data, { s1 = true }, now))
	check(EconomyService.sellValue(player, "s1") == expectOne, "sellValue = sellPrice x sellMultFor (sold excluded)")
	local plainMult = EconomyRules.sellMultFor(data, { s1 = true, s2 = true }, now)
	check(EconomyRules.sellMultFor(data, nil, now) > plainMult, "boosters raise the multiplier until they are excluded")
	check(plainMult > 2, "research x Coin potion are in the helper")

	-- selling two boosters + x together pays exactly the preview total
	local previewMult = EconomyRules.sellMultFor(data, { s1 = true, s2 = true, x = true }, now)
	local preview = 0
	for _, uid in { "s1", "s2", "x" } do
		preview += EconomyRules.sellPrice(data.creatures[uid], board, previewMult)
	end
	local _ = preview
	-- autoSell drops placed (aquarium) uids: only x is sold (#422)
	local expectX = EconomyRules.sellPrice(data.creatures.x, board, EconomyRules.sellMultFor(data, { x = true }, now))
	check(EconomyService.autoSell(player, { "s1", "s2", "x" }) == expectX, "autoSell sells only the unplaced creature")
	check(data.creatures.s1 ~= nil and data.creatures.s2 ~= nil and data.creatures.x == nil, "placed ones stay")

	-- cap reached: lower the cap, the helper and the service agree on the capped value
	local player2, data2 = setup()
	local oldCap = Balance.economy.maxBoostMult
	Balance.economy.maxBoostMult = 2
	check(EconomyRules.sellMultFor(data2, nil, os.time()) == 2, "helper is capped")
	local expectCapped = EconomyRules.sellPrice(data2.creatures.x, board, 2)
	check(EconomyService.sellValue(player2, "x") == expectCapped, "service pays the capped price")
	Balance.economy.maxBoostMult = oldCap
end

do
	local BoostRules = mock.require(mock.Shared.BoostRules)
	local onLoaded = loadedHandlers[1]
	local timeBoost = creatureWithBoost("offlineCap")
	check(timeBoost ~= nil, "a creature with an offlineCap boost exists")
	local player = { Parent = true }
	local data = {
		coins = 0,
		creatures = { t = { id = timeBoost :: string, stage = 4 } },
		habitat = { slots = 2, placed = { "t" } },
		upgrades = {},
		lastOnline = os.time() - 100 * 3600, -- far longer than any cap
	}
	profiles[player] = data
	local ips = EconomyRules.incomePerSecond(data.creatures, data.habitat.placed)
	local totals = BoostRules.totals(data.creatures, data.habitat.placed, 2)
	local capS = BoostRules.offlineCapSeconds(totals)
	check(capS > Balance.economy.offlineCapSeconds, "offlineCap boost raises the cap")
	onLoaded(player, data)
	local expected = EconomyRules.offlineEarnings(100 * 3600, ips * BoostRules.incomeMult(totals), capS)
	check(data.coins == expected and expected > 0, "offline earnings use the boosted cap")
end

----------------------------------------------------------------------------
-- companions (#229): an equipped companion is never sold; its bonus counts toward the caps
----------------------------------------------------------------------------
do
	local BoostRules = mock.require(mock.Shared.BoostRules)
	local player = { Parent = true }
	local id = Creatures.list[1].id
	local data = {
		coins = 0,
		creatures = { pet = { id = id, stage = 1 }, other = { id = id, stage = 1 } },
		habitat = { slots = 2, placed = {} },
		companions = { slots = 1, equipped = { "pet" } },
		collection = {},
		upgrades = { storage = 0 },
		lastOnline = 0,
	}
	profiles[player] = data
	local sellHandler = handlers.SellCreatures
	check(sellHandler ~= nil, "SellCreatures handler registered")
	local r = sellHandler(player, { "other", "pet" })
	check(r.ok == false and r.reason == "equipped", "selling an equipped companion is refused")
	check(data.creatures.pet ~= nil and data.creatures.other ~= nil, "nothing sold on a refused sale")
	onPlot = false
	r = sellHandler(player, { "other" })
	check(r.ok == false and r.reason == "not_on_plot", "selling away from the own plot is refused")
	check(data.creatures.other ~= nil, "nothing sold away from the own plot")
	onPlot = true
	r = sellHandler(player, { "other" })
	check(r.ok == true and data.creatures.other == nil, "an unequipped creature still sells")
	check(EconomyService.autoSell(player, { "pet" }) == 0 and data.creatures.pet ~= nil, "auto-sell skips companions")

	-- storage overflow never picks the companion, even if it is the cheapest
	local cap = EconomyRules.storageCap(data)
	local _, dear = anyCreatureIds()
	for i = 1, cap do
		data.creatures["full" .. i] = { id = dear, stage = 1, caughtAt = i }
	end
	EconomyService.enforceStorage(player)
	check(data.creatures.pet ~= nil, "storage overflow keeps the equipped companion")

	-- sell price includes the companion bonus only through the capped totals
	local t = BoostRules.totalsWith(data.creatures, {}, 2, { "pet" }, 1)
	local _, amt = BoostRules.companionBonusOf(data.creatures.pet)
	local stat = BoostRules.companionBonusOf(data.creatures.pet)
	check(stat ~= nil and math.abs((t[stat :: string] or 0) - amt) < 1e-9, "companion bonus in the totals")
end

----------------------------------------------------------------------------
-- #288: sold creatures don't count toward their own sell bonus
----------------------------------------------------------------------------
do
	local BoostRules = mock.require(mock.Shared.BoostRules)
	local player = { Parent = true }
	local sellId = "AmberKite" -- boost: +5% sell price
	local data = {
		coins = 0,
		creatures = { k1 = { id = sellId, stage = 1 }, k2 = { id = sellId, stage = 1 } },
		habitat = { slots = 2, placed = { "k1", "k2" } },
		companions = { slots = 0, equipped = {} },
		collection = {},
		upgrades = { storage = 0 },
		lastOnline = 0,
	}
	profiles[player] = data
	local board = EconomyRules.demandBoard(EconomyRules.slotAt(123456))
	local full = BoostRules.sellMult(BoostRules.totals(data.creatures, data.habitat.placed, 2))
	check(full > 1, "two Amber Kites give a sell bonus")
	local other = { k1 = true } -- sold k1: only k2 still boosts
	local exp1 = EconomyRules.sellPrice(
		data.creatures.k1,
		board,
		BoostRules.sellMult(BoostRules.totals(data.creatures, { "k2" }, 2))
	)
	local sv = EconomyService.sellValue(player, "k1")
	check(sv == exp1, "sellValue leaves the sold creature out of the bonus")
	local expBoth = 2 * EconomyRules.sellPrice(data.creatures.k1, board, 1)
	local r = handlers.SellCreatures(player, { "k1", "k2" })
	check(r.ok == false and r.reason == "in_habitat", "remote sale of aquarium creatures is refused (B5)")
	check(data.creatures.k1 ~= nil and data.creatures.k2 ~= nil and data.coins == 0, "refused sale changes nothing")
	local mixed = handlers.SellCreatures(player, { "k1", "ghost" })
	check(mixed.ok == false, "one placed uid fails the whole request")
	-- overflow / autoSell path
	data.creatures = { k1 = { id = sellId, stage = 1 }, k2 = { id = sellId, stage = 1 } }
	data.habitat.placed = { "k1", "k2" }
	data.coins = 0
	local paid = EconomyService.autoSell(player, { "k1", "k2" })
	check(paid == 0 and data.coins == 0 and data.creatures.k1 ~= nil, "autoSell never sells placed creatures (#422)")
	data.habitat.placed = {}
	paid = EconomyService.autoSell(player, { "k1", "k2" })
	check(paid == expBoth and data.coins == expBoth, "autoSell pays no self-boost")
	local _ = other
end

----------------------------------------------------------------------------
-- tick: one throwing profile never stops income for the others (#276)
----------------------------------------------------------------------------
do
	local onLoaded = loadedHandlers[1]
	local bad, good = { Parent = true, Name = "Bad" }, { Parent = true, Name = "Good" }
	local badData = setmetatable({ coins = 0, lastOnline = 0 }, {
		__index = function()
			error("corrupt profile")
		end,
	})
	local goodData = {
		coins = 0,
		creatures = { x = { id = Creatures.list[1].id, stage = 1 } },
		habitat = { slots = 2, placed = { "x" } },
		upgrades = {},
		lastOnline = 0,
	}
	profiles[bad], profiles[good] = badData, goodData
	onLoaded(bad, badData)
	onLoaded(good, goodData)
	local base = os.clock()
	local ok = true
	for i = 1, 200 do -- a slow creature's fractions add up over many ticks
		local tickOk = pcall(EconomyService.tick, base + i * Base.incomeTickSeconds)
		ok = ok and tickOk
	end
	check(ok, "tick never throws, even when one player's profile does")
	check(goodData.coins > 0, "the other player still gets income")
end

----------------------------------------------------------------------------
-- essence (#265): sales and overflow pay rarity-only essence
----------------------------------------------------------------------------
do
	local BreweryRules = mock.require(mock.Shared.BreweryRules)
	local player = {}
	local id = Creatures.list[1].id
	local per = BreweryRules.essenceForCreature(id)
	local data = {
		coins = 0,
		creatures = {
			a = { id = id, stage = 1, modifiers = {}, size = "Normal" },
			b = { id = id, stage = 1, modifiers = {}, size = "Normal" },
			c = { id = id, stage = 1, modifiers = { "Golden" }, size = "Giant" },
		},
		habitat = { slots = 2, placed = {} },
		companions = { slots = 1, equipped = {} },
		collection = {},
		upgrades = { storage = 0 },
		lastOnline = 0,
	}
	profiles[player] = data
	check(per > 0, "the first creature gives essence")
	table.clear(progress)
	local r = handlers.SellCreatures(player, { "a", "b" })
	check(r.ok == true and data.essence == per * 2, "remote sale pays essence per creature")
	local ev = progress[1]
	check(
		#progress == 1 and ev.stat == "sell" and ev.amount == 2 and ev.info.count == 2 and ev.info.coins == r.coins,
		"a Market sale fires one sell progress event (#463)"
	)
	check(
		ev ~= nil and type(ev.info.highDemand) == "boolean" and ev.info.highDemand == (ev.info.demandCount > 0),
		"sell event: highDemand matches demandCount"
	)
	EconomyService.autoSell(player, { "c" })
	check(#progress == 1, "auto-sell fires no sell progress event")
	check(data.essence == per * 3, "auto-sell pays the same essence (modifiers and size don't count)")
	check(EconomyService.autoSell(player, { "c" }) == 0 and data.essence == per * 3, "nothing sold, no essence")
	local rejected = handlers.SellCreatures(player, { "ghost" })
	check(rejected.ok == false and data.essence == per * 3, "a refused sale pays no essence")

	-- overflow: the creatures it sells pay essence too
	data.essence = 0
	local cap = EconomyRules.storageCap(data)
	for i = 1, cap + 2 do
		data.creatures["full" .. i] = { id = id, stage = 1, modifiers = {}, size = "Normal", caughtAt = i }
	end
	local sold = EconomyService.enforceStorage(player)
	check(sold > 0 and data.essence == per * 2, "storage overflow pays essence for what it sells")
end

print(string.format("EconomyService.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
