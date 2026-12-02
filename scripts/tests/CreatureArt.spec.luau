--!strict
-- Unit tests for creature art parity: Config/Creatures vs art/creatures-fable.
-- Run from the repo root:  lune run scripts/tests/CreatureArt.spec.luau
-- Exits with code 1 if a test fails.

local fs = require("@lune/fs")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Creatures = mock.require(mock.Shared.Config.Creatures)
local Chapters = mock.require(mock.Shared.Config.Chapters)

local PY_DIR = "art/creatures-fable/creatures"
local OUT_DIR = "art/creatures-fable/out"

local failures = 0
local skips = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function skip(msg: string)
	skips += 1
	print("skip: " .. msg)
end

-- The <name> field on its own line, e.g. `ID = "CloudPuff"`.
local function fieldValue(source: string, name: string): string?
	return string.match(source, "[\r\n][ \t]*" .. name .. '[ \t]*=[ \t]*"([^"]*)"')
end

-- A missing art file is a skip for Chapter 2 (its art lands with #387), a failure otherwise.
local function requireFile(path: string, chapter: number, missingMsg: string): boolean
	if fs.isFile(path) then
		return true
	end
	-- TODO(#387): Chapter 2 creature art lands with PR #387. Once it merges, delete the skip
	-- below so a missing file always fails.
	if chapter == 2 then
		skip(missingMsg .. " (Chapter 2, waiting for #387)")
	else
		check(false, missingMsg)
	end
	return false
end

-- 1-4. every non-conditional creature has a Blender script with the right id and rarity,
-- and a built parts json.
for _, c in Creatures.list do
	if c.condition ~= nil then
		continue
	end
	local chapter = Chapters.zoneChapter[c.zone] or 0
	local pyPath = PY_DIR .. "/" .. c.id .. ".py"
	local partsPath = OUT_DIR .. "/" .. c.id .. ".parts.json"

	if requireFile(pyPath, chapter, c.id .. ": missing " .. pyPath) then
		local source = fs.readFile(pyPath)
		local idVal = fieldValue(source, "ID")
		check(idVal == c.id, c.id .. ': ID line is "' .. tostring(idVal) .. '", expected "' .. c.id .. '"')
		local rarityVal = fieldValue(source, "RARITY")
		check(
			rarityVal == c.rarity,
			c.id .. ': RARITY line is "' .. tostring(rarityVal) .. '", expected "' .. c.rarity .. '"'
		)
	end
	requireFile(partsPath, chapter, c.id .. ": missing " .. partsPath)
end

-- the other way round: every art script names a creature in the roster
for _, entry in fs.readDir(PY_DIR) do
	if entry ~= "__init__.py" and string.sub(entry, -3) == ".py" then
		local id = string.sub(entry, 1, -4)
		check(Creatures.byId[id] ~= nil, entry .. " names a creature not in Creatures.byId")
	end
end

if failures > 0 then
	print(("%d test(s) failed, %d skipped"):format(failures, skips))
	process.exit(1)
end
print(("CreatureArt: all tests passed (%d skipped)"):format(skips))
