--!strict
-- Unit tests for the audio rules in Config/Audio (humans, 2026-12-01; run with lune):
--   every one-shot has maxDuration + fadeOut; effects <= 2 s, celebrations <= 3 s;
--   flight music is one continuous track (no per-mood or per-zone tracks);
--   the mood only scales the music (levels in (0, 1], a fade and a hold of at least 20 s);
--   catch, claim and expansion sounds are all distinct from each other's keys and exist.
-- Run from the repo root:  lune run scripts/tests/AudioConfig.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Audio = mock.require(Shared.Config.Audio)
local Celebrations = mock.require(Shared.Config.Celebrations)
local Expansions = mock.require(Shared.Config.Expansions)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local EFFECT_MAX = 2
local CELEBRATION_MAX = 3

-- 1. every one-shot: maxDuration and fadeOut, within its class limit
for key, def in Audio.sfx do
	local limit = if Audio.celebrations[key] then CELEBRATION_MAX else EFFECT_MAX
	check(type(def.maxDuration) == "number" and def.maxDuration > 0, key .. " has a maxDuration")
	check(def.maxDuration <= limit, ("%s maxDuration %.2f <= %.1f s"):format(key, def.maxDuration, limit))
	check(
		type(def.fadeOut) == "number" and def.fadeOut > 0 and def.fadeOut < def.maxDuration,
		key .. " has a fadeOut shorter than its maxDuration"
	)
	check(def.id == "" or string.match(def.id, "^rbxassetid://%d+$") ~= nil, key .. " id is rbxassetid://<n> or empty")
	if def.volume ~= nil then
		check(def.volume > 0 and def.volume <= 1, key .. " volume in (0, 1]")
	end
end

-- 2. a music track is never a one-shot
local musicIds: { [string]: boolean } = {}
for _, id in Audio.music do
	musicIds[id] = true
end
for key, def in Audio.sfx do
	check(not musicIds[def.id], key .. " does not reuse a music track")
end

-- 3. flight music: one track, no mood or zone sets
check(type(Audio.music.flight) == "string" and Audio.music.flight ~= "", "music.flight is set")
check(type(Audio.music.base) == "string" and Audio.music.base ~= "", "music.base is set")
for k, v in Audio.music do
	check(type(v) == "string", "music." .. tostring(k) .. " is a single id, not a per-mood set")
end
-- per-chapter flight tracks: "flight<N>" for a chapter that exists (#118)
local Chapters = mock.require(Shared.Config.Chapters)
for k, v in Audio.music do
	local n = string.match(tostring(k), "^flight(%d+)$")
	if n then
		check(Chapters.list[tonumber(n) :: number] ~= nil, "music." .. tostring(k) .. " is for a real chapter")
		check(string.match(v, "^rbxassetid://%d+$") ~= nil, "music." .. tostring(k) .. " is rbxassetid://<n>")
	end
end
-- loop ends: only for music tracks, positive seconds
for id, t in Audio.musicLoopEnd do
	check(musicIds[id] == true, "musicLoopEnd " .. id .. " is a music track")
	check(type(t) == "number" and t > 10 and t < 600, "musicLoopEnd " .. id .. " is a time in seconds (10..600)")
end

-- 4. the mood only scales the music
for _, mood in { "calm", "tension", "danger" } do
	local v = Audio.musicMood[mood]
	check(type(v) == "number" and v > 0 and v <= 1, "musicMood." .. mood .. " in (0, 1]")
end
check(Audio.musicMood.calm == 1, "calm plays the music at full level")
check(Audio.musicMood.danger <= Audio.musicMood.tension, "danger is not louder than tension")
check(Audio.musicMoodFade >= 1, "mood changes ease over at least 1 s")
check(Audio.musicMoodHold >= 20, "a mood level holds at least 20 s")

-- 4a. every zone of every chapter has an ambience loop; gains in (0, 1] (#403)
for _, ch in Chapters.list do
	for _, z in ch.zones do
		local id = (Audio.ambience :: any)[z.id]
		check(type(id) == "string" and string.match(id, "^rbxassetid://%d+$") ~= nil, "ambience." .. z.id .. " is set")
	end
end
for zone, g in Audio.ambienceGain do
	check((Audio.ambience :: any)[zone] ~= nil, "ambienceGain." .. zone .. " is a zone with ambience")
	check(type(g) == "number" and g > 0 and g <= 1, "ambienceGain." .. zone .. " in (0, 1]")
end

-- 4b. every music track has a gain in (0, 1]
for key in Audio.music do
	local g = (Audio.musicGain :: any)[key]
	check(type(g) == "number" and g > 0 and g <= 1, "musicGain." .. tostring(key) .. " in (0, 1]")
end

-- 5. every celebration tier and every reward has its own existing key
for tier = 0, 5 do
	local c = Celebrations.tiers[tier]
	local key = c and c.sound
	if key then
		check(Audio.sfx[key] ~= nil, ("celebration tier %d sound %s exists"):format(tier, key))
	end
end
for _, key in { "EvolutionClaim", "FusionClaim", "BrewClaim", "ExpansionBuilt", "TriumphSting" } do
	check(Audio.sfx[key] ~= nil and Audio.sfx[key].id ~= "", key .. " exists with an id")
	check(Audio.celebrations[key] == true, key .. " is a celebration (<= 3 s)")
end
check(Audio.sfx[Expansions.audioKey] ~= nil, "Expansions.audioKey points at an sfx")
local claimIds: { [string]: string } = {}
for _, key in { "EvolutionClaim", "FusionClaim", "BrewClaim" } do
	local id = Audio.sfx[key].id
	check(claimIds[id] == nil, key .. " has its own sound (not shared with " .. tostring(claimIds[id]) .. ")")
	claimIds[id] = key
	for _, catchKey in { "CatchT3", "CatchT4", "CatchT5" } do
		check(Audio.sfx[catchKey].id ~= id, key .. " does not borrow " .. catchKey)
	end
end

-- 6. the zero-g glide loop is quiet
local glide = Audio.loops.ZeroGGlide
check(glide ~= nil and glide.id ~= "", "loops.ZeroGGlide is set")
check(glide ~= nil and glide.volume > 0 and glide.volume <= 0.25, "loops.ZeroGGlide is quiet (<= 0.25)")

if failures > 0 then
	print(("AudioConfig: %d failure(s)"):format(failures))
	process.exit(1)
end
print("AudioConfig: all tests passed")
