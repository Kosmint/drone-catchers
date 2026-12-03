--!strict
-- Unit tests for Config/Packs + Shared/PackRules (Stage 8).
-- Run from the repo root:  lune run scripts/tests/PackRules.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Packs = mock.require(Shared.Config.Packs)
local Creatures = mock.require(Shared.Config.Creatures)
local Chapters = mock.require(Shared.Config.Chapters)
local Rarities = mock.require(Shared.Config.Rarities)
local PackRules = mock.require(Shared.PackRules)
-- small deterministic rng with the Random API the rules use (NextNumber, NextInteger)
local FakeRandom = {}
function FakeRandom.new(seed: number): any
	local st = bit32.bxor(math.floor(seed) % 0x100000000, 0x9E3779B9)
	local function nextU32(): number
		st = bit32.bxor(st, bit32.lshift(st, 13))
		st = bit32.bxor(st, bit32.rshift(st, 17))
		st = bit32.bxor(st, bit32.lshift(st, 5))
		return st
	end
	for _ = 1, 4 do
		nextU32()
	end
	return {
		NextNumber = function(_self: any): number
			return nextU32() / 0x100000000
		end,
		NextInteger = function(_self: any, lo: number, hi: number): number
			return lo + math.floor(nextU32() / 0x100000000 * (hi - lo + 1))
		end,
	}
