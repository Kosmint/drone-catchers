--!strict
-- Unit tests for Chapter 2 art ids (Config/SkyEvents + SkyEventArt + SkyArt.ch2 + ZoneLighting).
-- Run from the repo root:  lune run scripts/tests/Ch2Art.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local SkyEvents = mock.require(Shared.Config.SkyEvents)
local SkyEventArt = mock.require(Shared.Config.SkyEventArt)
local SkyArt = mock.require(Shared.Config.SkyArt)
local ZoneLighting = mock.require(Shared.Config.ZoneLighting)
local Chapters = mock.require(Shared.Config.Chapters)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local ASSET_PATTERN = "^rbxassetid://%d+$"

local function isAssetId(s: string): boolean
	return string.match(s, ASSET_PATTERN) ~= nil
end

local function isPosInt(v: any): boolean
	return type(v) == "number" and v > 0 and v == math.floor(v)
end

-- 1. every sky event has an icon and an accent colour; every icon is a valid asset id
for _, e in SkyEvents.list do
	check(SkyEventArt.icons[e.id] ~= nil, e.id .. ": icon exists")
	check(SkyEventArt.colors[e.id] ~= nil, e.id .. ": colour exists")
end
for id, icon in SkyEventArt.icons do
	check(type(icon) == "string" and isAssetId(icon), "icons[" .. id .. "] is an rbxassetid")
end
for id, col in SkyEventArt.colors do
	check(typeof(col) == "Color3", "colors[" .. id .. "] is a Color3")
end

-- 2. every event sprite is a valid image with positive integer pixel sizes
local CH2_SPRITES = { "nebula", "flare", "comet", "eclipse", "bloodMoon" }
for name, s in SkyEventArt.sprites do
	check(
		type(s.image) == "string" and (s.image == "" or isAssetId(s.image)),
		"sprites[" .. name .. '].image is "" or an rbxassetid'
	)
	check(isPosInt(s.pxW), "sprites[" .. name .. "].pxW is a positive integer")
	check(isPosInt(s.pxH), "sprites[" .. name .. "].pxH is a positive integer")
end
for _, name in CH2_SPRITES do
	local s = SkyEventArt.sprites[name]
	check(s ~= nil, "sprites[" .. name .. "] exists")
	check(s ~= nil and s.image ~= "", "sprites[" .. name .. '] is uploaded (not "")')
end

-- 3. Chapter 2 sky
local ch2 = SkyArt.ch2
check(ch2 ~= nil, "SkyArt.ch2 exists")
if ch2 then
	check(#ch2.sky >= 2, "ch2.sky has at least 2 stops")
	local prevA = -math.huge
	for i, stop in ch2.sky do
		check(typeof(stop.top) == "Color3", "ch2.sky[" .. i .. "].top is a Color3")
		check(typeof(stop.bot) == "Color3", "ch2.sky[" .. i .. "].bot is a Color3")
		check(type(stop.a) == "number" and stop.a >= prevA, "ch2.sky[" .. i .. "].a is ascending")
		prevA = stop.a
	end
	for _, name in { "moon", "station", "dustGlow" } do
		local el = ch2[name]
		check(el ~= nil and isAssetId(el.image), "ch2." .. name .. ".image is an rbxassetid")
		check(el ~= nil and isPosInt(el.pxW), "ch2." .. name .. ".pxW is a positive integer")
		check(el ~= nil and isPosInt(el.pxH), "ch2." .. name .. ".pxH is a positive integer")
	end
	check(#ch2.satellites == 2, "ch2.satellites has 2 entries")
	for i, sat in ch2.satellites do
		check(isAssetId(sat.image), "ch2.satellites[" .. i .. "].image is an rbxassetid")
		check(isPosInt(sat.pxW), "ch2.satellites[" .. i .. "].pxW is a positive integer")
		check(isPosInt(sat.pxH), "ch2.satellites[" .. i .. "].pxH is a positive integer")
	end
	local m = ch2.moon
	check(
		m ~= nil and type(m.radiusPx) == "number" and m.radiusPx > 0 and m.radiusPx <= m.pxW / 2,
		"ch2.moon.radiusPx is > 0 and <= half of pxW"
	)
	check(#ch2.rocks >= 3, "ch2.rocks has at least 3 entries")
	local seenRocks: { [string]: boolean } = {}
	for i, rock in ch2.rocks do
		check(type(rock) == "string" and isAssetId(rock), "ch2.rocks[" .. i .. "] is an rbxassetid")
		check(not seenRocks[rock], "ch2.rocks[" .. i .. "] is unique")
		seenRocks[rock] = true
	end
end

-- 4. every Chapter 2 zone has a lighting preset
for _, z in Chapters.get(2).zones do
	check(ZoneLighting.presets[z.id] ~= nil, "ZoneLighting.presets[" .. z.id .. "] exists")
end

-- 5. no asset id shared between SkyArt.ch2 and SkyEventArt
local ch2Ids: { [string]: boolean } = {}
local function addCh2Id(img: any)
	if type(img) == "string" and img ~= "" then
		local n = string.match(img, "^rbxassetid://(%d+)$")
		if n ~= nil then
			ch2Ids[n] = true
		end
	end
end
if ch2 then
	addCh2Id(ch2.moon.image)
	addCh2Id(ch2.station.image)
	addCh2Id(ch2.dustGlow.image)
	for _, sat in ch2.satellites do
		addCh2Id(sat.image)
	end
	for _, rock in ch2.rocks do
		addCh2Id(rock)
	end
end
local function checkNotShared(img: any, where: string)
	if type(img) == "string" and img ~= "" then
		local n = string.match(img, "^rbxassetid://(%d+)$")
		if n ~= nil then
			check(ch2Ids[n] == nil, where .. " id " .. n .. " is not shared with SkyArt.ch2")
		end
	end
end
for id, icon in SkyEventArt.icons do
	checkNotShared(icon, "icons[" .. id .. "]")
end
for name, s in SkyEventArt.sprites do
	checkNotShared(s.image, "sprites[" .. name .. "]")
end

if failures > 0 then
	print(("Ch2Art: %d test(s) failed"):format(failures))
	process.exit(1)
end
print("Ch2Art: all tests passed")
