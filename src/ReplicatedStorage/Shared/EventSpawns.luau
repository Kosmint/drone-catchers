--!strict
-- EventSpawns: Conditional creatures (plan/00_GAME_DESIGN.md §4 + §4b). Creatures with a
-- `condition` (Config/Creatures) only appear while a sky event of that kind is on.
-- Chapter 1: the meteor shower (HazardSchedule "MeteorShower") brings meteor riders.
--
-- Pure and deterministic: the client and the server build the same list from the run's
-- SpawnGen plan (seed + zone bounds) and its HazardSchedule events, like SpawnGen itself.
-- Each spawn has a time window [appearAt, leaveAt] on the run clock (seconds since
-- RequestLaunch); the server only accepts a catch inside it (canCatch, with slack).
-- Ids start above ID_OFFSET so they never collide with SpawnGen ids.
-- Unit tests: scripts/tests/EventSpawns.spec.luau.
local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local Hazards = require(Shared.Config.Hazards)
local Rarities = require(Shared.Config.Rarities)
local WeightedRandom = require(Shared.Util.WeightedRandom)
local SpawnGen = require(Shared.SpawnGen)
local HazardSchedule = require(Shared.HazardSchedule)

export type EventSpawn = {
	spawn: SpawnGen.Spawn, -- same shape as a SpawnGen spawn (id > ID_OFFSET)
	eventId: number, -- HazardSchedule event that brings it
	appearAt: number, -- run clock: pops into the sky
	leaveAt: number, -- run clock: flies away (the event's t1)
	from: number, -- altitude band it may move in (zone ∩ hazard band)
	to: number,
}

export type Plan = {
	list: { EventSpawn }, -- sorted by appearAt
	byId: { [number]: EventSpawn },
}

export type Verdict = "ok" | "unknown" | "gone" | "early" | "late"

local EventSpawns = {}

EventSpawns.ID_OFFSET = 100000
EventSpawns.MAX_ID = 101000 -- ReportCatch range check (a run never has this many events)
EventSpawns.MIN_PER_EVENT = 2
EventSpawns.MAX_PER_EVENT = 4
EventSpawns.APPEAR_AFTER = 2 -- first possible appearance: t0 + this
EventSpawns.APPEAR_BEFORE_END = 4 -- last possible appearance: t1 - this
-- server clock slack (the client clock runs a little behind the server's, see HazardSchedule)
EventSpawns.SLACK_EARLY = Hazards.hitSlackEarly
-- late: a legit catch is sent before the client's leaveAt, so it arrives within ~2x latency;
-- tighter than hazard hits so a modified client can't keep catching after the shower
EventSpawns.SLACK_LATE = 1.5

local SALT = 7919 -- separates this RNG stream from SpawnGen / HazardSchedule streams
local MARGIN = 2 -- studs kept from the hazard band edges
local MIN_BAND = 10 -- skip a creature whose usable band is thinner than this

-- creatures per chapter and condition, in config order (deterministic). Per chapter, so a
-- later chapter's rider never enters (and reshuffles) an earlier chapter's pick.
type Pool = { { item: Creatures.Creature, weight: number } }
local byCondition: { [number]: { [string]: Pool } } = {}
for _, c in Creatures.list do
	local cond = c.condition
	local ch = Chapters.zoneChapter[c.zone]
	local w = Rarities.spawnWeights[c.rarity] or 0
	if cond and ch and w > 0 then
		byCondition[ch] = byCondition[ch] or {}
		byCondition[ch][cond] = byCondition[ch][cond] or {}
		table.insert(byCondition[ch][cond], { item = c, weight = w })
	end
end

-- the run's chapter, from the zones in its plan (nil = no zone reachable)
local function chapterOf(plan: SpawnGen.Plan): number?
	local first = plan.zones[1]
	return if first then Chapters.zoneChapter[first.zone] else nil
end

local function zoneBounds(plan: SpawnGen.Plan, zoneId: string): (number?, number?)
	for _, zp in plan.zones do
		if zp.zone == zoneId then
			return zp.from, zp.to
		end
	end
	return nil, nil
end

-- All conditional spawns of a run. `plan` = this run's SpawnGen plan, `events` = its
-- HazardSchedule. A creature only spawns where its zone is in the plan (reachable).
function EventSpawns.build(plan: SpawnGen.Plan, events: { HazardSchedule.Event }): Plan
	local out: Plan = { list = {}, byId = {} }
	local chapter = chapterOf(plan)
	local pools = if chapter then byCondition[chapter] else nil
	if not pools then
		return out
	end
	local n = 0
	for _, e in events do
		local pool = pools[e.kind]
		local h = Hazards.byId[e.kind]
		if not pool or not h then
			continue
		end
		local first = e.t0 + EventSpawns.APPEAR_AFTER
		local last = e.t1 - EventSpawns.APPEAR_BEFORE_END
		if last < first then
			continue
		end
		local rng = Random.new(plan.seed + SALT * e.id)
		local count = rng:NextInteger(EventSpawns.MIN_PER_EVENT, EventSpawns.MAX_PER_EVENT)
		local halfWidth = Balance.flight.halfWidth - 10
		for slot = 1, count do
			-- draw every number even when the creature is skipped: one skip never moves the others
			local c = WeightedRandom.pick(rng, pool)
			local appearAt = rng:NextNumber(first, last)
			local x = rng:NextNumber(-halfWidth, halfWidth)
			local u = rng:NextNumber()
			local phase = rng:NextNumber(0, math.pi * 2)
			if not c then
				continue
			end
			local zFrom, zTo = zoneBounds(plan, c.zone)
			if not zFrom or not zTo then
				continue
			end
			local lo = math.max(zFrom, h.bandFrom + MARGIN)
			local hi = math.min(zTo, h.bandTo - MARGIN)
			if hi - lo < MIN_BAND then
				continue
			end
			n += 1
			local id = EventSpawns.ID_OFFSET + n
			local es: EventSpawn = {
				spawn = {
					id = id,
					creature = c.id,
					zone = c.zone,
					index = 0, -- not in a zone queue
					group = id, -- never shared with SpawnGen groups (no swarm burst)
					slot = slot,
					x = x,
					y = lo + (hi - lo) * u,
					phase = phase,
				},
				eventId = e.id,
				appearAt = appearAt,
				leaveAt = e.t1,
				from = lo,
				to = hi,
			}
			table.insert(out.list, es)
			out.byId[id] = es
		end
	end
	table.sort(out.list, function(a, b)
		if a.appearAt == b.appearAt then
			return a.spawn.id < b.spawn.id
		end
		return a.appearAt < b.appearAt
	end)
	return out
end

-- Server check for a catch report of event spawn `id` at serverElapsed (os.clock() -
-- run.startedAt). The usual catch checks (resist gap, cargo, hull, ...) still apply after.
function EventSpawns.canCatch(plan: Plan, id: number, serverElapsed: number, caught: { [number]: boolean }): Verdict
	local es = plan.byId[id]
	if not es then
		return "unknown"
	end
	if caught[id] then
		return "gone"
	end
	if serverElapsed < es.appearAt - EventSpawns.SLACK_EARLY then
		return "early"
	end
	if serverElapsed > es.leaveAt + EventSpawns.SLACK_LATE then
		return "late"
	end
	return "ok"
end

function EventSpawns.isEventId(id: number): boolean
	return id > EventSpawns.ID_OFFSET
end

return EventSpawns
