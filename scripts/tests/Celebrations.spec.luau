--!strict
-- Unit tests for Shared/Config/Celebrations (Stage 11 #586, run with lune).
-- Run from the repo root:  lune run scripts/tests/Celebrations.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Celebrations = mock.require(Shared.Config.Celebrations)
local Audio = mock.require(Shared.Config.Audio)
local Rarities = mock.require(Shared.Config.Rarities)

local failures, passed = 0, 0

local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function isFinite(v: any): boolean
	return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

-- 1. MAX_TIER == 10
check(Celebrations.MAX_TIER == 10, "MAX_TIER == 10")

-- 2. forTier(t) for t = -1..12 clamps into 0..10
for t = -1, 12 do
	local got = Celebrations.forTier(t)
	local expectedIdx = math.clamp(t, 0, 10)
	local expected = Celebrations.tiers[expectedIdx]
	check(got ~= nil, ("forTier(%d) returns a tier"):format(t))
	check(got == expected, ("forTier(%d) returns tiers[%d]"):format(t, expectedIdx))
end
check(Celebrations.forTier(0 / 0) == Celebrations.tiers[0], "forTier(NaN) falls back to tiers[0]")
check(Celebrations.forTier(6.9) == Celebrations.tiers[6], "forTier(6.9) floors to tiers[6]")

-- 3. Every tier 0..10 has the required fields with valid types and ranges
for idx = 0, 10 do
	local t = Celebrations.tiers[idx]
	local where = ("T%d"):format(idx)
	check(t ~= nil, where .. " exists")
	if t then
		check(type(t.toast) == "boolean", where .. ".toast is boolean")
		check(type(t.big) == "boolean", where .. ".big is boolean")
		check(isFinite(t.shake) and t.shake >= 0, where .. ".shake is finite >= 0")
		check(isFinite(t.flash) and t.flash >= 0 and t.flash <= 1, where .. ".flash in [0, 1]")
		check(type(t.card) == "boolean", where .. ".card is boolean")
		check(isFinite(t.length) and t.length > 0, where .. ".length > 0")
		check(type(t.sound) == "string" and Audio.sfx[t.sound] ~= nil, where .. ".sound exists in Config/Audio")
		if t.slowmo ~= nil then
			check(
				isFinite(t.slowmo.scale) and t.slowmo.scale > 0 and t.slowmo.scale <= 1,
				where .. ".slowmo.scale in (0, 1]"
			)
			check(isFinite(t.slowmo.seconds) and t.slowmo.seconds > 0, where .. ".slowmo.seconds > 0")
		end
		if t.pitch ~= nil then
			check(isFinite(t.pitch) and t.pitch > 0 and t.pitch <= 2, where .. ".pitch in (0, 2]")
		end
		if t.zoom ~= nil then
			check(isFinite(t.zoom) and t.zoom > 0 and t.zoom <= 10, where .. ".zoom in (0, 10]")
		end
		if t.tint ~= nil then
			check(isFinite(t.tint) and t.tint > 0, where .. ".tint > 0")
		end
		if t.dim ~= nil then
			check(isFinite(t.dim.amount) and t.dim.amount > 0 and t.dim.amount <= 1, where .. ".dim.amount in (0, 1]")
			check(isFinite(t.dim.seconds) and t.dim.seconds > 0, where .. ".dim.seconds > 0")
		end
		if t.hold ~= nil then
			check(isFinite(t.hold) and t.hold > 0, where .. ".hold > 0")
		end
	end
end

-- 4. Lengths strictly grow with the tier (T0 < T1 < ... < T10)
for idx = 1, 10 do
	local prev = Celebrations.forTier(idx - 1)
	local cur = Celebrations.forTier(idx)
	check(
		cur.length > prev.length,
		("T%d.length (%.2f) > T%d.length (%.2f)"):format(idx, cur.length, idx - 1, prev.length)
	)
end

-- 5. T0..T5 regression checks (behave identically to before #586)
do
	local t0 = Celebrations.forTier(0)
	local t1 = Celebrations.forTier(1)
	local t2 = Celebrations.forTier(2)
	local t3 = Celebrations.forTier(3)
	local t4 = Celebrations.forTier(4)
	local t5 = Celebrations.forTier(5)

	check(t0.toast and not t0.big and not t0.card and t0.shake == 0.06 and t0.flash == 0, "T0 unchanged")
	check(t1.toast and not t1.big and not t1.card and t1.shake == 0.1 and t1.flash == 0, "T1 unchanged")
	check(t2.toast and not t2.big and not t2.card and t2.shake == 0.2 and t2.flash == 0.15, "T2 unchanged")
	check(not t3.toast and t3.big and t3.card and t3.shake == 0.35 and t3.flash == 0.3, "T3 unchanged")
	check(
		not t4.toast
			and t4.big
			and t4.card
			and t4.shake == 0.45
			and t4.flash == 0.5
			and t4.slowmo ~= nil
			and t4.slowmo.scale == 0.25
			and t4.slowmo.seconds == 0.4,
		"T4 unchanged"
	)
	check(
		not t5.toast
			and t5.big
			and t5.card
			and t5.shake == 0.6
			and t5.flash == 0.7
			and t5.slowmo ~= nil
			and t5.slowmo.scale == 0.2
			and t5.slowmo.seconds == 0.8,
		"T5 unchanged"
	)
	for idx = 0, 5 do
		local t = Celebrations.forTier(idx)
		check(t.sound == ("CatchT%d"):format(idx), ("T%d keeps sound CatchT%d"):format(idx, idx))
		check(
			t.pitch == nil and t.zoom == nil and t.tint == nil and t.dim == nil and t.hold == nil,
			("T%d has no T6+ optional fields"):format(idx)
		)
	end
end

-- 6. T6..T10 fields & escalating pitch/effects
do
	for idx = 6, 10 do
		local t = Celebrations.forTier(idx)
		local where = ("T%d"):format(idx)
		check(not t.toast and t.big and t.card, where .. " requests Catch Card")
		check(t.sound == "CatchT5", where .. " reuses CatchT5 placeholder")
		check(t.pitch ~= nil and t.pitch < 1, where .. " has lower pitch than CatchT5")
		check(t.zoom ~= nil and t.zoom >= 5, where .. " has camera FOV punch")
		check(t.slowmo ~= nil, where .. " has slowmo")
		if idx > 6 then
			local prev = Celebrations.forTier(idx - 1)
			check(
				t.pitch ~= nil and prev.pitch ~= nil and t.pitch < prev.pitch,
				where .. " pitch lower than T" .. tostring(idx - 1)
			)
		end
	end

	check(Celebrations.forTier(6).zoom == 5, "T6 zoom is 5 deg")
	for idx = 7, 9 do
		check(Celebrations.forTier(idx).tint ~= nil, ("T%d has rarity tint"):format(idx))
	end
	for idx = 7, 10 do
		check(Celebrations.forTier(idx).hold ~= nil, ("T%d has card hold"):format(idx))
	end
	for idx = 8, 10 do
		check(Celebrations.forTier(idx).dim ~= nil, ("T%d dims the world"):format(idx))
	end
	check(Celebrations.forTier(9).slowmo.scale == 0.1, "T9 slowmo scale is 0.1")
	check(Celebrations.forTier(10).slowmo.scale == 0.1, "T10 slowmo scale is 0.1")
end

-- 7. Every rarity in Config/Rarities maps to an exact tier <= MAX_TIER
for _, r in Rarities.list do
	check(r.tier >= 0 and r.tier <= Celebrations.MAX_TIER, "rarity " .. r.id .. " tier within 0..MAX_TIER")
	check(
		Celebrations.forTier(r.tier) == Celebrations.tiers[r.tier],
		"rarity " .. r.id .. " maps directly to its tier"
	)
end

if failures > 0 then
	print(("Celebrations: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("Celebrations: %d passed"):format(passed))
