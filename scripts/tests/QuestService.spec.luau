--!strict
-- Claim paths of QuestService (Stage 10 #467; run with lune).
-- Run from the repo root:  lune run scripts/tests/QuestService.spec.luau
-- The service is loaded with stub DataService / Net / Rewards / BaseService / ExpeditionService /
-- CollectionService; the rules and Configs are the real ones via MockShared.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Quests = mock.require(mock.Shared.Config.Quests)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local handlers: { [string]: (...any) -> any } = {}
local NetStub = {
	on = function(name: string, fn: (...any) -> any)
		handlers[name] = fn
	end,
}

local player: any = { Name = "P", UserId = 4242, Parent = {} }
local data: any = nil
local changes: { string } = {}
local function changed(): number
	return #changes
end
local loadedHandlers: { (any, any) -> () } = {}
local DataStub = {
	get = function(p: any): any
		return if p == player then data else nil
	end,
	changed = function(_p: any, key: string)
		table.insert(changes, key)
	end,
	Loaded = {
		Connect = function(_self: any, fn: (any, any) -> ())
			table.insert(loadedHandlers, fn)
		end,
	},
}

local grants: { { reward: any, source: string } } = {}
local refuseGrants = false
local RewardsStub = {
	valid = function(reward: any): boolean
		return type(reward) == "table" and next(reward) ~= nil
	end,
	grant = function(_p: any, reward: any, source: string): boolean
		if refuseGrants then
			return false
		end
		table.insert(grants, { reward = reward, source = source })
		return true
	end,
}

local progressHandlers: { (any, string, number, any) -> () } = {}
local function fire(stat: string, amount: number, info: { [string]: any }?)
	for _, h in progressHandlers do
		h(player, stat, amount, info or {})
	end
end

-- a fake character + anchors: the player's own plot has one anchor per NPC, another plot too
type FakeAnchor = { npc: string, pos: Vector3?, plot: any }
local ownPlot: any = { name = "own" }
local otherPlot: any = { name = "other" }
local hasPlot = true
local charPos = 0 -- x of the character
local inFlight = false

local function anchor(npc: string, x: number, plot: any): any
	return {
		IsA = function()
			return true
		end,
		GetAttribute = function(_self: any, _k: string)
			return npc
		end,
		IsDescendantOf = function(_self: any, p: any)
			return p == plot
		end,
		Position = { x = x },
	}
end
local anchors: { any } = {}
-- Vector3 stub: Position - Position -> object with Magnitude
local function posOf(x: number): any
	return setmetatable({ x = x }, {
		__sub = function(a: any, b: any): any
			return { Magnitude = math.abs(a.x - b.x) }
		end,
	})
end
local function setAnchors()
	anchors = {}
	for _, npc in { "Merchant", "Collector" } do
		local a = anchor(npc, 0, ownPlot)
		a.Position = posOf(0)
		table.insert(anchors, a)
		local far = anchor(npc, 500, otherPlot)
		far.Position = posOf(500)
		table.insert(anchors, far)
	end
end

local function character(): any
	return {
		FindFirstChild = function(_self: any, _n: string)
			return {
				IsA = function()
					return true
				end,
				Position = posOf(charPos),
			}
		end,
		FindFirstChildOfClass = function()
			return { Health = 100 }
		end,
	}
end
player.Character = character()

local PlayersStub = {
	GetPlayers = function()
		return { player }
	end,
	PlayerRemoving = { Connect = function() end },
}
local stubNodes = {
	DataService = { _stub = DataStub },
	DebugService = { _stub = { commands = {} :: { [string]: any } } },
	ProgressEvents = {
		_stub = {
			connect = function(fn: (any, string, number, any) -> ())
				table.insert(progressHandlers, fn)
			end,
		},
	},
	Rewards = { _stub = RewardsStub },
	BaseService = {
		_stub = {
			plotModelOf = function(_p: any): any
				return if hasPlot then ownPlot else nil
			end,
		},
	},
	ExpeditionService = {
		_stub = {
			hasRun = function(): boolean
				return inFlight
			end,
		},
	},
}
local debugCommands = stubNodes.DebugService._stub.commands

local function stubRequire(target: any): any
	if target == mock.Shared.Net then
		return NetStub
	elseif type(target) == "table" and target._stub then
		return target._stub
	end
	return mock.require(target)
end

local now = 1_800_000_000
local env = {
	game = {
		GetService = function(_self: any, name: string): any
			if name == "ReplicatedStorage" then
				return { Shared = mock.Shared }
			elseif name == "Players" then
				return PlayersStub
			elseif name == "CollectionService" then
				return {
					GetTagged = function()
						return anchors
					end,
				}
			end
			error("unexpected service " .. name)
		end,
	},
	script = { Parent = stubNodes },
	require = stubRequire,
	task = { wait = function() end, delay = function() end },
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
	warn = print,
	setmetatable = setmetatable,
}

local path = "src/ServerScriptService/Services/QuestService.luau"
if not fs.isFile(path) then
	path = "../../" .. path
end
local QuestService: any = luau.load(luau.compile(fs.readFile(path)), {
	debugName = path,
	environment = env,
	injectGlobals = false,
})()

local function freshData(expansions: { [string]: boolean }?): any
	return {
		coins = 0,
		base = { expansions = expansions or {} },
		potions = { owned = {} },
		quests = { day = 0, offers = {}, chains = {} },
	}
end

local function reset(expansions: { [string]: boolean }?)
	data = freshData(expansions)
	grants = {}
	changes = {}
	refuseGrants = false
	hasPlot = true
	charPos = 0
	inFlight = false
	setAnchors()
	for _, h in loadedHandlers do
		h(player, data)
	end
end

QuestService.init()
reset()
check(changed() >= 1, "the first roll replicates the quests")

local merchantFirst = Quests.chains.MerchantDeal.steps[1]
local BAD: { any } = { 0 / 0, math.huge, -1, 0, {}, true, string.rep("x", 40) }

-- offers
do
	check(data.quests.offers.Merchant ~= nil and data.quests.offers.Astronomer ~= nil, "always-on NPCs get offers")
	check(data.quests.offers.Collector == nil and data.quests.offers.Engineer == nil, "no offer without the land")
	check(data.quests.offers.Merchant.questId == merchantFirst, "an unfinished chain offers its next step")
	check(data.quests.day == math.floor(now / 86400), "offers are stamped with the UTC day")
end

-- claim refusals
do
	local r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == false and r.reason == "not_done" and #grants == 0, "claim before the goal")
	for _, bad in BAD do
		r = handlers.ClaimQuest(player, bad)
		check(r.ok == false and r.reason == "bad" and #grants == 0, "bad npcId refused: " .. tostring(bad))
	end
	r = handlers.ClaimQuest(player, "NoSuchNpc")
	check(r.ok == false and r.reason == "inactive", "unknown NPC")
	r = handlers.ClaimQuest(player, "Collector")
	check(r.ok == false and r.reason == "inactive", "NPC whose land isn't owned")
	r = handlers.ClaimQuest({}, "Merchant")
	check(r.ok == false and r.reason == "no_data", "no profile")
end

-- progress + claim + double claim
do
	local goal = Quests.quests[merchantFirst].goal
	fire("sell", 1, {})
	check(data.quests.offers.Merchant.progress == 1, "a matching event adds progress")
	fire("catch", 5, { rarity = "Rare" })
	check(data.quests.offers.Merchant.progress == 1, "a different stat adds nothing")
	fire("sell", goal * 2, {})
	check(data.quests.offers.Merchant.progress == goal, "progress is capped at the goal")

	charPos = 100
	local r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == false and r.reason == "far" and #grants == 0, "too far from the NPC")
	charPos = 0
	hasPlot = false
	r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == false and r.reason == "far", "no plot: refused")
	hasPlot = true
	inFlight = true
	r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == false and r.reason == "busy", "in a flight: refused")
	inFlight = false

	r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == true and #grants == 1, "claim pays once")
	check(grants[1].reward == Quests.quests[merchantFirst].reward, "the reward comes from Config")
	check(data.quests.chains.MerchantDeal == 1, "the chain moved one step")
	r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == false and r.reason == "claimed" and #grants == 1, "double claim grants once")
	check(data.quests.chains.MerchantDeal == 1, "a double claim doesn't move the chain again")
	fire("sell", 5, {})
	check(data.quests.offers.Merchant.progress == goal, "a claimed offer takes no more progress")
