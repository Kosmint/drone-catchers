--!strict
-- Unit tests for Shared/SkyEventFormat (Stage 8): the text helpers behind the "EVENT ACTIVE" chip.
-- Run from the repo root:  lune run scripts/tests/SkyEventFormat.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Format = mock.require(Shared.SkyEventFormat)
local SkyEvents = mock.require(Shared.Config.SkyEvents)
local Chapters = mock.require(Shared.Config.Chapters)

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function eq(actual: any, expected: any, msg: string)
	check(actual == expected, ("%s (expected %q, got %q)"):format(msg, tostring(expected), tostring(actual)))
end

-- clock
do
	eq(Format.clock(0), "0:00", "clock 0")
	eq(Format.clock(5), "0:05", "clock 5")
	eq(Format.clock(59), "0:59", "clock 59")
	eq(Format.clock(60), "1:00", "clock 60")
	eq(Format.clock(90), "1:30", "clock 90")
	eq(Format.clock(3599), "59:59", "clock 3599")
	eq(Format.clock(3600), "1:00:00", "clock 3600")
	eq(Format.clock(3661), "1:01:01", "clock 3661")
	eq(Format.clock(-3), "0:00", "clock negative -> 0:00")
	eq(Format.clock(0 / 0), "0:00", "clock NaN -> 0:00")
	eq(Format.clock(math.huge), "0:00", "clock inf -> 0:00")
	eq(Format.clock(4.9), "0:04", "clock rounds fractions down")
end

-- a real event from the config: no duplicated names in this file
local event = SkyEvents.byId["StarShower"]
if not event then
	error("Config/SkyEvents is missing StarShower")
end
local chapter = event.chapter
local zoneId = event.zones[1]

-- zoneName
do
	local knownZone: string? = nil
	for _, zone in Chapters.list[chapter].zones do
		if zone.id == zoneId then
			knownZone = zone.name
		end
	end
	if not knownZone then
		error("zone " .. zoneId .. " is missing from chapter " .. chapter)
	end
	local zoneDisplay = knownZone :: string
	eq(Format.zoneName(chapter, zoneId), zoneDisplay, "known zone -> its display name")
	eq(Format.zoneName(chapter, "NoSuchZone"), "NoSuchZone", "unknown zone -> the id")
	eq(Format.zoneName(99, zoneId), zoneId, "unknown chapter -> the id")
end

local function zoneDisplayName(): string
	for _, zone in Chapters.list[chapter].zones do
		if zone.id == zoneId then
			return zone.name
		end
	end
	return zoneId
end

local startsAt = 1000
local endsAt = 1400 -- 6:40 long
local o: Format.Occurrence = {
	id = event.id,
	chapter = chapter,
	zone = zoneId,
	startsAt = startsAt,
	endsAt = endsAt,
	window = 0,
}

-- activeText
do
	local name, zone = event.name, zoneDisplayName()
	eq(Format.activeText(o, startsAt - 1), nil, "active: nil one second before the start")
	eq(Format.activeText(o, startsAt), name .. " · " .. zone .. " · 6:40", "active: text at exactly startsAt")
	eq(Format.activeText(o, endsAt - 1), name .. " · " .. zone .. " · 0:01", "active: text one second before the end")
	eq(Format.activeText(o, endsAt), nil, "active: nil at endsAt (exclusive)")
	eq(Format.activeText(nil, startsAt), nil, "active: nil input -> nil")

	local unknown = table.clone(o)
	unknown.id = "NoSuchEvent"
	eq(Format.activeText(unknown, startsAt), nil, "active: unknown event id -> nil")
end

-- nextText
do
	local name = event.name
	eq(Format.nextText(o, startsAt - 90), "Next: " .. name .. " in 1:30", "next: text 90 seconds before the start")
	eq(Format.nextText(o, startsAt), nil, "next: nil at startsAt")
	eq(Format.nextText(nil, startsAt - 90), nil, "next: nil input -> nil")

	local unknown = table.clone(o)
	unknown.id = "NoSuchEvent"
	eq(Format.nextText(unknown, startsAt - 90), nil, "next: unknown event id -> nil")
end

-- short texts (the top bar chip when room is tight)
do
	local name = event.name
	eq(Format.shortActiveText(o, startsAt), name .. " · 6:40", "short active: name and time, no zone")
	eq(Format.shortActiveText(o, startsAt - 1), nil, "short active: nil before the start")
	eq(Format.shortActiveText(o, endsAt), nil, "short active: nil at endsAt")
	eq(Format.shortNextText(o, startsAt - 90), name .. " in 1:30", "short next: name and time, no 'Next:'")
	eq(Format.shortNextText(o, startsAt), nil, "short next: nil at startsAt")
	eq(Format.shortActiveText(nil, startsAt), nil, "short active: nil input -> nil")
	eq(Format.shortNextText(nil, startsAt - 90), nil, "short next: nil input -> nil")
	local unknown = table.clone(o)
	unknown.id = "NoSuchEvent"
	eq(Format.shortActiveText(unknown, startsAt), nil, "short active: unknown event id -> nil")
	eq(Format.shortNextText(unknown, startsAt - 90), nil, "short next: unknown event id -> nil")
end

print(("SkyEventFormat: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
