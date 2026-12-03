--!strict
-- Creature packs (Stage 8, plan/00_GAME_DESIGN.md §4 "Creature team-ups"). A pack is a group of
-- creatures that act together; each member has a ROLE that drives its behaviour while the pack
-- lives (Shared/PackRules). Packs are part of the run's deterministic spawn plan, like swarms.
--
-- Decision (lead, 2026-11-30, reversible): members are picked by RARITY band from the zone's
-- pool, preferring creatures whose own behaviour fits the role (x`preferWeight`). The role, not
-- the creature's base behaviour, decides how it acts in the pack. Chapter 1 has only one Heavy
-- (FrostDrifter) and one Aggressive (CinderSnout), so strict behaviour matching would leave most
-- packs empty.
--
--   template       : which behaviour set the pack uses (Shared/PackRules, client roles); a Chapter 2
--                    kind reuses a Chapter 1 template with its own id, zones and members
--   zones          : where the pack may form (Config/Chapters zone ids)
--   weight         : pick weight among packs allowed in a zone
--   core           : the pack's centre member (giant, leader, escorted, bait, first symbiote)
--   members        : the others (guards, followers, scouts, ambushers, second symbiote)
--     role, count {min,max}, rarities (allowed rarity ids), prefer (behaviour that fits)
--   modifierChance : multiplier on the modifier roll chance for catches of that role
--   params         : role-specific numbers (studs, seconds, radians/s), read by PackRules

export type RoleSpec = {
	role: string,
	count: { min: number, max: number },
	rarities: { string },
	prefer: string?,
}

export type PackDef = {
	id: string,
	template: string,
	name: string,
	chapter: number,
	zones: { string },
	weight: number,
	core: RoleSpec,
	members: RoleSpec,
	modifierChance: { [string]: number },
	params: { [string]: number },
	blurb: string,
}

local RARE_UP = { "Rare", "Epic", "Legendary" }
local LOW = { "Common", "Uncommon" }

