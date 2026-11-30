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
	base: { unlockedStations: { [string]: boolean }, expansions: { [string]: boolean } },
	upgrades: { [string]: number },
	research: { active: any, done: { [string]: boolean } },
	lab: { evolutions: { EvolutionJob }, fusions: { any } },
	brewery: { job: any }, -- false | { potionId, startedAt, endsAt } (os.time)
	potions: { owned: { [string]: number }, active: { [string]: { endsAt: number?, runsLeft: number? } } },
	achievements: { [string]: any },
	quests: { [string]: any },
	skins: { owned: { [string]: boolean }, equipped: { rocket: string, drone: string } },
	rifts: { seen: { [string]: number }, best: string? },
	purchases: { processedReceiptIds: { [string]: number } },
	retention: { [string]: any },
	tutorial: { step: number, done: boolean },
	settings: { musicVolume: number, sfxVolume: number, shake: boolean, launchAlerts: boolean },
	social: { reactions: { [string]: number } },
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
	habitat = { slots = 2, placed = {} },
	companions = { slots = 1, equipped = {} }, -- equipped creature uids (#229, Config/Companions)
	collection = {},
	base = {
		unlockedStations = { LaunchPad = true, Hangar = true, Habitat = true, Market = true, Storage = true },
		expansions = {},
	},
	upgrades = { luckReactor = 0, modifierInfuser = 0, storage = 0 },
	research = { active = false, done = {} },
	lab = { evolutions = {}, fusions = {} },
	brewery = { job = false },
	potions = { owned = {}, active = {} },
	achievements = {},
	quests = {},
	skins = { owned = { Default = true }, equipped = { rocket = "Default", drone = "Default" } },
	rifts = { seen = {}, best = nil },
	purchases = { processedReceiptIds = {} },
	retention = { loginStreak = 0, lastLoginDay = 0, redeemedCodes = {}, groupRewardClaimed = false },
	tutorial = { step = 0, done = false },
	settings = { musicVolume = 0.5, sfxVolume = 0.8, shake = true, launchAlerts = true },
	social = { reactions = { Heart = 0, Star = 0, Clap = 0 } }, -- reactions received (#216)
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

-- Fill in keys that exist in `template` but are missing in `data` (recursively), and repair
-- wrong-typed fields: where the template is a table and the stored value is not, the stored value
-- is replaced with a deep copy of the template. Valid values are never dropped. Only recurses into
-- dictionary-style tables. One warning per repaired field.
local function reconcile(data: any, template: any, path: string?)
	local prefix = path or ""
	for k, v in template do
		local cur = data[k]
		if cur == nil then
			data[k] = deepCopy(v)
		elseif typeof(v) == "table" and typeof(cur) ~= "table" then
			warn(`[Types.reconcile] repaired {prefix}{k}: expected table, got {typeof(cur)}`)
			data[k] = deepCopy(v)
		elseif typeof(v) == "table" and next(v) ~= nil and #v == 0 then
			reconcile(cur, v, `{prefix}{k}.`)
		end
	end
	-- research.active is false or { id, endsAt }; anything else is junk
	if path == nil and typeof(data.research) == "table" then
		local active = data.research.active
		if
			active ~= false
			and not (typeof(active) == "table" and active.id ~= nil and typeof(active.endsAt) == "number")
		then
			warn(`[Types.reconcile] repaired research.active: invalid value ({typeof(active)})`)
			data.research.active = false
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
