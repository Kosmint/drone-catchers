--!strict
-- SkyEventSchedule (Stage 8): the server-wide Sky Event timetable, computed from the world clock
-- and Config/SkyEvents.schedule. Pure and deterministic: every server and every client get the
-- same events for the same time, so all players see the same timers and the Observatory can list
-- what comes next without any remote or DataStore.
--
-- Clock: the server passes os.time(); a client must pass workspace:GetServerTimeNow() (its own
-- os.time() can be minutes off).
--
-- Time is cut into windows of `windowSeconds` since `epoch`. Window w of chapter c has an event
-- with probability `chance`; its kind, zone, length and start come from a small integer PRNG
-- seeded by (c, w). It is our own xorshift (not Roblox `Random`) so the timetable is identical
-- in Studio, on live servers and in the lune specs, and an engine update can never reshuffle it.
-- An event always starts and ends inside its window, so at most one event per chapter is on.
-- Note: reordering Config/SkyEvents.list or changing weights reshuffles the future timetable.
--   eventIn(chapter, w)            -> Occurrence?  (nil = quiet window)
--   active(chapter, now)           -> Occurrence?  the event on right now, if any
--   upcoming(chapter, now, count)  -> { Occurrence } the next `count` events not yet ended
--   windowOf(now)                  -> w
--   same(a, b)                     -> true when two occurrences are identical
-- Covered by scripts/tests/SkyEvents.spec.luau.

local Shared = script.Parent
local Chapters = require(Shared.Config.Chapters)
local SkyEvents = require(Shared.Config.SkyEvents)

export type Occurrence = {
	id: string, -- Config/SkyEvents id
	chapter: number,
	zone: string, -- Config/Chapters zone id
	startsAt: number, -- unix seconds
	endsAt: number, -- unix seconds (exclusive)
	window: number,
}

local SkyEventSchedule = {}

local MAX_LOOKAHEAD_WINDOWS = 72 -- upcoming() never scans further than a day ahead

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- xorshift32 on bit32: exact integers, same on every machine
type Rng = { s: number }
local function newRng(seed: number): Rng
	local s = bit32.bxor(math.floor(seed) % 0x100000000, 0x9E3779B9)
	if s == 0 then
		s = 0x6D2B79F5
	end
	local rng = { s = s }
	for _ = 1, 4 do -- warm up: nearby seeds diverge quickly
		local x = rng.s
		x = bit32.bxor(x, bit32.lshift(x, 13))
		x = bit32.bxor(x, bit32.rshift(x, 17))
		x = bit32.bxor(x, bit32.lshift(x, 5))
		rng.s = x
	end
	return rng
end
local function nextU32(rng: Rng): number
	local x = rng.s
	x = bit32.bxor(x, bit32.lshift(x, 13))
	x = bit32.bxor(x, bit32.rshift(x, 17))
	x = bit32.bxor(x, bit32.lshift(x, 5))
	rng.s = x
	return x
end
local function nextNumber(rng: Rng): number -- [0, 1)
	return nextU32(rng) / 0x100000000
end
local function nextInteger(rng: Rng, lo: number, hi: number): number -- [lo, hi]
	if hi <= lo then
		return lo
	end
	return lo + math.floor(nextNumber(rng) * (hi - lo + 1))
end

local function zonesOf(chapter: number): { string }?
	local ok, ch = pcall(Chapters.get, chapter)
	if not ok or not ch then
		return nil
	end
	local out = {}
	for _, z in ch.zones do
		table.insert(out, z.id)
	end
	return out
end

-- per-chapter pick list, built once (only for chapters that exist)
local poolByChapter: { [number]: { SkyEvents.SkyEvent } } = {}
local function poolOf(chapter: number): { SkyEvents.SkyEvent }
	local cached = poolByChapter[chapter]
	if cached then
		return cached
	end
	local pool: { SkyEvents.SkyEvent } = {}
	for _, e in SkyEvents.list do
		if e.chapter == chapter and e.weight > 0 then
			table.insert(pool, e)
		end
	end
	poolByChapter[chapter] = pool
	return pool
end

local function pickWeighted(rng: Rng, pool: { SkyEvents.SkyEvent }): SkyEvents.SkyEvent?
	local total = 0
	for _, e in pool do
		total += e.weight
	end
	if total <= 0 then
		return nil
	end
	local roll = nextNumber(rng) * total
	for _, e in pool do
		roll -= e.weight
		if roll < 0 then
			return e
		end
	end
	return pool[#pool]
end

-- a seed that differs per chapter and window and stays an exact, non-negative integer
local function seedFor(chapter: number, w: number): number
	return (SkyEvents.schedule.seed + chapter * 1000003 + w * 7919) % 2147483647
end

function SkyEventSchedule.windowOf(now: number): number
	local cfg = SkyEvents.schedule
	if not finite(now) then
		return 0
	end
	return math.floor((now - cfg.epoch) / cfg.windowSeconds)
end

function SkyEventSchedule.eventIn(chapter: number, w: number): Occurrence?
	if not finite(chapter) or not finite(w) then
		return nil
	end
	w = math.floor(w)
	local zones = zonesOf(chapter)
	if not zones or #zones == 0 then
		return nil
	end
	local pool = poolOf(chapter)
	if #pool == 0 then
		return nil
	end
	local cfg = SkyEvents.schedule
	local rng = newRng(seedFor(chapter, w))
	if nextNumber(rng) >= cfg.chance then
		return nil
	end
	local e = pickWeighted(rng, pool)
	if not e then
		return nil
	end
	local choices = if #e.zones > 0 then e.zones else zones
	local zone = choices[nextInteger(rng, 1, #choices)]
	local seconds = nextInteger(rng, e.minutes.min, e.minutes.max) * 60
	seconds = math.min(seconds, cfg.windowSeconds) -- config error guard: never spill into the next window
	local windowStart = cfg.epoch + w * cfg.windowSeconds
	local offset = nextInteger(rng, 0, cfg.windowSeconds - seconds)
	return {
		id = e.id,
		chapter = chapter,
		zone = zone,
		startsAt = windowStart + offset,
		endsAt = windowStart + offset + seconds,
		window = w,
	}
end

function SkyEventSchedule.same(a: any, b: any): boolean
	return type(a) == "table"
		and type(b) == "table"
		and a.id == b.id
		and a.chapter == b.chapter
		and a.zone == b.zone
		and a.startsAt == b.startsAt
		and a.endsAt == b.endsAt
		and a.window == b.window
end

function SkyEventSchedule.active(chapter: number, now: number): Occurrence?
	if not finite(now) then
		return nil
	end
	local o = SkyEventSchedule.eventIn(chapter, SkyEventSchedule.windowOf(now))
	if o and now >= o.startsAt and now < o.endsAt then
		return o
	end
	return nil
end

function SkyEventSchedule.upcoming(chapter: number, now: number, count: number?): { Occurrence }
	local out: { Occurrence } = {}
	if not finite(now) then
		return out
	end
	local want = math.clamp(math.floor(if finite(count) then count :: number else SkyEvents.upcomingCount), 0, 20)
	local w = SkyEventSchedule.windowOf(now)
	for i = 0, MAX_LOOKAHEAD_WINDOWS - 1 do
		if #out >= want then
			break
		end
		local o = SkyEventSchedule.eventIn(chapter, w + i)
		if o and o.endsAt > now then
			table.insert(out, o)
		end
	end
	return out
end

return SkyEventSchedule
