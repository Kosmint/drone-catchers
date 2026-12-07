--!strict
-- Unit tests for Shared/RiftHazardTimeline (Stage 11 #560, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftHazardTimeline.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftHazards = mock.require(mock.Shared.RiftHazards)
local T = mock.require(mock.Shared.RiftHazardTimeline)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function near(a: number, b: number): boolean
	return math.abs(a - b) < 1e-9
end

local nan = 0 / 0
local inf = math.huge
local HIT = T.HIT_TIME

-- hand-made list: A warns 9..10, hits 10..10.35; B warns 10.1..11, hits 11..11.35
local A = { id = 1, kind = "glitch_bolt", at = 10, warn = 1, x = 0, y = 0, radius = 3 }
local B = { id = 2, kind = "glitch_bolt", at = 11, warn = 0.9, x = 20, y = 5, radius = 2 }
local list = { A, B }

-- activeAt: phases and progress
do
	check(#T.activeAt(list, 8.99) == 0, "before any warning -> nothing")
	local r = T.activeAt(list, 9.5)
	check(
		#r == 1 and r[1].hazard == A and r[1].phase == "warn" and near(r[1].progress, 0.5),
		"mid-warning A, progress 0.5"
	)
	r = T.activeAt(list, 9)
	check(#r == 1 and r[1].phase == "warn" and near(r[1].progress, 0), "warning starts at at - warn, progress 0")
	r = T.activeAt(list, 10)
	check(#r == 1 and r[1].hazard == A and r[1].phase == "hit" and near(r[1].progress, 0), "at `at` -> hit, progress 0")
	r = T.activeAt(list, 10 + HIT / 2)
	check(#r == 2, "A hitting and B warning overlap -> both")
	check(r[1].hazard == A and r[1].phase == "hit" and near(r[1].progress, 0.5), "overlap: A first, hit 0.5")
	check(r[2].hazard == B and r[2].phase == "warn", "overlap: B second, warn")
	check(near(r[2].progress, (10 + HIT / 2 - 10.1) / 0.9), "overlap: B warn progress")
	r = T.activeAt(list, 10 + HIT)
	check(#r == 1 and r[1].hazard == B, "A gone at at + HIT_TIME exactly")
	r = T.activeAt(list, 11 + HIT)
	check(#r == 0, "after the last hit -> nothing")
	for _, t in { 8.5, 9, 9.3, 9.99, 10, 10.1, 10.34, 10.5, 11, 11.2, 12 } do
		for _, a in T.activeAt(list, t) do
			check(a.progress >= 0 and a.progress <= 1, "progress in 0..1 at t=" .. t)
		end
	end
end

-- hits: radius, pad, time window
do
	check(T.hits(A, 10.1, 0, 0) == true, "centre, in window")
	check(T.hits(A, 10.1, 3, 0) == true, "on the radius edge")
	check(T.hits(A, 10.1, 3.5, 0) == false, "outside the radius")
	check(T.hits(A, 10.1, 3.5, 0, 1) == true, "pad 1 reaches 3.5")
	check(T.hits(A, 10.1, 5, 0, 10) == true, "pad clamped to 2 still reaches 5")
	check(T.hits(A, 10.1, 5.5, 0, 10) == false, "pad clamped to 2: 5.5 is out")
	check(T.hits(A, 10.1, 3.5, 0, -5) == false, "negative pad clamped to 0")
	check(T.hits(A, 9.99, 0, 0) == false, "during the warning: no hit")
	check(T.hits(A, 10, 0, 0) == true, "hit window starts at at")
	check(T.hits(A, 10 + HIT, 0, 0) == false, "hit window ends at at + HIT_TIME")
	check(T.hits(A, 10.1, 3.5, 0, nan) == false, "NaN pad -> 0 (3.5 is out)")
	check(T.hits(A, 10.1, 3.5, 0, math.huge) == false, "inf pad -> 0 (3.5 is out)")
end

-- firstLive on a real schedule, and scanning from it matches a full scan
do
	local real = RiftHazards.build(12345, 6, 90)
	check(#real >= 2, "real schedule has hazards")
	check(T.firstLive(real, 0) == 1, "firstLive at t=0 is 1")
	check(T.firstLive(real, 1e6) == #real + 1, "firstLive after the rift is #list + 1")
	local last = 0
	local t = -1
	while t <= 95 do
		local f = T.firstLive(real, t)
		check(f >= last, "firstLive never goes back (t=" .. t .. ")")
		last = f
		for i = 1, f - 1 do
			check(t >= real[i].at + HIT, "hazards before firstLive are over (t=" .. t .. ")")
		end
		local full = T.activeAt(real, t)
		local fromLive = T.activeAt(real, t, f)
		local same = #full == #fromLive
		for i = 1, math.min(#full, #fromLive) do
			same = same and full[i].hazard == fromLive[i].hazard and full[i].phase == fromLive[i].phase
		end
		check(same, "scan from firstLive == full scan (t=" .. t .. ")")
		t += 0.05
	end
	-- every hazard is seen warning, then hitting, by a fine scan
	for _, h in real do
		local warned, hit = false, false
		local s = h.at - h.warn - 0.1
		while s < h.at + HIT + 0.1 do
			for _, a in T.activeAt(real, s) do
				if a.hazard == h then
					warned = warned or a.phase == "warn"
					hit = hit or a.phase == "hit"
				end
			end
			s += 0.02
		end
		check(warned and hit, "hazard " .. h.id .. " warns then hits")
	end
end

-- junk input never errors
do
	local junkList: { any } = {
		"x",
		42,
		{ at = "soon", warn = 1, x = 0, y = 0, radius = 2 },
		{ at = 10, warn = 0, x = 0, y = 0, radius = 2 },
		{ at = 10, warn = -1, x = 0, y = 0, radius = 2 },
		{ at = nan, warn = 1, x = 0, y = 0, radius = 2 },
		{ at = inf, warn = 1, x = 0, y = 0, radius = 2 },
		{ warn = 1 },
		A,
	}
	local ok, err = pcall(function()
		check(#T.activeAt(nil, 10) == 0, "nil list -> {}")
		check(#T.activeAt(list, nan) == 0, "NaN t -> {}")
		check(#T.activeAt(list, inf) == 0, "inf t -> {}")
		check(#T.activeAt(list, -inf) == 0, "-inf t -> {}")
		check(#T.activeAt("list" :: any, 10) == 0, "string list -> {}")
		check(#T.activeAt(list, "10" :: any) == 0, "string t -> {}")
		local r = T.activeAt(junkList, 10.1)
		check(#r == 1 and r[1].hazard == A, "junk entries skipped, the good one kept")
		check(#T.activeAt(list, 9.5, nan) == 1, "NaN from -> scan from 1")
		check(#T.activeAt(list, 9.5, -3) == 1, "from below 1 -> 1")
		check(#T.activeAt(list, 9.5, 99) == 0, "from past the end -> {}")

		check(T.hits(nil, 10, 0, 0) == false, "nil hazard -> false")
		check(T.hits("h" :: any, 10, 0, 0) == false, "string hazard -> false")
		check(T.hits(A, nan, 0, 0) == false, "NaN t -> false")
		check(T.hits(A, 10.1, nan, 0) == false, "NaN px -> false")
		check(T.hits(A, 10.1, 0, inf) == false, "inf py -> false")
		check(T.hits(A, 10.1, nil, nil) == false, "nil point -> false")
		check(T.hits(A, "10.1" :: any, 0, 0) == false, "string t -> false")
		check(T.hits(A, 10.1, "0" :: any, 0) == false, "string px -> false")
		check(T.hits({ at = 10, warn = 1, x = 0, y = 0 }, 10.1, 0, 0) == false, "missing radius -> false")
		check(T.hits({ at = 10, warn = 1, x = 0, y = 0, radius = -1 }, 10.1, 0, 0) == false, "negative radius -> false")
		check(T.hits({ at = 10, warn = 1, x = "0", y = 0, radius = 2 }, 10.1, 0, 0) == false, "string x -> false")

		check(T.firstLive(nil, 10) == 1, "nil list -> 1")
		check(T.firstLive(list, nan) == #list + 1, "NaN t -> #list + 1")
		check(T.firstLive(list, "5" :: any) == #list + 1, "string t -> #list + 1")
		check(T.firstLive(junkList, 0) == 9, "junk entries before the good one are skipped")
		check(T.firstLive(junkList, 20) == #junkList + 1, "all over -> #list + 1")
	end)
	check(ok, "junk input never errors: " .. tostring(err))
end

print(string.format("RiftHazardTimeline: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