end

-- a refused grant undoes everything
do
	reset()
	data.quests.offers.Merchant.progress = Quests.quests[merchantFirst].goal
	refuseGrants = true
	local r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == false and r.reason == "failed", "a refused grant fails the claim")
	check(
		data.quests.offers.Merchant.claimed == false and (data.quests.chains.MerchantDeal or 0) == 0,
		"and undoes the marks"
	)
	refuseGrants = false
	r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == true and #grants == 1, "the claim works afterwards")
end

-- chain finish pays the chain reward once; the next day the NPC offers a pool quest
do
	reset()
	data.quests.chains.MerchantDeal = 2
	data.quests.offers.Merchant = { questId = Quests.chains.MerchantDeal.steps[3], progress = 0, claimed = false }
	data.quests.offers.Merchant.progress = Quests.quests[data.quests.offers.Merchant.questId].goal
	local r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == true and r.chainDone == true and #grants == 2, "the last step pays the quest and the chain reward")
	check(grants[2].reward == Quests.chains.MerchantDeal.reward, "chain reward from Config")
	check(data.quests.chains.MerchantDeal == 3, "chain is finished")
	r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == false and #grants == 2, "no second chain reward")
	debugCommands.quests(player, "nextday")
	check(data.quests.offers.Merchant.claimed == false, "a new day brings a fresh offer")
