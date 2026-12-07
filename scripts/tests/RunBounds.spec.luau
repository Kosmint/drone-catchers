--!strict
-- Unit tests for Shared/RunBounds (run with lune).
-- Run from the repo root:  lune run scripts/tests/RunBounds.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Balance = mock.require(Shared.Config.Balance)
local Upgrades = mock.require(Shared.Config.Upgrades)
local Rarities = mock.require(Shared.Config.Rarities)
local RunBounds = mock.require(Shared.RunBounds)
local Chapters = mock.require(Shared.Config.Chapters)
local StationRules = mock.require(Shared.StationRules)
local F = Balance.flight
local E = Balance.expedition

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local speed = Upgrades.drone.speed
local range = Upgrades.drone.beamRange
local strength = Upgrades.drone.beamStrength
local EDGE_FROM, SUNSET_FROM = 400 + 6, 200 + 6 -- SpawnGen zone plan `from` (zone.from + 6)

-- legit flight: the same integration as FlightController.update, full throttle up,
-- from deploy. The real drone can never be above this curve.
local function simulateClimb(speedMult: number, seconds: number, dt: number): { number }
	local y, vy, t = F.deployAltitude, F.deploySpeed, 0
	local heights = {}
	local steps = math.floor(seconds / dt + 0.5)
	for i = 1, steps do
		t += dt
		local thin = if y > F.thinAirAltitude then F.thinAirAccelMult else 1
		vy += F.accel * speedMult * thin * dt
		vy *= math.exp(-F.drag * dt)
		vy += math.sin(t * F.bobFrequency) * F.bobAmplitude * dt
		local maxV = F.maxSpeed * speedMult
		if vy > maxV then
			vy = maxV
		end
		y += vy * dt
		heights[i] = y
	end
	return heights
end

-- the bound is never below a real full-speed climb (any speed level, any frame rate)
do
	for _, lvl in { 1, 10, speed.maxLevel } do
		local mult = speed.value(lvl)
		for _, dt in { 1 / 240, 1 / 60, 1 / 20 } do
			local heights = simulateClimb(mult, 60, dt)
			for i, y in heights do
				local t = i * dt
				if y > RunBounds.maxReach(t, mult) then
					check(
						false,
						("speed %d dt %.3f: real climb %.1f above bound %.1f at %.2f s"):format(
							lvl,
							dt,
							y,
							RunBounds.maxReach(t, mult),
							t
						)
					)
					break
				end
			end
		end
	end
end

-- a real flight to the bottom of Edge of Space is accepted the moment the beam can reach it
do
	for _, sl in { 1, speed.maxLevel } do
		for _, rl in { 1, range.maxLevel } do
			local mult, r = speed.value(sl), range.value(rl)
			local dt = 1 / 60
			local heights = simulateClimb(mult, 60, dt)
			for i, y in heights do
				if y + r >= EDGE_FROM then
					check(
						RunBounds.canReachZone(EDGE_FROM, i * dt, mult, r),
						("speed %d range %d: legit Edge catch at %.2f s rejected"):format(sl, rl, i * dt)
					)
					break
				end
			end
		end
	end
end

-- the old hole: Edge of Space 1 s after launch is rejected, even at max speed + range
do
	local mult, r = speed.value(speed.maxLevel), range.value(range.maxLevel)
	check(not RunBounds.canReachZone(EDGE_FROM, 1, mult, r), "Edge catch 1 s after launch rejected (max stats)")
	check(
		not RunBounds.canReachZone(EDGE_FROM, 3, speed.value(1), range.value(1)),
		"Edge catch 3 s after launch rejected (base stats)"
	)
	check(not RunBounds.canReachZone(EDGE_FROM, 0, mult, r), "Edge catch at t=0 rejected")
	-- Low Sky and Sunset Heights start inside deploy reach
	check(RunBounds.canReachZone(6, 1, speed.value(1), range.value(1)), "Low Sky reachable at once")
	check(RunBounds.canReachZone(SUNSET_FROM, 1, speed.value(1), range.value(1)), "Sunset Heights reachable after 1 s")
	-- long after launch everything is reachable
	check(RunBounds.canReachZone(EDGE_FROM, 30, speed.value(1), range.value(1)), "Edge reachable after 30 s")
	-- negative time (clock oddities) behaves like 0
	check(RunBounds.maxReach(-5, 1) == RunBounds.maxReach(0, 1), "negative elapsed = 0")
