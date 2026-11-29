--!strict
-- Unit tests for Shared/SfxLimiter and Config/Audio catch settings (#244, run with lune).
-- Run from the repo root:  lune run scripts/tests/SfxLimiter.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local SfxLimiter = mock.require(Shared.SfxLimiter)
local Audio = mock.require(Shared.Config.Audio)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function approx(a: number, b: number): boolean
	return math.abs(a - b) < 1e-6
end

-- Config/Audio catch sound settings (#244)
for _, key in { "CatchT0", "CatchT1", "CatchT2" } do
	local def = Audio.sfx[key]
	check(def ~= nil and def.id ~= "", key .. " exists with non-empty id")
	check(def.volume ~= nil and def.volume <= 0.6 and def.volume > 0, key .. " volume lowered")
	check(def.maxDuration ~= nil and def.maxDuration > 0 and def.maxDuration <= 0.6, key .. " maxDuration <= 0.6 s")
	check(def.fadeOut ~= nil and def.fadeOut > 0 and def.fadeOut < (def.maxDuration :: number), key .. " has fadeOut")
end

-- 1. Per-key 0.25 s cooldown
do
	local limiter = SfxLimiter.new()
	local ok1, p1 = limiter:request("Click", 0)
	check(ok1 and approx(p1, 1), "first play at t=0 allowed with pitch 1")

	local ok2 = limiter:request("Click", 0.1)
	check(not ok2, "blocked at 0.1 s (< 0.25 s)")

	local ok3 = limiter:request("Click", 0.24)
	check(not ok3, "blocked at 0.24 s (< 0.25 s)")

	local ok4, p4 = limiter:request("Click", 0.25)
	check(ok4 and approx(p4, 1), "allowed again at exactly 0.25 s")
	check(limiter:activeCount("Click") == 2, "two active copies tracked")
end

-- 2. Max 2 concurrent per key & release frees a slot
do
	local limiter = SfxLimiter.new()
	check((limiter:request("WindGust", 1.0)), "copy 1 allowed")
	check((limiter:request("WindGust", 1.5)), "copy 2 allowed")
	check(limiter:activeCount("WindGust") == 2, "active count is 2")

	-- Past cooldown, still blocked by concurrency cap
	local ok3 = limiter:request("WindGust", 2.0)
	check(not ok3, "copy 3 blocked while 2 are active")
	check(limiter:activeCount("WindGust") == 2, "denied request does not increment active")

	-- Release frees one slot
	limiter:release("WindGust")
	check(limiter:activeCount("WindGust") == 1, "release decrements active to 1")
	check((limiter:request("WindGust", 2.0)), "copy allowed right after release")
	check(limiter:activeCount("WindGust") == 2, "active count back to 2")

	-- Extra releases never go negative or error
	limiter:release("WindGust")
	limiter:release("WindGust")
	limiter:release("WindGust")
	limiter:release("NeverPlayed")
	check(limiter:activeCount("WindGust") == 0, "active clamped at 0")
end

-- 3. Separate keys do not block each other
do
	local limiter = SfxLimiter.new()
	check((limiter:request("WindGust", 5.0)), "WindGust starts")
	check((limiter:request("Click", 5.0)), "Click allowed at same timestamp")
	check((limiter:request("HullHit", 5.05)), "HullHit allowed during WindGust cooldown")
	check((limiter:request("CatchT0", 5.05)), "CatchT0 allowed alongside other SFX")
	check((limiter:request("CatchT3", 5.05)), "CatchT3 not blocked by low-tier multi-catch")
	check(not (limiter:request("WindGust", 5.1)), "WindGust still on its own cooldown")
end

-- 4. Multi-catch: one sound per ~0.4 s window, rising pitch steps and 1.2 cap
do
	local limiter = SfxLimiter.new()

	-- Single catches spaced 0.45 s apart step pitch by +0.04 up to 1.20
	local expectedPitches = { 1.00, 1.04, 1.08, 1.12, 1.16, 1.20, 1.20 }
	local t = 10.0
	for i, want in expectedPitches do
		local ok, pitch = limiter:request("CatchT0", t)
		check(ok, ("step %d allowed at t=%.2f"):format(i, t))
		check(approx(pitch, want), ("step %d pitch %.2f == %.2f"):format(i, pitch, want))
		limiter:release("CatchT0")
		t += 0.45
	end

	-- Quiet gap (> 1.0 s) resets the pitch streak back to 1.00
	local okReset, pitchReset = limiter:request("CatchT0", t + 2.0)
	check(okReset and approx(pitchReset, 1.0), "pitch resets to 1.0 after quiet gap")
end

-- 5. Swarm multi-catch: 10 catches within 1 second -> 1-2 soft sounds with rising pitch
do
	local limiter = SfxLimiter.new()

	-- Tight swarm of 5 at t=0..0.20 -> only 1 sound plays across CatchT0/CatchT1/CatchT2
	local played = 0
	local pitches: { number } = {}
	local keys = { "CatchT0", "CatchT1", "CatchT2", "CatchT0", "CatchT1" }
	for i, k in keys do
		local ok, pitch = limiter:request(k, (i - 1) * 0.05)
		if ok then
			played += 1
			table.insert(pitches, pitch)
		end
	end
	check(played == 1, "5 rapid CatchT0-T2 catches play exactly 1 sound")
	check(approx(pitches[1], 1.0), "first swarm sound has pitch 1.0")

	-- Second swarm of 5 lands at t=0.45..0.65 (still within 1 s)
	limiter:release("CatchT0")
	for i, k in keys do
		local ok, pitch = limiter:request(k, 0.45 + (i - 1) * 0.05)
		if ok then
			played += 1
			table.insert(pitches, pitch)
		end
	end
	check(played == 2, "10 catches across 0.7 s play 2 sounds total")
	check(approx(pitches[2], 1.2), "second swarm sound reflects accumulated count and caps at 1.2")
end

-- 6. Reset clears state cleanly
do
	local limiter = SfxLimiter.new()
	check((limiter:request("Click", 0)), "Click plays before reset")
	check(not (limiter:request("Click", 0.05)), "Click blocked before reset")
	limiter:reset()
	check(limiter:activeCount("Click") == 0, "reset clears active counts")
	check((limiter:request("Click", 0.05)), "Click allowed immediately after reset")
end

-- 7. Custom config overrides
do
	local limiter = SfxLimiter.new({
		cooldown = 0.5,
		maxConcurrent = 1,
		multiCatchKeys = { CustomCatch = true },
		multiCatchWindow = 0.3,
		multiCatchReset = 0.8,
		pitchStep = 0.1,
		maxPitch = 1.25,
	})
	check((limiter:request("Beep", 0)), "custom: Beep allowed at 0")
	check(not (limiter:request("Beep", 0.4)), "custom: Beep blocked at 0.4 (< 0.5)")
	check(not (limiter:request("Beep", 0.6)), "custom: maxConcurrent=1 blocks second copy")
	limiter:release("Beep")
	check((limiter:request("Beep", 0.6)), "custom: Beep allowed after release")

	local okA, pA = limiter:request("CustomCatch", 0)
	check(okA and approx(pA, 1.0), "custom multi-catch 1")
	limiter:release("CustomCatch")
	check(not (limiter:request("CustomCatch", 0.1)), "custom multi-catch blocked inside 0.3 s")
	local okB, pB = limiter:request("CustomCatch", 0.3)
	check(okB and approx(pB, 1.2), "custom multi-catch pitch steps by 0.1 (n=3 -> 1.2)")
	limiter:release("CustomCatch")
	local okC, pC = limiter:request("CustomCatch", 0.6)
	check(okC and approx(pC, 1.25), "custom multi-catch pitch capped at 1.25")
end

-- 8. Invalid / empty inputs
do
	local limiter = SfxLimiter.new()
	local okEmpty, pEmpty = limiter:request("", 0)
	check(not okEmpty and approx(pEmpty, 1), "empty key refused")
	local okNan, pNan = limiter:request("Click", 0 / 0)
	check(not okNan and approx(pNan, 1), "NaN timestamp refused")
end

if failures > 0 then
	print(("SfxLimiter: %d failure(s)"):format(failures))
	process.exit(1)
end
print("SfxLimiter: all tests passed")
