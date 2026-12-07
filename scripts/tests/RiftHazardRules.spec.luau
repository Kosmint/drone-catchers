--!strict
-- Unit tests for Shared/RiftHazardRules (Stage 11 #563, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftHazardRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftHazards = mock.require(mock.Shared.RiftHazards)
local RiftHazardTimeline = mock.require(mock.Shared.RiftHazardTimeline)
local R = mock.require(mock.Shared.RiftHazardRules)
local RiftRules = mock.require(mock.Shared.RiftRules)
local Rifts = mock.require(mock.Shared.Config.Rifts)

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
local HIT = RiftHazardTimeline.HIT_TIME
local OFF = RiftHazards.ID_OFFSET

check(R.SLACK_EARLY > 0 and R.SLACK_EARLY <= 1, "early slack is small and positive")
check(R.SLACK_LATE > 0 and R.SLACK_LATE <= 5, "late slack is positive and bounded")

-- every tier: a real schedule, each hazard accepted inside its window, refused outside, once only
for _, tier in Rifts.list do
	local duration = RiftRules.duration(tier.duration)
	local list = RiftHazards.build(4242 + tier.index, tier.index, duration)
	check(#list >= RiftHazards.MIN_COUNT, tier.id .. ": schedule has hazards")
	check(#list >= tier.maxHits, tier.id .. ": enough hazards to reach maxHits (an eject is possible)")
	local hits: { [number]: boolean } = {}
	for _, h in list do
		local where = tier.id .. " hazard " .. h.id
		check(R.canHit(list, h.id, h.at - R.SLACK_EARLY - 0.01, hits) == "early", where .. ": early before slack")
		check(R.canHit(list, h.id, h.at - R.SLACK_EARLY, hits) == "ok", where .. ": ok at the early slack edge")
		check(R.canHit(list, h.id, h.at + HIT + R.SLACK_LATE, hits) == "ok", where .. ": ok at the late slack edge")
		check(R.canHit(list, h.id, h.at + HIT + R.SLACK_LATE + 0.01, hits) == "late", where .. ": late after slack")
		check(R.canHit(list, h.id, h.at + 0.1, hits) == "ok", where .. ": ok in the hit window")
		hits[h.id] = true
		check(R.canHit(list, h.id, h.at + 0.1, hits) == "spent", where .. ": a second hit is spent")
	end
	-- ejected after maxHits counted hits (the server's counter is the number of `ok` verdicts)
	local counted = 0
	for _ in hits do
		counted += 1
	end
	check(counted == #list, tier.id .. ": every hazard counted once")
	check(
		RiftRules.ejected(math.min(counted, tier.maxHits), tier.maxHits) == (counted >= tier.maxHits),
		tier.id .. ": eject at maxHits"
	)
end

-- ids outside the schedule / junk
do
	local list = RiftHazards.build(99, 3, 90)
	local hits: { [number]: boolean } = {}
	local t = list[1].at
	check(R.canHit(list, OFF + #list + 1, t, hits) == "unknown", "id past the list -> unknown")
	check(R.canHit(list, OFF, t, hits) == "bad", "ID_OFFSET itself -> bad")
	check(R.canHit(list, RiftHazards.MAX_ID + 1, t, hits) == "bad", "above MAX_ID -> bad")
	check(R.canHit(list, 5, t, hits) == "bad", "a normal hazard id -> bad")
	check(R.canHit(list, OFF + 1.5, t, hits) == "bad", "fractional id -> bad")
	check(R.canHit(list, nan, t, hits) == "bad", "NaN id -> bad")
	check(R.canHit(list, "300001" :: any, t, hits) == "bad", "string id -> bad")
	check(R.canHit(list, OFF + 1, nan, hits) == "bad", "NaN time -> bad")
	check(R.canHit(list, OFF + 1, math.huge, hits) == "bad", "inf time -> bad")
	check(R.canHit(list, OFF + 1, t, nil) == "bad", "no hit log -> bad")
	check(R.canHit(nil, OFF + 1, t, hits) == "unknown", "nil list -> unknown")
	check(R.canHit({}, OFF + 1, t, hits) == "unknown", "empty list -> unknown")
	-- a list whose entry has a junk `at` never says ok
	local junk = { { id = OFF + 1, at = nan, warn = 1, x = 0, y = 0, radius = 2 } }
	check(R.canHit(junk, OFF + 1, 5, hits) == "unknown", "junk at -> unknown")
	-- an entry with the wrong id at its slot is not the hazard
	local wrong = { { id = OFF + 7, at = 5, warn = 1, x = 0, y = 0, radius = 2 } }
	check(R.canHit(wrong, OFF + 1, 5, hits) == "unknown", "slot id mismatch -> unknown")
end

print(string.format("RiftHazardRules: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
