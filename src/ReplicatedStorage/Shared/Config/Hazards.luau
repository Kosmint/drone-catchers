--!strict
-- Chapter 1 hazards (plan/00_GAME_DESIGN.md "Hazards", Stage 3 contract #58).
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
export type Hazard = {
	id: string,
	name: string,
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
}

local byId: { [string]: Hazard } = {}
for _, h in list do
	byId[h.id] = h
end

local Hazards = {}
Hazards.list = list
Hazards.byId = byId
-- schedule horizon: no run lasts longer than this (battery max + graces stays well below)
Hazards.horizon = 600
-- HazardHit timing slack (seconds): network latency + frame steps
Hazards.hitSlackEarly = 0.5
Hazards.hitSlackLate = 3.0

return Hazards
