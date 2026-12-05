--!strict
-- Unit tests for Shared/RiftHazards (Stage 11 #544, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftHazards.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftSpawns = mock.require(mock.Shared.RiftSpawns)
local RiftHazards = mock.require(mock.Shared.RiftHazards)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0

-- kind per tier index (1..9), mirroring RiftHazards.KIND_BY_TIER
local KIND = {
	"glitch_bolt", -- 1
	"static_burst", -- 2
	"static_burst", -- 3
	"echo_shard", -- 4
	"mirage_wave", -- 5
	"void_tendril", -- 6
	"void_tendril", -- 7
	"void_tendril", -- 8
	"void_tendril", -- 9
}

local function same(a: { any }, b: { any }): boolean
	if #a ~= #b then
		return false
	end
	for i, x in a do
		local y = b[i]
		for _, k in { "id", "kind", "at", "warn", "x", "y", "radius" } do
			if x[k] ~= y[k] then
				return false
			end
		end
	end
	return true
end

local function distance(a: any, b: any): number
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- determinism: same seed -> same list; different seed -> different list
do
	for _, seed in { 1, 42, 123456, 2 ^ 31 - 2 } do
		check(same(RiftHazards.build(seed, 5, 90), RiftHazards.build(seed, 5, 90)), `seed {seed}: same list twice`)
	end
	check(not same(RiftHazards.build(1, 5, 90), RiftHazards.build(2, 5, 90)), "seeds 1 and 2 differ")
	check(not same(RiftHazards.build(1, 4, 90), RiftHazards.build(1, 5, 90)), "different tier -> different schedule")
end

-- every hazard of many seeds/tiers/durations: id range, kind, at window, gaps, no overlap, ranges
do
	for _, duration in { 60, 90, 120 } do
		for tier = 1, 9 do
			for seed = 1, 40 do
				local list = RiftHazards.build(seed * 7919 + tier, tier, duration)
				local expectKind = KIND[tier]
				local prevH: any = nil
				for n, h in list do
					local where = `d={duration} tier={tier} seed={seed} hazard {n}`
					check(h.id == RiftHazards.ID_OFFSET + n, where .. ": id is ID_OFFSET + n")
					check(RiftHazards.isHazardId(h.id), where .. ": isHazardId")
					check(RiftHazards.get(list, h.id) == h, where .. ": get finds it")
					check(h.kind == expectKind, where .. `: kind {h.kind} expected {expectKind}`)
					check(h.at >= RiftHazards.GRACE - 1e-9, where .. ": at >= GRACE")
					check(h.at <= duration - 3 + 1e-9, where .. ": at <= duration - 3")
					check(math.abs(h.x) <= RiftSpawns.HALF_WIDTH, where .. ": x in band")
					check(math.abs(h.y) <= RiftSpawns.HALF_HEIGHT, where .. ": y in band")
					check(
						h.warn >= RiftHazards.WARN_MIN - 1e-9 and h.warn <= RiftHazards.WARN_MAX + 1e-9,
						where .. ": warn range"
					)
					check(
						h.radius >= RiftHazards.RADIUS_MIN - 1e-9 and h.radius <= RiftHazards.RADIUS_MAX + 1e-9,
						where .. ": radius range"
					)
					if prevH ~= nil then
						check(h.at >= prevH.at, where .. ": sorted by at")
						check(h.at - prevH.at >= RiftHazards.MIN_GAP - 1e-9, where .. ": min gap 1.5")
						if h.at - prevH.at <= RiftHazards.OVERLAP_WINDOW + 1e-9 then
							check(
								distance(h, prevH) >= h.radius + prevH.radius - 1e-9,
								where .. ": no overlap within 2 s"
							)
						end
					end
					prevH = h
				end
				check(#list >= 2, `d={duration} tier={tier}: at least 2 hazards`)
			end
		end
	end
end

-- count grows with tier, about duration / (9 - tier * 0.6)
do
	for _, duration in { 60, 90, 120 } do
		local counts: { [number]: number } = {}
		for tier = 1, 9 do
			counts[tier] = #RiftHazards.build(7, tier, duration)
			local expected = math.max(2, math.floor(duration / (9 - tier * 0.6) + 0.5))
			check(counts[tier] == expected, `d={duration} tier={tier}: count {counts[tier]} == {expected}`)
		end
		for tier = 2, 9 do
			check(counts[tier] >= counts[tier - 1], `d={duration}: tier {tier} count >= tier {tier - 1}`)
		end
		check(counts[9] > counts[1], `d={duration}: tier 9 has more hazards than tier 1`)
	end
end

-- junk input
do
	check(#RiftHazards.build(1, nil, 90) == 0, "nil index -> {}")
	check(#RiftHazards.build(1, nan, 90) == 0, "NaN index -> {}")
	check(#RiftHazards.build(1, 0, 90) == 0, "index 0 -> {}")
	check(#RiftHazards.build(1, 10, 90) == 0, "index 10 -> {}")
	check(#RiftHazards.build(1, 2.5, 90) == 0, "non-integer index -> {}")
	check(#RiftHazards.build(1, "x" :: any, 90) == 0, "string index -> {}")
	check(#RiftHazards.build(1, {} :: any, 90) == 0, "table index -> {}")
	check(#RiftHazards.build(1, 5, nil) == 0, "nil duration -> {}")
	check(#RiftHazards.build(1, 5, nan) == 0, "NaN duration -> {}")
	check(#RiftHazards.build(1, 5, 5) == 0, "duration 5 -> {}")
	check(#RiftHazards.build(1, 5, 0) == 0, "duration 0 -> {}")
	check(#RiftHazards.build(1, 5, -10) == 0, "negative duration -> {}")
	check(#RiftHazards.build(1, 5, math.huge) == 0, "infinite duration -> {}")
	check(#RiftHazards.build(1, 5, 8) == 0, "duration 8 (window too small) -> {}")
	check(#RiftHazards.build(nan, 5, 90) > 0, "NaN seed still builds (seed 0)")
	check(same(RiftHazards.build(nan, 5, 90), RiftHazards.build(0, 5, 90)), "NaN seed = seed 0")
end

-- get / isHazardId bounds
do
	local list = RiftHazards.build(9, 5, 90)
	check(RiftHazards.get(list, RiftHazards.ID_OFFSET) == nil, "get(ID_OFFSET) = nil")
	check(RiftHazards.get(list, RiftHazards.ID_OFFSET + #list + 1) == nil, "get past the end = nil")
	check(RiftHazards.get(list, RiftHazards.ID_OFFSET + 1.5) == nil, "get(non-integer) = nil")
	check(RiftHazards.get(list, nan) == nil, "get(NaN) = nil")
	check(RiftHazards.get(nil, RiftHazards.ID_OFFSET + 1) == nil, "get(nil list) = nil")
	check(not RiftHazards.isHazardId(RiftHazards.ID_OFFSET), "ID_OFFSET itself is not a hazard id")
	check(not RiftHazards.isHazardId(150000), "event ids are not hazard ids")
	check(not RiftHazards.isHazardId(RiftSpawns.MAX_ID), "rift spawn ids are not hazard ids")
	check(not RiftHazards.isHazardId(RiftHazards.MAX_ID + 1), "above MAX_ID is not a hazard id")
	check(RiftHazards.ID_OFFSET > RiftSpawns.MAX_ID, "ID_OFFSET above rift spawn ids")
end

if failures > 0 then
	print(`RiftHazards: {failures} failure(s), {passed} passed`)
	process.exit(1)
end
print(`RiftHazards: {passed} passed`)
