--!strict
-- RiftSpawns (Stage 11 #505, contract in plan/01_ARCHITECTURE.md §4b "Rift run contract"): the
-- creatures inside one rift. Pure and deterministic: the server (RiftService / ExpeditionService)
-- and the client (on RiftOpened) build the same list from the rift's seed and its Config/Rifts
-- entry, like SpawnGen does for normal flight.
--
--   build(seed, rift) -> { RiftSpawn }   sorted by appearAt; list[n].id == Rifts.ID_OFFSET + n
--   get(list, id)     -> RiftSpawn?      the spawn with that id, or nil
--   isRiftId(id)      -> boolean         id in (ID_OFFSET, MAX_ID]
--
-- Times are seconds after the rift opens (openAt). Every window [appearAt, appearAt + lifetime]
-- lies inside the rift's duration (RiftRules.duration), after the entrance. x / y are studs on the
-- flight plane around the rift's anchor (the client places the anchor; the server never checks a
-- position). Only the rift's own `creatures` spawn; a rift with none has no spawns.
-- Unit tests: scripts/tests/RiftSpawns.spec.luau.
local Shared = script.Parent
local Creatures = require(Shared.Config.Creatures)
local Rifts = require(Shared.Config.Rifts)
local RiftRules = require(Shared.RiftRules)

export type RiftSpawn = {
	id: number,
	creatureId: string,
	appearAt: number, -- seconds after openAt
	lifetime: number, -- seconds it stays (appearAt + lifetime <= duration)
	x: number, -- studs from the anchor, on the flight plane
	y: number,
	phase: number, -- wander phase (visual only)
}

local RiftSpawns = {}

RiftSpawns.MAX_ID = Rifts.ID_OFFSET + 10000 -- ReportCatch id bound (contract)
-- entrance length before the first creature shows (contract: screen <= 3 s, cinematic <= 8 s)
RiftSpawns.ENTRANCE = { screen = 3, cinematic = 8 } :: { [string]: number }
-- density: about as many on screen as a busy normal zone (Balance.spawns.perHundredStuds)
RiftSpawns.FIRST_WAVE = 4 -- creatures that show right after the entrance
RiftSpawns.EVERY = 4 -- then one more every EVERY s (+-JITTER)
RiftSpawns.JITTER = 1
RiftSpawns.LIFETIME_MIN = 16
RiftSpawns.LIFETIME_MAX = 24
RiftSpawns.MIN_STAY = 6 -- a creature is never in the rift for less than this
RiftSpawns.HALF_WIDTH = 60 -- x in [-HALF_WIDTH, HALF_WIDTH] around the anchor
RiftSpawns.HALF_HEIGHT = 20 -- y in [-HALF_HEIGHT, HALF_HEIGHT] (62 studs show vertically)

local SALT = 104729 -- separates this RNG stream from SpawnGen / EventSpawns / HazardSchedule

-- pick weight of a creature in its rift: Creature.riftWeight, junk (nil, NaN, <= 0, inf) = 1
local function weightOf(creatureId: string): number
	local c = Creatures.byId[creatureId]
	local w = if c then c.riftWeight else nil
	if type(w) == "number" and w == w and w > 0 and w < math.huge then
		return w
	end
	return 1
end

local function validSeed(seed: any): number
	if type(seed) == "number" and seed == seed and math.abs(seed) < 2 ^ 31 then
		return math.floor(seed)
	end
	return 0
end

function RiftSpawns.build(seed: number, rift: Rifts.Rift): { RiftSpawn }
	local out: { RiftSpawn } = {}
	if type(rift) ~= "table" or type(rift.creatures) ~= "table" or #rift.creatures == 0 then
		return out
	end
	local duration = RiftRules.duration(rift.duration)
	local start = RiftSpawns.ENTRANCE[rift.entrance] or RiftSpawns.ENTRANCE.cinematic
	local last = duration - RiftSpawns.MIN_STAY -- last possible appearance
	if last < start then
		return out
	end
	local rng = Random.new(validSeed(seed) + SALT)
	local pool = rift.creatures
	local weights: { number } = {}
	local colossal: { boolean } = {} -- weight < 1: rare, at most one per rift
	for i, id in pool do
		weights[i] = weightOf(id)
		colossal[i] = weights[i] < 1
	end
	local colossalSeen = false
	local t = start
	local n = 0
	while t <= last and n < RiftSpawns.MAX_ID - Rifts.ID_OFFSET do
		-- draw every number for every slot: the stream never depends on a skipped value
		-- (one NextNumber per pick, cumulative weights; after a colossal, colossals are skipped)
		local roll = rng:NextNumber()
		local total = 0
		for i = 1, #pool do
			if not (colossalSeen and colossal[i]) then
				total += weights[i]
			end
		end
		local pickedIdx = 0
		if total > 0 then
			local target = roll * total
			local acc = 0
			for i = 1, #pool do
				if not (colossalSeen and colossal[i]) then
					acc += weights[i]
					pickedIdx = i
					if target < acc then
						break
					end
				end
			end
		else
			pickedIdx = 1 -- a pool of only colossals: nothing else to pick
		end
		if colossal[pickedIdx] then
			colossalSeen = true
		end
		local creatureId = pool[pickedIdx]
		local lifetime = rng:NextNumber(RiftSpawns.LIFETIME_MIN, RiftSpawns.LIFETIME_MAX)
		local x = rng:NextNumber(-RiftSpawns.HALF_WIDTH, RiftSpawns.HALF_WIDTH)
		local y = rng:NextNumber(-RiftSpawns.HALF_HEIGHT, RiftSpawns.HALF_HEIGHT)
		local phase = rng:NextNumber(0, math.pi * 2)
		local step = RiftSpawns.EVERY + rng:NextNumber(-RiftSpawns.JITTER, RiftSpawns.JITTER)
		n += 1
		table.insert(out, {
			id = Rifts.ID_OFFSET + n,
			creatureId = creatureId,
			appearAt = t,
			lifetime = math.min(lifetime, duration - t),
			x = x,
			y = y,
			phase = phase,
		})
		if n >= RiftSpawns.FIRST_WAVE then
			t += step
		else
			t += 0.25 -- the first wave pops in one after the other, right after the entrance
		end
	end
	return out
end

function RiftSpawns.get(list: { RiftSpawn }, id: number): RiftSpawn?
	if type(id) ~= "number" or id ~= id then
		return nil
	end
	local s = list[id - Rifts.ID_OFFSET]
	return if s and s.id == id then s else nil
end

function RiftSpawns.isRiftId(id: number): boolean
	return type(id) == "number" and id > Rifts.ID_OFFSET and id <= RiftSpawns.MAX_ID
end

return RiftSpawns
