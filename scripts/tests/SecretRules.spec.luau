--!strict
-- Unit tests for Config/Secrets + Shared/SecretRules (Stage 11 #593, run with lune).
-- Run from the repo root:  lune run scripts/tests/SecretRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Secrets = mock.require(mock.Shared.Config.Secrets)
local SecretRules = mock.require(mock.Shared.SecretRules)
local Chapters = mock.require(mock.Shared.Config.Chapters)
local SkyEvents = mock.require(mock.Shared.Config.SkyEvents)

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

-- config: one secret per chapter, unique ids, zone and event exist and match the chapter
do
	check(#Secrets.list == 2, "two secrets")
	check(Secrets.byChapter[1] ~= nil and Secrets.byChapter[1].id == "HushLantern", "chapter 1 secret")
	check(Secrets.byChapter[2] ~= nil and Secrets.byChapter[2].id == "RedHollowMoth", "chapter 2 secret")
	check(Secrets.MAX_LUCK == 4, "luck cap is 4")
	check(table.isfrozen(Secrets.list) and table.isfrozen(Secrets.byId), "config is frozen")
	local seen: { [string]: boolean } = {}
	for _, s in Secrets.list do
		check(not seen[s.id], s.id .. " id is unique")
		seen[s.id] = true
		check(Secrets.byId[s.id] == s, s.id .. " in byId")
		check(s.odds == 2000, s.id .. " base odds 1 in 2000")
		local chapter = Chapters.get(s.chapter)
		local zoneOk = false
		for _, z in chapter.zones do
			if z.id == s.zone then
				zoneOk = true
			end
		end
		check(zoneOk, s.id .. " zone " .. s.zone .. " is in chapter " .. s.chapter)
		local ev = SkyEvents.byId[s.event]
		check(ev ~= nil, s.id .. " event " .. s.event .. " exists")
		if ev then
			check(ev.chapter == s.chapter, s.id .. " event is in the same chapter")
			local inZone = #ev.zones == 0
			for _, z in ev.zones do
				if z == s.zone then
					inZone = true
				end
			end
			check(inZone, s.id .. " event can happen in the secret's zone")
		end
	end
end

-- eligible
do
	check(SecretRules.eligible(1, "EdgeOfSpace", { "AuroraNight" }) == "HushLantern", "ch1 zone + event")
	check(
		SecretRules.eligible(1, "EdgeOfSpace", { "StarShower", "AuroraNight" }) == "HushLantern",
		"event among others"
	)
	check(SecretRules.eligible(2, "MoonApproach", { "BloodMoon" }) == "RedHollowMoth", "ch2 zone + event")
	check(SecretRules.eligible(1, "SunsetHeights", { "AuroraNight" }) == nil, "wrong zone")
	check(SecretRules.eligible(2, "EdgeOfSpace", { "AuroraNight" }) == nil, "wrong chapter")
	check(SecretRules.eligible(1, "EdgeOfSpace", { "StarShower" }) == nil, "event missing")
	check(SecretRules.eligible(1, "EdgeOfSpace", {}) == nil, "empty list")
	check(SecretRules.eligible(1, "EdgeOfSpace", nil :: any) == nil, "nil list")
	check(SecretRules.eligible(9, "EdgeOfSpace", { "AuroraNight" }) == nil, "unknown chapter")
	check(SecretRules.eligible(1, nil :: any, { "AuroraNight" }) == nil, "nil zone")
	check(SecretRules.eligible(nil :: any, "EdgeOfSpace", { "AuroraNight" }) == nil, "nil chapter")
	check(SecretRules.eligible(0 / 0, "EdgeOfSpace", { "AuroraNight" }) == nil, "NaN chapter")
end

-- effectiveOdds
do
	check(SecretRules.effectiveOdds(2000, 1) == 2000, "luck 1")
	check(SecretRules.effectiveOdds(2000, 2) == 1000, "luck 2")
	check(SecretRules.effectiveOdds(2000, 10) == 500, "luck capped at 4")
	for _, junk in { 0, -5, nan, math.huge, -math.huge, 0.5 } do
		check(SecretRules.effectiveOdds(2000, junk) == 2000, "junk or low luck " .. tostring(junk) .. " -> 2000")
	end
	check(SecretRules.effectiveOdds(2000, nil) == 2000, "nil luck -> 2000")
	check(SecretRules.effectiveOdds(2, 4) == 1, "never below 1")
	check(SecretRules.effectiveOdds(nan, 1) == math.huge, "NaN odds never roll")
	check(SecretRules.effectiveOdds(0, 1) == math.huge, "zero odds never roll")
end

-- roll
do
	local function const(v: number): () -> number
		return function(): number
			return v
		end
	end
	check(SecretRules.roll("HushLantern", 1, const(0)) == true, "rng 0 hits")
	check(SecretRules.roll("HushLantern", 1, const(0.9999)) == false, "rng 0.9999 misses")
	check(SecretRules.roll("HushLantern", 1, const(1 / 2000 - 1e-9)) == true, "just under 1/2000 hits")
	check(SecretRules.roll("HushLantern", 1, const(1 / 2000)) == false, "exactly 1/2000 misses")
	check(SecretRules.roll("HushLantern", 4, const(1 / 500 - 1e-9)) == true, "luck 4 -> 1/500")
	check(SecretRules.roll("HushLantern", 99, const(1 / 500)) == false, "luck cap holds")
	check(SecretRules.roll(nil, 1, const(0)) == false, "nil id")
	check(SecretRules.roll("Nope", 1, const(0)) == false, "unknown id")
	check(SecretRules.roll("HushLantern", 1, nil :: any) == false, "nil rng")
	check(SecretRules.roll("HushLantern", 1, const(nan)) == false, "NaN rng")
	check(SecretRules.roll("HushLantern", 1, const(-1)) == false, "negative rng")
	check(SecretRules.roll("HushLantern", 1, const(1)) == false, "rng 1 is out of range")
	check(SecretRules.roll("HushLantern", 1, const(math.huge)) == false, "inf rng")
	local okThrow, hitThrow = pcall(SecretRules.roll, "HushLantern", 1, function(): number
		error("boom")
	end)
	check(okThrow and hitThrow == false, "throwing rng -> false, no error")
	check(SecretRules.roll("HushLantern", nan, const(1 / 2000 - 1e-9)) == true, "NaN luck counts as 1 (hit)")
	check(SecretRules.roll("HushLantern", nan, const(1 / 2000)) == false, "NaN luck counts as 1 (miss)")
	check(SecretRules.roll("HushLantern", -3, const(1 / 1000)) == false, "negative luck gives no bonus")
end

-- distribution: 200000 rolls at luck 1 hit about 100 times (deterministic LCG)
do
	local state = 7
	local function lcg(): number
		state = (state * 1103515245 + 12345) % 2147483648
		return state / 2147483648
	end
	local hits = 0
	for _ = 1, 200000 do
		if SecretRules.roll("HushLantern", 1, lcg) then
			hits += 1
		end
	end
	check(hits >= 60 and hits <= 140, ("200000 rolls -> %d hits, want 60..140"):format(hits))
end

print(string.format("SecretRules: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
