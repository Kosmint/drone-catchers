--!strict
-- Rift Ladder (Stage 11 contract, plan/00_GAME_DESIGN.md §9, flow in plan/01_ARCHITECTURE.md §4b).
-- Data only. Ordered from the most common (index 1) to the rarest (index 9). Shared/RiftRules does
-- the math (roll with luck, announce level, eject, duration); RiftService owns the run state.
--
--   id        key in data.rifts.seen and Rarities' `rift` field (the rift rarity's source)
--   odds      "1 in odds" per launch at luck 1 (effective odds = odds / luck, floor MIN_ODDS)
--   rarity    the rarity every creature of this rift has (Config/Rarities)
--   entrance  "screen" (R1-R5, RiftEntranceController) | "cinematic" (R6-R9, Stage 11 later)
--   duration  seconds inside the rift (RiftRules.duration clamps to 60..120)
--   maxHits   hull hits inside the rift before the drone is thrown out (keeps its catch)
--   creatures creature ids that spawn there (Config/Creatures; filled when they are added)

export type Rift = {
	id: string,
	index: number,
	name: string,
	odds: number,
	rarity: string,
	entrance: "screen" | "cinematic",
	duration: number,
	maxHits: number,
	creatures: { string },
}

local Rifts = {}

-- no rift is ever more likely than 1 in MIN_ODDS per launch, whatever the luck (Balance.luck.cap
-- is 50: R1 at full luck is 1 in 10)
Rifts.MIN_ODDS = 2
-- spawn ids inside a rift start above this (SpawnGen ids < EventSpawns.ID_OFFSET = 100000 < this)
Rifts.ID_OFFSET = 200000
-- the goal card ("Rare rift creatures! Catch them before time runs out!") shows on a player's first
-- GOAL_CARDS rifts, counted in data.rifts.goalCards (#580); QA-forced rifts count too
Rifts.GOAL_CARDS = 2

Rifts.list = {
	{
		id = "Anomaly",
		index = 1,
		name = "Anomaly",
		odds = 500,
		rarity = "Anomalous",
		entrance = "screen",
		duration = 60,
		maxHits = 4,
		creatures = { "GlitchMoth", "StaticKitten", "FlickerFish" },
	},
	{
		id = "Flicker",
		index = 2,
		name = "Flicker Rift",
		odds = 2500,
		rarity = "Flickering",
		entrance = "screen",
		duration = 65,
		maxHits = 4,
		creatures = { "StrobeRay", "BlinkSprite" },
	},
	{
		id = "Static",
		index = 3,
		name = "Static Rift",
		odds = 10000,
		rarity = "Static",
		entrance = "screen",
		duration = 70,
		maxHits = 4,
		creatures = { "NoiseEel", "SnowCrab" },
	},
	{
		id = "Echo",
		index = 4,
		name = "Echo Rift",
		odds = 50000,
		rarity = "Echo",
		entrance = "screen",
		duration = 75,
		maxHits = 5,
		creatures = { "EchoManta", "ReverbWisp", "MirrorBat" },
	},
	{
		id = "Mirage",
		index = 5,
		name = "Mirage Rift",
		odds = 250000,
		rarity = "Mirage",
		entrance = "screen",
		duration = 80,
		maxHits = 5,
		creatures = { "HazeSerpent", "OasisJelly" },
	},
	{
		id = "Prism",
		index = 6,
		name = "Prism Rift",
		odds = 1e6,
		rarity = "Prismatic",
		entrance = "cinematic",
		duration = 90,
		maxHits = 5,
		creatures = { "PrismStag", "RefractionSerpent", "ShardSwarm" },
	},
	{
		id = "Abyssal",
		index = 7,
		name = "Abyssal Rift",
		odds = 1e7,
		rarity = "Abyssal",
		entrance = "cinematic",
		duration = 100,
		maxHits = 6,
		creatures = { "AbyssAngler", "HollowEye", "DeepLeviathan" },
	},
	{
		id = "Hollow",
		index = 8,
		name = "Hollow Rift",
		odds = 1e8,
		rarity = "Hollow",
		entrance = "cinematic",
		duration = 110,
		maxHits = 6,
		creatures = { "OutlineWraith", "EmptyWhale" },
	},
	{
		id = "Null",
		index = 9,
		name = "Null Rift",
		odds = 1e9,
		rarity = "Null",
		entrance = "cinematic",
		duration = 120,
		maxHits = 6,
		creatures = { "NullWanderer", "NothingMoth", "TheUnmade" },
	},
} :: { Rift }

Rifts.byId = {} :: { [string]: Rift }
for i, r in Rifts.list do
	assert(r.index == i, "Rifts: index out of order at " .. r.id)
	Rifts.byId[r.id] = r
end

return Rifts
