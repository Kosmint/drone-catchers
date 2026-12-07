--!strict
-- Claim paths of AchievementService and RetentionService (Stage 10 #466; run with lune).
-- Run from the repo root:  lune run scripts/tests/Stage10Services.spec.luau
-- The services are loaded with stub DataService / Net / Rewards / ProgressEvents / Players; the
-- rules and Configs are the real ones via MockShared.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Achievements = mock.require(mock.Shared.Config.Achievements)
local Missions = mock.require(mock.Shared.Config.Missions)
local DailyRewards = mock.require(mock.Shared.Config.DailyRewards)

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
local handlers: { [string]: (...any) -> any } = {}
local fired: { { name: string, args: { any } } } = {}
local NetStub = {
	on = function(name: string, fn: (...any) -> any)
		handlers[name] = fn
	end,
	fire = function(_player: any, name: string, ...: any)
		table.insert(fired, { name = name, args = { ... } })
	end,
}

local function notifies(): number
	local n = 0
	for _, f in fired do
		if f.name == "Notify" then
			n += 1
		end
	end
	return n
end

local player: any = { Name = "P", UserId = 1234, Parent = {}, attrs = {} }
function player:SetAttribute(k: string, v: any)
	self.attrs[k] = v
end
function player:GetAttribute(k: string): any
	return self.attrs[k]
end
local data: any = nil
local changes: { string } = {}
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
	grant = function(_p: any, reward: any, source: string): boolean
		if refuseGrants or type(reward) ~= "table" then
			return false
		end
		table.insert(grants, { reward = reward, source = source })
		if reward.title then
			data.titles.owned[reward.title] = true
		end
		return true
	end,
}

local progressHandlers: { (any, string, number, any) -> () } = {}
local ProgressStub = {
	connect = function(fn: (any, string, number, any) -> ())
		table.insert(progressHandlers, fn)
	end,
}
local function fire(stat: string, amount: number, info: { [string]: any }?)
	for _, h in progressHandlers do
		h(player, stat, amount, info or {})
	end
end

local debugCommands: { [string]: (any, any) -> string } = {}
local delayed: { () -> () } = {}
local function flushDelayed()
	local list = delayed
	delayed = {}
	for _, fn in list do
		fn()
	end
end

