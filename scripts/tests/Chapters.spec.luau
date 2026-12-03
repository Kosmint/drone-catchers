--!strict
-- Chapters config (#451): sunlight is all or none per chapter, because
-- ExpeditionService.drainFloorFor applies the sunlight drain cut to the whole run.
-- Run from the repo root:  lune run scripts/tests/Chapters.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Chapters = mock.require(mock.Shared.Config.Chapters)

local failures = 0
local passes = 0
local function check(cond: boolean, msg: string)
	if cond then
		passes += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

for _, chapter in Chapters.list do
	local sunlit = 0
	for _, z in chapter.zones do
		if z.sunlight then
			sunlit += 1
		end
	end
	check(sunlit == 0 or sunlit == #chapter.zones, `chapter {chapter.id}: sunlight must be on every zone or none`)
end

print(`Chapters: {passes} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
