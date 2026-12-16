--!strict
-- Unit tests for Shared/WelcomeSpawns (#856) through SpawnGen.build's `welcome` flag.
-- Run from the repo root:  lune run scripts/tests/WelcomeSpawns.spec.luau
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Balance = mock.require(Shared.Config.Balance)
local Creatures = mock.require(Shared.Config.Creatures)
local EventSpawns = mock.require(Shared.EventSpawns)
local SpawnGen = mock.require(Shared.SpawnGen)
local SpawnWindow = mock.require(Shared.SpawnWindow)
local WelcomeSpawns = mock.require(Shared.WelcomeSpawns)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local F = Balance.flight
local N = #WelcomeSpawns.SLOTS
local BEAM = 23 -- Scout Drone beam range (studs)
local HALF_H = F.viewHeight / 2
local HALF_W = HALF_H * 4 / 3 -- the narrowest screen (4:3 tablet)
local FIELDS =
	{ "id", "creature", "zone", "index", "group", "slot", "x", "y", "phase", "pack", "packKind", "role", "drift" }

-- same zones and spawns; `skip` = welcome entries in front of b's first zone queue
local function samePlan(a: any, b: any, skip: number): boolean
	if a.seed ~= b.seed or #a.zones ~= #b.zones then
		return false
	end
	for zi, za in a.zones do
		local zb = b.zones[zi]
		local off = if zi == 1 then skip else 0
		if za.zone ~= zb.zone or za.from ~= zb.from or za.to ~= zb.to or za.active + off ~= zb.active then
			return false
		end
		if #za.queue + off ~= #zb.queue then
			return false
		end
		for i, sa in za.queue do
			local sb = zb.queue[i + off]
			for _, f in FIELDS do
				local want = if f == "index" then sa.index + off else sa[f]
				if want ~= sb[f] then
					return false
				end
			end
		end
	end
	return true
end

do -- the beam range used here is really the starting drone's
	local fresh = mock.require(Shared.Stats).drone({})
	check(fresh.beamRange == BEAM, `the starting drone's beam range is {fresh.beamRange}, not {BEAM}`)
end

-- flag off = the plan as it always was (only `true` turns it on)
for seed = 1, 60 do
	local base = SpawnGen.build(seed * 31, 1, 260, nil, 1, nil, 1.3)
	for _, off in { false, 1, "true", {} } :: { any } do
		check(
			samePlan(base, SpawnGen.build(seed * 31, 1, 260, nil, 1, nil, 1.3, off), 0),
			`seed {seed}: welcome {tostring(off)} = unchanged plan`
		)
	end
end

-- flag on: the same plan plus the welcome creatures in front of the deploy zone's queue
for seed = 1, 300 do
	for _, alt in { 208, 260, 600 } do
		local base = SpawnGen.build(seed * 97, 1, alt, nil, 1, nil, 1.3)
		local p = SpawnGen.build(seed * 97, 1, alt, nil, 1, nil, 1.3, true)
		check(samePlan(base, p, N), `seed {seed} alt {alt}: the rest of the plan is unchanged`)
		check(
			samePlan(p, SpawnGen.build(seed * 97, 1, alt, nil, 1, nil, 1.3, true), 0),
			`seed {seed} alt {alt}: same on both sides`
		)
		local zp = p.zones[1]
		check(SpawnWindow.initial(zp.queue, zp.active) > N, "all of them are out at deploy")
		local ids, groups = {}, {}
		for _, z in p.zones do
			for i, s in z.queue do
				check(s.index == i, "index = queue position")
				check(not ids[s.id] and p.byId[s.id] == s, "unique id, in byId")
				check(s.id < EventSpawns.ID_OFFSET, "id below the event ids")
				ids[s.id] = true
				if s.drift then
					check(not groups[s.group], "every welcome creature is its own group")
				end
				groups[s.group] = true
			end
		end
		local kinds = {}
		for i = 1, N do
			local s = zp.queue[i]
			local c = Creatures.byId[s.creature]
			kinds[c.id] = true
			check(c.rarity == "Common" and c.condition == nil and c.zone == zp.zone, "a Common of the zone")
			check(c.behavior == "Drifter" or c.behavior == "Caller", "a calm one")
			check(s.y >= zp.from and s.y <= zp.to, "inside the zone band")
			local above = s.y - WelcomeSpawns.hoverY()
			check(above < 6 and above > -9, "clear of the tutorial card (above the drone on PC, below on phone)")
			check(s.drift * s.x < 0 and math.abs(s.drift) <= WelcomeSpawns.MAX_DRIFT, "drifts toward the drone")
		end
		check(kinds.CloudPuff and kinds.ChimeLark, "more than one kind")
	end
end

-- The goal (#856): nobody steers -> something on screen within 5 s and in beam range within 10 s.
-- Same motion as FlightController (coast) and CreatureSimClient (Drifter / Caller wander).
do
	local worstView, worstBeam, worstTwo, missing = 0, 0, 0, 0
	for seed = 1, 2000 do
		local p = SpawnGen.build(seed * 7919 + 13, 1, 260, nil, 1, nil, 1.3, true)
		local list = {}
		for i = 1, N do
			local s = p.zones[1].queue[i]
			table.insert(list, { x = s.x, y = s.y, ph = s.phase, vx = s.drift, near = false })
		end
		local y, vy = F.deployAltitude, F.deploySpeed
		local tView: number?, tBeam: number?, tTwo: number? = nil, nil, nil
		local dt = 1 / 30
		for step = 1, 300 do
			local t = step * dt
			vy *= math.exp(-F.drag * dt)
			y += vy * dt
			local near = 0
			for _, l in list do
				l.ph += dt
				l.x += (l.vx + math.cos(l.ph * 0.7) * 2.2) * dt
				l.y += math.sin(l.ph * 1.1) * 1.8 * dt
				local dx, dy = math.abs(l.x), math.abs(l.y - y)
				if not tView and dx < HALF_W and dy < HALF_H then
					tView = t
				end
				l.near = l.near or dx * dx + dy * dy <= BEAM * BEAM
				near += if l.near then 1 else 0
			end
			if not tBeam and near >= 1 then
				tBeam = t
			end
			if not tTwo and near >= 2 then
				tTwo = t
			end
		end
		if not tView or not tBeam or not tTwo then
			missing += 1
		else
			worstView = math.max(worstView, tView)
			worstBeam = math.max(worstBeam, tBeam)
			worstTwo = math.max(worstTwo, tTwo)
		end
	end
	print(
		("worst of 2000: on screen %.2f s, in beam range %.2f s, two of them %.2f s"):format(
			worstView,
			worstBeam,
			worstTwo
		)
	)
	check(missing == 0, `every flight has two creatures in beam range within 10 s ({missing} without)`)
	check(worstView <= 5, "on screen within 5 s")
	check(worstBeam <= 10, "in beam range within 10 s")
end

-- a deploy zone without a calm Common (Chapter 2's Low Orbit today) keeps its plan
do
	local base = SpawnGen.build(4242, 2, 600)
	local p = SpawnGen.build(4242, 2, 600, nil, nil, nil, nil, true)
	local calm = false
	for _, c in Creatures.byZone[base.zones[1].zone] do
		calm = calm or (c.rarity == "Common" and (c.behavior == "Drifter" or c.behavior == "Caller"))
	end
	check(samePlan(base, p, if calm then N else 0), "Chapter 2: nothing else changes")
	check(#SpawnGen.build(1, 1, 0, nil, nil, nil, nil, true).zones == 0, "no reachable zone: no creatures, no error")
end

-- ids are fixed: the same for any max altitude, below the event ids, no collisions (#870)
do
	local ok, same, below, fresh = true, true, true, true
	for seed = 1, 50 do
		local sd = seed * 7919 + 13
		local a = SpawnGen.build(sd, 1, 260, nil, 1, nil, 1.3, true)
		local b = SpawnGen.build(sd, 1, 286, nil, 1, nil, 1.3, true)
		for i = 1, N do
			local sa, sb = a.zones[1].queue[i], b.zones[1].queue[i]
			if sa.id ~= WelcomeSpawns.ID_BASE + i then
				ok = false
			end
			for _, f in { "id", "creature", "x", "y" } do
				if (sa :: any)[f] ~= (sb :: any)[f] then
					same = false
				end
			end
			below = below and sa.id < EventSpawns.ID_OFFSET
		end
		local seen = {}
		for _, z in b.zones do
			for _, s in z.queue do
				if seen[s.id] then
					fresh = false
				end
				seen[s.id] = true
			end
		end
		local n = 0
		for _ in b.byId do
			n += 1
		end
		fresh = fresh
			and n
				== #(function()
					local t = {}
					for _ in seen do
						table.insert(t, 1)
					end
					return t
				end)()
	end
	check(ok, "welcome ids are ID_BASE + i")
	check(same, "ids, creatures, x and y are the same for max altitude 260 and 286")
	check(below, "welcome ids are below EventSpawns.ID_OFFSET")
	check(fresh, "welcome ids don't collide with other ids of the plan")
end

print(`WelcomeSpawns: {passed} passed, {failures} failed`)
process.exit(if failures == 0 then 0 else 1)
