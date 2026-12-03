--!strict
-- SkyEventFormat (Stage 8): pure text helpers for the "EVENT ACTIVE" HUD chip and the Observatory.
-- Only turns timetable data into strings; it never reads the clock or the world, so the caller
-- passes `now` (server os.time / client workspace:GetServerTimeNow).
--
--   clock(seconds)                 -> "m:ss" under an hour, "h:mm:ss" from an hour up
--   zoneName(chapter, zoneId)      -> the zone's display name, or the id when unknown
--   activeText(o, now)             -> "<event> · <zone> · <time left>" while the event is on
--   nextText(o, now)               -> "Next: <event> in <time left>" before it starts
--   shortActiveText(o, now)        -> "<event> · <time left>" (no zone: a narrow top bar)
--   shortNextText(o, now)          -> "<event> in <time left>"
--
-- Covered by scripts/tests/SkyEventFormat.spec.luau.

local Shared = script.Parent
local Chapters = require(Shared.Config.Chapters)
local SkyEvents = require(Shared.Config.SkyEvents)

-- The same shape as SkyEventSchedule.Occurrence; kept local so this module stays dependency-free.
export type Occurrence = {
	id: string, -- Config/SkyEvents id
	chapter: number,
	zone: string, -- Config/Chapters zone id
	startsAt: number, -- unix seconds
	endsAt: number, -- unix seconds (exclusive)
	window: number,
}

local SkyEventFormat = {}

local SEPARATOR = " · " -- space, middle dot U+00B7, space

local function finite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

function SkyEventFormat.clock(seconds: number): string
	if not finite(seconds) or seconds < 0 then
		return "0:00"
	end
	local total = math.floor(seconds) -- fractions round down
	local h = math.floor(total / 3600)
	local m = math.floor((total % 3600) / 60)
	local s = total % 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s)
	end
	return string.format("%d:%02d", m, s)
end

function SkyEventFormat.zoneName(chapter: number, zoneId: string): string
	if not finite(chapter) then
		return zoneId
	end
	local ch = Chapters.list[math.floor(chapter)]
	if not ch then
		return zoneId
	end
	for _, zone in ch.zones do
		if zone.id == zoneId then
			return zone.name
		end
	end
	return zoneId
end

function SkyEventFormat.activeText(o: Occurrence?, now: number): string?
	if not o or not finite(now) then
		return nil
	end
	local event = SkyEvents.byId[o.id]
	if not event then
		return nil
	end
	if now < o.startsAt or now >= o.endsAt then
		return nil
	end
	local zone = SkyEventFormat.zoneName(o.chapter, o.zone)
	return event.name .. SEPARATOR .. zone .. SEPARATOR .. SkyEventFormat.clock(o.endsAt - now)
end

function SkyEventFormat.nextText(o: Occurrence?, now: number): string?
	if not o or not finite(now) then
		return nil
	end
	local event = SkyEvents.byId[o.id]
	if not event then
		return nil
	end
	if now >= o.startsAt then
		return nil
	end
	return "Next: " .. event.name .. " in " .. SkyEventFormat.clock(o.startsAt - now)
end

-- The same as activeText without the zone, for a chip that has little room.
function SkyEventFormat.shortActiveText(o: Occurrence?, now: number): string?
	if not SkyEventFormat.activeText(o, now) then
		return nil
	end
	local occ = o :: Occurrence
	return SkyEvents.byId[occ.id].name .. SEPARATOR .. SkyEventFormat.clock(occ.endsAt - now)
end

-- The same as nextText without "Next:", for a chip that has little room.
function SkyEventFormat.shortNextText(o: Occurrence?, now: number): string?
	if not SkyEventFormat.nextText(o, now) then
		return nil
	end
	local occ = o :: Occurrence
	return SkyEvents.byId[occ.id].name .. " in " .. SkyEventFormat.clock(occ.startsAt - now)
end

return SkyEventFormat
