--!strict
-- ProgressDataRules (Stage 10 contract #463): cleans the Stage 10 progress fields of a loaded
-- profile and computes the derived achievement stats. Pure (no instances); DataService.sanitize
-- calls normalize after Types.reconcile, so the default shapes already exist.
--   normalize(data): achievements, quests, retention.missions, tutorial and titles:
--     * unknown achievement track, quest, npc, chain, mission and title ids are dropped
--     * numbers are finite, whole and >= 0; achievement `claimed` <= the track's tier count,
--       chain steps <= the chain's step count, offer / mission progress <= the goal
--     * mission lists are capped at Missions.perDay / perWeek (duplicate ids dropped)
--     * `claimed` flags are booleans (anything but true = false)
--     * tutorial.step is clamped to 0..#Tutorial.steps; players from before the tutorial
--       (never started, no progress, stats.totalRuns > 0) get tutorial.done = true (#473)
--     * titles.equipped must be owned, else ""
--   derivedValues(data) -> { [stat] = number } for Achievements.derivedStats
-- Covered by scripts/tests/ProgressDataRules.spec.luau.

local Shared = script.Parent
local Achievements = require(Shared.Config.Achievements)
local Quests = require(Shared.Config.Quests)
local Missions = require(Shared.Config.Missions)
local Tutorial = require(Shared.Config.Tutorial)
local Creatures = require(Shared.Config.Creatures)
local StationRules = require(Shared.StationRules)

local ProgressDataRules = {}

local CAP = 2 ^ 31 -- progress counters never grow past this

-- whole number in 0..max (default CAP); anything else (wrong type, NaN, +-inf) becomes 0
local function whole(v: any, max: number?): number
	if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then
		return 0
	end
	return math.clamp(math.floor(v), 0, max or CAP)
end

local missionsById: { [string]: { [string]: Missions.Mission } } = { daily = {}, weekly = {} }
for _, m in Missions.daily do
	missionsById.daily[m.id] = m
end
for _, m in Missions.weekly do
	missionsById.weekly[m.id] = m
end

local function normalizeAchievements(data: any)
	local raw = data.achievements
	local out: { [string]: any } = {}
	if type(raw) == "table" then
		for id, entry in raw do
			local track = if type(id) == "string" then Achievements.byId[id] else nil
			if track and type(entry) == "table" then
				out[id] = { progress = whole(entry.progress), claimed = whole(entry.claimed, #track.tiers) }
			end
		end
	end
	data.achievements = out
end

local function normalizeQuests(data: any)
	local raw = if type(data.quests) == "table" then data.quests else {}
	local offers: { [string]: any } = {}
	if type(raw.offers) == "table" then
		for npcId, offer in raw.offers do
			if type(npcId) == "string" and Quests.npcs[npcId] and type(offer) == "table" then
				local questId = offer.questId
				local quest = if type(questId) == "string" then Quests.quests[questId] else nil
				if quest and quest.npc == npcId then
					offers[npcId] = {
						questId = questId,
						progress = whole(offer.progress, quest.goal),
						claimed = offer.claimed == true,
					}
				end
			end
		end
	end
	local chains: { [string]: number } = {}
	if type(raw.chains) == "table" then
		for chainId, step in raw.chains do
			local chain = if type(chainId) == "string" then Quests.chains[chainId] else nil
			if chain then
				chains[chainId] = whole(step, #chain.steps)
			end
		end
	end
	data.quests = { day = whole(raw.day), offers = offers, chains = chains }
end

local function normalizeMissionList(raw: any, kind: string, cap: number): { any }
	local out = {}
	if type(raw) ~= "table" then
		return out
	end
	local seen: { [string]: boolean } = {}
	for _, entry in ipairs(raw) do
		if #out >= cap then
			break
		end
		local id = if type(entry) == "table" then entry.id else nil
		local mission = if type(id) == "string" then missionsById[kind][id] else nil
		if mission and not seen[id] then
			seen[id] = true
			table.insert(out, {
				id = id,
				progress = whole(entry.progress, mission.goal),
				claimed = entry.claimed == true,
			})
		end
	end
	return out
end

local function normalizeRetention(data: any)
	if type(data.retention) ~= "table" then
		data.retention = {}
	end
	local r = data.retention
	r.loginStreak = whole(r.loginStreak)
	r.lastLoginDay = whole(r.lastLoginDay)
	r.lastRewardDay = whole(r.lastRewardDay)
	local missions = if type(r.missions) == "table" then r.missions else {}
	local daily = if type(missions.daily) == "table" then missions.daily else {}
	local weekly = if type(missions.weekly) == "table" then missions.weekly else {}
	r.missions = {
		daily = { day = whole(daily.day), list = normalizeMissionList(daily.list, "daily", Missions.perDay) },
		weekly = { week = whole(weekly.week), list = normalizeMissionList(weekly.list, "weekly", Missions.perWeek) },
	}
	if type(r.redeemedCodes) ~= "table" then
		r.redeemedCodes = {}
	end
	r.groupRewardClaimed = r.groupRewardClaimed == true
end

local function normalizeTutorial(data: any)
	local raw = if type(data.tutorial) == "table" then data.tutorial else {}
	local t = {
		step = whole(raw.step, #Tutorial.steps),
		done = raw.done == true,
		skipped = raw.skipped == true,
		started = raw.started == true,
	}
	-- players from before the tutorial existed never see it (#473). TutorialService sets
	-- started = true when a new player (totalRuns == 0) first loads, so this rule only ever
	-- catches profiles from before the tutorial, never a new player who has since flown.
	local stats = data.stats
	local runs = if type(stats) == "table" then whole(stats.totalRuns) else 0
	if not t.started and not t.done and t.step == 0 and runs > 0 then
		t.done = true
	end
	data.tutorial = t
end

local function normalizeTitles(data: any)
	local raw = if type(data.titles) == "table" then data.titles else {}
	local owned: { [string]: boolean } = {}
	if type(raw.owned) == "table" then
		for id, v in raw.owned do
			if v == true and type(id) == "string" and Achievements.titleById[id] then
				owned[id] = true
			end
		end
	end
	local equipped = raw.equipped
	data.titles = { owned = owned, equipped = if type(equipped) == "string" and owned[equipped] then equipped else "" }
end

function ProgressDataRules.normalize(data: any)
	if type(data) ~= "table" then
		return
	end
	normalizeAchievements(data)
	normalizeQuests(data)
	normalizeRetention(data)
	normalizeTutorial(data)
	normalizeTitles(data)
end

-- Values of the derived achievement stats (Achievements.derivedStats), read from the profile.
function ProgressDataRules.derivedValues(data: any): { [string]: number }
	local out = { engineLevel = 0, collectionCount = 0, modifiersFound = 0, coinsEarned = 0, totalCatches = 0 }
	if type(data) ~= "table" then
		return out
	end
	if type(data.rocket) == "table" then
		out.engineLevel = whole(data.rocket.engine)
	end
	if type(data.collection) == "table" then
		local n = 0
		for id, entry in data.collection do
			if type(entry) == "table" and Creatures.byId[id] then
				n += 1
			end
		end
		out.collectionCount = n
	end
	out.modifiersFound = #StationRules.foundModifiers(data)
	if type(data.stats) == "table" then
		-- coins can pass 2^31 (the 1B tier): a higher cap here
		out.coinsEarned = whole(data.stats.coinsEarned, 1e15)
		out.totalCatches = whole(data.stats.totalCatches)
	end
	return out
end

return ProgressDataRules
