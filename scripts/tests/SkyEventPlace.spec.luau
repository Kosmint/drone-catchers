--!strict
-- Unit tests for Shared/SkyEventPlace (sky event altitude placement; run with lune).
-- Run from the repo root:  lune run scripts/tests/SkyEventPlace.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local P = mock.require(mock.Shared.SkyEventPlace)

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end
local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-6
end

-- Edge of Space 400-600, band 0.5-1 = 500-600
local function aurora(alt: number): (number, number)
	local e = P.EVENTS.AuroraNight
	return P.place(alt, 400, 600, e.bandFrom, e.bandTo, e.sy, e.rate)
end

do
	local _, a = aurora(450)
	check(a == 0, "below the band: alpha 0")
	_, a = aurora(500)
	check(a == 0, "band floor: alpha 0 (fade starts)")
	_, a = aurora(504)
	check(near(a, 0.5), "halfway through the fade: 0.5")
	_, a = aurora(508)
	check(a == 1, "end of the fade: 1")
	_, a = aurora(550)
	check(a == 1, "inside: 1")
	_, a = aurora(596)
	check(a == 1, "top edge is the zone top: no fade")
	_, a = aurora(600)
	check(a == 1, "flight ceiling (zone top): 1")
	_, a = aurora(600.05)
	check(a == 1, "ceiling overshoot: still 1")
end

do
	local s0 = aurora(510)
	local s1 = aurora(590)
	check(s1 > s0, "sy grows with altitude (card moves down)")
	check(near(aurora(500), 77.5), "sy at band floor is the base")
	local lo = aurora(300)
	check(near(lo, 77.5), "sy clamps below the band")
end

-- the aurora's bottom edge stays above 35 % of the view across its band
do
	local e = P.EVENTS.AuroraNight
	local worst = 0
	for alt = 500, 600, 0.5 do
		local sy = aurora(alt)
		worst = math.max(worst, sy + (e.h :: number) / 2)
	end
	check(worst <= P.VIEW_UNITS * 0.35, "aurora bottom edge <= 35% of the view (" .. worst .. ")")
	-- with the 2 % sway of the card height
	check(worst + (e.h :: number) * 0.02 <= P.VIEW_UNITS * 0.35, "with the sway too")
end

do
	local e = P.EVENTS.WhaleMigration
	local _, a = P.place(0, 0, 200, e.bandFrom, e.bandTo, e.sy, e.rate)
	check(a == 1, "band 0-1: alpha 1 at the zone floor")
	_, a = P.place(200, 0, 200, e.bandFrom, e.bandTo, e.sy, e.rate)
	check(a == 1, "band 0-1: alpha 1 at the zone top")
	_, a = P.place(200.05, 0, 200, e.bandFrom, e.bandTo, e.sy, e.rate)
	check(a == 1, "band 0-1: overshoot above the zone top: 1")
	_, a = P.place(-0.05, 0, 200, e.bandFrom, e.bandTo, e.sy, e.rate)
	check(a == 1, "band 0-1: overshoot below the zone floor: 1")
end

-- every event: a sane band, positive rate, alpha in 0..1
for id, e in P.EVENTS do
	check(e.bandFrom >= 0 and e.bandTo <= 1 and e.bandFrom < e.bandTo, id .. ": band")
	check(e.rate > 0 and e.rate <= 0.05, id .. ": rate")
	for alt = 0, 200, 7 do
		local sy, a = P.place(alt, 0, 200, e.bandFrom, e.bandTo, e.sy, e.rate)
		check(a >= 0 and a <= 1 and sy >= e.sy, id .. ": alpha/sy range")
	end
end

if failures > 0 then
	print(`{failures} test(s) failed`)
	process.exit(1)
end
print("SkyEventPlace: all tests passed")