end

-- a chain reward with potions is never lost: no potions table = refused before anything is marked
do
	reset()
	data.quests.chains.MerchantDeal = 2
	data.quests.offers.Merchant = { questId = Quests.chains.MerchantDeal.steps[3], progress = 0, claimed = false }
	data.quests.offers.Merchant.progress = Quests.quests[data.quests.offers.Merchant.questId].goal
	data.potions = nil
	local r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == false and r.reason == "failed" and #grants == 0, "no potions table: the claim fails")
	check(
		data.quests.offers.Merchant.claimed == false and data.quests.chains.MerchantDeal == 2,
		"and nothing is marked"
	)
end

-- a newer stored day (a fast-clock server) keeps its offers and claims
do
	reset()
	local newer = math.floor(now / 86400) + 1
	data.quests.day = newer
	data.quests.offers.Merchant.claimed = true
	for _, h in loadedHandlers do
		h(player, data)
	end
	check(data.quests.offers.Merchant.claimed == true, "a newer stored day is not re-rolled")
	check(data.quests.day == newer, "and the stored day stays")
end

-- a quest that is not the chain's next step doesn't move the chain
do
	reset()
	data.quests.offers.Merchant = { questId = Quests.chains.MerchantDeal.steps[3], progress = 0, claimed = false }
	data.quests.offers.Merchant.progress = Quests.quests[data.quests.offers.Merchant.questId].goal
	local r = handlers.ClaimQuest(player, "Merchant")
	check(r.ok == true and (data.quests.chains.MerchantDeal or 0) == 0, "an off-order quest pays but leaves the chain")
end

-- expansion adds the NPC's offer at once; modifier filter checks the whole list
do
	reset()
	data.base.expansions.SkyGarden = true
	fire("expansion", 1, { id = "SkyGarden" })
	check(data.quests.offers.Collector ~= nil, "a new expansion adds its NPC's offer")
	local first = data.quests.offers.Collector.questId
	check(first == Quests.chains.CollectorShelf.steps[1], "starting with the chain's first step")
	data.quests.offers.Collector = { questId = "CollectorGlossy", progress = 0, claimed = false }
	fire("catch", 1, { modifier = "Shiny", modifiers = { "Shiny", "Glossy" } })
	check(data.quests.offers.Collector.progress == 1, "a modifier filter matches any listed modifier")
	fire("catch", 1, { modifier = "Shiny", modifiers = { "Shiny" } })
	check(data.quests.offers.Collector.progress == 1, "and not one that isn't there")
	-- the anchor of ANOTHER plot doesn't count
	charPos = 500
	data.quests.offers.Collector.progress = Quests.quests.CollectorGlossy.goal
	local r = handlers.ClaimQuest(player, "Collector")
	check(r.ok == false and r.reason == "far", "an anchor in another plot doesn't count")
end

-- QA command
do
	reset()
	check(string.find(debugCommands.quests(player, "bogus"), "usage") ~= nil, "quests debug usage")
	debugCommands.quests(player, "done")
	check(data.quests.offers.Merchant.progress == Quests.quests[merchantFirst].goal, "quests done finishes offers")
end

print(string.format("QuestService.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
