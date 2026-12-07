--!strict
-- Shared types + the default player profile (plan/01_ARCHITECTURE.md §5).
-- DEFAULT_PROFILE is deep-copied for new players and used to fill in fields that
-- older saves are missing (reconcile), so adding a field never breaks old data.

export type OwnedCreature = {
	id: string,
	stage: number,
	caughtAt: number,
	modifiers: { string },
	size: string,
	origin: string?, -- "caught" | "robux" (Stage 12); missing = "caught" (#229)
}

export type EvolutionJob = {
	uid: string,
	creatureId: string,
	fromStage: number,
	toStage: number,
	startedAt: number,
	endsAt: number,
	keepModifiers: { string },
}

-- Stage 10 progress (contract #463). ProgressDataRules.normalize cleans these on load.
export type AchievementEntry = { progress: number, claimed: number } -- claimed = highest tier index claimed
export type QuestOffer = { questId: string, progress: number, claimed: boolean }
export type MissionEntry = { id: string, progress: number, claimed: boolean }

export type PlayerData = {
	version: number,
	coins: number,
	essence: number, -- Potion Brewery currency (#265), earned by selling creatures, never tradable
	stats: { [string]: number },
	rocket: { [string]: any },
	drone: { [string]: number },
	creatures: { [string]: OwnedCreature },
	habitat: { slots: number, placed: { string } },
	companions: { slots: number, equipped: { string } },
	collection: { [string]: any },
	modifiersFound: { [string]: boolean }, -- every modifier ever found, kept after selling (#421)
	base: { unlockedStations: { [string]: boolean }, expansions: { [string]: boolean } },
	upgrades: { [string]: number },
	research: { active: { { id: string, endsAt: number } }, done: { [string]: boolean } },
	lab: { evolutions: { EvolutionJob }, fusions: { any } },
	brewery: { job: any }, -- false | { potionId, startedAt, endsAt } (os.time)
	potions: { owned: { [string]: number }, active: { [string]: { endsAt: number?, runsLeft: number? } } },
	achievements: { [string]: AchievementEntry }, -- [Config/Achievements track id]
	-- day = UTC day the offers were rolled; offers per Config/Quests npc id; chains = steps finished
	quests: { day: number, offers: { [string]: QuestOffer }, chains: { [string]: number } },
	skins: { owned: { [string]: boolean }, equipped: { rocket: string, drone: string } },
	rifts: { seen: { [string]: number }, best: string?, goalCards: number }, -- goalCards: #580
	purchases: { processedReceiptIds: { [string]: number } }, -- server-only (DataService.clientView strips it)
	-- Stage 12 contract (plan/01_ARCHITECTURE.md §4d): [Config/Monetization pass key] = os.time() the
	-- server first confirmed the gamepass. Written only by MonetizationService, never removed (sticky:
	-- a failed ownership check can't shrink storage or slots). Replicated, so pure rules read it on both sides.
	passes: { [string]: number },
	retention: {
		loginStreak: number,
		lastLoginDay: number, -- UTC day number (os.time() // 86400)
		lastRewardDay: number, -- UTC day the daily login reward was last claimed
		missions: {
			daily: { day: number, list: { MissionEntry } },
			weekly: { week: number, list: { MissionEntry } }, -- week = (day + 3) // 7 (Monday start)
		},
		redeemedCodes: { [string]: any },
		groupRewardClaimed: boolean,
	},
	-- step = Config/Tutorial steps finished; started = TutorialService began it for a new player (#473)
	tutorial: { step: number, done: boolean, skipped: boolean, started: boolean },
	titles: { owned: { [string]: boolean }, equipped: string }, -- Config/Achievements title ids; "" = none
	settings: { musicVolume: number, sfxVolume: number, shake: boolean, launchAlerts: boolean },
	social: { reactions: { [string]: number } },
	-- Stage 7.5 gifts & trades (#306, TradeRules / TradeService)
	trade: { giftsDay: number, giftsSent: number }, -- daily gift counter (UTC day number)
	tradeRecords: { any }, -- last Trade.recordsKept { id, partner, gave, got, at }
	appliedTrades: { [string]: number }, -- tradeId -> os.time() applied (idempotency guard)
	lastOnline: number,
}

local DEFAULT_PROFILE: PlayerData = {
	version = 1,
	coins = 0,
	essence = 0,
	stats = { totalRuns = 0, totalCatches = 0, bestAltitude = 0, perfectLaunches = 0, playTime = 0, coinsEarned = 0 },
	rocket = { engine = 1, fuel = 1, heatShield = 0, gravityShield = 0, tech = "Chemical" },
	drone = { battery = 1, speed = 1, beamStrength = 1, beamRange = 1, cargo = 1, scanner = 1, armor = 1 },
	creatures = {},
	habitat = { slots = 3, placed = {} }, -- = Config/Boosts.slots.start
	companions = { slots = 1, equipped = {} }, -- equipped creature uids (#229, Config/Companions)
	collection = {},
	modifiersFound = {},
	base = {
		unlockedStations = { LaunchPad = true, Hangar = true, Habitat = true, Market = true, Storage = true },
		expansions = {},
	},
	upgrades = { luckReactor = 0, modifierInfuser = 0, storage = 0 },
	research = { active = {}, done = {} }, -- active: list of { id, endsAt } (#273; was false | { id, endsAt })
	lab = { evolutions = {}, fusions = {} },
	brewery = { job = false },
	potions = { owned = {}, active = {} },
	achievements = {},
	quests = { day = 0, offers = {}, chains = {} },
	skins = { owned = { Default = true }, equipped = { rocket = "Default", drone = "Default" } },
	rifts = { seen = {}, best = nil, goalCards = 0 },
	purchases = { processedReceiptIds = {} },
	passes = {},
	retention = {
		loginStreak = 0,
		lastLoginDay = 0,
		lastRewardDay = 0,
		missions = { daily = { day = 0, list = {} }, weekly = { week = 0, list = {} } },
		redeemedCodes = {},
		groupRewardClaimed = false,
	},
	tutorial = { step = 0, done = false, skipped = false, started = false },
	titles = { owned = {}, equipped = "" },
	settings = { musicVolume = 0.5, sfxVolume = 0.8, shake = true, launchAlerts = true },
	social = { reactions = { Heart = 0, Star = 0, Clap = 0 } }, -- reactions received (#216)
	trade = { giftsDay = 0, giftsSent = 0 },
	tradeRecords = {},
	appliedTrades = {},
	lastOnline = 0,
}

local function deepCopy<T>(t: T): T
	if typeof(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t :: any do
		out[k] = deepCopy(v)
	end
	return out :: any
end

-- research.active used to be false | { id, endsAt } (one job). It is now a list of { id, endsAt }
-- (#273, Lab Wing adds a slot). Old single jobs become a one-entry list; junk entries (non-table,
-- non-string id, non-finite endsAt, duplicate ids) are dropped. Unknown ids are left to ResearchRules.
local function migrateResearch(data: any)
	local research = data.research
	if typeof(research) ~= "table" then
		return
	end
	local active = research.active
	if typeof(active) == "table" and active.id ~= nil then
		active = { active } -- the old single-job shape
	end
	local out = {}
	if typeof(active) == "table" then
		local seen: { [string]: boolean } = {}
		for _, job in active do
			if
				typeof(job) == "table"
				and typeof(job.id) == "string"
				and typeof(job.endsAt) == "number"
				and job.endsAt == job.endsAt
				and job.endsAt ~= math.huge
				and job.endsAt ~= -math.huge
				and not seen[job.id]
			then
				seen[job.id] = true
				table.insert(out, { id = job.id, endsAt = job.endsAt })
			end
		end
	end
	local raw = research.active
	if raw ~= false and raw ~= nil and typeof(raw) ~= "table" then
		warn(`[Types.reconcile] repaired research.active: invalid value ({typeof(raw)})`)
	end
	research.active = out
end

local function finite(v: any): boolean
	return typeof(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function stringList(v: any): boolean
	if typeof(v) ~= "table" then
		return false
	end
	for k, x in v do
		if typeof(k) ~= "number" or typeof(x) ~= "string" then
			return false
		end
	end
	return true
end

-- Stage 7.5 trade fields (#306). Scalars (trade.giftsDay / giftsSent) are repaired by the generic
-- pass; here the map / list entries: appliedTrades[id] must be a finite number, tradeRecords entries
-- must be { id: string, partner: number, gave: {string}, got: {string}, at: number }. Junk is dropped.
local function normalizeTrade(data: any)
	local applied = data.appliedTrades
	if typeof(applied) == "table" then
		for id, at in applied do
			if typeof(id) ~= "string" or not finite(at) then
				warn(`[Types.reconcile] dropped appliedTrades.{tostring(id)}`)
				applied[id] = nil
			end
		end
	end
	local records = data.tradeRecords
	if typeof(records) == "table" then
		local out = {}
		local dropped = 0
		for _, r in records do
			if
				typeof(r) == "table"
				and typeof(r.id) == "string"
				and finite(r.partner)
				and finite(r.at)
				and stringList(r.gave)
				and stringList(r.got)
			then
				table.insert(out, r)
			else
				dropped += 1
			end
		end
		if dropped > 0 or #out ~= #records then
			warn(`[Types.reconcile] repaired tradeRecords: dropped {dropped} invalid entries`)
			data.tradeRecords = out
		end
	end
end

-- Fill in keys that exist in `template` but are missing in `data` (recursively), and repair
-- wrong-typed fields: where the template is a table and the stored value is not, the stored value
-- is replaced with a deep copy of the template. Valid values are never dropped. Only recurses into
-- dictionary-style tables. One warning per repaired field.
-- Fields whose template default is only a placeholder for a union type (false | table): the scalar
-- repair must not touch them (research.active is converted to a list by migrateResearch before this
-- runs (#273); the entry stays as a guard). brewery.job (#265) is false | { potionId, startedAt, endsAt }
-- and is validated separately at the end of reconcile; without this entry a running brew would be wiped.
local UNION_FIELDS: { [string]: boolean } = { ["research.active"] = true, ["brewery.job"] = true }

local function reconcile(data: any, template: any, path: string?)
	local prefix = path or ""
	if path == nil then
		migrateResearch(data)
	end
	for k, v in template do
		local cur = data[k]
		if cur == nil then
			data[k] = deepCopy(v)
		elseif UNION_FIELDS[prefix .. k] then
			continue
		elseif
			typeof(v) ~= "table" and (typeof(cur) ~= typeof(v) or cur ~= cur or cur == math.huge or cur == -math.huge)
		then
			-- scalar (number / boolean / string) of the wrong type, NaN or infinite: back to the default
			warn(`[Types.reconcile] repaired {prefix}{k}: expected {typeof(v)}, got {typeof(cur)}`)
			data[k] = v
		elseif typeof(v) == "table" and typeof(cur) ~= "table" then
			warn(`[Types.reconcile] repaired {prefix}{k}: expected table, got {typeof(cur)}`)
			data[k] = deepCopy(v)
		elseif typeof(v) == "table" and next(v) ~= nil and #v == 0 then
			reconcile(cur, v, `{prefix}{k}.`)
		end
	end
	-- map entries: creatures[uid] must be tables; potions entries are cleaned by PotionRules
	if path == nil and typeof(data.creatures) == "table" then
		for uid, c in data.creatures do
			if typeof(c) ~= "table" then
				warn(`[Types.reconcile] dropped creatures.{tostring(uid)}: expected table, got {typeof(c)}`)
				data.creatures[uid] = nil
			end
		end
	end
	-- brewery.job is false or { potionId, startedAt, endsAt }; essence is a non-negative number
	if path == nil and typeof(data.brewery) == "table" then
		local job = data.brewery.job
		if
			job ~= false
			and not (typeof(job) == "table" and typeof(job.potionId) == "string" and typeof(job.endsAt) == "number")
		then
			warn(`[Types.reconcile] repaired brewery.job: invalid value ({typeof(job)})`)
			data.brewery.job = false
		end
	end
	if path == nil then
		normalizeTrade(data)
	end
	if path == nil and (typeof(data.essence) ~= "number" or data.essence ~= data.essence or data.essence < 0) then
		warn("[Types.reconcile] repaired essence")
		data.essence = 0
	end
end

return {
	DEFAULT_PROFILE = DEFAULT_PROFILE,
	deepCopy = deepCopy,
	reconcile = reconcile,
}