local stubNodes = {
	DataService = { _stub = DataStub },
	DebugService = { _stub = { commands = debugCommands } },
	ProgressEvents = { _stub = ProgressStub },
	Rewards = { _stub = RewardsStub },
	SkinService = { _stub = {
		grant = function()
			return true, false
		end,
	} },
	EconomyService = { _stub = {
		baseIncomePerSecond = function(_p: any): number
			return 10
		end,
	} },
	CodeList = {
		_stub = {
			{
				code = "LIFTOFF",
				reward = { potions = { Luck1 = 1 } },
				incomeCoins = { seconds = 1800, minCoins = 500 },
			},
			{ code = "TINY", reward = { coins = 5 }, incomeCoins = { seconds = 1, minCoins = 500 } },
			{ code = "OLD", reward = { coins = 5 }, expires = 1 },
		},
	},
}
local PlayersStub = {
	GetPlayers = function()
		return { player }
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

local now = 1_800_000_000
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
	script = { Parent = stubNodes },
	require = stubRequire,
	task = {
		wait = function() end,
		spawn = function(fn: () -> ())
			fn()
		end,
		delay = function(_t: number, fn: () -> ())
			table.insert(delayed, fn)
		end,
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
	warn = print,
	setmetatable = setmetatable,
}

local function load(name: string): any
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

local AchievementService = load("AchievementService")
local RetentionService = load("RetentionService")

local function freshData(): any
	return {
		coins = 0,
		stats = { totalCatches = 0, coinsEarned = 0 },
		rocket = { engine = 0 },
		collection = {},
		modifiersFound = {},
		achievements = {},
		titles = { owned = {}, equipped = "" },
		retention = {
			loginStreak = 0,
			lastLoginDay = 0,
			lastRewardDay = 0,
			missions = { daily = { day = 0, list = {} }, weekly = { week = 0, list = {} } },
			redeemedCodes = {},
			groupRewardClaimed = false,
		},
	}
end

local function reset()
	data = freshData()
	grants = {}
	fired = {}
	changes = {}
	refuseGrants = false
end

local NAN = 0 / 0
local BAD: { any } = { NAN, math.huge, -math.huge, 1.5, -1, 0, {}, true, function() end }

----------------------------------------------------------------------------
-- AchievementService
----------------------------------------------------------------------------
AchievementService.init()
reset()
do
	local track = Achievements.byId.HighDemandSale -- counter track: stat sell, filter highDemand, 1 tier
	check(track ~= nil and not track.derived and track.tiers[1].goal == 1, "test track is a 1-tier counter")

	local r = handlers.ClaimAchievement(player, "HighDemandSale")
	check(r.ok == false and r.reason == "not_ready" and #grants == 0, "claim before the goal is refused")
	r = handlers.ClaimAchievement(player, "NoSuchTrack")
	check(r.ok == false and r.reason == "unknown", "unknown track id")
	for _, bad in BAD do
		r = handlers.ClaimAchievement(player, bad)
		check(r.ok == false and r.reason == "bad", "non-string track id refused: " .. tostring(bad))
	end
	r = handlers.ClaimAchievement({}, "HighDemandSale")
	check(r.ok == false and r.reason == "no_data", "no profile: no_data")

	fire("sell", 3, { highDemand = false })
	check(data.achievements.HighDemandSale == nil, "an event that fails the filter adds nothing")
	check(notifies() == 0, "no toast without a ready tier")
	fire("sell", 1, { highDemand = true })
	check(data.achievements.HighDemandSale.progress == 1, "a matching event adds progress")
	check(notifies() == 1, "toast when the tier becomes claimable")
	fire("sell", 1, { highDemand = true })
	check(notifies() == 1, "the toast goes out once per tier")
	flushDelayed()
	check(table.find(changes, "achievements") ~= nil, "progress replicates after the sync delay")

	r = handlers.ClaimAchievement(player, "HighDemandSale")
	check(r.ok == true and r.tier == 1 and #grants == 1, "claim pays once")
	check(grants[1].reward.coins == track.tiers[1].reward.coins, "the reward comes from Config")
	r = handlers.ClaimAchievement(player, "HighDemandSale")
	check(r.ok == false and r.reason == "not_ready" and #grants == 1, "double claim grants once")
	check(data.achievements.HighDemandSale.claimed == 1, "claimed is marked")

	-- a refused grant undoes the mark
	reset()
	data.achievements.HighDemandSale = { progress = 5, claimed = 0 }
	refuseGrants = true
	r = handlers.ClaimAchievement(player, "HighDemandSale")
	check(
		r.ok == false and r.reason == "failed" and data.achievements.HighDemandSale.claimed == 0,
		"refused grant: claimed is rolled back"
	)
	refuseGrants = false
	r = handlers.ClaimAchievement(player, "HighDemandSale")
	check(r.ok == true, "after a refused grant the claim still works")
end

-- derived track: read from the profile
reset()
do
	local r = handlers.ClaimAchievement(player, "Catches")
	check(r.ok == false and r.reason == "not_ready", "derived track below its goal is refused")
	data.stats.totalCatches = 10
	r = handlers.ClaimAchievement(player, "Catches")
	check(r.ok == true and r.tier == 1 and #grants == 1, "derived track claims from the profile")
	r = handlers.ClaimAchievement(player, "Catches")
	check(r.ok == false and r.reason == "not_ready", "derived tier 2 (100) is not ready at 10")
	-- progress events never feed a derived track
	fire("catch", 500, {})
	check(
		data.achievements.Catches == nil
			or data.achievements.Catches.progress == nil
			or data.achievements.Catches.progress == 0,
		"events don't add to a derived track"
	)
	-- a derived stat that grows toasts the next tier
	fired = {}
	data.stats.totalCatches = 100
	fire("catch", 1, {})
	check(notifies() >= 1, "derived tier becoming ready toasts")
end

-- title rewards and EquipTitle
reset()
do
	data.rocket.engine = 20
	data.achievements.EngineLevel = { progress = 0, claimed = 3 }
	local r = handlers.ClaimAchievement(player, "EngineLevel")
	check(
		r.ok == true and r.tier == 4 and data.titles.owned.RocketAce == true,
		"a title reward ends up in titles.owned"
	)

	r = handlers.EquipTitle(player, "RocketAce")
	check(r.ok == true and data.titles.equipped == "RocketAce", "equip an owned title")
	r = handlers.EquipTitle(player, "MasterCatcher")
	check(
		r.ok == false and r.reason == "not_owned" and data.titles.equipped == "RocketAce",
		"a title that isn't owned is refused"
	)
	r = handlers.EquipTitle(player, "Nope")
	check(r.ok == false and r.reason == "not_owned", "an unknown title is refused")
	for _, bad in BAD do
		r = handlers.EquipTitle(player, bad)
		check(r.ok == false and r.reason == "bad", "non-string title refused: " .. tostring(bad))
	end
	r = handlers.EquipTitle(player, "")
	check(r.ok == true and data.titles.equipped == "", "an empty string takes the title off")
	check(data.titles.owned.RocketAce == true, "unequipping keeps the title")
end

-- join: ready tiers are recorded quietly
reset()
do
	data.stats.totalCatches = 10
	fired = {}
	for _, h in loadedHandlers do
		h(player, data)
	end
	check(notifies() == 0, "claimable tiers at join don't toast")
	fire("sell", 1, { highDemand = true })
	local catchesToasts = 0
	for _, f in fired do
		if f.name == "Notify" and f.args[1] == "Achievement ready: " .. Achievements.byId.Catches.name then
			catchesToasts += 1
		end
	end
	check(catchesToasts == 0, "a tier recorded at join isn't announced again")
end

----------------------------------------------------------------------------
-- RetentionService
----------------------------------------------------------------------------
RetentionService.init()
local DAY = 86400
local today = math.floor(now / DAY)
local function onJoin()
	for i = #loadedHandlers - 0, #loadedHandlers do
		loadedHandlers[i](player, data)
	end
end

reset()
onJoin()
do
	local r = data.retention
	check(r.loginStreak == 1 and r.lastLoginDay == today, "first login starts the streak at 1")
	check(#r.missions.daily.list == Missions.perDay and r.missions.daily.day == today, "daily missions rolled")
	check(
		#r.missions.weekly.list == Missions.perWeek and r.missions.weekly.week == math.floor((today + 3) / 7),
		"weekly missions rolled"
	)
	local ids = {}
	for _, e in r.missions.daily.list do
		check(ids[e.id] == nil, "no duplicate daily mission")
		ids[e.id] = true
	end

	-- daily reward
	local before = notifies()
	check(before >= 1, "a ready daily reward toasts")
	local res = handlers.ClaimDailyReward(player)
	check(res.ok == true and res.day == 1 and #grants == 1, "daily reward pays")
	check(grants[1].reward == DailyRewards.rewards[1], "daily reward comes from Config")
	res = handlers.ClaimDailyReward(player)
	check(res.ok == false and res.reason == "claimed" and #grants == 1, "double daily claim grants once")
	check(r.lastRewardDay == today, "lastRewardDay marked")
	res = handlers.ClaimDailyReward({})
	check(res.ok == false and res.reason == "no_data", "daily claim without a profile")

	-- refused grant undoes the mark
	r.lastRewardDay = 0
	refuseGrants = true
	res = handlers.ClaimDailyReward(player)
	check(res.ok == false and res.reason == "failed" and r.lastRewardDay == 0, "refused daily grant rolls back")
	refuseGrants = false
end

-- missions: progress and claim
reset()
onJoin()
do
	local r = data.retention
	-- force a known mission in slot 1
	r.missions.daily.list[1] = { id = "DailyCatch", progress = 0, claimed = false }
	local mission = Missions.daily[1]
	check(mission.id == "DailyCatch", "DailyCatch is the first daily")

	local res = handlers.ClaimMission(player, "daily", 1)
	check(res.ok == false and res.reason == "not_ready" and #grants == 0, "mission claim before the goal is refused")

	fire("catch", mission.goal - 1, { rarity = "Common" })
	check(r.missions.daily.list[1].progress == mission.goal - 1, "catch events advance the mission")
	res = handlers.ClaimMission(player, "daily", 1)
	check(res.ok == false and res.reason == "not_ready", "one short is not ready")
	fire("catch", 50, {})
	check(r.missions.daily.list[1].progress == mission.goal, "progress is capped at the goal")
	fire("sell", 5, {})
	check(r.missions.daily.list[1].progress == mission.goal, "other stats don't advance it")

	res = handlers.ClaimMission(player, "daily", 1)
	check(res.ok == true and #grants == 1 and grants[1].reward == mission.reward, "mission claim pays Config's reward")
	res = handlers.ClaimMission(player, "daily", 1)
	check(res.ok == false and res.reason == "claimed" and #grants == 1, "double mission claim grants once")
	fire("catch", 5, {})
	check(r.missions.daily.list[1].progress == mission.goal, "a claimed mission stops counting")

	-- bad arguments
	for _, bad in BAD do
		res = handlers.ClaimMission(player, "daily", bad)
		check(res.ok == false and (res.reason == "bad"), "bad index refused: " .. tostring(bad))
		res = handlers.ClaimMission(player, bad, 1)
		check(res.ok == false and res.reason == "bad", "bad kind refused: " .. tostring(bad))
	end
	res = handlers.ClaimMission(player, "monthly", 1)
	check(res.ok == false and res.reason == "bad", "unknown kind refused")
	res = handlers.ClaimMission(player, "daily", 4)
	check(res.ok == false and res.reason == "bad", "index 4 refused")
	res = handlers.ClaimMission(player, "daily", 2.5)
	check(res.ok == false and res.reason == "bad", "fractional index refused")
	r.missions.daily.list[3] = nil
	res = handlers.ClaimMission(player, "daily", 3)
	check(res.ok == false and res.reason == "unknown", "empty slot is unknown")
	res = handlers.ClaimMission({}, "daily", 1)
	check(res.ok == false and res.reason == "no_data", "mission claim without a profile")
	check(#grants == 1, "bad claims never grant")

	-- refused grant undoes the mark
	r.missions.daily.list[1].claimed = false
	refuseGrants = true
	res = handlers.ClaimMission(player, "daily", 1)
	check(
		res.ok == false and res.reason == "failed" and r.missions.daily.list[1].claimed == false,
		"refused mission grant rolls back"
	)
	refuseGrants = false
end

-- a new day: streak +1, missions re-roll, daily claimable again
reset()
onJoin()
do
	handlers.ClaimDailyReward(player)
	data.retention.missions.daily.list[1].progress = 1
	now += DAY
	fire("catch", 1, {}) -- an event after midnight refreshes first
	local r = data.retention
	check(r.loginStreak == 2 and r.lastLoginDay == today + 1, "the next day continues the streak")
	check(r.missions.daily.day == today + 1, "the daily missions re-rolled at midnight")
	local res = handlers.ClaimDailyReward(player)
	check(res.ok == true and res.day == 2, "day 2 reward claimable")

	-- a gap resets the streak
	now += 3 * DAY
	RetentionService.claimDaily(player)
	check(r.loginStreak == DailyRewards.missedResetsTo or r.loginStreak == 1, "a gap resets the streak")
end

-- QA command
reset()
onJoin()
do
	local out = debugCommands.retention(player, "bogus")
	check(string.find(out, "usage") ~= nil, "retention debug usage")
	handlers.ClaimDailyReward(player)
	debugCommands.retention(player, "nextday")
	local res = handlers.ClaimDailyReward(player)
	check(res.ok == true, "retention nextday makes the reward claimable again")
end

-- codes
reset()
onJoin()
do
	local before = #grants
	local res = handlers.RedeemCode(player, "  liftoff ")
	check(res.ok == true and #grants == before + 1, "LIFTOFF redeems (trim + case)")
	local g = grants[#grants].reward
	check(g.coins == 18000 and g.potions.Luck1 == 1, "LIFTOFF = 30 min of income + 1 Luck potion")
	check(data.retention.redeemedCodes.LIFTOFF ~= nil, "code marked redeemed")
	res = handlers.RedeemCode(player, "LIFTOFF")
	check(res.ok == false and res.reason == "used" and #grants == before + 1, "second redeem is 'used'")
	res = handlers.RedeemCode(player, "TINY")
	check(res.ok == true and grants[#grants].reward.coins == 505, "minimum coins apply (5 + 500)")
	res = handlers.RedeemCode(player, "OLD")
	check(res.ok == false and res.reason == "expired", "expired code")
	refuseGrants = true
	res = handlers.RedeemCode(player, "LIFTOFF2")
	check(res.reason == "unknown", "unknown code")
	refuseGrants = false
	data.retention.redeemedCodes = {}
	refuseGrants = true
	res = handlers.RedeemCode(player, "LIFTOFF")
	check(
		res.ok == false and res.reason == "failed" and data.retention.redeemedCodes.LIFTOFF == nil,
		"refused grant undoes the mark"
	)
	refuseGrants = false
	check(handlers.RedeemCode(player, 5).reason == "bad", "non-string is bad")
	check(handlers.RedeemCode({}, "LIFTOFF").reason == "no_data", "no profile")
	-- brute force: 5 fails then blocked, even for a right code
	reset()
	onJoin()
	for i = 1, 5 do
		handlers.RedeemCode(player, "NOPE" .. i)
	end
	res = handlers.RedeemCode(player, "LIFTOFF")
	check(res.ok == false and res.reason == "slow_down", "blocked after 5 fails/min")
end

-- group reward (#623): Droners group is live (#609); membership comes from player:IsInGroup only
do
	local Social = mock.require(mock.Shared.Config.Social)
	check(Social.group.id ~= 0, "group reward is on (Config/Social.group.id set)")
	local askedId: number? = nil
	local member = false
	local failLookup = false
	player.IsInGroup = function(_self: any, id: number): boolean
		askedId = id
		if failLookup then
			error("lookup failed")
		end
		return member
	end
	-- not a member: no gift, no luck
	reset()
	onJoin()
	local res = handlers.CheckGroupReward(player)
	check(res.ok == true and res.member == false and res.gift == false and #grants == 0, "non-member: no gift")
	check(askedId == Social.group.id, "asks Roblox about the configured group")
	check(RetentionService.groupLuck(player) == 1, "non-member: no group luck")
	check(player:GetAttribute(Social.memberAttribute) == false, "non-member: GroupMember attribute false")
	-- lookup error counts as not a member
	failLookup = true
	res = handlers.CheckGroupReward(player)
	check(res.ok == true and res.member == false and #grants == 0, "lookup error = not a member, no gift")
	failLookup = false
	-- joins: one Luck Potion I, once, and +5 % luck
	member = true
	res = handlers.CheckGroupReward(player)
	check(res.ok == true and res.member == true and res.gift == true and #grants == 1, "member: gift given")
	check(grants[1].reward.potions and grants[1].reward.potions[Social.group.giftPotion] == 1, "gift = 1 Luck Potion I")
	check(grants[1].source == "group", "gift source = group")
	check(data.retention.groupRewardClaimed == true, "gift marked as claimed")
	check(math.abs(RetentionService.groupLuck(player) - (1 + Social.group.luck)) < 1e-9, "member: +5 % luck")
	check(player:GetAttribute(Social.memberAttribute) == true, "member: GroupMember attribute (launch luck reads it)")
	res = handlers.CheckGroupReward(player)
	check(res.ok == true and res.member == true and res.gift == false and #grants == 1, "gift only once")
	-- a refused grant leaves the gift unclaimed (the join itself runs the check too)
	reset()
	refuseGrants = true
	onJoin()
	check(#grants == 0 and data.retention.groupRewardClaimed ~= true, "refused gift on join stays unclaimed")
	res = handlers.CheckGroupReward(player)
	check(res.gift == false and data.retention.groupRewardClaimed ~= true, "refused gift stays unclaimed")
	refuseGrants = false
	-- leaving the group drops the luck on the next check, the gift is never given again
	res = handlers.CheckGroupReward(player)
	check(res.gift == true and #grants == 1, "gift after the refused attempt")
	member = false
	handlers.CheckGroupReward(player)
	check(RetentionService.groupLuck(player) == 1 and #grants == 1, "left the group: no luck, no new gift")
	player.IsInGroup = nil
end

print(string.format("Stage10Services.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
