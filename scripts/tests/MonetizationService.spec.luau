--!strict
-- MonetizationService receipt, pass, and product grant paths (Stage 12 #661; run with lune).
-- Run from the repo root:  lune run scripts/tests/MonetizationService.spec.luau
-- Loads MonetizationService with @lune/luau and stub services; Configs and Rules are real via MockShared.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Monetization = mock.require(mock.Shared.Config.Monetization)
local MonetizationRules = mock.require(mock.Shared.MonetizationRules)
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
local DECISION = {
	PurchaseGranted = { Name = "PurchaseGranted" },
	NotProcessedYet = { Name = "NotProcessedYet" },
}

local firedAll: { { name: string, args: { any } } } = {}
local NetStub = {
	fireAll = function(name: string, ...: any)
		table.insert(firedAll, { name = name, args = { ... } })
	end,
}

local player: any = {
	Name = "Buyer",
	DisplayName = "Buyer",
	UserId = 4242,
	Parent = {},
	attrs = {},
}
function player:SetAttribute(k: string, v: any)
	self.attrs[k] = v
end
function player:GetAttribute(k: string): any
	return self.attrs[k]
end

local data: any = nil
local persistedCoins = 0
local persistedJournalCount = 0
local saveCalls = 0
local failSave = false
local yieldOnSave = false
local yieldOnWait = false
local changes: { string } = {}
local loadedHandlers: { (any, any) -> () } = {}
local purchasedCoinCalls: { number } = {}
local earnedCoinCalls: { number } = {}

local function countKeys(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

local DataStub = {
	get = function(p: any): any
		return if p == player then data else nil
	end,
	waitFor = function(p: any, _timeout: number?): any
		return if p == player then data else nil
	end,
	changed = function(_p: any, key: string)
		table.insert(changes, key)
	end,
	saveNow = function(p: any): boolean
		if yieldOnSave then
			coroutine.yield("saving")
		end
		saveCalls += 1
		if failSave or p ~= player or data == nil then
			return false
		end
		persistedCoins = data.coins
		local journal = if type(data.purchases) == "table" then data.purchases.processedReceiptIds else nil
		persistedJournalCount = if type(journal) == "table" then countKeys(journal) else 0
		return true
	end,
	addPurchasedCoins = function(p: any, amount: number): boolean
		if p ~= player or data == nil or amount ~= amount or amount <= 0 or amount == math.huge then
			return false
		end
		local whole = math.floor(amount)
		data.coins += whole
		table.insert(purchasedCoinCalls, whole)
		table.insert(changes, "coins")
		return true
	end,
	addCoins = function(p: any, amount: number): boolean
		if p ~= player or data == nil or amount ~= amount or math.abs(amount) == math.huge then
			return false
		end
		data.coins += amount
		if amount > 0 then
			data.stats.coinsEarned += amount
		end
		table.insert(earnedCoinCalls, amount)
		table.insert(changes, "coins")
		return true
	end,
	Loaded = {
		Connect = function(_self: any, fn: (any, any) -> ())
			table.insert(loadedHandlers, fn)
		end,
	},
}

local baseIncome = 5
local EconomyStub = {
	baseIncomePerSecond = function(_p: any): number
		return baseIncome
	end,
}

local liveRun = false
local rechargesThisRun = 0
local rechargeRefills = 0
local ExpeditionStub = {
	applyRecharge = function(_p: any, entry: any): (boolean, string?)
		if not liveRun then
			return false, "no_run"
		end
		if not MonetizationRules.rechargeAllowed(entry, rechargesThisRun) then
			return false, "limit"
		end
		rechargesThisRun += 1
		rechargeRefills += 1
		return true, nil
	end,
}

local potionsGiven: { { id: string, count: number } } = {}
local PotionStub = {
	give = function(p: any, id: string, count: number): boolean
		if p ~= player or data == nil then
			return false
		end
		data.potions.owned[id] = (data.potions.owned[id] or 0) + count
		table.insert(potionsGiven, { id = id, count = count })
		return true
	end,
}

local passOwnership: { [number]: { Owned: boolean, Active: boolean } } = {}
local passOwnershipError = false
local passFinishedHandlers: { (any, number, boolean) -> () } = {}
local MarketplaceStub: any = {
	ProcessReceipt = nil,
	PromptGamePassPurchaseFinished = {
		Connect = function(_self: any, fn: (any, number, boolean) -> ())
			table.insert(passFinishedHandlers, fn)
		end,
	},
	GetPassOwnershipAsync = function(_self: any, _p: any, passId: number): any
		if passOwnershipError then
			error("marketplace unavailable")
		end
		return passOwnership[passId] or { Owned = false, Active = false }
	end,
}

local PlayersStub = {
	GetPlayerByUserId = function(_self: any, userId: number): any
		return if userId == player.UserId then player else nil
	end,
	GetPlayers = function(_self: any): { any }
		return {}
	end,
	PlayerAdded = {
		Connect = function() end,
	},
}

local PolicyStub = {
	GetPolicyInfoForPlayerAsync = function(_self: any, _p: any): any
		return { ArePaidRandomItemsRestricted = false }
	end,
}

local ReplicatedStorageStub: any = {
	Shared = mock.Shared,
	attrs = {},
}
function ReplicatedStorageStub:SetAttribute(k: string, v: any)
	self.attrs[k] = v
end
function ReplicatedStorageStub:GetAttribute(k: string): any
	return self.attrs[k]
end

local RunServiceStub = {
	IsStudio = function(_self: any): boolean
		return false
	end,
}

local guidSeq = 0
local HttpServiceStub = {
	GenerateGUID = function(_self: any, _curly: boolean?): string
		guidSeq += 1
		return "guid-" .. tostring(guidSeq)
	end,
}

local stubNodes: any = {
	DataService = { _stub = DataStub },
	EconomyService = { _stub = EconomyStub },
	ExpeditionService = { _stub = ExpeditionStub },
	PotionService = { _stub = PotionStub },
	DebugService = { _stub = { commands = {} } },
}
function stubNodes:FindFirstChild(_name: string): any
	return nil
end

local function stubRequire(target: any): any
	if target == mock.Shared.Net then
		return NetStub
	elseif type(target) == "table" and target._stub then
		return target._stub
	end
	return mock.require(target)
end

local now = 1_800_000_000
local warnings: { string } = {}

local env = {
	game = {
		GetService = function(_self: any, name: string): any
			if name == "MarketplaceService" then
				return MarketplaceStub
			elseif name == "Players" then
				return PlayersStub
			elseif name == "PolicyService" then
				return PolicyStub
			elseif name == "ReplicatedStorage" then
				return ReplicatedStorageStub
			elseif name == "RunService" then
				return RunServiceStub
			elseif name == "HttpService" then
				return HttpServiceStub
			end
			error("unexpected service " .. name)
		end,
	},
	Enum = {
		ProductPurchaseDecision = DECISION,
	},
	script = { Parent = stubNodes },
	require = stubRequire,
	task = {
		wait = function(dt: number?)
			if yieldOnWait then
				coroutine.yield("wait", dt)
			end
		end,
		spawn = function(fn: (...any) -> (), ...: any)
			fn(...)
		end,
		delay = function(_t: number, _fn: () -> ()) end,
	},
	os = {
		time = function()
			return now
		end,
		clock = os.clock,
	},
	math = math,
	table = table,
	string = string,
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
	warn = function(...: any)
		local parts: { string } = {}
		for i = 1, select("#", ...) do
			parts[i] = tostring(select(i, ...))
		end
		table.insert(warnings, table.concat(parts, " "))
	end,
	setmetatable = setmetatable,
}

local function loadService(name: string): any
	local path = "src/ServerScriptService/Services/" .. name .. ".luau"
	if not fs.isFile(path) then
		path = "../../" .. path
	end
	local chunk = luau.load(luau.compile(fs.readFile(path)), {
		debugName = path,
		environment = env,
		injectGlobals = false,
	})
	return chunk()
end

local MonetizationService = loadService("MonetizationService")
MonetizationService.init()

check(
	MarketplaceStub.ProcessReceipt == MonetizationService.processReceipt,
	"init binds MarketplaceService.ProcessReceipt"
)

local function freshData(): any
	return {
		coins = 0,
		stats = { coinsEarned = 0 },
		passes = {},
		purchases = { processedReceiptIds = {} },
		potions = { owned = {}, active = {} },
		creatures = {},
		skins = { owned = {}, equipped = { rocket = "Default", drone = "Default" } },
	}
end

local function reset()
	data = freshData()
	player.attrs = {}
	ReplicatedStorageStub.attrs = {}
	persistedCoins = 0
	persistedJournalCount = 0
	saveCalls = 0
	failSave = false
	yieldOnSave = false
	yieldOnWait = false
	changes = {}
	purchasedCoinCalls = {}
	earnedCoinCalls = {}
	potionsGiven = {}
	firedAll = {}
	warnings = {}
	liveRun = false
	rechargesThisRun = 0
	rechargeRefills = 0
	passOwnership = {}
	passOwnershipError = false
	baseIncome = 5
end

local function receipt(productId: number, purchaseId: string, userId: number?): any
	return {
		PlayerId = userId or player.UserId,
		ProductId = productId,
		PurchaseId = purchaseId,
		CurrencySpent = 29,
	}
end

local function hasWarning(needle: string): boolean
	for _, w in warnings do
		if string.find(w, needle, 1, true) ~= nil then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------
-- 1. Idempotent: same PurchaseId twice grants once
----------------------------------------------------------------------------
reset()
do
	local entry = Monetization.byKey.PotionLuck1
	local info = receipt(entry.id, "rcpt-idem-1")
	local d1 = MonetizationService.processReceipt(info)
	local d2 = MonetizationService.processReceipt(info)
	check(d1 == DECISION.PurchaseGranted, "idempotent: first receipt returns PurchaseGranted")
	check(d2 == DECISION.PurchaseGranted, "idempotent: second receipt returns PurchaseGranted")
	check(#potionsGiven == 1 and data.potions.owned.Luck1 == 1, "idempotent: same PurchaseId twice grants once")
	check(
		countKeys(data.purchases.processedReceiptIds) == 1 and data.purchases.processedReceiptIds["rcpt-idem-1"] == now,
		"idempotent: journal holds the PurchaseId once"
	)
end

----------------------------------------------------------------------------
-- 2. Re-entry: second processReceipt while first is yielding in saveNow
----------------------------------------------------------------------------
reset()
do
	local entry = Monetization.byKey.PotionLuck1
	local info = receipt(entry.id, "rcpt-reentry-1")
	yieldOnSave = true
	yieldOnWait = true

	local co1 = coroutine.create(function()
		return MonetizationService.processReceipt(info)
	end)
	local ok1, tag1 = coroutine.resume(co1)
	check(ok1 and tag1 == "saving", "re-entry: first call yields inside saveNow")

	local co2 = coroutine.create(function()
		return MonetizationService.processReceipt(info)
	end)
	local ok2, tag2 = coroutine.resume(co2)
	check(ok2 and tag2 == "wait", "re-entry: second call waits on the per-player lock")

	-- finish first save, releasing the lock
	yieldOnSave = false
	yieldOnWait = false
	local ok1b, d1 = coroutine.resume(co1)
	check(ok1b and d1 == DECISION.PurchaseGranted, "re-entry: first call finishes with PurchaseGranted")

	-- resume second call; journal already holds the id so it must not grant again
	local ok2b, d2 = coroutine.resume(co2)
	check(ok2b and d2 == DECISION.PurchaseGranted, "re-entry: second call finishes with PurchaseGranted")
	check(#potionsGiven == 1 and data.potions.owned.Luck1 == 1, "re-entry: concurrent calls grant once")
	check(countKeys(data.purchases.processedReceiptIds) == 1, "re-entry: journal holds the PurchaseId once")
end

----------------------------------------------------------------------------
-- 3. Save failure -> NotProcessedYet; retry grants exactly once
----------------------------------------------------------------------------
reset()
do
	local entry = Monetization.byKey.CoinPackSmall
	local expected = MonetizationRules.coinPackCoins(entry, baseIncome)
	local info = receipt(entry.id, "rcpt-savefail-1")

	-- same-session retry: save fails -> NotProcessedYet, nothing persisted; retry confirms save without double grant
	failSave = true
	local d1 = MonetizationService.processReceipt(info)
	check(d1 == DECISION.NotProcessedYet, "save failure: failed save returns NotProcessedYet")
	check(
		persistedCoins == 0 and persistedJournalCount == 0,
		"save failure: persisted store has no grant while save fails"
	)

	failSave = false
	local d2 = MonetizationService.processReceipt(info)
	check(d2 == DECISION.PurchaseGranted, "save failure: same-session retry returns PurchaseGranted")
	check(
		#purchasedCoinCalls == 1 and data.coins == expected and persistedCoins == expected,
		"save failure: same-session retry grants exactly once"
	)
end

-- rejoin / crash-after-failed-save retry: persisted snapshot has no grant visible; retry grants once
reset()
do
	local entry = Monetization.byKey.CoinPackSmall
	local expected = MonetizationRules.coinPackCoins(entry, baseIncome)
	local info = receipt(entry.id, "rcpt-savefail-rejoin")

	failSave = true
	local d1 = MonetizationService.processReceipt(info)
	check(d1 == DECISION.NotProcessedYet, "save failure (rejoin): failed save returns NotProcessedYet")
	check(persistedCoins == 0, "save failure (rejoin): persisted snapshot has no grant visible")

	-- simulate reload from the persisted snapshot (no grant or journal entry survived)
	data = freshData()
	purchasedCoinCalls = {}
	failSave = false
	local d2 = MonetizationService.processReceipt(info)
	check(d2 == DECISION.PurchaseGranted, "save failure (rejoin): retry after reload returns PurchaseGranted")
	check(
		#purchasedCoinCalls == 1 and data.coins == expected and persistedCoins == expected,
		"save failure (rejoin): retry after reload grants exactly once"
	)
end

----------------------------------------------------------------------------
-- 4. No data yet (unloaded profile / absent player) -> NotProcessedYet
----------------------------------------------------------------------------
reset()
do
	local entry = Monetization.byKey.PotionLuck1
	data = nil
	local d1 = MonetizationService.processReceipt(receipt(entry.id, "rcpt-nodata-1"))
	check(d1 == DECISION.NotProcessedYet, "no data: unloaded profile returns NotProcessedYet")
	check(#potionsGiven == 0 and saveCalls == 0, "no data: unloaded profile grants nothing and skips save")

	data = freshData()
	local d2 = MonetizationService.processReceipt(receipt(entry.id, "rcpt-absent-1", 999999))
	check(d2 == DECISION.NotProcessedYet, "no data: absent player returns NotProcessedYet")
	check(#potionsGiven == 0 and saveCalls == 0, "no data: absent player grants nothing")
end

----------------------------------------------------------------------------
-- 5. Unknown product id -> NotProcessedYet and a warning
----------------------------------------------------------------------------
reset()
do
	local d1 = MonetizationService.processReceipt(receipt(999_999_999, "rcpt-unknown-1"))
	check(d1 == DECISION.NotProcessedYet, "unknown product: unknown ProductId returns NotProcessedYet")
	check(hasWarning("unknown product"), "unknown product: emits a warning")
	check(
		#potionsGiven == 0 and #purchasedCoinCalls == 0 and saveCalls == 0,
		"unknown product: grants nothing and skips save"
	)

	warnings = {}
	local passEntry = Monetization.byKey.DoubleCoins
	local d2 = MonetizationService.processReceipt(receipt(passEntry.id, "rcpt-pass-as-product"))
	check(d2 == DECISION.NotProcessedYet, "unknown product: pass id as ProductId returns NotProcessedYet")
	check(hasWarning("unknown product"), "unknown product: pass id as ProductId emits a warning")
end

----------------------------------------------------------------------------
-- 6. Coin pack: purchased-coins path, stats.coinsEarned untouched
----------------------------------------------------------------------------
reset()
do
	baseIncome = 10
	local entry = Monetization.byKey.CoinPackMedium
	local expected = MonetizationRules.coinPackCoins(entry, baseIncome)
	check(expected == 10 * 3 * 3600, "coin pack: scaled amount matches MonetizationRules.coinPackCoins")

	local d = MonetizationService.processReceipt(receipt(entry.id, "rcpt-coinpack-1"))
	check(d == DECISION.PurchaseGranted, "coin pack: returns PurchaseGranted")
	check(
		#purchasedCoinCalls == 1 and purchasedCoinCalls[1] == expected,
		"coin pack: uses DataService.addPurchasedCoins"
	)
	check(#earnedCoinCalls == 0, "coin pack: never calls DataService.addCoins")
	check(data.coins == expected, "coin pack: adds expected coins to data.coins")
	check(data.stats.coinsEarned == 0, "coin pack: stats.coinsEarned does not change")
end

----------------------------------------------------------------------------
-- 7. Instant Recharge: no live run -> fallback; 2nd recharge in same run -> fallback
----------------------------------------------------------------------------
reset()
do
	local entry = Monetization.byKey.InstantRecharge
	local fallbackPack = Monetization.byKey.CoinPackSmall
	local fallbackCoins = MonetizationRules.coinPackCoins(fallbackPack, baseIncome)

	-- no live run -> fallback coin pack
	liveRun = false
	local dNoRun = MonetizationService.processReceipt(receipt(entry.id, "rcpt-recharge-norun"))
	check(dNoRun == DECISION.PurchaseGranted, "instant recharge (no run): returns PurchaseGranted")
	check(rechargeRefills == 0, "instant recharge (no run): does not refill battery")
	check(
		#purchasedCoinCalls == 1 and data.coins == fallbackCoins and data.stats.coinsEarned == 0,
		"instant recharge (no run): grants CoinPackSmall fallback without touching coinsEarned"
	)

	-- live run: first recharge refills; second recharge in same run -> fallback
	reset()
	liveRun = true
	local dFirst = MonetizationService.processReceipt(receipt(entry.id, "rcpt-recharge-run-1"))
	check(dFirst == DECISION.PurchaseGranted, "instant recharge (live run 1st): returns PurchaseGranted")
	check(
		rechargeRefills == 1 and #purchasedCoinCalls == 0,
		"instant recharge (live run 1st): refills once, no fallback"
	)

	local dSecond = MonetizationService.processReceipt(receipt(entry.id, "rcpt-recharge-run-2"))
	check(dSecond == DECISION.PurchaseGranted, "instant recharge (live run 2nd): returns PurchaseGranted")
	check(rechargeRefills == 1, "instant recharge (live run 2nd): does not refill a second time")
	check(
		#purchasedCoinCalls == 1 and data.coins == fallbackCoins and data.stats.coinsEarned == 0,
		"instant recharge (live run 2nd): grants fallback coin pack instead"
	)
end

----------------------------------------------------------------------------
-- 8. Pass ownership: free trial grants nothing; Owned = true grants once
----------------------------------------------------------------------------
reset()
do
	local passEntry = Monetization.byKey.DoubleCoins
	local attrName = Monetization.ATTR.passPrefix .. passEntry.key

	-- prompt finished with free trial ({ Owned = false, Active = true }): nothing granted
	passOwnership[passEntry.id] = { Owned = false, Active = true }
	for _, fn in passFinishedHandlers do
		fn(player, passEntry.id, true)
	end
	check(data.passes[passEntry.key] == nil, "pass ownership (prompt): free trial grants nothing")
	check(
		player:GetAttribute(attrName) == nil and saveCalls == 0,
		"pass ownership (prompt): free trial sets no attr or save"
	)

	-- prompt finished with Owned = true: granted once
	passOwnership[passEntry.id] = { Owned = true, Active = true }
	for _, fn in passFinishedHandlers do
		fn(player, passEntry.id, true)
	end
	check(type(data.passes[passEntry.key]) == "number", "pass ownership (prompt): Owned = true records pass")
	check(player:GetAttribute(attrName) == true, "pass ownership (prompt): Owned = true sets Pass_ attribute")
	check(saveCalls == 1, "pass ownership (prompt): Owned = true saves once")

	-- repeated prompt finished event does not re-record or re-save
	local firstTime = data.passes[passEntry.key]
	now += 60
	changes = {}
	for _, fn in passFinishedHandlers do
		fn(player, passEntry.id, true)
	end
	check(
		data.passes[passEntry.key] == firstTime and #changes == 0 and saveCalls == 1,
		"pass ownership (prompt): second finished event does not re-grant or re-save"
	)

	-- onLoaded (join) path: free trial ignored, Owned = true granted once, failed lookup keeps sticky passes
	reset()
	local vipEntry = Monetization.byKey.VIP
	passOwnership[passEntry.id] = { Owned = false, Active = true }
	passOwnership[vipEntry.id] = { Owned = true, Active = true }
	for _, fn in loadedHandlers do
		fn(player, data)
	end
	check(
		data.passes[passEntry.key] == nil and player:GetAttribute(attrName) == nil,
		"pass ownership (join): free trial on join grants nothing"
	)
	check(
		type(data.passes[vipEntry.key]) == "number"
			and player:GetAttribute(Monetization.ATTR.passPrefix .. vipEntry.key) == true,
		"pass ownership (join): Owned = true on join records pass and sets attribute"
	)

	-- failed lookup never removes an owned pass (sticky)
	passOwnershipError = true
	for _, fn in loadedHandlers do
		fn(player, data)
	end
	check(type(data.passes[vipEntry.key]) == "number", "pass ownership (sticky): lookup error keeps owned pass")
end

----------------------------------------------------------------------------
-- 9. Every product in Config/Monetization grants exactly its one effect
----------------------------------------------------------------------------
do
	local productCount = 0
	local testedCount = 0
	for _, entry in Monetization.list do
		if entry.kind ~= "product" then
			continue
		end
		productCount += 1
		reset()
		now += 100_000 -- clear any prior serverLuck window from earlier iterations
		liveRun = true -- allow InstantRecharge's primary effect path

		local fx = entry.effects[1]
		check(#entry.effects == 1, "product " .. entry.key .. ": has exactly one effect in Config")
		local d = MonetizationService.processReceipt(receipt(entry.id, "rcpt-all-" .. entry.key))

		local function otherEffectsClean(allowed: string): boolean
			local noPotions = allowed == "potion" or #potionsGiven == 0
			local noCoins = allowed == "coinPack" or (#purchasedCoinCalls == 0 and data.coins == 0)
			local noRefill = allowed == "recharge" or rechargeRefills == 0
			local noSkins = allowed == "skin" or countKeys(data.skins.owned) == 0
			local noPets = allowed == "pet" or countKeys(data.creatures) == 0
			local noServerLuck = allowed == "serverLuck" or #firedAll == 0
			return noPotions and noCoins and noRefill and noSkins and noPets and noServerLuck
		end

		if fx.kind == "potion" then
			testedCount += 1
			check(d == DECISION.PurchaseGranted, "product " .. entry.key .. ": PurchaseGranted")
			check(
				#potionsGiven == 1
					and potionsGiven[1].id == fx.id
					and potionsGiven[1].count == fx.count
					and otherEffectsClean("potion"),
				"product " .. entry.key .. ": grants only its potion"
			)
		elseif fx.kind == "coinPack" then
			testedCount += 1
			local expected = MonetizationRules.coinPackCoins(entry, baseIncome)
			check(d == DECISION.PurchaseGranted, "product " .. entry.key .. ": PurchaseGranted")
			check(
				#purchasedCoinCalls == 1
					and data.coins == expected
					and data.stats.coinsEarned == 0
					and otherEffectsClean("coinPack"),
				"product " .. entry.key .. ": grants only its coin pack"
			)
		elseif fx.kind == "serverLuck" then
			testedCount += 1
			check(d == DECISION.PurchaseGranted, "product " .. entry.key .. ": PurchaseGranted")
			check(
				ReplicatedStorageStub:GetAttribute(Monetization.ATTR.serverLuckMult) == fx.mult
					and ReplicatedStorageStub:GetAttribute(Monetization.ATTR.serverLuckEndsAt) == now + (fx.seconds or 0)
					and #firedAll == 1
					and firedAll[1].name == "ServerLuckStarted"
					and otherEffectsClean("serverLuck"),
				"product " .. entry.key .. ": grants only Server Luck and announces once"
			)
		elseif fx.kind == "recharge" then
			testedCount += 1
			check(d == DECISION.PurchaseGranted, "product " .. entry.key .. ": PurchaseGranted")
			check(
				rechargeRefills == 1 and otherEffectsClean("recharge"),
				"product " .. entry.key .. ": grants only one battery refill"
			)
		elseif fx.kind == "skin" then
			testedCount += 1
			check(d == DECISION.PurchaseGranted, "product " .. entry.key .. ": PurchaseGranted")
			check(
				data.skins.owned[fx.id :: string] == true
					and countKeys(data.skins.owned) == 1
					and otherEffectsClean("skin"),
				"product " .. entry.key .. ": grants only its Robux skin"
			)
		elseif fx.kind == "pet" then
			testedCount += 1
			if Creatures.byId[fx.id :: string] == nil then
				check(
					d == DECISION.NotProcessedYet
						and countKeys(data.creatures) == 0
						and data.purchases.processedReceiptIds["rcpt-all-" .. entry.key] == nil
						and otherEffectsClean("none"),
					"product " .. entry.key .. ": NotProcessedYet while creature config is missing"
				)
			else
				check(d == DECISION.PurchaseGranted, "product " .. entry.key .. ": PurchaseGranted")
				local added: any = nil
				for _, c in data.creatures do
					added = c
				end
				check(
					countKeys(data.creatures) == 1
						and added ~= nil
						and added.id == fx.id
						and added.origin == "robux"
						and otherEffectsClean("pet"),
					"product " .. entry.key .. ": grants only its Robux pet"
				)
			end
		else
			check(false, "product " .. entry.key .. ": unexpected effect kind " .. tostring(fx.kind))
		end
	end
	check(productCount > 0 and testedCount == productCount, "every product in Config/Monetization was tested")
end

print(string.format("MonetizationService.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