end

-- peak altitude: capped by reach and by the rocket limit, never negative
do
	local mult = speed.value(1)
	check(RunBounds.clampPeak(600, 1, mult, 600) == RunBounds.maxReach(1, mult), "faked peak 1 s in -> reach cap")
	check(RunBounds.clampPeak(600, 60, mult, 450) == 450, "peak capped by rocket limit")
	check(RunBounds.clampPeak(300, 60, mult, 600) == 300, "legit peak kept")
	check(RunBounds.clampPeak(-10, 60, mult, 600) == 0, "negative peak -> 0")
	-- a real climb's peak is never cut
	local dt = 1 / 60
	local heights = simulateClimb(mult, 20, dt)
	for i, y in heights do
		local peak = math.min(y, 600)
		if RunBounds.clampPeak(peak, i * dt, mult, 600) < peak then
			check(false, ("legit peak %.1f cut at %.2f s"):format(peak, i * dt))
			break
		end
	end
end

-- catch gap: the fastest legit pull (max beam strength) is never rejected
do
	local maxStrength = strength.value(strength.maxLevel)
	for _, rarity in Rarities.list or {} do
		local pull = rarity.resist / maxStrength
		local gap = RunBounds.minCatchGap(rarity.resist, maxStrength)
		check(gap <= math.max(E.minCatchGap, pull), ("%s: gap %.3f above legit pull %.3f"):format(rarity.id, gap, pull))
		check(
			gap >= pull * 0.8 or gap == E.minCatchGap,
			("%s: gap %.3f too loose vs pull %.3f"):format(rarity.id, gap, pull)
		)
	end
	check(E.resistGapFactor >= 0.8 and E.resistGapFactor < 1, "resistGapFactor in [0.8, 1)")
	-- a script pulling twice as fast is rejected (Rare at base strength: pull 2 s)
	check(1.0 < RunBounds.minCatchGap(2, 1), "Rare in half the pull time rejected")
	check(RunBounds.minCatchGap(0.01, 3) == E.minCatchGap, "floor at minCatchGap")
end

