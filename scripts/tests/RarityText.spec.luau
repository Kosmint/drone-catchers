--!strict
-- Unit tests for Shared/RarityText (#708, run with lune).
-- Run from the repo root:  lune run scripts/tests/RarityText.spec.luau

local process = require("@lune/process")
local roblox = require("@lune/roblox")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local ColorContrast = mock.require(mock.Shared.ColorContrast)
local Rarities = mock.require(mock.Shared.Config.Rarities)
local RarityText = mock.require(mock.Shared.RarityText)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function nearColor(a: any, b: any): boolean
	return math.abs(a.R - b.R) < 1e-6 and math.abs(a.G - b.G) < 1e-6 and math.abs(a.B - b.B) < 1e-6
end

local defaultBg = RarityText.DEFAULT_BG
local minContrast = RarityText.MIN_CONTRAST

-- Every rarity in Config/Rarities passes 4.5:1 against the default dark panel background
do
	check(#Rarities.list > 0, "Rarities.list is non-empty")
	for _, rarity in Rarities.list do
		local c = RarityText.color(rarity)
		local ratio = ColorContrast.ratio(c, defaultBg)
		check(
			ratio >= minContrast,
			string.format("%s passes %.1f:1 on default bg (got %.2f)", rarity.id, minContrast, ratio)
		)
	end
end

-- Bright rarities come back unchanged
do
	local brightIds = {
		"Common",
		"Uncommon",
		"Rare",
		"Epic",
		"Legendary",
		"Mythic",
		"Celestial",
		"Astral",
		"Supernova",
		"Quantum",
		"Transcendent",
		"Apex",
		"Hollow",
	}
	for _, id in brightIds do
		local rarity = Rarities.get(id)
		local c = RarityText.color(rarity)
		check(nearColor(c, rarity.color), id .. " stays unchanged")
	end
end

-- Dark rarities (Null, Void, Eclipse, Singularity, Secret, Abyssal, Cosmic) come back readable
do
	local nullRarity = Rarities.get("Null")
	local nullColor = RarityText.color(nullRarity)
	check(ColorContrast.ratio(nullColor, defaultBg) >= minContrast, "Null is readable on default bg")
	check(nearColor(nullColor, nullRarity.color2), "Null falls back to its white color2")

	local voidRarity = Rarities.get("Void")
	local voidColor = RarityText.color(voidRarity)
	check(ColorContrast.ratio(voidColor, defaultBg) >= minContrast, "Void is readable on default bg")
	check(not nearColor(voidColor, voidRarity.color), "Void does not stay near-black")

	for _, id in { "Eclipse", "Singularity", "Secret", "Abyssal" } do
		local rarity = Rarities.get(id)
		local c = RarityText.color(rarity)
		check(nearColor(c, rarity.color2), id .. " uses readable color2")
	end
end

-- Fallback mix toward white when color2 is nil or also too dark
do
	local pureBlack = {
		color = roblox.Color3.fromRGB(0, 0, 0),
		color2 = nil,
	}
	local mixed = RarityText.color(pureBlack)
	local ratio = ColorContrast.ratio(mixed, defaultBg)
	check(ratio >= minContrast, string.format("dark rarity without color2 mixes to >= 4.5:1 (got %.2f)", ratio))

	local bothDark = {
		color = roblox.Color3.fromRGB(5, 5, 10),
		color2 = roblox.Color3.fromRGB(20, 20, 40),
	}
	local mixedBoth = RarityText.color(bothDark)
	local ratioBoth = ColorContrast.ratio(mixedBoth, defaultBg)
	check(
		ratioBoth >= minContrast,
		string.format("dark rarity with dark color2 mixes to >= 4.5:1 (got %.2f)", ratioBoth)
	)
end

-- Custom background parameter is respected
do
	local lighterCard = roblox.Color3.fromRGB(28, 36, 52)
	for _, rarity in Rarities.list do
		local c = RarityText.color(rarity, lighterCard)
		local ratio = ColorContrast.ratio(c, lighterCard)
		check(
			ratio >= minContrast,
			string.format("%s passes %.1f:1 on custom bg (got %.2f)", rarity.id, minContrast, ratio)
		)
	end
end

print(string.format("RarityText: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
