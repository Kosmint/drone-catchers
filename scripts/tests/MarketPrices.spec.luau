--!strict
-- Unit tests for MarketController sell price parity with EconomyService (#654; run with lune).
-- Run from the repo root:  lune run scripts/tests/MarketPrices.spec.luau
-- Loads both MarketController (client) and EconomyService (server) against the real Shared
-- modules (EconomyRules, MonetizationRules, Config) to verify cards, sort, totals, confirm
-- dialog, and live DataController.Changed("passes") refreshes match EconomyService.sellValue.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Balance = mock.require(mock.Shared.Config.Balance)
local Creatures = mock.require(mock.Shared.Config.Creatures)
local Market = mock.require(mock.Shared.Config.Market)
local Rarities = mock.require(mock.Shared.Config.Rarities)
local EconomyRules = mock.require(mock.Shared.EconomyRules)
local MonetizationRules = mock.require(mock.Shared.MonetizationRules)
local NumberFormat = mock.require(mock.Shared.Util.NumberFormat)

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
-- Lightweight Signal + Instance harness for MarketController
----------------------------------------------------------------------------
type FakeSignal = {
	_listeners: { (...any) -> () },
	Connect: (self: FakeSignal, fn: (...any) -> ()) -> { Disconnect: () -> () },
	Fire: (self: FakeSignal, ...any) -> (),
}

local function makeSignal(): FakeSignal
	local sig: FakeSignal = {
		_listeners = {},
		Connect = function(self: FakeSignal, fn: (...any) -> ())
			table.insert(self._listeners, fn)
			local active = true
			return {
				Disconnect = function()
					if not active then
						return
					end
					active = false
					local idx = table.find(self._listeners, fn)
					if idx then
						table.remove(self._listeners, idx)
					end
				end,
			}
		end,
		Fire = function(self: FakeSignal, ...: any)
			local snapshot = table.clone(self._listeners)
			for _, fn in snapshot do
				fn(...)
			end
		end,
	}
	return sig
end

local instanceMethods: { [string]: any } = {}

function instanceMethods.FindFirstChild(self: any, name: string): any
	for _, child in self._children do
		if child.Name == name then
			return child
		end
	end
	return nil
end

function instanceMethods.FindFirstChildOfClass(self: any, className: string): any
	for _, child in self._children do
		if child.ClassName == className then
			return child
		end
	end
	return nil
end

function instanceMethods.GetChildren(self: any): { any }
	return table.clone(self._children)
end

function instanceMethods.GetDescendants(self: any): { any }
	local out: { any } = {}
	local function visit(node: any)
		for _, child in node._children do
			table.insert(out, child)
			visit(child)
		end
	end
	visit(self)
	return out
end

function instanceMethods.IsA(self: any, className: string): boolean
	return self.ClassName == className
end

function instanceMethods.IsDescendantOf(self: any, ancestor: any): boolean
	local cur = self._parent
	while cur do
		if cur == ancestor then
			return true
		end
		cur = cur._parent
	end
	return false
end

function instanceMethods.GetPropertyChangedSignal(self: any, prop: string): FakeSignal
	local sig = self._propSignals[prop]
	if not sig then
		sig = makeSignal()
		self._propSignals[prop] = sig
	end
	return sig
end

function instanceMethods.Destroy(self: any)
	self.Parent = nil
end

local function makeInstance(className: string): any
	local raw: { [string]: any } = {
		ClassName = className,
		Name = className,
		_parent = nil,
		_children = {},
		_propSignals = {},
		Visible = true,
		Enabled = true,
		Text = "",
		Scale = 1,
		AbsoluteSize = roblox.Vector2.new(800, 600),
		CanvasPosition = roblox.Vector2.new(0, 0),
		Position = roblox.UDim2.fromOffset(0, 0),
		Size = roblox.UDim2.fromOffset(0, 0),
		Activated = makeSignal(),
	}
	local proxy = setmetatable({}, {
		__index = function(_self: any, key: string): any
			if key == "Parent" then
				return raw._parent
			end
			local v = raw[key]
			if v ~= nil then
				return v
			end
			return instanceMethods[key]
		end,
		__newindex = function(self: any, key: string, value: any)
			if key == "Parent" then
				local old = raw._parent
				if old then
					local idx = table.find(old._children, self)
					if idx then
						table.remove(old._children, idx)
					end
				end
				raw._parent = value
				if value then
					table.insert(value._children, self)
				end
				return
			end
			raw[key] = value
		end,
	})
	return proxy
end

local function readRepoFile(relPath: string): string
	local path = relPath
	if not fs.isFile(path) then
		path = "../../" .. relPath
	end
	return fs.readFile(path)
end

----------------------------------------------------------------------------
-- Shared test state + EconomyService (server)
----------------------------------------------------------------------------
local serverTime = os.time()
local serverPlayer = { Parent = true }
local currentData: any = nil
local serverHandlers: { [string]: (...any) -> ...any } = {}

local serverNetStub = {
	on = function(name: string, fn: (...any) -> ...any)
		serverHandlers[name] = fn
	end,
	fire = function() end,
}

local serverDataStub = {
	get = function(_player: any): any
		return currentData
	end,
	changed = function() end,
	addCoins = function(_player: any, amount: number): boolean
		if not currentData or currentData.coins + amount < 0 then
			return false
		end
		currentData.coins += amount
		return true
	end,
	Loaded = { Connect = function() end },
}

local serverStubNodes = {
	TradeLocks = {
		_stub = {
			REASON = "in_trade",
			isLocked = function()
				return false
			end,
		},
	},
	DataService = { _stub = serverDataStub },
	ProgressEvents = { _stub = { fire = function() end } },
	CreatureService = { _stub = { refreshCompanions = function() end } },
	ExpeditionService = {
		_stub = {
			hasRun = function()
				return false
			end,
		},
	},
	BaseService = {
		_stub = {
			onOwnPlot = function()
				return true
			end,
		},
	},
}

local function serverRequire(target: any): any
	if target == mock.Shared.Net then
		return serverNetStub
	elseif type(target) == "table" and target._stub then
		return target._stub
	end
	return mock.require(target)
end

local serverEnv = {
	game = {
		GetService = function(_self: any, name: string): any
			if name == "ReplicatedStorage" then
				return { Shared = mock.Shared }
			elseif name == "Players" then
				return {
					GetPlayers = function()
						return {}
					end,
					PlayerRemoving = { Connect = function() end },
				}
			end
			error("unexpected server service " .. name)
		end,
	},
	workspace = {
		GetServerTimeNow = function()
			return serverTime
		end,
	},
	script = { Parent = serverStubNodes },
	require = serverRequire,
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

local serverSource = readRepoFile("src/ServerScriptService/Services/EconomyService.luau")
local EconomyService = luau.load(luau.compile(serverSource), {
	debugName = "EconomyService.luau",
	environment = serverEnv,
	injectGlobals = false,
})()
EconomyService.init()

----------------------------------------------------------------------------
-- MarketController (client)
----------------------------------------------------------------------------
local playerGui = makeInstance("PlayerGui")
local dataLoaded = makeSignal()
local dataChanged = makeSignal()

local clientNetStub = {
	invoke = function(name: string, ...: any)
		local fn = serverHandlers[name]
		assert(fn, "missing server handler " .. name)
		return fn(serverPlayer, ...)
	end,
}

local panelScale = makeInstance("UIScale")
panelScale.Scale = 1

local clientStubNodes = {
	AudioController = { _stub = { play = function() end } },
	BaseEvents = {
		_stub = {
			StationOpened = makeSignal(),
			StationClosed = makeSignal(),
			CreaturesSold = makeSignal(),
		},
	},
	CompanionController = {
		_stub = {
			equipped = function()
				return {}
			end,
		},
	},
	DataController = {
		_stub = {
			get = function()
				return currentData
			end,
			Loaded = dataLoaded,
			Changed = dataChanged,
		},
	},
	ExpeditionController = {
		_stub = {
			isAtBase = function()
				return true
			end,
		},
	},
	FlightController = { _stub = { state = { active = false } } },
	HUDController = { _stub = { toast = function() end } },
	LaunchEvents = { _stub = { ChapterChosen = makeSignal() } },
	PlotLocator = {
		_stub = {
			root = function()
				return nil
			end,
			Changed = makeSignal(),
		},
	},
	PanelLayout = {
		_stub = {
			bindScale = function()
				return panelScale
			end,
			fit = function() end,
			padHit = function(btn: any, onClick: () -> ())
				btn.Activated:Connect(onClick)
			end,
		},
	},
	UiLayers = { _stub = { Panel = 10 } },
}

local function clientRequire(target: any): any
	if target == mock.Shared.Net then
		return clientNetStub
	elseif target == mock.Shared.Util.PanelClose then
		return { bind = function() end }
	elseif type(target) == "table" and target._stub then
		return target._stub
	end
	return mock.require(target)
end

local clientEnv = {
	game = {
		GetService = function(_self: any, name: string): any
			if name == "ReplicatedStorage" then
				return { Shared = mock.Shared }
			elseif name == "Players" then
				return {
					LocalPlayer = {
						WaitForChild = function(_p: any, childName: string)
							assert(childName == "PlayerGui", "unexpected WaitForChild " .. childName)
							return playerGui
						end,
					},
				}
			elseif name == "TweenService" then
				return {
					Create = function()
						return { Play = function() end, Completed = makeSignal() }
					end,
				}
			end
			error("unexpected client service " .. name)
		end,
	},
	workspace = {
		GetServerTimeNow = function()
			return serverTime
		end,
		DescendantAdded = makeSignal(),
	},
	script = { Parent = clientStubNodes },
	require = clientRequire,
	Instance = { new = makeInstance },
	Color3 = roblox.Color3,
	Enum = roblox.Enum,
	TweenInfo = {
		new = function(...: any)
			return { ... }
		end,
	},
	UDim = roblox.UDim,
	UDim2 = roblox.UDim2,
	Vector2 = {
		new = roblox.Vector2.new,
		zero = roblox.Vector2.new(0, 0),
	},
	ColorSequence = roblox.ColorSequence,
	NumberSequence = roblox.NumberSequence,
	NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
	task = {
		spawn = function() end,
		defer = function(fn: (...any) -> (), ...: any)
			fn(...)
		end,
		delay = function() end,
		wait = function() end,
	},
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

local clientSource = readRepoFile("src/StarterPlayerScripts/Controllers/MarketController.luau")
local MarketController = luau.load(luau.compile(clientSource), {
	debugName = "MarketController.luau",
	environment = clientEnv,
	injectGlobals = false,
})()
MarketController.start()

----------------------------------------------------------------------------
-- Helpers to inspect the rendered Market UI
----------------------------------------------------------------------------
local function findCreatureByRarity(minRank: number, maxRank: number, excludeIds: { [string]: boolean }): string
	for _, c in Creatures.list do
		local r = Rarities.byId[c.rarity]
		if r and r.rank >= minRank and r.rank <= maxRank and not excludeIds[c.id] and not c.condition then
			return c.id
		end
	end
	error("no creature found for rank range")
end

local function findSellBooster(): string
	for _, c in Creatures.list do
		if c.boost and c.boost.stat == "sellPrice" and not c.condition then
			return c.id
		end
	end
	error("no sellPrice booster creature found")
end

local function marketPanel(): any
	local sg = playerGui:FindFirstChild("Market")
	assert(sg, "Market ScreenGui missing")
	return sg:FindFirstChild("Panel")
end

local function visibleCards(): { { name: string, priceText: string, button: any } }
	local scroll = marketPanel():FindFirstChild("CreatureGrid")
	local out = {}
	for _, row in scroll:GetChildren() do
		if string.sub(row.Name, 1, 3) == "Row" and row.Visible then
			for _, card in row:GetChildren() do
				if string.sub(card.Name, 1, 4) == "Card" and card.Visible then
					table.insert(out, {
						name = card:FindFirstChild("Name").Text,
						priceText = card:FindFirstChild("Price").Text,
						button = card,
					})
				end
			end
		end
	end
	return out
end

local function priceByName(): { [string]: string }
	local map: { [string]: string } = {}
	for _, c in visibleCards() do
		map[c.name] = c.priceText
	end
	return map
end

local function sellButton(): any
	return marketPanel():FindFirstChild("Footer"):FindFirstChild("Sell")
end

local function selectAllButton(): any
	return marketPanel():FindFirstChild("Toolbar"):FindFirstChild("SelectAll")
end

local function confirmOverlay(): any
	return marketPanel():FindFirstChild("ConfirmOverlay")
end

----------------------------------------------------------------------------
-- Test profile with distinct creatures (common, uncommon, epic, placed booster)
----------------------------------------------------------------------------
local boosterId = findSellBooster()
local used = { [boosterId] = true }
local commonId = findCreatureByRarity(1, 1, used)
used[commonId] = true
local uncommonId = findCreatureByRarity(2, 2, used)
used[uncommonId] = true
local epicId = findCreatureByRarity(Market.confirmFromRank, Market.confirmFromRank, used)

local commonName = Creatures.byId[commonId].name
local uncommonName = Creatures.byId[uncommonId].name
local epicName = Creatures.byId[epicId].name
local boosterName = Creatures.byId[boosterId].name

currentData = {
	coins = 0,
	creatures = {
		uCommon = { id = commonId, stage = 1, modifiers = {}, size = "Normal" },
		uUncommon = { id = uncommonId, stage = 1, modifiers = {}, size = "Normal" },
		uEpic = { id = epicId, stage = 1, modifiers = {}, size = "Normal" },
		uBooster = { id = boosterId, stage = 1, modifiers = {}, size = "Normal" },
	},
	habitat = { slots = 3, placed = { "uBooster" } },
	companions = { slots = 0, equipped = {} },
	collection = {},
	upgrades = { storage = 0 },
	research = { active = false, done = {} },
	potions = { owned = {}, active = {} },
	passes = {},
	lastOnline = 0,
}

local function checkAllCardPrices(tag: string)
	local shown = priceByName()
	local pairsToCheck = {
		{ uid = "uCommon", name = commonName },
		{ uid = "uUncommon", name = uncommonName },
		{ uid = "uEpic", name = epicName },
		{ uid = "uBooster", name = boosterName },
	}
	for _, p in pairsToCheck do
		local serverPrice = EconomyService.sellValue(serverPlayer, p.uid)
		check(serverPrice ~= nil, tag .. ": server sellValue exists for " .. p.uid)
		local want = NumberFormat.short(serverPrice :: number) .. " coins"
		local got = tostring(shown[p.name])
		local msg = string.format("%s: %s price matches server (want %s, got %s)", tag, p.uid, want, got)
		check(shown[p.name] == want, msg)
	end
end

local function expectedBulkTotal(uids: { string }): number
	local board = EconomyService.board()
	local leaving: { [string]: boolean } = {}
	for _, uid in uids do
		leaving[uid] = true
	end
	local sellMult = EconomyRules.sellMultFor(currentData, leaving, serverTime)
	local passMult = MonetizationRules.coinMult(currentData)
	local sum = 0
	for _, uid in uids do
		sum += EconomyRules.sellPrice(currentData.creatures[uid], board, sellMult, passMult)
	end
	return sum
end

local sellableUids = { "uCommon", "uUncommon", "uEpic" }

----------------------------------------------------------------------------
-- 1. Baseline (no pass): cards, sort, and selection total match server
----------------------------------------------------------------------------
MarketController.open()
checkAllCardPrices("no pass")

local baseCommon = EconomyService.sellValue(serverPlayer, "uCommon") :: number
selectAllButton().Activated:Fire()
local baseTotal = expectedBulkTotal(sellableUids)
check(
	sellButton().Text == string.format("SELL (3) FOR %s COINS", NumberFormat.short(baseTotal)),
	"no pass: Sell button total matches server (" .. tostring(sellButton().Text) .. ")"
)

----------------------------------------------------------------------------
-- 2. DoubleCoins pass live refresh via DataController.Changed("passes")
----------------------------------------------------------------------------
currentData.passes = { DoubleCoins = 1 }
dataChanged:Fire("passes", currentData.passes)

checkAllCardPrices("DoubleCoins")
local doubleCommon = EconomyService.sellValue(serverPlayer, "uCommon") :: number
check(doubleCommon >= baseCommon * 2 - 1 and doubleCommon <= baseCommon * 2 + 1, "DoubleCoins doubles server sellValue")

local doubleTotal = expectedBulkTotal(sellableUids)
check(doubleTotal > baseTotal, "DoubleCoins raises bulk total")
check(
	sellButton().Text == string.format("SELL (3) FOR %s COINS", NumberFormat.short(doubleTotal)),
	"DoubleCoins: Sell button total refreshes on passes change (" .. tostring(sellButton().Text) .. ")"
)

-- Epic+ confirmation modal uses the pass-multiplied total
sellButton().Activated:Fire()
local overlay = confirmOverlay()
check(overlay.Visible == true, "DoubleCoins: Epic+ confirm opens")
local confirmBody = overlay:FindFirstChild("ConfirmDialog"):FindFirstChild("Body").Text
check(
	string.find(confirmBody, NumberFormat.short(doubleTotal) .. " coins", 1, true) ~= nil,
	"DoubleCoins: confirm body shows pass-multiplied total (" .. tostring(confirmBody) .. ")"
)
overlay:FindFirstChild("ConfirmDialog"):FindFirstChild("Cancel").Activated:Fire()

----------------------------------------------------------------------------
-- 3. VIP (+10%) and DoubleCoins + VIP (x2.1) apply ABOVE the x4 boost cap
----------------------------------------------------------------------------
currentData.research = { active = false, done = { MarketContacts = true } }
currentData.potions = { owned = {}, active = { Coin = { endsAt = serverTime + 600 } } }
local oldCap = Balance.economy.maxBoostMult
Balance.economy.maxBoostMult = 2

currentData.passes = { VIP = 1 }
dataChanged:Fire("passes", currentData.passes)
checkAllCardPrices("VIP above cap")
local vipCommon = EconomyService.sellValue(serverPlayer, "uCommon") :: number

currentData.passes = { DoubleCoins = 1, VIP = 1 }
dataChanged:Fire("passes", currentData.passes)
checkAllCardPrices("DoubleCoins+VIP above cap")
local bothCommon = EconomyService.sellValue(serverPlayer, "uCommon") :: number
check(bothCommon > vipCommon, "DoubleCoins+VIP pays more than VIP alone above boost cap")
local bothTotal = expectedBulkTotal(sellableUids)
check(
	sellButton().Text == string.format("SELL (3) FOR %s COINS", NumberFormat.short(bothTotal)),
	"DoubleCoins+VIP: Sell button total matches server above boost cap"
)

-- Verify sort order: High Demand first, then descending pass-multiplied price
do
	local board = EconomyService.board()
	local cards = visibleCards()
	check(#cards == 4, "all 4 creatures rendered")
	local nameToUid: { [string]: string } = {
		[commonName] = "uCommon",
		[uncommonName] = "uUncommon",
		[epicName] = "uEpic",
		[boosterName] = "uBooster",
	}
	for i = 1, #cards - 1 do
		local uidA = nameToUid[cards[i].name]
		local uidB = nameToUid[cards[i + 1].name]
		local demA = EconomyRules.demandBonus(currentData.creatures[uidA], board) > 0
		local demB = EconomyRules.demandBonus(currentData.creatures[uidB], board) > 0
		local priceA = EconomyService.sellValue(serverPlayer, uidA) :: number
		local priceB = EconomyService.sellValue(serverPlayer, uidB) :: number
		if demA == demB then
			check(priceA >= priceB, string.format("sort: %s (%d) >= %s (%d)", uidA, priceA, uidB, priceB))
		else
			check(demA and not demB, "sort: High Demand card comes before non-High-Demand")
		end
	end
end

-- Verify actual server SellCreatures payout equals the Market's shown total
do
	local reply = serverHandlers.SellCreatures(serverPlayer, sellableUids)
	check(reply.ok == true and reply.coins == bothTotal, "actual SellCreatures payout equals Market preview total")
end

Balance.economy.maxBoostMult = oldCap

----------------------------------------------------------------------------
-- 4. Removing passes refreshes prices back to 1x
----------------------------------------------------------------------------
currentData.creatures.uCommon = { id = commonId, stage = 1, modifiers = {}, size = "Normal" }
currentData.creatures.uUncommon = { id = uncommonId, stage = 1, modifiers = {}, size = "Normal" }
currentData.creatures.uEpic = { id = epicId, stage = 1, modifiers = {}, size = "Normal" }
currentData.research = { active = false, done = {} }
currentData.potions = { owned = {}, active = {} }
currentData.passes = {}
dataChanged:Fire("passes", currentData.passes)

checkAllCardPrices("passes cleared")
selectAllButton().Activated:Fire()
check(
	sellButton().Text == string.format("SELL (3) FOR %s COINS", NumberFormat.short(baseTotal)),
	"passes cleared: Sell button total returns to 1x"
)

print(string.format("MarketPrices.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