-- evidence ceiling (#278): the reported peak is capped by the highest zone with an accepted
-- catch or hazard hit; evidence in one zone never reaches the next zone's km
do
	local zones = Chapters.get(1).zones
	local function km(y: number): number
		return math.floor(Chapters.toKm(1, y) * 10) / 10 -- same rounding as ExpeditionService.finalize
	end
	local low, sunset, edge = zones[1], zones[2], zones[3]
	-- no evidence: Low Sky only
	local none = RunBounds.evidenceCeiling(zones, nil)
	check(none < low.to and none > low.to - 5, ("no evidence ceiling %.1f just under Low Sky top"):format(none))
	check(km(none) < sunset.kmFrom, "no evidence stays below Sunset Heights km")
	-- evidence in each zone caps the peak just below that zone's top
	check(RunBounds.evidenceCeiling(zones, low.from + 50) == none, "Low Sky evidence = Low Sky ceiling")
	local sun = RunBounds.evidenceCeiling(zones, sunset.from + 6)
	check(sun < sunset.to and sun > sunset.to - 5, "Sunset evidence: ceiling just under Sunset top")
	check(
		km(sun) < StationRules.edgeOfSpaceKm,
		("Sunset evidence must not unlock Edge of Space (%.1f km)"):format(km(sun))
	)
	check(km(sun) >= sunset.kmTo - 0.5, "Sunset evidence still records almost the full zone")
	-- the last zone has no next zone: its full top counts
	local top = RunBounds.evidenceCeiling(zones, edge.from + 10)
	check(top == edge.to, "Edge of Space evidence: full top")
	check(km(top) >= StationRules.edgeOfSpaceKm, "Edge of Space evidence unlocks the late stations")
	check(RunBounds.evidenceCeiling(zones, edge.to + 100) == edge.to, "evidence above the last zone = last top")
	-- a zone boundary belongs to the upper zone (same as Chapters.zoneAt)
	check(RunBounds.evidenceCeiling(zones, sunset.from) == sun, "boundary y counts as the upper zone")
	check(RunBounds.evidenceCeiling({}, 300) == 0, "no zones: 0")
	-- combined with clampPeak (finalize): a client claiming the rocket max without evidence
	local claimed = math.min(RunBounds.clampPeak(edge.to, 1e4, 3, edge.to), RunBounds.evidenceCeiling(zones, nil))
	check(km(claimed) < sunset.kmFrom, "max-altitude claim without evidence stays in Low Sky")
end

-- eventFlownThrough (#463 hazardSurvived): flight window overlap + a zone the drone reached
do
	local zones = Chapters.get(1).zones
	local low, sunset, edge = zones[1], zones[2], zones[3]
	local function occ(id: string, zone: string, startsAt: number, endsAt: number): any
		return { id = id, chapter = 1, zone = zone, startsAt = startsAt, endsAt = endsAt, window = 0 }
	end
	local ev = occ("Thunderstorm", sunset.id, 1000, 1300)
	local lowEv = occ("StarShower", low.id, 1000, 1300)
	local midSunset = (sunset.from + sunset.to) / 2
	check(
		RunBounds.eventFlownThrough({ ev }, zones, 1100, 1200, midSunset) == "Thunderstorm",
		"event on during the flight, drone reached its zone"
	)
	check(
		RunBounds.eventFlownThrough({ ev }, zones, 1100, 1200, sunset.from) == "Thunderstorm",
		"evidence at the zone bottom counts"
	)
	check(RunBounds.eventFlownThrough({ ev }, zones, 1100, 1200, low.to - 1) == nil, "zone never reached: nothing")
	check(RunBounds.eventFlownThrough({ ev }, zones, 1100, 1200, nil) == nil, "no evidence: only the bottom zone")
	check(RunBounds.eventFlownThrough({ lowEv }, zones, 1100, 1200, nil) == "StarShower", "no evidence: bottom zone ok")
	check(
		RunBounds.eventFlownThrough({ ev }, zones, 1100, 1050, edge.from) == nil,
		"recalled during the ascent (end before deploy): nothing"
	)
	check(RunBounds.eventFlownThrough({ ev }, zones, 1100, 1100, edge.from) == nil, "zero-length flight: nothing")
	check(RunBounds.eventFlownThrough({ ev }, zones, 1300, 1400, edge.from) == nil, "event over before the deploy")
	check(RunBounds.eventFlownThrough({ ev }, zones, 800, 1000, edge.from) == nil, "event starts after the run ends")
	check(RunBounds.eventFlownThrough({ ev }, zones, 900, 1001, edge.from) == "Thunderstorm", "one second overlap")
	local ghost = occ("X", "NoSuchZone", 0, 1e10)
	check(RunBounds.eventFlownThrough({ ghost }, zones, 1100, 1200, 1e6) == nil, "unknown zone never counts")
	check(
		RunBounds.eventFlownThrough({ ghost, lowEv, ev }, zones, 1100, 1200, midSunset) == "StarShower",
		"first matching occurrence wins"
	)
	check(RunBounds.eventFlownThrough({}, zones, 1100, 1200, midSunset) == nil, "no events: nothing")
	check(RunBounds.eventFlownThrough({ ev }, {}, 1100, 1200, midSunset) == nil, "no zones: nothing")
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("RunBounds: all tests passed")
