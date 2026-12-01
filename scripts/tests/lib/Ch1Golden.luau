--!strict
-- Chapter 1 golden digest (#336). `record(mock)` turns the Chapter 1 answers of the rule modules
-- into plain strings: Market boards, the sky event timetable, rare hints, spawn plans and hazard
-- schedules. The fixture `scripts/tests/fixtures/ch1-golden.json` was recorded with this on
-- origin/main before Chapter 2 content existed; ChapterGate.spec compares the current code to it.
-- Re-record (only when a Chapter 1 change is intended), from a checkout of the base commit:
--   lune run scripts/tests/fixtures/RecordCh1Golden.luau

local Ch1Golden = {}

Ch1Golden.t0 = 1764460800 + 86400 * 3 -- fixed time, a few days after the schedule epoch
Ch1Golden.seeds = { 104729, 1299709, 15485863 }
Ch1Golden.maxAltitudes = { 150, 380, 600 }

local function num(v: any): string
	if type(v) ~= "number" then
		return tostring(v)
	end
	return ("%.3f"):format(v)
end

function Ch1Golden.record(mock: any): { [string]: any }
	local S = mock.Shared
	local EconomyRules = mock.require(S.EconomyRules)
	local SkyEventSchedule = mock.require(S.SkyEventSchedule)
	local ObservatoryRules = mock.require(S.ObservatoryRules)
	local SpawnGen = mock.require(S.SpawnGen)
	local HazardSchedule = mock.require(S.HazardSchedule)

	local out: { [string]: any } = {}

	-- Market demand board: 20 fixed slots
	local market = {}
	local slot0 = EconomyRules.slotAt(Ch1Golden.t0)
	for i = 0, 19 do
		local parts = {}
		for _, e in EconomyRules.demandBoard(slot0 + i * 7) do
			table.insert(parts, ("%s:%s:%s"):format(e.kind, e.key, num(e.bonus)))
		end
		table.insert(market, table.concat(parts, ","))
	end
	out.market = market

	-- Sky event timetable: 50 windows of Chapter 1 (nil windows recorded as "-")
	local schedule = {}
	local w0 = SkyEventSchedule.windowOf(Ch1Golden.t0)
	for w = w0, w0 + 49 do
		local o = SkyEventSchedule.eventIn(1, w)
		table.insert(schedule, if o then ("%s:%s:%d"):format(o.id, o.zone, o.startsAt) else "-")
	end
	out.schedule = schedule

	-- Observatory rare hint at a few times
	local hints = {}
	for i = 0, 11 do
		local h = ObservatoryRules.rareHint(1, Ch1Golden.t0 + i * 1777)
		table.insert(
			hints,
			if h then ("%s:%s:%d:%s"):format(h.creatureId, h.eventId, h.startsAt, tostring(h.active)) else "-"
		)
	end
	out.rareHint = hints

	-- Spawn plans and hazard schedules: 3 seeds x 3 max altitudes
	local spawns = {}
	local hazards = {}
	for _, seed in Ch1Golden.seeds do
		for _, maxAlt in Ch1Golden.maxAltitudes do
			local key = ("%d@%d"):format(seed, maxAlt)
			local plan = SpawnGen.build(seed, 1, maxAlt)
			local rows = {}
			for _, z in plan.zones do
				table.insert(
					rows,
					("zone %s %s-%s active %d n %d"):format(z.zone, num(z.from), num(z.to), z.active, #z.queue)
				)
				for _, s in z.queue do
					table.insert(
						rows,
						("%d %s %d g%d s%d %s %s %s %s %s"):format(
							s.id,
							s.creature,
							s.index,
							s.group,
							s.slot,
							num(s.x),
							num(s.y),
							num(s.phase),
							tostring(s.packKind),
							tostring(s.role)
						)
					)
				end
			end
			spawns[key] = rows
			local hrows = {}
			for _, e in HazardSchedule.build(seed, maxAlt) do
				table.insert(
					hrows,
					("%d %s %s %s %s %s %s %s %s %s"):format(
						e.id,
						e.kind,
						num(e.t0),
						num(e.t1),
						num(e.warnAt),
						num(e.x),
						num(e.y),
						num(e.dirX),
						num(e.dirY),
						num(e.damage)
					)
				)
			end
			hazards[key] = hrows
		end
	end
	out.spawns = spawns
	out.hazards = hazards
	return out
end

return Ch1Golden
