--!strict
-- SkyEventSchedule (Stage 8): the server-wide Sky Event timetable, computed from the world clock
-- (os.time()) and Config/SkyEvents.schedule. Pure and deterministic: every server and every
-- client get the same events for the same time, so all players see the same timers and the
-- Observatory can list what comes next without any remote or DataStore.
--
-- Time is cut into windows of `windowSeconds` since `epoch`. Window w of chapter c has an event
-- with probability `chance`; its kind, zone, length and start are drawn from Random(seed(c, w)).
-- An event always starts and ends inside its window, so at most one event per chapter is on.
--   eventIn(chapter, w)            -> Occurrence?  (nil = quiet window)
--   active(chapter, now)           -> Occurrence?  the event on right now, if any
--   upcoming(chapter, now, count)  -> { Occurrence } the next `count` events not yet ended
--   windowOf(now)                  -> w
-- Covered by scripts/tests/SkyEvents.spec.luau.

local Shared = script.Parent
local Chapters = require(Shared.Config.Chapters)
local SkyEvents = require(Shared.Config.SkyEvents)
local WeightedRandom = require(Shared.Util.WeightedRandom)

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

local function zonesOf(chapter: number): { string }?
	local ok, ch = pcall(Chapters.get, chapter)
	if not ok or not ch then
		return nil
	end
	local out = {}
	for _, z in (ch :: any).zones do
		table.insert(out, z.id)
	end
	return out
end

-- per-chapter pick list, built once
local poolByChapter: { [number]: { WeightedRandom.Entry<SkyEvents.SkyEvent> } } = {}
local function poolOf(chapter: number): { WeightedRandom.Entry<SkyEvents.SkyEvent> }
	local cached = poolByChapter[chapter]
	if cached then
		return cached
	end
	local pool: { WeightedRandom.Entry<SkyEvents.SkyEvent> } = {}
	for _, e in SkyEvents.list do
		if e.chapter == chapter and e.weight > 0 then
			table.insert(pool, { item = e, weight = e.weight })
		end
	end
	poolByChapter[chapter] = pool
	return pool
end

-- a seed that differs per chapter and window and stays an exact integer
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
	local pool = poolOf(chapter)
	if not zones or #zones == 0 or #pool == 0 then
		return nil
	end
	local cfg = SkyEvents.schedule
	local rng = Random.new(seedFor(chapter, w))
	if rng:NextNumber() >= cfg.chance then
		return nil
	end
	local e = WeightedRandom.pick(rng, pool)
	if not e then
		return nil
	end
	local choices = if #e.zones > 0 then e.zones else zones
	local zone = choices[rng:NextInteger(1, #choices)]
	local seconds = rng:NextInteger(e.minutes.min, e.minutes.max) * 60
	seconds = math.min(seconds, cfg.windowSeconds) -- config error guard: never spill into the next window
	local windowStart = cfg.epoch + w * cfg.windowSeconds
	local offset = rng:NextInteger(0, cfg.windowSeconds - seconds)
	return {
		id = e.id,
		chapter = chapter,
		zone = zone,
		startsAt = windowStart + offset,
		endsAt = windowStart + offset + seconds,
		window = w,
	}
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
