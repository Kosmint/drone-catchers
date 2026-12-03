--!strict
-- PackRules (Stage 8): pure rules for creature packs (Config/Packs). Used by the spawn plan
-- (composition, server + client from the same seed) and by the client simulation (formations,
-- reactions). The server uses modifierChanceMult for catch rolls. No instances.
--
--   allowedIn(zoneId)                       -> { PackDef } packs that may form in that zone
--   pickKind(rng, zoneId)                   -> PackDef? weighted pick
--   compose(rng, def, zoneCreatures)        -> Composition? core + members with roles (nil when
--                                              the zone lacks creatures of the needed rarities)
--   orbitOffset(i, n, t, params, phase?)    -> (dx, dy) guard position around the giant
--   followOffset(i, n, params)              -> (dx, dy) follower slot behind the leader
--   guardsAggro(distance, params)           -> guards attack when the drone is this close
--   scoutSees(sx, sy, fx, fy, dx, dy, p)    -> drone inside a scout's vision cone and range
--   ambushVisible(scannerLevel, params)     -> scanner shows the hidden ambushers
--   onCatch(def, state, role, t)            -> next PackState (scatter, disperse, ambush, pairing, ...)
--   onSpotted(def, state)                   -> Escort: a scout saw the drone -> the group flees
--   ambushTriggered(distanceToBait, params) -> drone close enough to the bait to spring the trap
--   symbioteStatus(state, t, params)        -> "none" | "waiting" | "paired" | "enraged"
--   modifierChanceMult(kindId, role)        -> multiplier on the modifier roll chance (>= 1)
-- `rng` is anything with NextNumber() and NextInteger(lo, hi) (Roblox Random or the spec shim).
-- Wiring rule: the server takes a catch's pack kind and role from ITS OWN spawn plan entry and
-- `t` from its own run clock, never from the client (modifierChanceMult would be a free x2).
-- Phases: "calm" | "scatter" (herd, leader caught) | "leaderFled" (herd, follower first) |
-- "disperse" (guards / scouts lose their charge) | "fled" (escort spotted you) | "ambush" (bait
-- trap sprung) | "paired" | "enraged" (symbiotes).
-- Covered by scripts/tests/PackRules.spec.luau.

local Shared = script.Parent
local Packs = require(Shared.Config.Packs)
local Creatures = require(Shared.Config.Creatures)

export type Member = { creature: string, role: string }
export type Composition = { kind: string, core: Member, members: { Member } }
export type PackState = {
	phase: string, -- "calm" | "scatter" | "leaderFled" | "alert" | "enraged" | "paired"
	caught: { [string]: number }, -- role -> how many caught
	firstSymbioteAt: number?, -- run clock of the first symbiote catch
}

type Rng = { NextNumber: (any) -> number, NextInteger: (any, number, number) -> number }

local PackRules = {}

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function PackRules.allowedIn(zoneId: string): { Packs.PackDef }
	local out: { Packs.PackDef } = {}
	for _, p in Packs.list do
		if p.weight > 0 and table.find(p.zones, zoneId) then
			table.insert(out, p)
		end
	end
	return out
end

