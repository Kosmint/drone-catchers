--!strict
-- Unit tests for Shared/EventSpawns (Conditional meteor riders, #142).
-- Run from the repo root:  lune run scripts/tests/EventSpawns.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Creatures = mock.require(Shared.Config.Creatures)
local Hazards = mock.require(Shared.Config.Hazards)
local SpawnGen = mock.require(Shared.SpawnGen)
local HazardSchedule = mock.require(Shared.HazardSchedule)
local EventSpawns = mock.require(Shared.EventSpawns)

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function buildFor(seed: number, maxAlt: number)
	local plan = SpawnGen.build(seed, 1, maxAlt)
	local events = HazardSchedule.build(seed, maxAlt)
	return plan, events, EventSpawns.build(plan, events)
end

local FIELDS = { "id", "creature", "zone", "index", "group", "slot", "x", "y", "phase" }
local function samePlan(a: any, b: any): boolean
	if #a.list ~= #b.list then
		return false
	end
	for i, ea in a.list do
		local eb = b.list[i]
		if ea.eventId ~= eb.eventId or ea.appearAt ~= eb.appearAt or ea.leaveAt ~= eb.leaveAt then
			return false
		end
		if ea.from ~= eb.from or ea.to ~= eb.to then
			return false
		end
		for _, f in FIELDS do
			if ea.spawn[f] ~= eb.spawn[f] then
				return false
			end
		end
	end
	return true
end

-- config: at least one meteor-shower creature, and SpawnGen never spawns it normally
do
	local riders = 0
	for _, c in Creatures.list do
		if c.condition == "MeteorShower" then
			riders += 1
			check(c.behavior == "Conditional", c.id .. ": conditional creature uses the Conditional behaviour")
		end
	end
	check(riders >= 1, "config: a MeteorShower creature exists")
	for _, seed in { 1, 42, 9999, 123456 } do
		local plan = SpawnGen.build(seed, 1, 600)
		for _, s in plan.byId do
			check(Creatures.byId[s.creature].condition == nil, "SpawnGen never spawns a conditional creature")
		end
	end
end

-- determinism
do
	local _, _, a = buildFor(12345, 600)
	local _, _, b = buildFor(12345, 600)
	check(samePlan(a, b), "same seed -> identical event spawns")
	check(#a.list > 0, "a full-height run has meteor riders")
end

-- per-event count, windows, band, ids
local seeds = { 1, 7, 42, 777, 2024, 99999, 314159, 2 ^ 31 - 2 }
local sawAny = false
for _, seed in seeds do
	for _, maxAlt in { 260, 400, 600 } do
		local plan, events, ep = buildFor(seed, maxAlt)
		local perEvent: { [number]: number } = {}
		local showers = 0
		for _, e in events do
			if e.kind == "MeteorShower" then
				showers += 1
			end
		end
		local lastAppear = -math.huge
		local seen: { [number]: boolean } = {}
		for _, es in ep.list do
			sawAny = true
			local s = es.spawn
			local e = events[es.eventId]
			local where = ("seed %d alt %d id %d"):format(seed, maxAlt, s.id)
			check(e ~= nil and e.kind == "MeteorShower", where .. ": belongs to a meteor shower")
			if e then
				check(es.appearAt >= e.t0 + 2 - 1e-9, where .. ": appears >= t0 + 2")
				check(es.appearAt <= e.t1 - 4 + 1e-9, where .. ": appears <= t1 - 4")
				check(es.leaveAt == e.t1, where .. ": leaves at t1")
			end
			local h = Hazards.byId.MeteorShower
			check(s.y >= h.bandFrom and s.y <= math.min(h.bandTo, maxAlt), where .. ": inside the shower band")
			check(s.y >= es.from and s.y <= es.to, where .. ": inside its own band")
			check(es.to <= maxAlt, where .. ": below the rocket limit")
			local zoneOk = false
			for _, zp in plan.zones do
				if zp.zone == s.zone then
					zoneOk = s.y >= zp.from and s.y <= zp.to
				end
			end
			check(zoneOk, where .. ": inside a zone of the plan")
			check(s.id > EventSpawns.ID_OFFSET and s.id <= EventSpawns.MAX_ID, where .. ": id in the event range")
			check(plan.byId[s.id] == nil, where .. ": id doesn't collide with SpawnGen")
			check(not seen[s.id], where .. ": unique id")
			seen[s.id] = true
			check(ep.byId[s.id] == es, where .. ": byId lookup")
			check(es.appearAt >= lastAppear, where .. ": list sorted by appearAt")
			lastAppear = es.appearAt
			check(Creatures.byId[s.creature].condition == "MeteorShower", where .. ": a MeteorShower creature")
			perEvent[es.eventId] = (perEvent[es.eventId] or 0) + 1
		end
		for eventId, count in perEvent do
			check(count >= 2 and count <= 4, ("seed %d event %d: 2-4 riders (got %d)"):format(seed, eventId, count))
		end
		-- every shower that reaches a populated rider zone gets riders
		if maxAlt >= 400 then
			for _, e in events do
				if e.kind == "MeteorShower" then
					check(perEvent[e.id] ~= nil, ("seed %d event %d: shower has riders"):format(seed, e.id))
				end
			end
		end
		-- SpawnGen ids stay below the event range
		for id in plan.byId do
			check(id <= EventSpawns.ID_OFFSET, "SpawnGen id below ID_OFFSET")
		end
		check(showers == 0 or #ep.list > 0 or maxAlt < 400, ("seed %d alt %d: riders exist"):format(seed, maxAlt))
	end
end
check(sawAny, "some run has riders")

-- no showers -> no riders (rocket below the shower band)
do
	local _, events, ep = buildFor(42, 190)
	for _, e in events do
		check(e.kind ~= "MeteorShower", "no shower below its band")
	end
	check(#ep.list == 0, "no riders without a shower")
end

-- server verdicts
do
	local _, _, ep = buildFor(12345, 600)
	local es = ep.list[1]
	local id = es.spawn.id
	local caught: { [number]: boolean } = {}
	local mid = (es.appearAt + es.leaveAt) / 2
	check(EventSpawns.canCatch(ep, id, mid, caught) == "ok", "inside the window -> ok")
	check(EventSpawns.canCatch(ep, id, es.appearAt - 0.2, caught) == "ok", "small early slack -> ok")
	check(EventSpawns.canCatch(ep, id, es.appearAt - 5, caught) == "early", "before it appears -> early")
	check(EventSpawns.canCatch(ep, id, es.leaveAt + 1, caught) == "ok", "late slack -> ok")
	check(EventSpawns.canCatch(ep, id, es.leaveAt + 2, caught) == "late", "past the late slack -> late")
	check(EventSpawns.canCatch(ep, id, es.leaveAt + 10, caught) == "late", "after it left -> late")
	check(EventSpawns.canCatch(ep, EventSpawns.MAX_ID, mid, caught) == "unknown", "unknown id -> unknown")
	check(EventSpawns.canCatch(ep, 5, mid, caught) == "unknown", "a SpawnGen id is not an event spawn")
	caught[id] = true
	check(EventSpawns.canCatch(ep, id, mid, caught) == "gone", "double catch -> gone")
	check(EventSpawns.isEventId(id), "isEventId(event id)")
	check(not EventSpawns.isEventId(5), "not isEventId(SpawnGen id)")
end

if failures > 0 then
	print(("EventSpawns.spec: %d failure(s)"):format(failures))
	process.exit(1)
end
print("EventSpawns.spec: all passed")
