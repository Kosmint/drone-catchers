--!strict
-- Unit tests for Config/SkyEvents + Shared/SkyEventSchedule + Shared/SkyEventRules (Stage 8).
-- Run from the repo root:  lune run scripts/tests/SkyEvents.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local SkyEvents = mock.require(Shared.Config.SkyEvents)
local Chapters = mock.require(Shared.Config.Chapters)
local Modifiers = mock.require(Shared.Config.Modifiers)
local Hazards = mock.require(Shared.Config.Hazards)
local Balance = mock.require(Shared.Config.Balance)
local Schedule = mock.require(Shared.SkyEventSchedule)
local Rules = mock.require(Shared.SkyEventRules)

local failures, passes = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local cfg = SkyEvents.schedule
local W = cfg.windowSeconds
local T0 = cfg.epoch + 1000 * W -- some time well after the epoch

-- config sanity
do
	local zoneIds = {}
	for _, z in Chapters.get(1).zones do
		zoneIds[z.id] = true
	end
	for _, e in SkyEvents.list do
		check(SkyEvents.byId[e.id] == e, e.id .. ": byId")
		check(e.weight >= 0, e.id .. ": weight >= 0")
		check(e.minutes.min >= 1 and e.minutes.max >= e.minutes.min, e.id .. ": minutes range")
		check(e.minutes.max * 60 <= W, e.id .. ": fits inside one window")
		for _, z in e.zones do
			check(zoneIds[z] == true or e.chapter ~= 1, e.id .. ": zone " .. z .. " exists in chapter 1")
		end
		for modId, mult in e.modifiers do
			local m = Modifiers.byId[modId]
			check(m ~= nil, e.id .. ": modifier " .. modId .. " exists")
			check(
				m ~= nil and m.riftOnly == nil and (m.minChapter or 1) <= e.chapter,
				e.id .. ": modifier " .. modId .. " rollable in its chapter"
			)
			check(mult > 1, e.id .. ": modifier mult > 1")
		end
		if e.hazard then
			check(Hazards.byId[e.hazard] ~= nil, e.id .. ": hazard " .. e.hazard .. " exists")
		end
		check(e.luck == nil or (e.luck >= 1 and e.luck <= Balance.luck.cap), e.id .. ": luck in range")
		check(e.id ~= "MeteorShower", "MeteorShower stays a per-run hazard, not a sky event")
		check(#e.blurb > 0 and #e.blurb <= 60, e.id .. ": blurb length")
	end
end

-- determinism and shape over many windows
do
	local w0 = Schedule.windowOf(T0)
	local count, byId = 0, {}
	local N = 2000
	for w = w0, w0 + N - 1 do
		local a = Schedule.eventIn(1, w)
		local b = Schedule.eventIn(1, w)
		check((a == nil) == (b == nil), "same window -> same answer")
		if a and b then
			check(
				a.id == b.id and a.zone == b.zone and a.startsAt == b.startsAt and a.endsAt == b.endsAt,
				"same window -> identical event"
			)
			local ws = cfg.epoch + w * W
			check(a.startsAt >= ws and a.endsAt <= ws + W, "event inside its window")
			local e = SkyEvents.byId[a.id]
			local secs = a.endsAt - a.startsAt
			check(secs >= e.minutes.min * 60 and secs <= e.minutes.max * 60, a.id .. ": duration in range")
			check(#e.zones == 0 or table.find(e.zones, a.zone) ~= nil, a.id .. ": zone from its list")
			check(a.window == w and a.chapter == 1, "window and chapter recorded")
			count += 1
			byId[a.id] = (byId[a.id] or 0) + 1
		end
	end
	local rate = count / N
	check(math.abs(rate - cfg.chance) < 0.06, ("event rate %.2f close to chance %.2f"):format(rate, cfg.chance))
	for _, e in SkyEvents.list do
		if e.chapter == 1 and e.weight > 0 then
			check((byId[e.id] or 0) > 0, e.id .. " appears at least once in 2000 windows")
		end
	end
	check((byId.RiftStorm or 0) < (byId.StarShower or 0), "Rift Storm is rarer than Star Shower")
end

-- active / upcoming
do
	-- find a window with an event and test around it
	local w = Schedule.windowOf(T0)
	local o
	for i = 0, 50 do
		o = Schedule.eventIn(1, w + i)
		if o then
			break
		end
	end
	check(o ~= nil, "found an event in 50 windows")
	if o then
		local a = Schedule.active(1, o.startsAt)
		check(a ~= nil and a.id == o.id, "active at its start")
		check(Schedule.active(1, o.endsAt - 1) ~= nil, "active one second before the end")
		check(Schedule.active(1, o.endsAt) == nil, "not active at endsAt (exclusive)")
		if o.startsAt > o.window * W + cfg.epoch then
			check(Schedule.active(1, o.startsAt - 1) == nil, "not active one second before the start")
		end
		local up = Schedule.upcoming(1, o.startsAt - 1, 3)
		check(#up == 3, "upcoming returns 3")
		check(up[1] and up[1].startsAt == o.startsAt, "the next event comes first")
		for i = 2, #up do
			check(up[i].startsAt >= up[i - 1].endsAt, "upcoming in time order, no overlaps")
		end
		local mid = Schedule.upcoming(1, o.startsAt + 1, 1)
		check(mid[1] and mid[1].startsAt == o.startsAt, "an event already on still counts as upcoming")
	end
	check(#Schedule.upcoming(1, T0, 0) == 0, "count 0 -> empty")
end

-- bad input never errors
do
	check(Schedule.active(1, 0 / 0) == nil, "NaN now -> nil")
	check(Schedule.active(99, T0) == nil, "unknown chapter -> nil")
	check(Schedule.eventIn(1, math.huge) == nil, "inf window -> nil")
	check(#Schedule.upcoming(99, T0, 4) == 0, "unknown chapter -> no upcoming")
	check(#Rules.snapshot(1, 0 / 0, 600) == 0, "NaN snapshot -> empty")
end

-- rules
do
	local ev = {
		{ id = "StarShower", chapter = 1, zone = "EdgeOfSpace", startsAt = 100, endsAt = 400, window = 0 },
		{ id = "AuroraNight", chapter = 1, zone = "EdgeOfSpace", startsAt = 300, endsAt = 900, window = 1 },
		{ id = "Thunderstorm", chapter = 1, zone = "SunsetHeights", startsAt = 100, endsAt = 400, window = 0 },
		{ id = "RiftStorm", chapter = 1, zone = "LowSky", startsAt = 0, endsAt = 900, window = 0 },
	}
	local m = Rules.modifierMults(ev, "EdgeOfSpace", 350)
	check(m.Starlit == 5 and m.Prism == 3, "overlapping events in a zone both boost")
	check(m.Electric == nil, "another zone's event doesn't boost")
	check(next(Rules.modifierMults(ev, "EdgeOfSpace", 950)) == nil, "after the end: no boost")
	check(Rules.modifierMults(ev, "SunsetHeights", 200).Electric == 5, "thunderstorm boosts Electric in Sunset Heights")
	check(Rules.luck(ev, "EdgeOfSpace", 200) == 1.5, "star shower luck")
	check(Rules.luck(ev, "EdgeOfSpace", 500) == 1, "aurora has no luck")
	check(Rules.luck(ev, "LowSky", 10) == 2, "rift storm luck")
	check(Rules.combinedLuck(3, 2) == 6, "luck multiplies")
	check(Rules.combinedLuck(40, 2) == Balance.luck.cap, "luck capped")
	check(Rules.combinedLuck(0 / 0, 2) == 2 and Rules.combinedLuck(2, -5) == 2, "bad luck values count as 1")
	check(Rules.conditionAt(ev, 50) == "RiftStorm", "condition = first event on")
	check(Rules.conditionAt(ev, 1000) == nil, "no event -> no condition")
	check(
		Rules.timeLeft(ev[1], 300) == 100 and Rules.timeLeft(ev[1], 500) == 0 and Rules.timeLeft(nil, 1) == 0,
		"timeLeft"
	)
	local merged = Rules.mergeMults({ Starlit = 2, Molten = 3 }, { Starlit = 5 })
	check(merged.Starlit == 5 and merged.Molten == 3, "mergeMults takes the max")
end

-- snapshot + sanitize
do
	local snap = Rules.snapshot(1, T0, 600)
	for _, o in snap do
		check(o.endsAt > T0 and o.startsAt <= T0 + 600, "snapshot: on now or starts within the horizon")
	end
	local clean = Rules.sanitize({
		snap[1] or { id = "StarShower", zone = "EdgeOfSpace", startsAt = 1, endsAt = 2 },
		{ id = "Nope", zone = "LowSky", startsAt = 1, endsAt = 2 },
		{ id = "AuroraNight", zone = "EdgeOfSpace", startsAt = 5, endsAt = 5 },
		{ id = "AuroraNight", zone = "EdgeOfSpace", startsAt = 0 / 0, endsAt = 9 },
		"junk",
	})
	check(#clean == 1, "sanitize keeps only well-formed known events")
	check(#Rules.sanitize(nil) == 0 and #Rules.sanitize(5) == 0, "sanitize junk -> empty")
end

print(("SkyEvents: %d passed, %d failed"):format(passes, failures))
if failures > 0 then
	process.exit(1)
end