local function pickWeighted<T>(rng: Rng, items: { T }, weightOf: (T) -> number): T?
	local total = 0
	for _, it in items do
		total += math.max(0, weightOf(it))
	end
	if total <= 0 then
		return nil
	end
	local roll = rng:NextNumber() * total
	for _, it in items do
		roll -= math.max(0, weightOf(it))
		if roll <= 0 then
			return it
		end
	end
	return items[#items]
end

function PackRules.pickKind(rng: Rng, zoneId: string): Packs.PackDef?
	return pickWeighted(rng, PackRules.allowedIn(zoneId), function(p: Packs.PackDef): number
		return p.weight
	end)
end

-- creatures of the zone that can fill a role spec (no conditional creatures: they need an event)
local function candidates(spec: Packs.RoleSpec, zoneCreatures: { any }, rarity: string?): { Creatures.Creature }
	local out: { Creatures.Creature } = {}
	for _, c in zoneCreatures do
		if
			type(c) == "table"
			and type(c.id) == "string"
			and c.condition == nil
			and table.find(spec.rarities, c.rarity) ~= nil
			and (rarity == nil or c.rarity == rarity)
		then
			table.insert(out, c)
		end
	end
	return out
end

local function pickFor(rng: Rng, spec: Packs.RoleSpec, pool: { Creatures.Creature }): Creatures.Creature?
	return pickWeighted(rng, pool, function(c: Creatures.Creature): number
		return if spec.prefer ~= nil and c.behavior == spec.prefer then Packs.preferWeight else 1
	end)
end

function PackRules.compose(rng: Rng, def: Packs.PackDef, zoneCreatures: { any }): Composition?
	local corePool = candidates(def.core, zoneCreatures, nil)
	local core = pickFor(rng, def.core, corePool)
	if not core then
		return nil
	end
	-- symbiotes share a rarity so neither is an obvious "throwaway"
	local memberPool = candidates(def.members, zoneCreatures, if def.template == "Symbiotes" then core.rarity else nil)
	if #memberPool == 0 then
		return nil
	end
	local n = rng:NextInteger(def.members.count.min, def.members.count.max)
	local members: { Member } = {}
	for _ = 1, n do
		local c = pickFor(rng, def.members, memberPool)
		if c then
			table.insert(members, { creature = c.id, role = def.members.role })
		end
	end
	return { kind = def.id, core = { creature = core.id, role = def.core.role }, members = members }
end

function PackRules.orbitOffset(
	i: number,
	n: number,
	t: number,
	params: { [string]: number },
	phase: number?
): (number, number)
	local count = if finite(n) and n >= 1 then n else 1
	local r = params.orbitRadius or 8
	local speed = params.orbitSpeed or 0.6
	local idx = if finite(i) then i else 1
	local a = (if finite(phase) then phase :: number else 0)
		+ (idx - 1) * (2 * math.pi / count)
		+ (if finite(t) then t else 0) * speed
	return math.cos(a) * r, math.sin(a) * r
end

-- followers trail behind the leader in rows of 3; (hx, hy) = the leader's heading (default +X)
function PackRules.followOffset(i: number, params: { [string]: number }, hx: number?, hy: number?): (number, number)
	local d = params.followDistance or 4
	local idx = math.max(1, math.floor(if finite(i) then i else 1)) - 1
	local row = math.floor(idx / 3) + 1
	local col = idx % 3 - 1 -- -1, 0, 1
	local fx = if finite(hx) then hx :: number else 1
	local fy = if finite(hy) then hy :: number else 0
	local len = math.sqrt(fx * fx + fy * fy)
	if len < 1e-6 then
		fx, fy, len = 1, 0, 1
	end
	fx, fy = fx / len, fy / len
	-- back = -heading, side = heading turned 90 degrees
	local back, side = -row * d, col * d
	return back * fx - side * fy, back * fy + side * fx
end

function PackRules.guardsAggro(distance: number, params: { [string]: number }): boolean
	return finite(distance) and distance <= (params.aggroRadius or 12)
end

function PackRules.scoutSees(
	sx: number,
	sy: number,
	fx: number,
	fy: number,
	dx: number,
	dy: number,
	params: { [string]: number }
): boolean
	-- allocation-free: this runs per scout per frame on the client
	if not (finite(sx) and finite(sy) and finite(fx) and finite(fy) and finite(dx) and finite(dy)) then
		return false
	end
	local vx, vy = dx - sx, dy - sy
	local dist = math.sqrt(vx * vx + vy * vy)
	local range = if finite(params.visionRange) then params.visionRange else 20
	if dist > range then
		return false
	end
	if dist < 1e-6 then
		return true
	end
	local fl = math.sqrt(fx * fx + fy * fy)
	if fl < 1e-6 then
		return false
	end
	local cos = (vx * fx + vy * fy) / (dist * fl)
	return cos >= math.cos((params.visionAngle or math.rad(70)) / 2)
end

function PackRules.ambushVisible(scannerLevel: number, params: { [string]: number }): boolean
	return finite(scannerLevel) and scannerLevel >= (params.revealScannerLevel or 3)
end

function PackRules.ambushTriggered(distanceToBait: number, params: { [string]: number }): boolean
	return finite(distanceToBait) and distanceToBait <= (params.ambushRadius or 10)
end

function PackRules.newState(): PackState
	return { phase = "calm", caught = {} }
end

-- What a catch does to the pack. Returns a NEW state (the input is not changed).
function PackRules.onCatch(def: Packs.PackDef, state: PackState, role: string, t: number): PackState
	local s: PackState =
		{ phase = state.phase, caught = table.clone(state.caught), firstSymbioteAt = state.firstSymbioteAt }
	s.caught[role] = (s.caught[role] or 0) + 1
	if def.template == "HerdLeader" then
		if role == "leader" then
			s.phase = "scatter"
		elseif role == "follower" and (s.caught.leader or 0) == 0 then
			s.phase = "leaderFled"
		end
	elseif def.template == "GuardedGiant" then
		if role == "giant" then
			s.phase = "disperse" -- nothing left to guard
		end
	elseif def.template == "Escort" then
		if role == "escorted" then
			s.phase = "disperse"
		end
	elseif def.template == "BaitAmbush" then
		if role == "bait" and s.phase == "calm" then
			s.phase = "ambush" -- taking the bait springs the trap
		end
	elseif def.template == "Symbiotes" then
		if s.firstSymbioteAt == nil then
			s.firstSymbioteAt = if finite(t) then t else 0
		elseif (s.caught.symbiote or 0) >= 2 then
			local window = def.params.pairWindow or 2.5
			s.phase = if finite(t) and t - (s.firstSymbioteAt :: number) <= window then "paired" else "enraged"
		end
	end
	return s
end

-- Escort: a scout saw the drone (scoutSees) -> the whole group flees. Returns a NEW state.
function PackRules.onSpotted(def: Packs.PackDef, state: PackState): PackState
	local s: PackState =
		{ phase = state.phase, caught = table.clone(state.caught), firstSymbioteAt = state.firstSymbioteAt }
	if def.template == "Escort" and s.phase == "calm" then
		s.phase = "fled"
	end
	return s
end

function PackRules.symbioteStatus(state: PackState, t: number, params: { [string]: number }): string
	if state.phase == "paired" or state.phase == "enraged" then
		return state.phase
	end
	if state.firstSymbioteAt == nil then
		return "none"
	end
	local window = params.pairWindow or 2.5
	if finite(t) and t - state.firstSymbioteAt > window then
		return "enraged"
	end
	return "waiting"
end

function PackRules.modifierChanceMult(kindId: string, role: string): number
	local def = Packs.byId[kindId]
	local m = def and def.modifierChance[role]
	return if m and finite(m) and m >= 1 then m else 1
end

return PackRules
