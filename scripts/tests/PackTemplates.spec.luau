--!strict
-- Unit tests for Config/Packs pack templates (Chapter 2 kinds reuse a Chapter 1 behaviour set).
-- Run from the repo root:  lune run scripts/tests/PackTemplates.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Packs = mock.require(Shared.Config.Packs)
local Creatures = mock.require(Shared.Config.Creatures)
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

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local TEMPLATES = { "GuardedGiant", "HerdLeader", "Escort", "BaitAmbush", "Symbiotes" }

-- 1. every kind points at a Chapter 1 template; a Chapter 1 kind is its own template
for _, p in Packs.list do
	check(table.find(TEMPLATES, p.template) ~= nil, p.id .. ": template is one of the Chapter 1 kinds")
	if p.chapter == 1 then
		check(p.template == p.id, p.id .. ": a Chapter 1 kind's template is itself")
	end
end

-- 2 & 3. every kind forms in each of its zones, and the composed pack is all from that zone
do
	for _, p in Packs.list do
		for _, z in p.zones do
			local pool = Creatures.byZone[z] or {}
			local made = 0
			local allFromZone = true
			for seed = 1, 50 do
				local comp = PackRules.compose(FakeRandom.new(seed), p, pool)
				if comp then
					made += 1
					local core = Creatures.byId[comp.core.creature]
					if core == nil or core.zone ~= z then
						allFromZone = false
					end
					for _, m in comp.members do
						local c = Creatures.byId[m.creature]
						if c == nil or c.zone ~= z then
							allFromZone = false
						end
					end
				end
			end
			if made > 0 then
				check(allFromZone, p.id .. ": core and members come from " .. z)
			else
				-- allowed only when the zone has no creature of the core's rarities
				local hasCore = false
				for _, c in pool do
					if c.condition == nil and table.find(p.core.rarities, c.rarity) ~= nil then
						hasCore = true
						break
					end
				end
				if hasCore then
					check(false, p.id .. ": cannot form in " .. z)
				else
					print(("skip: %s cannot form in %s (no creature of the core's rarities)"):format(p.id, z))
				end
			end
		end
	end
end

-- 4. a Chapter 2 kind reacts to a catch exactly like its template (same phase, same state)
do
	local function catchPhase(def: any, state: any, role: string, t: number): string
		local s = PackRules.onCatch(def, state, role, t)
		if def.template == "Symbiotes" then
			s = PackRules.onCatch(def, s, role, t)
		end
		return s.phase
	end

	local s0 = PackRules.newState()
	for _, p in Packs.list do
		if p.chapter == 2 then
			local template = Packs.byId[p.template]
			check(template ~= nil, p.id .. ": template exists")
			if template then
				local roles: { string } = { template.core.role }
				if template.members.role ~= template.core.role then
					table.insert(roles, template.members.role)
				end
				for _, role in roles do
					check(
						catchPhase(p, s0, role, 10) == catchPhase(template, s0, role, 10),
						p.id .. ": onCatch " .. role .. " matches " .. template.id
					)
				end
			end
		end
	end
end

-- 5. onSpotted: Escort and CometEscort flee, everything else stays calm
do
	local s0 = PackRules.newState()
	check(PackRules.onSpotted(Packs.byId.Escort, s0).phase == "fled", "Escort: onSpotted calm -> fled")
	check(PackRules.onSpotted(Packs.byId.CometEscort, s0).phase == "fled", "CometEscort: onSpotted calm -> fled")
	for _, p in Packs.list do
		if p.id ~= "Escort" and p.id ~= "CometEscort" then
			check(PackRules.onSpotted(p, s0).phase == "calm", p.id .. ": onSpotted stays calm")
		end
	end
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("PackTemplates: all tests passed")
