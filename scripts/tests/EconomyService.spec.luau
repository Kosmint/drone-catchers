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
local NetStub = {
	on = function() end,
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

local stubNodes = {
	DataService = { _stub = DataStub },
	ExpeditionService = { _stub = ExpeditionStub },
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
	check(pick[3] == "c", "habitat creature only after the cheaper non-habitat ones")
	check(#EconomyService.overflowPick(entries, 0) == 0, "no extra, nothing sold")
	check(#EconomyService.overflowPick(entries, 99) == 5, "never more than owned")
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

print(string.format("EconomyService.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
