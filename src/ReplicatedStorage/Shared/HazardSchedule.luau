--!strict
-- HazardSchedule: when and where every timed hazard of a run happens (pure, no Roblox
-- services). Built from the run seed on the client AND the server (like SpawnGen),
-- so the server can validate HazardHit reports without trusting the client.
-- Times are seconds since the server accepted RequestLaunch (the client counts
-- from the launch reply, so its clock runs a little behind; HazardRules has slack).
-- Unit tests: scripts/tests/HazardSchedule.spec.luau.
local Balance = require(script.Parent.Config.Balance)
local Hazards = require(script.Parent.Config.Hazards)

export type Event = {
	id: number, -- unique per run, in time order
	kind: string, -- Hazards.byId key
	t0: number, -- dangerous moment starts (after the telegraph)
	t1: number, -- dangerous moment ends
	warnAt: number, -- telegraph starts (t0 - telegraph)
	x: number, -- flight-space x (studs from the centre line)
	y: number, -- flight-space altitude (studs)
	dirX: number, -- unit direction (wind push, meteor travel); 0,0 when unused
	dirY: number,
	damage: number,
}

local HazardSchedule = {}

-- One salt per hazard kind keeps kinds independent: adding a hazard later doesn't
-- move the events of the others.
local function saltFor(kind: string): number
	local h = 0
	for i = 1, #kind do
		h = (h * 31 + string.byte(kind, i)) % 1000003
	end
	return h
end

-- All timed events of a run, sorted by t0. maxAltitude cuts bands above the rocket limit.
-- `chapter` = the run's chapter (nil = 1): only that chapter's hazards are scheduled, because
-- every chapter's flight column uses the same altitudes (Config/Hazards `chapter`).
function HazardSchedule.build(seed: number, maxAltitude: number, chapter: number?): { Event }
	local events: { Event } = {}
	local halfWidth = Balance.flight.halfWidth
	local runChapter = if type(chapter) == "number" and chapter == chapter then math.floor(chapter) else 1
	for _, h in Hazards.inChapter(runChapter) do
		local every = h.every
		if h.continuous or not every or h.bandFrom >= maxAltitude then
			continue
		end
		local top = math.min(h.bandTo, maxAltitude)
		local rng = Random.new(seed + saltFor(h.id))
		local t = (h.firstAfter or 0) + rng:NextNumber(0, every.max - every.min)
		while t < Hazards.horizon do
			local warnAt = t
			local t0 = warnAt + h.telegraph
			local angle = rng:NextNumber(0, 2 * math.pi)
			table.insert(events, {
				id = 0,
				kind = h.id,
				t0 = t0,
				t1 = t0 + h.duration,
				warnAt = warnAt,
				x = rng:NextNumber(-halfWidth, halfWidth),
				y = rng:NextNumber(h.bandFrom, top),
				dirX = math.cos(angle),
				dirY = math.sin(angle),
				damage = h.damage,
			})
			t = t0 + h.duration + rng:NextNumber(every.min, every.max)
		end
	end
	table.sort(events, function(a, b)
		if a.t0 == b.t0 then
			return a.kind < b.kind
		end
		return a.t0 < b.t0
	end)
	for i, e in events do
		e.id = i
	end
	return events
end

-- The one way both sides build a run's schedule (#339): the server from its Run record
-- (ExpeditionService) and the client from the launch reply (HazardClient.begin). Taking the
-- whole run keeps the chapter from being dropped on one side only, which would split the two
-- schedules and break HazardHit validation (scripts/tests/HazardSchedule.spec.luau).
export type RunInfo = { seed: number, maxAltitude: number, chapter: number }

function HazardSchedule.forRun(run: RunInfo): { Event }
	return HazardSchedule.build(run.seed, run.maxAltitude, run.chapter)
end

-- Events whose dangerous window [t0, t1] contains time t (optionally one kind only).
function HazardSchedule.activeAt(events: { Event }, t: number, kind: string?): { Event }
	local out: { Event } = {}
	for _, e in events do
		if e.t0 > t then
			break
		end
		if t <= e.t1 and (kind == nil or e.kind == kind) then
			table.insert(out, e)
		end
	end
	return out
end

-- Modifier chance multipliers from the hazards active at time t (server side, used by
-- the hazard-reward work in Stage 3). Multipliers of overlapping hazards multiply.
function HazardSchedule.rewardsAt(events: { Event }, t: number): { [string]: number }
	local out: { [string]: number } = {}
	for _, e in HazardSchedule.activeAt(events, t) do
		local rewards = Hazards.byId[e.kind].rewards
		if rewards then
			for modifier, mult in rewards do
				out[modifier] = (out[modifier] or 1) * mult
			end
		end
	end
	return out
end

return HazardSchedule