end

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- config sanity
do
	local zones = {}
	for _, ch in Chapters.list do
		for _, z in ch.zones do
			zones[z.id] = true
		end
	end
	for _, p in Packs.list do
		check(Packs.byId[p.id] == p, p.id .. ": byId")
		check(#p.zones > 0, p.id .. ": has zones")
		for _, z in p.zones do
			check(zones[z] == true, p.id .. ": zone " .. z .. " exists")
			check(Chapters.zoneChapter[z] == p.chapter, p.id .. ": zone " .. z .. " is in its chapter")
		end
		for _, spec in { p.core, p.members } do
			check(spec.count.min >= 1 and spec.count.max >= spec.count.min, p.id .. ": count range")
			for _, r in spec.rarities do
				check(Rarities.byId[r] ~= nil, p.id .. ": rarity " .. r .. " exists")
			end
		end
		for role, m in p.modifierChance do
			check(m >= 1 and m <= 3, p.id .. ": modifierChance " .. role .. " in 1..3")
		end
		check(#p.blurb > 0 and #p.blurb <= 70, p.id .. ": blurb length")
	end
	for zone, z in Packs.perZone do
		check(zones[zone] == true, "perZone " .. zone .. " exists")
		check(z.chance > 0 and z.chance < 0.2 and z.max >= 1, "perZone " .. zone .. " sane")
	end
end

-- every pack can be composed in every zone it lists (Chapter 1 creatures)
do
	for _, p in Packs.list do
		for _, z in p.zones do
			local made = 0
			for seed = 1, 40 do
				local comp = PackRules.compose(FakeRandom.new(seed), p, Creatures.byZone[z] or {})
				if comp then
					made += 1
					check(comp.kind == p.id, p.id .. ": kind recorded")
					check(comp.core.role == p.core.role, p.id .. ": core role")
					local core = Creatures.byId[comp.core.creature]
					check(core ~= nil and core.zone == z, p.id .. ": core from the zone")
					check(
						core ~= nil and table.find(p.core.rarities, core.rarity) ~= nil,
						p.id .. ": core rarity allowed"
					)
					check(core ~= nil and core.condition == nil, p.id .. ": no conditional creature as core")
					check(
						#comp.members >= p.members.count.min and #comp.members <= p.members.count.max,
						p.id .. ": member count"
					)
					for _, m in comp.members do
						local c = Creatures.byId[m.creature]
						check(m.role == p.members.role, p.id .. ": member role")
						check(
							c ~= nil and c.zone == z and table.find(p.members.rarities, c.rarity) ~= nil,
							p.id .. ": member from zone, rarity allowed"
						)
						if p.id == "Symbiotes" then
							check(c ~= nil and core ~= nil and c.rarity == core.rarity, "symbiotes share a rarity")
						end
					end
				end
			end
			check(made > 0, p.id .. " can form in " .. z)
		end
	end
	-- same seed -> same composition
	local p = Packs.byId.GuardedGiant
	local a = PackRules.compose(FakeRandom.new(7), p, Creatures.byZone.EdgeOfSpace)
	local b = PackRules.compose(FakeRandom.new(7), p, Creatures.byZone.EdgeOfSpace)
	local sameMembers = a ~= nil and b ~= nil and #a.members == #b.members
	if sameMembers and a and b then
		for i = 1, #a.members do
			if a.members[i].creature ~= b.members[i].creature or a.members[i].role ~= b.members[i].role then
				sameMembers = false
			end
		end
	end
	check(
		a ~= nil and b ~= nil and a.core.creature == b.core.creature and sameMembers,
		"deterministic (core and every member)"
	)
	-- preference: Heavy (FrostDrifter) is the usual giant in Edge of Space
	local heavy = 0
	for seed = 1, 200 do
		local c = PackRules.compose(FakeRandom.new(seed), p, Creatures.byZone.EdgeOfSpace)
		if c and Creatures.byId[c.core.creature].behavior == "Heavy" then
			heavy += 1
		end
	end
	check(heavy > 100, ("preferred behaviour wins most of the time (%d/200)"):format(heavy))
	-- a zone without the needed rarities gives nil, never an error
	check(PackRules.compose(FakeRandom.new(1), p, {}) == nil, "empty pool -> nil")
	check(
		PackRules.compose(FakeRandom.new(1), p, { { id = "X", rarity = "Common", behavior = "Drifter" } }) == nil,
		"no Rare+ core -> nil"
	)
	check(PackRules.compose(FakeRandom.new(1), p, { "junk", 5 } :: any) == nil, "junk pool -> nil")
end

-- allowedIn / pickKind
do
	for _, z in { "LowSky", "SunsetHeights", "EdgeOfSpace", "LowOrbit", "MoonApproach", "AsteroidBelt" } do
		local allowed = PackRules.allowedIn(z)
		check(#allowed > 0, z .. ": some packs allowed")
		for seed = 1, 20 do
			local k = PackRules.pickKind(FakeRandom.new(seed), z)
			check(k ~= nil and table.find(k.zones, z) ~= nil, z .. ": picked pack allowed here")
		end
	end
	check(
		#PackRules.allowedIn("Nowhere") == 0 and PackRules.pickKind(FakeRandom.new(1), "Nowhere") == nil,
		"unknown zone -> none"
	)
end

-- formations
do
	local params = Packs.byId.GuardedGiant.params
	for i = 1, 6 do
		local x, y = PackRules.orbitOffset(i, 6, 3.2, params)
		check(math.abs(math.sqrt(x * x + y * y) - params.orbitRadius) < 1e-9, "guard on the orbit radius")
	end
	local x1, y1 = PackRules.orbitOffset(1, 4, 0, params)
	local x2, y2 = PackRules.orbitOffset(2, 4, 0, params)
	check(math.abs(x1 * x2 + y1 * y2) < 1e-9, "4 guards are 90 degrees apart")
	local xa, ya = PackRules.orbitOffset(1, 4, 0, params)
	local xb, yb = PackRules.orbitOffset(1, 4, 1, params)
	check(xa ~= xb or ya ~= yb, "guards move over time")
	local nx, ny = PackRules.orbitOffset(1, 0 / 0, 0 / 0, params)
	check(nx == nx and ny == ny, "NaN inputs give a finite position")
	local ix, iy = PackRules.orbitOffset(0 / 0, 4, 1, params)
	check(ix == ix and iy == iy, "NaN index gives a finite position")
	local fp = Packs.byId.HerdLeader.params
	local seen = {}
	for i = 1, 9 do
		local fx, fy = PackRules.followOffset(i, fp)
		check(fx < 0, "followers behind the leader")
		local lx, _ly = PackRules.followOffset(i, fp, -1, 0)
		check(math.abs(lx + fx) < 1e-9 and lx > 0, "leader heading left -> followers trail on its right side (behind)")
		local ux, uy = PackRules.followOffset(i, fp, 0, 1)
		check(uy < 0 and math.abs(ux) <= fp.followDistance + 1e-9, "leader heading up -> followers below")
		local key = fx .. "," .. fy
		check(not seen[key], "followers don't share a slot")
		seen[key] = true
	end
end

-- senses
do
	local ep = Packs.byId.Escort.params
	check(PackRules.scoutSees(0, 0, 1, 0, 10, 0, ep), "drone straight ahead in range is seen")
	local half = ep.visionAngle / 2
	local inA, outA = half - math.rad(1), half + math.rad(1)
	check(
		PackRules.scoutSees(0, 0, 1, 0, math.cos(inA) * 10, math.sin(inA) * 10, ep),
		"just inside the cone edge: seen"
	)
	check(
		not PackRules.scoutSees(0, 0, 1, 0, math.cos(outA) * 10, math.sin(outA) * 10, ep),
		"just outside the cone edge: not seen"
	)
	check(
		not PackRules.scoutSees(0, 0, 1, 0, 5, 0, { visionRange = 0 / 0, visionAngle = 1 }) == false,
		"NaN range falls back to the default range"
	)
	check(not PackRules.scoutSees(0, 0, 1, 0, -10, 0, ep), "drone behind the scout is not seen")
	check(not PackRules.scoutSees(0, 0, 1, 0, 30, 0, ep), "drone out of range is not seen")
	check(not PackRules.scoutSees(0, 0, 1, 0, 5, 10, ep), "drone far off to the side is not seen")
	check(not PackRules.scoutSees(0, 0, 0, 0, 5, 0, ep), "no facing -> sees nothing")
	check(not PackRules.scoutSees(0, 0 / 0, 1, 0, 5, 0, ep), "NaN -> not seen")
	local gp = Packs.byId.GuardedGiant.params
	check(
		PackRules.guardsAggro(5, gp) and not PackRules.guardsAggro(50, gp) and not PackRules.guardsAggro(0 / 0, gp),
		"guards aggro radius"
	)
	local bp = Packs.byId.BaitAmbush.params
	check(
		not PackRules.ambushVisible(2, bp) and PackRules.ambushVisible(3, bp) and not PackRules.ambushVisible(0 / 0, bp),
		"scanner reveals the ambush at its level"
	)
end

-- reactions
do
	local herd = Packs.byId.HerdLeader
	local s0 = PackRules.newState()
	local s1 = PackRules.onCatch(herd, s0, "leader", 1)
	check(s1.phase == "scatter", "catching the leader scatters the herd")
	check(s0.phase == "calm" and s0.caught.leader == nil, "onCatch doesn't change its input")
	check(
		PackRules.onCatch(herd, s0, "follower", 1).phase == "leaderFled",
		"catching a follower first makes the leader flee"
	)
	local escort = Packs.byId.Escort
	check(PackRules.onCatch(escort, s0, "scout", 1).phase == "calm", "catching a scout: no phase change")
	check(PackRules.onCatch(escort, s0, "escorted", 1).phase == "disperse", "escorted caught: scouts disperse")
	check(PackRules.onSpotted(escort, s0).phase == "fled", "a scout spots you: the group flees")
	check(PackRules.onSpotted(herd, s0).phase == "calm", "onSpotted only affects escorts")
	local giant = Packs.byId.GuardedGiant
	check(PackRules.onCatch(giant, s0, "giant", 1).phase == "disperse", "giant caught: guards disperse")
	check(PackRules.onCatch(giant, s0, "guard", 1).phase == "calm", "a guard caught: the others keep guarding")
	local bait = Packs.byId.BaitAmbush
	check(PackRules.onCatch(bait, s0, "bait", 1).phase == "ambush", "taking the bait springs the ambush")
	check(
		PackRules.ambushTriggered(5, bait.params) and not PackRules.ambushTriggered(50, bait.params),
		"getting close to the bait springs it too"
	)
	check(not PackRules.ambushTriggered(0 / 0, bait.params), "NaN distance -> no trigger")
	local sym = Packs.byId.Symbiotes
	local a = PackRules.onCatch(sym, s0, "symbiote", 10)
	check(PackRules.symbioteStatus(a, 11, sym.params) == "waiting", "one symbiote caught: waiting")
	check(
		PackRules.symbioteStatus(a, 10 + sym.params.pairWindow + 0.1, sym.params) == "enraged",
		"too slow: the other is enraged"
	)
	check(
		PackRules.onCatch(sym, a, "symbiote", 10 + sym.params.pairWindow).phase == "paired",
		"exactly at the window edge: paired"
	)
	local both = PackRules.onCatch(sym, a, "symbiote", 11)
	check(both.phase == "paired", "both within the window: paired")
	local late = PackRules.onCatch(sym, a, "symbiote", 20)
	check(late.phase == "enraged", "second one too late: enraged")
	check(PackRules.symbioteStatus(PackRules.newState(), 5, sym.params) == "none", "no symbiote caught: none")
end

-- modifier chance
do
	-- every modifierChance key is a role of that pack (a typo would quietly give x1)
	for _, p in Packs.list do
		for role in p.modifierChance do
			check(
				role == p.core.role or role == p.members.role,
				p.id .. ": modifierChance key " .. role .. " is a role"
			)
		end
	end
	check(PackRules.modifierChanceMult("GuardedGiant", "giant") == 2, "giant catch: x2 modifier chance")
	check(PackRules.modifierChanceMult("GuardedGiant", "nobody") == 1, "unknown role -> 1")
	check(PackRules.modifierChanceMult("Nope", "giant") == 1, "unknown pack -> 1")
end

print(("PackRules: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
