--!strict
-- RiftHazards (Stage 11 #544): the seeded hazard schedule inside one rift. Pure and
-- deterministic: the server and the client build the same list from the rift's seed, tier
-- index and duration, the same way RiftSpawns builds the creature list. No game wiring yet.
--
--   build(seed, index, duration) -> { Hazard }   sorted by `at`; list[n].id == ID_OFFSET + n
--   get(list, id)                -> Hazard?      the hazard with that id, or nil
--   isHazardId(id)               -> boolean      id in (ID_OFFSET, MAX_ID]
--
-- `at` is seconds after the rift opens: the first is at GRACE (5 s), the last is duration - 3,
-- neighbours are at least MIN_GAP (1.5 s) apart, and two hazards closer than OVERLAP_WINDOW
-- (2 s) never overlap (their centres are at least r1 + r2 apart). `kind` comes from the tier:
-- the four low-tier kinds across tiers 1..5, void_tendril for tiers 6..9. x / y are studs on
-- the flight plane around the rift anchor, in the same band as RiftSpawns (HALF_WIDTH /
-- HALF_HEIGHT). Unit tests: scripts/tests/RiftHazards.spec.luau.
local RiftSpawns = require(script.Parent.RiftSpawns)

export type Hazard = {
	id: number, -- RiftHazards.ID_OFFSET + n
	kind: string, -- per tier (KIND_BY_TIER)
	at: number, -- seconds after the rift opened
	warn: number, -- telegraph seconds before it hits
	x: number, -- studs from the anchor, on the flight plane
	y: number,
	radius: number, -- hit radius in studs
}

local RiftHazards = {}

RiftHazards.ID_OFFSET = 300000
RiftHazards.MAX_ID = RiftHazards.ID_OFFSET + 10000 -- id bound, mirrors RiftSpawns.MAX_ID
RiftHazards.GRACE = 5 -- the first hazard is never earlier than this
RiftHazards.LAST_MARGIN = 3 -- the last hazard is never later than duration - this
RiftHazards.MIN_GAP = 1.5 -- minimum seconds between two hazards' `at`
RiftHazards.OVERLAP_WINDOW = 2 -- two hazards this close in time must not overlap
RiftHazards.WARN_MIN = 0.8
RiftHazards.WARN_MAX = 1.5
RiftHazards.RADIUS_MIN = 2
RiftHazards.RADIUS_MAX = 6
RiftHazards.MIN_COUNT = 2

local SALT = 106033 -- separates this RNG stream from RiftSpawns / SpawnGen / EventSpawns / HazardSchedule

-- kind per rift tier index (1..9). The four low-tier kinds cover tiers 1..5 (static_burst is
-- shared by the Flicker and Static rifts); tiers 6..9 all use void_tendril.
local KIND_BY_TIER = {
	"glitch_bolt", -- 1 Anomaly
	"static_burst", -- 2 Flicker
	"static_burst", -- 3 Static
	"echo_shard", -- 4 Echo
	"mirage_wave", -- 5 Mirage
	"void_tendril", -- 6 Prism
	"void_tendril", -- 7 Abyssal
	"void_tendril", -- 8 Hollow
	"void_tendril", -- 9 Null
}

local function validSeed(seed: any): number
	if type(seed) == "number" and seed == seed and math.abs(seed) < 2 ^ 31 then
		return math.floor(seed)
	end
	return 0
end

-- A rift tier index 1..9, or nil for junk (nil, NaN, ±inf, non-numbers, non-integers, out of range).
local function validIndex(index: any): number?
	if type(index) == "number" and index == index and index >= 1 and index <= 9 and math.floor(index) == index then
		return index
	end
	return nil
end

-- A duration in seconds above 5, or nil for junk (nil, NaN, ±inf, non-numbers, <= 5).
local function validDuration(duration: any): number?
	if type(duration) == "number" and duration == duration and duration > 5 and duration < math.huge then
		return duration
	end
	return nil
end

-- A hazard position and radius that does not overlap the previous hazard (the only one that can
-- be within OVERLAP_WINDOW seconds, since neighbours are >= MIN_GAP apart). Draws up to 32
-- candidates; if none clears, falls back to the opposite corner (always far enough) at the
-- minimum radius. Deterministic: every draw comes from the same rng.
local function placeFar(rng: Random, prevX: number, prevY: number, prevR: number): (number, number, number)
	for _ = 1, 32 do
		local x = rng:NextNumber(-RiftSpawns.HALF_WIDTH, RiftSpawns.HALF_WIDTH)
		local y = rng:NextNumber(-RiftSpawns.HALF_HEIGHT, RiftSpawns.HALF_HEIGHT)
		local radius = rng:NextNumber(RiftHazards.RADIUS_MIN, RiftHazards.RADIUS_MAX)
		local dx = x - prevX
		local dy = y - prevY
		if dx * dx + dy * dy >= (radius + prevR) * (radius + prevR) then
			return x, y, radius
		end
	end
	local x = if prevX >= 0 then -RiftSpawns.HALF_WIDTH else RiftSpawns.HALF_WIDTH
	local y = if prevY >= 0 then -RiftSpawns.HALF_HEIGHT else RiftSpawns.HALF_HEIGHT
	return x, y, RiftHazards.RADIUS_MIN
end

function RiftHazards.build(seed: number?, index: number?, duration: number?): { Hazard }
	local out: { Hazard } = {}
	local tier = validIndex(index)
	if tier == nil then
		return out
	end
	local D = validDuration(duration)
	if D == nil then
		return out
	end
	local last = D - RiftHazards.LAST_MARGIN
	local span = last - RiftHazards.GRACE
	if span < 0 then
		return out
	end
	-- about duration / (9 - tier * 0.6) hazards, at least MIN_COUNT
	local count = math.max(RiftHazards.MIN_COUNT, math.floor(D / (9 - tier * 0.6) + 0.5))
	-- cap to what actually fits with MIN_GAP between neighbours
	local maxFit = math.floor(span / RiftHazards.MIN_GAP) + 1
	count = math.min(count, maxFit)
	if count < RiftHazards.MIN_COUNT then
		return out
	end

	local rng = Random.new(validSeed(seed) + SALT)
	local kind = KIND_BY_TIER[tier]
	-- equal spacing with jitter: endpoints fixed at GRACE / last, interior points moved by at
	-- most (spacing - MIN_GAP) / 2, which keeps the order and every gap >= MIN_GAP.
	local spacing = span / (count - 1)
	local jitter = (spacing - RiftHazards.MIN_GAP) / 2
	local prevAt = -math.huge
	local prevX, prevY, prevR = 0, 0, 0
	for n = 1, count do
		local at: number
		if n == 1 then
			at = RiftHazards.GRACE
		elseif n == count then
			at = last
		else
			at = RiftHazards.GRACE + spacing * (n - 1) + rng:NextNumber(-jitter, jitter)
		end
		local x: number
		local y: number
		local radius: number
		if n == 1 or at - prevAt > RiftHazards.OVERLAP_WINDOW then
			x = rng:NextNumber(-RiftSpawns.HALF_WIDTH, RiftSpawns.HALF_WIDTH)
			y = rng:NextNumber(-RiftSpawns.HALF_HEIGHT, RiftSpawns.HALF_HEIGHT)
			radius = rng:NextNumber(RiftHazards.RADIUS_MIN, RiftHazards.RADIUS_MAX)
		else
			x, y, radius = placeFar(rng, prevX, prevY, prevR)
		end
		local warn = rng:NextNumber(RiftHazards.WARN_MIN, RiftHazards.WARN_MAX)
		table.insert(out, {
			id = RiftHazards.ID_OFFSET + n,
			kind = kind,
			at = at,
			warn = warn,
			x = x,
			y = y,
			radius = radius,
		})
		prevAt = at
		prevX = x
		prevY = y
		prevR = radius
	end
	return out
end

function RiftHazards.get(list: { Hazard }?, id: number?): Hazard?
	if type(list) ~= "table" or type(id) ~= "number" or id ~= id then
		return nil
	end
	local h = list[id - RiftHazards.ID_OFFSET]
	return if type(h) == "table" and h.id == id then h else nil
end

function RiftHazards.isHazardId(id: number?): boolean
	return type(id) == "number" and id > RiftHazards.ID_OFFSET and id <= RiftHazards.MAX_ID
end

return RiftHazards
