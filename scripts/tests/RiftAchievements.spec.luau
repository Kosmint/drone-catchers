--!strict
-- Spec for the Rift achievements (Stage 11 #549): every "Rifts" track agrees with
-- ProgressEvents.stats and Config/Rifts, tier goals rise, rewards are valid and grow with the rift
-- index, and the Null rift gives its title. Prints a small table of every rift track.
-- Run from the repo root:  lune run scripts/tests/RiftAchievements.spec.luau

local fs = require("@lune/fs")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Achievements = mock.require(mock.Shared.Config.Achievements)
local Rifts = mock.require(mock.Shared.Config.Rifts)
local Potions = mock.require(mock.Shared.Config.Potions)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- ProgressEvents is server-only (src/ServerScriptService/Services/ProgressEvents.luau); MockShared
-- only loads Shared, so its stats list is read out of the file text so the spec can't drift.
local function progressEventsStats(): { [string]: boolean }
	local source = fs.readFile("src/ServerScriptService/Services/ProgressEvents.luau")
	local headAt = source:find("ProgressEvents.stats = ", 1, true)
	assert(headAt ~= nil, "ProgressEvents.stats block not found")
	local openAt = headAt + #"ProgressEvents.stats = "
	local closeAt = source:find("}", openAt, true)
	assert(closeAt ~= nil, "ProgressEvents.stats closing brace not found")
	local stats: { [string]: boolean } = {}
	for name in source:sub(openAt + 1, closeAt - 1):gmatch("([%a_][%w_]*)%s*=%s*true") do
		stats[name] = true
	end
	return stats
end

-- Rewards.valid (src/ServerScriptService/Services/Rewards.luau; server-only, so the rule is copied
-- here). A reward is valid when it is a table with at least one field, every key is one of
-- coins/essence/potions/title, coins and essence are whole numbers in 1..1e12, potions is a table
-- of real potion ids mapping to whole numbers in 1..1e12, and title is an achievement title id.
local MAX_AMOUNT = 1e12
local REWARD_KEYS: { [string]: boolean } = { coins = true, essence = true, potions = true, title = true }
local function count(v: any): boolean
	return type(v) == "number" and v == v and v >= 1 and v <= MAX_AMOUNT and math.floor(v) == v
end
local function rewardValid(reward: any): boolean
	if type(reward) ~= "table" then
		return false
	end
	local any = false
	for k, v in reward do
		if type(k) ~= "string" or not REWARD_KEYS[k] then
			return false
		end
		if k == "potions" then
			if type(v) ~= "table" then
				return false
			end
			for id, n in v do
				if type(id) ~= "string" or not Potions.byId[id] or not count(n) then
					return false
				end
			end
		elseif k == "title" then
			if type(v) ~= "string" or not Achievements.titleById[v] then
				return false
			end
		elseif not count(v) then
			return false
		end
		any = true
	end
	return any
end

local STATS = progressEventsStats()
check(STATS.rift == true, "ProgressEvents has a rift stat")

-- Rift tracks, in their Config order (Rift Walker first, then one first-entry track per rift).
local riftTracks = {}
for _, track in Achievements.tracks do
	if track.category == "Rifts" then
		table.insert(riftTracks, track)
	end
end
check(#riftTracks == 1 + #Rifts.list, "one Rifts track per rift plus Rift Walker")

-- first-entry tracks (a filter.riftId names the rift) and where each rift is entered first
local firstEntry: { [string]: any } = {}
local firstEntryCount: { [string]: number } = {}
for _, track in riftTracks do
	if track.filter ~= nil and type(track.filter) == "table" and track.filter.riftId ~= nil then
		firstEntryCount[track.filter.riftId] = (firstEntryCount[track.filter.riftId] or 0) + 1
		firstEntry[track.filter.riftId] = track
	end
end

local prevCoins = 0
for _, rift in Rifts.list do
	local where = "rift " .. tostring(rift.id)
	local n = firstEntryCount[rift.id] or 0
	check(n == 1, ("%s: exactly one first-entry track (got %d)"):format(where, n))
	local track = firstEntry[rift.id]
	check(track ~= nil, where .. ": has a first-entry track")
	if track ~= nil then
		check(track.tiers[1] ~= nil and track.tiers[1].goal == 1, where .. ": first-entry goal is 1")
		local coins = track.tiers[1] and track.tiers[1].reward and track.tiers[1].reward.coins
		check(type(coins) == "number", where .. ": first-entry reward pays coins")
		check(
			type(coins) == "number" and coins > prevCoins,
			("%s: coins %s grow past %s"):format(where, tostring(coins), tostring(prevCoins))
		)
		if type(coins) == "number" then
			prevCoins = coins
		end
	end
end

-- every filter.riftId names a real rift
for _, track in riftTracks do
	if track.filter ~= nil and type(track.filter) == "table" and track.filter.riftId ~= nil then
		check(
			Rifts.byId[track.filter.riftId] ~= nil,
			track.id .. ": filter.riftId " .. tostring(track.filter.riftId) .. " is real"
		)
	end
end

-- every Rifts track counts a real ProgressEvents stat, has rising goals and valid rewards
for _, track in riftTracks do
	local where = "track " .. tostring(track.id)
	check(STATS[track.stat] == true, where .. ": stat " .. tostring(track.stat) .. " is a ProgressEvents stat")
	local lastGoal = 0
	for i, tier in track.tiers do
		check(type(tier.goal) == "number" and tier.goal > lastGoal, ("%s tier %d: goals rise"):format(where, i))
		lastGoal = tier.goal
		check(rewardValid(tier.reward), ("%s tier %d: reward is valid"):format(where, i))
	end
end

-- the Null rift (R9) is the last and grants the title
local nullTrack = Achievements.byId["Rift_Null"]
check(nullTrack ~= nil, "the Null rift has a track")
check(
	nullTrack ~= nil and nullTrack.tiers[1] ~= nil and nullTrack.tiers[1].reward.title == "NullWalker",
	"the Null rift grants the Null Walker title"
)

-- small table: track, tier goal(s), reward
local function rewardText(reward: any): string
	local parts: { string } = {}
	if type(reward.coins) == "number" then
		table.insert(parts, ("coins %d"):format(reward.coins))
	end
	if type(reward.essence) == "number" then
		table.insert(parts, ("essence %d"):format(reward.essence))
	end
	if type(reward.potions) == "table" then
		for id, n in reward.potions do
			table.insert(parts, ("%s x%d"):format(id, n))
		end
	end
	if type(reward.title) == "string" then
		table.insert(parts, ("title %s"):format(reward.title))
	end
	return table.concat(parts, ", ")
end

print("Rift achievement tracks:")
print(("%-16s %-8s %s"):format("track", "goal(s)", "reward"))
for _, track in riftTracks do
	local goals: { string } = {}
	local rewards: { string } = {}
	for _, tier in track.tiers do
		table.insert(goals, tostring(tier.goal))
		table.insert(rewards, rewardText(tier.reward))
	end
	print(("%-16s %-8s %s"):format(tostring(track.id), table.concat(goals, ","), table.concat(rewards, " | ")))
end

print(("RiftAchievements: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