local list: { PackDef } = {
	{
		id = "GuardedGiant",
		template = "GuardedGiant",
		name = "Guarded Giant",
		chapter = 1,
		zones = { "SunsetHeights", "EdgeOfSpace" },
		weight = 2,
		core = { role = "giant", count = { min = 1, max = 1 }, rarities = RARE_UP, prefer = "Heavy" },
		members = { role = "guard", count = { min = 4, max = 8 }, rarities = LOW, prefer = "Aggressive" },
		modifierChance = { giant = 2, guard = 1.2 },
		params = { orbitRadius = 8, orbitSpeed = 0.6, aggroRadius = 12 },
		blurb = "Guards circle a valuable giant. Lure them away or dash in!",
	},
	{
		id = "HerdLeader",
		template = "HerdLeader",
		name = "Herd + Leader",
		chapter = 1,
		zones = { "LowSky", "SunsetHeights" },
		weight = 3,
		core = { role = "leader", count = { min = 1, max = 1 }, rarities = RARE_UP },
		members = { role = "follower", count = { min = 5, max = 8 }, rarities = { "Common" }, prefer = "Swarm" },
		modifierChance = { leader = 1.5, follower = 1 },
		params = { followDistance = 4, scatterSpeed = 14, fleeSpeed = 16 },
		blurb = "Catch the leader and the herd scatters!",
	},
	{
		id = "Escort",
		template = "Escort",
		name = "Escort",
		chapter = 1,
		zones = { "LowSky", "SunsetHeights", "EdgeOfSpace" },
		weight = 2,
		core = { role = "escorted", count = { min = 1, max = 1 }, rarities = { "Rare", "Epic" } },
		members = { role = "scout", count = { min = 2, max = 3 }, rarities = LOW, prefer = "Skittish" },
		modifierChance = { escorted = 1.8, scout = 1 },
		params = { visionAngle = math.rad(70), visionRange = 20, scoutDistance = 9, fleeSpeed = 15 },
		blurb = "Scouts guard a rare creature. Sneak in from behind!",
	},
	{
		id = "BaitAmbush",
		template = "BaitAmbush",
		name = "Bait & Ambush",
		chapter = 1,
		zones = { "SunsetHeights", "EdgeOfSpace" },
		weight = 1.5,
		core = { role = "bait", count = { min = 1, max = 1 }, rarities = LOW, prefer = "Drifter" },
		members = {
			role = "ambusher",
			count = { min = 2, max = 3 },
			rarities = { "Uncommon", "Rare" },
			prefer = "Aggressive",
		},
		modifierChance = { bait = 1, ambusher = 1.5 },
		params = { ambushRadius = 10, revealScannerLevel = 3 },
		blurb = "An easy catch... or a trap? A strong scanner shows the truth.",
	},
	{
		id = "Symbiotes",
		template = "Symbiotes",
		name = "Symbiotes",
		chapter = 1,
		zones = { "LowSky", "SunsetHeights", "EdgeOfSpace" },
		weight = 2,
		core = { role = "symbiote", count = { min = 1, max = 1 }, rarities = { "Uncommon", "Rare" } },
		members = { role = "symbiote", count = { min = 1, max = 1 }, rarities = { "Uncommon", "Rare" } },
		modifierChance = { symbiote = 1.5 },
		params = { tether = 6, pairWindow = 2.5 },
		blurb = "Two linked creatures. Catch both together!",
	},
	-- Chapter 2 kinds (#381): the same roles on Chapter 2 creatures, grouped by their behaviours
	{
		id = "MiteSwarm",
		template = "HerdLeader",
		name = "Mite Swarm",
		chapter = 2,
		zones = { "LowOrbit", "AsteroidBelt" },
		weight = 3,
		core = { role = "leader", count = { min = 1, max = 1 }, rarities = RARE_UP },
		members = { role = "follower", count = { min = 6, max = 9 }, rarities = { "Common" }, prefer = "Swarm" },
		modifierChance = { leader = 1.5, follower = 1 },
		params = { followDistance = 4, scatterSpeed = 15, fleeSpeed = 17 },
		blurb = "A swarm trails its leader. Catch the leader and it scatters!",
	},
	{
		id = "WardenGuard",
		template = "GuardedGiant",
		name = "Warden's Guard",
		chapter = 2,
		zones = { "MoonApproach", "AsteroidBelt" },
		weight = 2,
		core = { role = "giant", count = { min = 1, max = 1 }, rarities = { "Epic", "Legendary" }, prefer = "Heavy" },
		members = { role = "guard", count = { min = 4, max = 7 }, rarities = LOW, prefer = "Aggressive" },
		modifierChance = { giant = 2, guard = 1.2 },
		params = { orbitRadius = 9, orbitSpeed = 0.55, aggroRadius = 13 },
		blurb = "Small guards circle a heavy giant. Lure them away or dash in!",
	},
	{
		id = "CometEscort",
		template = "Escort",
		name = "Comet Escort",
		chapter = 2,
		zones = { "LowOrbit", "AsteroidBelt" },
		weight = 2,
		core = { role = "escorted", count = { min = 1, max = 1 }, rarities = { "Rare", "Epic" } },
		members = { role = "scout", count = { min = 2, max = 3 }, rarities = LOW, prefer = "Skittish" },
		modifierChance = { escorted = 1.8, scout = 1 },
		params = { visionAngle = math.rad(70), visionRange = 20, scoutDistance = 9, fleeSpeed = 16 },
		blurb = "Scouts watch over a rare creature. Sneak in from behind!",
	},
	{
		id = "DustAmbush",
		template = "BaitAmbush",
		name = "Dust Ambush",
		chapter = 2,
		zones = { "MoonApproach" },
		weight = 2,
		core = { role = "bait", count = { min = 1, max = 1 }, rarities = LOW, prefer = "Drifter" },
		members = {
			role = "ambusher",
			count = { min = 2, max = 3 },
			rarities = { "Uncommon", "Rare", "Epic" },
			prefer = "Aggressive",
		},
		modifierChance = { bait = 1, ambusher = 1.5 },
		params = { ambushRadius = 10, revealScannerLevel = 3 },
		blurb = "A drifting snack... or a dusty trap? A strong scanner shows.",
	},
	{
		id = "LunarSymbiotes",
		template = "Symbiotes",
		name = "Lunar Symbiotes",
		chapter = 2,
		zones = { "LowOrbit", "MoonApproach" },
		weight = 2,
		core = { role = "symbiote", count = { min = 1, max = 1 }, rarities = { "Uncommon", "Rare" } },
		members = { role = "symbiote", count = { min = 1, max = 1 }, rarities = { "Uncommon", "Rare" } },
		modifierChance = { symbiote = 1.5 },
		params = { tether = 6, pairWindow = 2.5 },
		blurb = "Two linked creatures. Catch both together!",
	},
}

local Packs = {}

Packs.list = list

local byId: { [string]: PackDef } = {}
for _, p in list do
	byId[p.id] = p
end
Packs.byId = byId

-- how many packs a zone's spawn queue gets at most, and the chance that a group draw becomes a
-- pack instead of a single creature or swarm
Packs.perZone = {
	LowSky = { chance = 0.04, max = 1 },
	SunsetHeights = { chance = 0.06, max = 2 },
	EdgeOfSpace = { chance = 0.08, max = 2 },
	-- Chapter 2 (#336, kinds in #381)
	LowOrbit = { chance = 0.05, max = 1 },
	MoonApproach = { chance = 0.07, max = 2 },
	AsteroidBelt = { chance = 0.09, max = 2 },
}

-- picking a creature whose own behaviour fits the role is this many times more likely
Packs.preferWeight = 4

return Packs
