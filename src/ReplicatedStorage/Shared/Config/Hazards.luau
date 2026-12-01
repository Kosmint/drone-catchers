--!strict
-- Hazards (plan/00_GAME_DESIGN.md "Hazards"): Chapter 1 (Stage 3 contract #58) and Chapter 2
-- (Stage 9 contract #336; client effects and hit checks come with #339).
-- Timed hazards come from a schedule that is deterministic from the run seed
-- (Shared/HazardSchedule), so the server knows when every hazard exists and can
-- validate HazardHit reports. Altitudes are flight-space studs (Config/Chapters).
--
--   bandFrom/bandTo : altitude band where the hazard happens (studs)
--   every           : { min, max } seconds between two events of this kind
--   firstAfter      : no event of this kind before this many seconds into the run
--   duration        : seconds the event lasts (a strike is short, a shower long)
--   telegraph       : warning seconds before the dangerous moment (flicker, streaks, ...)
--   damage          : hull points a hit removes (0 = no damage, e.g. wind just pushes)
--   maxHits/hitGap  : how many hits one event may deal (default 1) and the minimum seconds
--                     between two of them (a meteor shower is one event with several meteors)
--   push            : wind only: push acceleration (studs/s^2) while active
--   rewards         : modifier chance multipliers while the event is active (server side)
--   continuous      : true = no schedule (altitude effect, e.g. cold), handled by its module
--   chapter         : chapter whose flight column the band belongs to (nil = 1). Every chapter's
--                     column uses the same 0-600 studs, so HazardSchedule only builds the
--                     hazards of the run's chapter.
--   drain           : continuous only: battery drain multiplier while inside the band (radiation)
export type Hazard = {
	id: string,
	name: string,
	chapter: number?,
	bandFrom: number,
	bandTo: number,
	every: { min: number, max: number }?,
	firstAfter: number?,
	duration: number,
	telegraph: number,
	damage: number,
	maxHits: number?,
	hitGap: number?,
	push: number?,
	rewards: { [string]: number }?,
	continuous: boolean?,
	drain: number?,
}

local list: { Hazard } = {
	{
		id = "WindGust",
		name = "Wind gust",
		bandFrom = 0,
		bandTo = 200, -- Low Sky
		every = { min = 9, max = 16 },
		firstAfter = 6,
		duration = 1.6,
		telegraph = 1.0, -- streaks appear first
		damage = 0,
		push = 55,
	},
	{
		-- Gate decision (#54): storm cells live in the upper half of Sunset Heights.
		id = "Lightning",
		name = "Lightning",
		bandFrom = 300,
		bandTo = 400,
		every = { min = 7, max = 13 },
		firstAfter = 8,
		duration = 0.35, -- the strike itself
		telegraph = 1.5, -- design: flicker + rumble 1.5 s before the strike
		damage = 1,
		rewards = { Electric = 5 },
	},
	{
		id = "MeteorShower",
		name = "Meteor shower",
		bandFrom = 200,
		bandTo = 600, -- Sunset Heights + Edge of Space
		every = { min = 70, max = 110 },
		firstAfter = 25,
		duration = 30, -- the shower; single meteors inside it come from the hazard module
		telegraph = 3.0, -- warning banner
		damage = 1,
		maxHits = 3,
		hitGap = 2,
		rewards = { Molten = 3, Blazing = 3 },
	},
	{
		id = "Cold",
		name = "Thin air & cold",
		bandFrom = 450,
		bandTo = 600, -- upper Edge of Space
		duration = 0,
		telegraph = 0,
		damage = 0,
		continuous = true,
	},
	-- Chapter 2: Near Space (plan/02_CONTENT.md §2). Telegraphs stay <= 3 s (HazardClient's
	-- maxTelegraph is taken over the whole list).
	{
		id = "DebrisField",
		name = "Debris field",
		chapter = 2,
		bandFrom = 0,
		bandTo = 200, -- Low Orbit
		every = { min = 10, max = 18 },
		firstAfter = 6,
		duration = 6, -- a cloud of junk drifting across the column
		telegraph = 1.5, -- glints at the screen edge first
		damage = 1,
		maxHits = 2,
		hitGap = 1.5,
	},
	{
		id = "SatelliteSweep",
		name = "Sweeping satellite",
		chapter = 2,
		bandFrom = 80,
		bandTo = 200, -- upper Low Orbit
		every = { min = 14, max = 22 },
		firstAfter = 10,
		duration = 4, -- the panel sweeps across once
		telegraph = 2.0, -- blinking beacon + shadow line
		damage = 1,
	},
	{
		id = "Micrometeoroids",
		name = "Micrometeoroid shower",
		chapter = 2,
		bandFrom = 200,
		bandTo = 400, -- Moon Approach
		every = { min = 40, max = 70 },
		firstAfter = 15,
		duration = 12,
		telegraph = 2.5, -- warning banner + streaks
		damage = 1,
		maxHits = 3,
		hitGap = 1.5,
		rewards = { Molten = 2, Blazing = 2 },
	},
	{
		id = "RadiationBelt",
		name = "Radiation belt",
		chapter = 2,
		bandFrom = 280,
		bandTo = 360, -- a band inside Moon Approach
		duration = 0,
		telegraph = 0,
		damage = 0,
		continuous = true,
		drain = 1.5, -- battery drains 1.5x while inside
	},
	{
		id = "AsteroidCollision",
		name = "Asteroid collision",
		chapter = 2,
		bandFrom = 400,
		bandTo = 600, -- Asteroid Belt
		every = { min = 9, max = 15 },
		firstAfter = 6,
		duration = 1.2, -- two rocks crash and burst
		telegraph = 1.5, -- the rocks glow and drift together first
		damage = 1,
		maxHits = 1,
	},
}

local byId: { [string]: Hazard } = {}
for _, h in list do
	byId[h.id] = h
end

local Hazards = {}
Hazards.list = list
Hazards.byId = byId

-- hazards of one chapter, config order (`chapter` nil = 1)
function Hazards.inChapter(chapter: number): { Hazard }
	local out: { Hazard } = {}
	for _, h in list do
		if (h.chapter or 1) == chapter then
			table.insert(out, h)
		end
	end
	return out
end
-- schedule horizon: no run lasts longer than this (battery max + graces stays well below)
Hazards.horizon = 600
-- HazardHit timing slack (seconds): network latency + frame steps
Hazards.hitSlackEarly = 0.5
Hazards.hitSlackLate = 3.0

return Hazards
