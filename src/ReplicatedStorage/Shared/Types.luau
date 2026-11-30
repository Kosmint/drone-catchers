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
-- Fields whose template default is only a placeholder for a union type (false | table): the scalar
-- repair must not touch them (research.active is validated separately at the end). Checked against
-- every DEFAULT_PROFILE field: this is the only one.
local UNION_FIELDS: { [string]: boolean } = { ["research.active"] = true }

local function reconcile(data: any, template: any, path: string?)
	local prefix = path or ""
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
end

return {
	DEFAULT_PROFILE = DEFAULT_PROFILE,
	deepCopy = deepCopy,
	reconcile = reconcile,
}
