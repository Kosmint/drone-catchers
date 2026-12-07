--!strict
-- Shared/SkinFxStyle (Stage 12 #656), run with lune:
--   lune run scripts/tests/SkinFxStyle.spec.luau
-- Every style a Config/Skins preset uses has a look; Default keeps today's look; accent keys exist
-- in Config/Audio.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Skins = mock.require(Shared.Config.Skins)
local Audio = mock.require(Shared.Config.Audio)
local Style = mock.require(Shared.SkinFxStyle)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

for slot, byId in Skins.PRESETS do
	for id, preset in byId do
		if slot == "trail" then
			check(Style.TRAIL_STYLES[preset.style] ~= nil, `trail style {preset.style} ({id}) has a look`)
		elseif slot == "capture" then
			check(Style.CAPTURE_STYLES[preset.style] ~= nil, `capture style {preset.style} ({id}) has a look`)
		elseif slot == "sound" then
			check(
				preset.style == "none" or Style.ACCENT_STYLES[preset.style] ~= nil,
				`sound style {preset.style} ({id}) has an accent`
			)
			check(type(preset.pitch) == "number", `sound preset {id} has a pitch`)
		end
	end
end

check(Style.trail("smoke").lifeMin == 0.25 and Style.trail("smoke").lifeMax == 0.45, "smoke trail = today's thruster")
check(Style.trail("nope") == Style.trail("smoke"), "unknown trail style falls back to smoke")
check(Style.capture("nope") == Style.capture("pop"), "unknown capture style falls back to pop")
check(Style.accentKey("rocket", "none") == nil, "none: no accent")
check(Style.accentKey("drone", "nope") == nil, "unknown sound style: no accent")
local IN_USE = { LaunchIgnition = true, LaunchRumble = true, LaunchCountdown = true }
local MULTI_CATCH = { CatchT0 = true, CatchT1 = true, CatchT2 = true, CatchT3 = true, CatchT4 = true, CatchT5 = true }
local CLASH_KEYS = {
	"LaunchIgnition",
	"LaunchRumble",
	"LaunchCountdown",
	"CatchT0",
	"CatchT1",
	"CatchT2",
	"CatchT3",
	"CatchT4",
	"CatchT5",
	"WindGustTelegraph",
}
for style, keys in Style.ACCENT_STYLES do
	for _, key in { keys.rocket, keys.drone } do
		local def = Audio.sfx[key]
		check(def ~= nil and def.id ~= "", `accent {style} -> {key} is a real sound`)
		check(not IN_USE[key] and not MULTI_CATCH[key], `accent {style} -> {key} is not a launch/catch key`)
		for _, other in CLASH_KEYS do
			local o = Audio.sfx[other]
			check(def == nil or o == nil or def.id ~= o.id, `accent {style} -> {key} asset differs from {other}`)
		end
	end
end

print(`SkinFxStyle: {passed} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
