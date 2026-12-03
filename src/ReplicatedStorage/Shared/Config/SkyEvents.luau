--!strict
-- Sky Events (Stage 8, plan/00_GAME_DESIGN.md §4b): zone-based events that run for a few
-- minutes on a SERVER-WIDE schedule. Every server computes the same schedule from the world
-- clock (Shared/SkyEventSchedule), so everyone sees the same timer and the Observatory can show
-- upcoming events. While an event is on in a zone, modifier rolls there are boosted, luck can be
-- raised, and creatures whose Config/Creatures `condition` equals the event id may spawn.
--
-- Chapter 1 list. Decisions (lead, 2026-11-30, reversible):
--   * Meteor Shower is NOT here: it already is a per-run hazard with meteor riders (Stage 3,
--     Config/Hazards + EventSpawns). A second, server-wide meteor event would double it.
--   * Thunderstorm happens in Sunset Heights: the design names a "Storm Layer", which Chapter 1
--     does not have.
--
--   zones      : zone ids (Config/Chapters) the event may pick; empty = any zone of the chapter
--   weight     : how often it is picked when a window has an event
--   minutes    : { min, max } duration (whole minutes); must fit inside one schedule window
--   modifiers  : modifier roll weight multipliers in the event's zone (merged with max)
--   luck       : rarity luck multiplier in the event's zone (1 = none); capped by Balance.luck.cap
--   hazard     : Config/Hazards id the event makes more intense (hook for SkyEventService; optional)
--   spectacle  : purely visual (Whale Migration); still shows on the Observatory
--   packs      : Config/Packs weight multipliers in the event's zone (Blood Moon; optional hook)
--
-- Chapter 2 list (Stage 9 contract #336). Luck and modifier multipliers are live through
-- SkyEventRules as soon as a Chapter 2 run exists; the visuals, art and the zone-specific effects
-- (visibility, darkening, pack weights) come with #341: Nebula Bloom, Solar
-- Flare, Comet Pass, Eclipse, Blood Moon. Each chapter has its own schedule
-- (SkyEventSchedule picks by `chapter`), so these never change the Chapter 1 timetable.
--   * Comet Pass "Rare+ spawn x2" = luck 2 (luck multiplies Rare and rarer, Config/Boosts).
--   * Solar Flare's flare-wave hazard has no Config/Hazards entry yet (#341 adds it if needed).
--   * Whale Migration / Rift Storm stay Chapter 1 only for now.
export type SkyEvent = {
	id: string,
	name: string,
	chapter: number,
	zones: { string },
	weight: number,
	minutes: { min: number, max: number },
	modifiers: { [string]: number },
	luck: number?,
	hazard: string?,
	spectacle: boolean?,
	packs: { [string]: number }?,
	blurb: string, -- one line for the HUD / Observatory
}

local list: { SkyEvent } = {
	{
		id = "StarShower",
		name = "Star Shower",
		chapter = 1,
		zones = { "EdgeOfSpace" },
		weight = 3,
		minutes = { min = 4, max = 8 },
		modifiers = { Starlit = 5 },
		luck = 1.5,
		blurb = "Falling stars! Starlit creatures x5, luck x1.5",
	},
	{
		id = "AuroraNight",
		name = "Aurora Night",
		chapter = 1,
		zones = { "EdgeOfSpace" },
		weight = 3,
		minutes = { min = 5, max = 10 },
		modifiers = { Prism = 3 },
		blurb = "A calm aurora. Prism creatures x3",
	},
	{
		id = "CrystalHail",
		name = "Crystal Hail",
		chapter = 1,
		zones = { "EdgeOfSpace" },
		weight = 2,
		minutes = { min = 3, max = 6 },
		modifiers = { Glass = 4, Frosted = 4 },
		hazard = "Cold",
		blurb = "Ice shards! Glass and Frosted x4",
	},
	{
		id = "Thunderstorm",
		name = "Thunderstorm",
		chapter = 1,
		zones = { "SunsetHeights" },
		weight = 3,
		minutes = { min = 3, max = 7 },
		modifiers = { Electric = 5 },
		hazard = "Lightning",
		blurb = "Lightning season! Electric creatures x5",
	},
	{
		id = "WhaleMigration",
		name = "Whale Migration",
		chapter = 1,
		zones = {},
		weight = 2,
		minutes = { min = 4, max = 8 },
		modifiers = {},
		spectacle = true,
		blurb = "Giant sky whales are passing through",
	},
	{
		id = "RiftStorm",
		name = "Rift Storm",
		chapter = 1,
		zones = {},
		weight = 0.5,
		minutes = { min = 15, max = 15 },
		modifiers = {},
		luck = 2,
		blurb = "A rare rift! Luck x2",
	},
	-- Chapter 2: Near Space
	{
		id = "NebulaBloom",
		name = "Nebula Bloom",
		chapter = 2,
		zones = {},
		weight = 3,
		minutes = { min = 4, max = 8 },
		modifiers = { Nebula = 4 },
		blurb = "Colourful gas clouds! Nebula creatures x4",
	},
	{
		id = "SolarFlare",
		name = "Solar Flare",
		chapter = 2,
		zones = {},
		weight = 3,
		minutes = { min = 3, max = 6 },
		modifiers = { Golden = 4 },
		blurb = "The Sun flares up! Golden creatures x4",
	},
	{
		id = "CometPass",
		name = "Comet Pass",
		chapter = 2,
		zones = {},
		weight = 2,
		minutes = { min = 4, max = 8 },
		modifiers = {},
		luck = 2,
		blurb = "A giant comet passes! Rare and better x2",
	},
	{
		id = "Eclipse",
		name = "Eclipse",
		chapter = 2,
		zones = { "LowOrbit", "MoonApproach" },
		weight = 2,
		minutes = { min = 3, max = 7 },
		modifiers = { Shadow = 5 },
		blurb = "The world goes dark. Shadow creatures x5",
	},
	{
		id = "BloodMoon",
		name = "Blood Moon",
		chapter = 2,
		zones = { "MoonApproach" },
		weight = 1.5,
		minutes = { min = 5, max = 10 },
		modifiers = { Crimson = 5 },
		packs = { DustAmbush = 3, WardenGuard = 2 }, -- the aggressive Chapter 2 kinds that form in MoonApproach
		blurb = "A red Moon rises! Crimson x5, fierce packs",
	},
}

local SkyEvents = {}

SkyEvents.list = list

local byId: { [string]: SkyEvent } = {}
for _, e in list do
	byId[e.id] = e
end
SkyEvents.byId = byId

-- The world schedule: time is cut into windows of `windowSeconds` counted from `epoch`
-- (unix seconds). Each window holds at most one event per chapter (with probability
-- `chance`), starting somewhere inside the window and ending before it does.
SkyEvents.schedule = {
	epoch = 1764460800, -- 2025-11-30 00:00 UTC; any fixed value works, it only shifts the pattern
	windowSeconds = 20 * 60,
	chance = 0.6,
	seed = 20251130,
}

-- how many upcoming events the Observatory lists
SkyEvents.upcomingCount = 4

return SkyEvents
