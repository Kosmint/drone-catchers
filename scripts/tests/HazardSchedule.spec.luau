--!strict
-- Unit tests for Shared/HazardSchedule + Shared/HazardRules (Stage 3 contract #58).
-- Run from the repo root:  lune run scripts/tests/HazardSchedule.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Hazards = mock.require(Shared.Config.Hazards)
local HazardSchedule = mock.require(Shared.HazardSchedule)
local HazardRules = mock.require(Shared.HazardRules)

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function same(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		local x, y = a[i], b[i]
		if x.kind ~= y.kind or x.t0 ~= y.t0 or x.t1 ~= y.t1 or x.x ~= y.x or x.y ~= y.y or x.id ~= y.id then
			return false
		end
	end
	return true
end

-- determinism: client and server build the same schedule from the same seed
do
	local a = HazardSchedule.build(4242, 600)
	local b = HazardSchedule.build(4242, 600)
	check(#a > 0, "a full-height run has hazards")
	check(same(a, b), "same seed -> identical schedule")
	check(not same(a, HazardSchedule.build(4243, 600)), "different seed -> different schedule")
end

-- shape: sorted by t0, ids = positions, windows valid, inside the horizon, inside the band
do
	for seed = 1, 60 do
		local events = HazardSchedule.build(seed, 600)
		local lastT0 = -math.huge
		for i, e in events do
			local h = Hazards.byId[e.kind]
			check(e.id == i, ("seed %d: id %d at index %d"):format(seed, e.id, i))
			check(e.t0 >= lastT0, ("seed %d: sorted by t0"):format(seed))
			lastT0 = e.t0
			check(e.t1 >= e.t0 and e.warnAt <= e.t0, ("seed %d event %d: window order"):format(seed, i))
			check(math.abs((e.t0 - e.warnAt) - h.telegraph) < 1e-9, ("seed %d event %d: telegraph"):format(seed, i))
			check(e.t0 >= (h.firstAfter or 0), ("seed %d event %d: not before firstAfter"):format(seed, i))
			check(e.warnAt < Hazards.horizon, ("seed %d event %d: inside horizon"):format(seed, i))
			check(e.y >= h.bandFrom and e.y <= h.bandTo, ("seed %d event %d: inside its band"):format(seed, i))
			check(not h.continuous, ("seed %d: continuous hazards are not scheduled"):format(seed))
		end
	end
end

-- gate decision: lightning only in the upper half of Sunset Heights, with a 1.5 s warning
do
	local h = Hazards.byId.Lightning
	check(h.bandFrom == 300 and h.bandTo == 400, "lightning band = upper Sunset Heights (300-400)")
	check(h.telegraph >= 1.5, "lightning telegraph >= 1.5 s (design)")
end

-- the rocket limit cuts bands: a Low-Sky-only rocket gets no lightning or meteors
do
	local events = HazardSchedule.build(77, 190)
	for _, e in events do
		check(e.kind == "WindGust", "maxAltitude 190: only Low Sky hazards, got " .. e.kind)
		check(e.y <= 190, "maxAltitude 190: events below the limit")
	end
end

-- activeAt / rewardsAt
do
	local events = HazardSchedule.build(9, 600)
	local lightning
	for _, e in events do
		if e.kind == "Lightning" then
			lightning = e
			break
		end
	end
	check(lightning ~= nil, "seed 9 has a lightning strike")
	if lightning then
		local mid = (lightning.t0 + lightning.t1) / 2
		local found = false
		for _, e in HazardSchedule.activeAt(events, mid) do
			if e.id == lightning.id then
				found = true
			end
		end
		check(found, "activeAt finds the strike inside its window")
		check(#HazardSchedule.activeAt(events, lightning.t1 + 50, "Lightning") <= 1, "activeAt filters by kind")
		local rewards = HazardSchedule.rewardsAt(events, mid)
		check((rewards.Electric or 1) >= 5, "rewardsAt: Electric x5 during lightning")
	end
end

-- HazardRules.canHit: server validation of a reported hit
do
	local events = HazardSchedule.build(9, 600)
	local strike, gust, shower
	for _, e in events do
		if e.kind == "Lightning" and not strike then
			strike = e
		elseif e.kind == "WindGust" and not gust then
			gust = e
		elseif e.kind == "MeteorShower" and not shower then
			shower = e
		end
	end
	assert(strike and gust and shower, "seed 9 needs all three kinds")
	local hits = {}
	check(HazardRules.canHit(events, 99999, strike.t0, hits) == "unknown", "unknown id")
	check(HazardRules.canHit(events, gust.id, gust.t0, hits) == "harmless", "wind deals no damage")
	check(HazardRules.canHit(events, strike.id, strike.t0 - 2, hits) == "early", "too early")
	check(HazardRules.canHit(events, strike.id, strike.t1 + 10, hits) == "late", "too late")
	check(HazardRules.canHit(events, strike.id, strike.t0 + 0.1, hits) == "ok", "inside the window")
	check(
		HazardRules.canHit(events, strike.id, strike.t1 + Hazards.hitSlackLate - 0.1, hits) == "ok",
		"late report inside the latency slack"
	)
	HazardRules.record(hits, strike.id, strike.t0 + 0.1)
	check(HazardRules.canHit(events, strike.id, strike.t0 + 0.2, hits) == "spent", "a strike hits once")
	-- a meteor shower may hit several times, with a gap
	local t = shower.t0 + 1
	check(HazardRules.canHit(events, shower.id, t, hits) == "ok", "shower hit 1")
	HazardRules.record(hits, shower.id, t)
	check(HazardRules.canHit(events, shower.id, t + 0.5, hits) == "tooSoon", "shower hit gap")
	HazardRules.record(hits, shower.id, t + 2)
	HazardRules.record(hits, shower.id, t + 4)
	check(HazardRules.canHit(events, shower.id, t + 6, hits) == "spent", "shower max 3 hits")
end

-- #339: server and client build the same schedule for a Chapter 2 run. The server passes its
-- Run record (ExpeditionService: launch and rebuildWorld), the client the launch reply
-- (HazardClient.begin); both go through HazardSchedule.forRun, so the chapter can't be
-- dropped on one side only.
do
	local function sameFull(a: { any }, b: { any }): boolean
		if #a ~= #b then
			return false
		end
		for i = 1, #a do
			local x, y = a[i], b[i]
			for _, k in { "id", "kind", "t0", "t1", "warnAt", "x", "y", "dirX", "dirY", "damage" } do
				if x[k] ~= y[k] then
					return false
				end
			end
		end
		return true
	end
	local ch2Kinds = { DebrisField = true, SatelliteSweep = true, Micrometeoroids = true, AsteroidCollision = true }
	for seed = 1, 40 do
		local maxAlt = if seed % 4 == 0 then 350 else 600
		-- server: the Run record (extra fields are ignored)
		local serverRun = {
			id = 7,
			seed = seed,
			chapter = 2,
			maxAltitude = maxAlt,
			stats = { armor = 3 },
			hull = 3,
			hazardHits = {},
		}
		local server = HazardSchedule.forRun(serverRun)
		-- client: the launch reply, after AscentDebris lowered maxAltitude the same way
		local reply = { ok = true, runId = 7, seed = seed, chapter = 2, maxAltitude = maxAlt, stats = { armor = 3 } }
		local client = HazardSchedule.forRun(reply)
		check(#server > 0, ("ch2 seed %d: the run has hazards"):format(seed))
		check(sameFull(server, client), ("ch2 seed %d: server and client schedules are identical"):format(seed))
		check(
			sameFull(server, HazardSchedule.build(seed, maxAlt, 2)),
			("ch2 seed %d: forRun = build(seed, maxAltitude, chapter)"):format(seed)
		)
		-- the old call without a chapter builds Chapter 1: a one-sided change would be caught
		check(
			not sameFull(server, HazardSchedule.build(seed, maxAlt)),
			("ch2 seed %d: a schedule without the chapter differs"):format(seed)
		)
		for _, e in server do
			check(ch2Kinds[e.kind] == true, ("ch2 seed %d: only Chapter 2 kinds, got %s"):format(seed, e.kind))
			check(e.y <= maxAlt, ("ch2 seed %d: below the rocket limit"):format(seed))
		end
	end
	-- a Chapter 1 run through forRun = the old Chapter 1 schedule
	check(
		sameFull(
			HazardSchedule.forRun({ seed = 4242, maxAltitude = 600, chapter = 1 }),
			HazardSchedule.build(4242, 600)
		),
		"ch1 forRun = build without a chapter"
	)
end

-- #339: HazardRules validates Chapter 2 hits the same way (maxHits / hitGap from Config/Hazards)
do
	local events = HazardSchedule.build(9, 600, 2)
	local byKind: { [string]: any } = {}
	for _, e in events do
		if not byKind[e.kind] then
			byKind[e.kind] = e
		end
	end
	for _, kind in { "DebrisField", "SatelliteSweep", "Micrometeoroids", "AsteroidCollision" } do
		local e = byKind[kind]
		check(e ~= nil, "ch2 seed 9 has a " .. kind)
		if e then
			local h = Hazards.byId[kind]
			local hits = {}
			check(HazardRules.canHit(events, e.id, e.t0 - 2, hits) == "early", kind .. ": too early")
			check(HazardRules.canHit(events, e.id, e.t1 + 10, hits) == "late", kind .. ": too late")
			local t = e.t0 + 0.05
			for n = 1, h.maxHits or 1 do
				check(HazardRules.canHit(events, e.id, t, hits) == "ok", ("%s: hit %d accepted"):format(kind, n))
				HazardRules.record(hits, e.id, t)
				if (h.hitGap or 0) > 0 then
					check(HazardRules.canHit(events, e.id, t + h.hitGap / 2, hits) ~= "ok", kind .. ": hit gap")
				end
				t += (h.hitGap or 0) + 0.01
			end
			check(HazardRules.canHit(events, e.id, t, hits) == "spent", kind .. ": no more than maxHits")
		end
	end
	-- the radiation belt is continuous: never in the schedule, so never a hit
	for _, e in events do
		check(e.kind ~= "RadiationBelt", "the radiation belt is not scheduled")
	end
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("HazardSchedule: all tests passed")
