--!strict
-- Unit tests for Shared/LeaderboardRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/LeaderboardRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local LeaderboardRules = mock.require(mock.Shared.LeaderboardRules)
local Chapters = mock.require(mock.Shared.Config.Chapters)
local Creatures = mock.require(mock.Shared.Config.Creatures)
local Rarities = mock.require(mock.Shared.Config.Rarities)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- a creature id per rarity, for collections
local idOfRarity: { [string]: string } = {}
for _, c in Creatures.list do
	idOfRarity[c.rarity] = idOfRarity[c.rarity] or c.id
end
check(idOfRarity.Common ~= nil and idOfRarity.Rare ~= nil, "test needs a Common and a Rare creature")

-- boards: BOARDS stays unchanged (same ids, same order); NEXT_BOARDS holds the two prepared boards
local expectedLive = { "Richest", "HighestAltitude", "RarestFind" }
check(#LeaderboardRules.BOARDS == #expectedLive, "BOARDS still has three live boards")
for i, id in expectedLive do
	check(LeaderboardRules.BOARDS[i].id == id, "BOARDS[" .. tostring(i) .. "] is " .. id)
	check(LeaderboardRules.board(id) ~= nil, "board " .. id .. " exists")
end
check(#LeaderboardRules.NEXT_BOARDS == 2, "NEXT_BOARDS has two entries")
check(LeaderboardRules.NEXT_BOARDS[1].id == "MostRifts", "NEXT_BOARDS[1] is MostRifts")
check(LeaderboardRules.NEXT_BOARDS[1].title == "MOST RIFTS", "MostRifts title")
check(LeaderboardRules.NEXT_BOARDS[1].subtitle == "rifts entered", "MostRifts subtitle")
check(LeaderboardRules.NEXT_BOARDS[2].id == "CollectionPct", "NEXT_BOARDS[2] is CollectionPct")
check(LeaderboardRules.NEXT_BOARDS[2].title == "COLLECTION", "CollectionPct title")
check(LeaderboardRules.NEXT_BOARDS[2].subtitle == "book complete", "CollectionPct subtitle")
for _, b in LeaderboardRules.NEXT_BOARDS do
	check(LeaderboardRules.board(b.id) == b, "board() finds NEXT_BOARDS entry " .. b.id)
	check(typeof(b.icon) == "string" and b.icon ~= "", b.id .. " has an icon")
	for _, live in LeaderboardRules.BOARDS do
		check(b.accent ~= live.accent, b.id .. " accent differs from " .. live.id)
	end
end
check(
	LeaderboardRules.NEXT_BOARDS[1].accent ~= LeaderboardRules.NEXT_BOARDS[2].accent,
	"NEXT_BOARDS accents differ from each other"
)
check(LeaderboardRules.board("Nope") == nil, "unknown board -> nil")

-- Richest = lifetime coins earned, not the balance
local data = { coins = 5, stats = { coinsEarned = 1234567.8, bestAltitude = 42.37 }, collection = {} }
check(LeaderboardRules.score("Richest", data) == 1234567, "Richest = floor(coinsEarned)")
check(LeaderboardRules.display("Richest", 1234567) == "1.2M", "Richest display short")
check(LeaderboardRules.score("Richest", { stats = { coinsEarned = 0 / 0 } }) == 0, "NaN coins -> 0")
check(LeaderboardRules.score("Richest", { stats = { coinsEarned = math.huge } }) == 0, "inf coins -> 0")
check(LeaderboardRules.score("Richest", nil) == 0, "nil data -> 0")
check(LeaderboardRules.score("Richest", { stats = "x" }) == 0, "bad stats -> 0")

-- Highest Altitude: tenths of a km, integer
check(LeaderboardRules.score("HighestAltitude", data) == 424, "altitude 42.37 km -> 424 tenths")
check(LeaderboardRules.display("HighestAltitude", 424) == "42.4 km", "altitude display")
check(LeaderboardRules.score("HighestAltitude", { stats = { bestAltitude = -5 } }) == 0, "negative altitude -> 0")

-- Rarest Find
check(LeaderboardRules.score("RarestFind", data) == 0, "empty collection -> 0")
local common = idOfRarity.Common
local rare = idOfRarity.Rare
local c1 = { [common] = { caught = 3, maxStage = 1, firstCaughtAt = 1_700_000_000 } }
local c2 = {
	[common] = { caught = 3, maxStage = 1, firstCaughtAt = 1_700_000_000 },
	[rare] = { caught = 1, maxStage = 1, firstCaughtAt = 1_800_000_000 },
}
local sCommon = LeaderboardRules.score("RarestFind", { collection = c1 })
local sRare = LeaderboardRules.score("RarestFind", { collection = c2 })
check(sCommon > 0, "a Common catch scores")
check(sRare > sCommon, "a Rare beats a Common, even caught later")
check(LeaderboardRules.display("RarestFind", sRare) == Rarities.byId.Rare.name, "display = rarity name")
check(LeaderboardRules.rarityColor("RarestFind", sRare) ~= nil, "rarity colour")
check(LeaderboardRules.rarityColor("Richest", 5) == nil, "no rarity colour on other boards")
local early =
	LeaderboardRules.score("RarestFind", { collection = { [rare] = { caught = 1, firstCaughtAt = 1_700_000_000 } } })
local late =
	LeaderboardRules.score("RarestFind", { collection = { [rare] = { caught = 1, firstCaughtAt = 1_800_000_000 } } })
check(early > late, "same rarity: the earlier first catch wins")
check(math.floor(early) == early and early < 2 ^ 53, "Rarest Find score is an exact integer")
check(
	LeaderboardRules.score("RarestFind", { collection = { [rare] = { caught = 0, firstCaughtAt = 1 } } }) == 0,
	"caught 0 doesn't count"
)
check(
	LeaderboardRules.score("RarestFind", { collection = { NotACreature = { caught = 9 } } }) == 0,
	"unknown creature ignored"
)
-- fixed rarity numbers: every rarity has one, unique, rising with rank (scores are permanent)
local seenNumber: { [number]: boolean } = {}
local prevNumber = 0
local numbersOk = true
for _, r in Rarities.list do
	local n = LeaderboardRules.RARITY_NUMBER[r.id]
	if typeof(n) ~= "number" or seenNumber[n] or n <= prevNumber or n % 1 ~= 0 then
		numbersOk = false
		print("bad RARITY_NUMBER for " .. r.id)
	else
		seenNumber[n] = true
		prevNumber = n
	end
end
check(numbersOk, "RARITY_NUMBER: one unique integer per rarity, rising with rank")
for id in LeaderboardRules.RARITY_NUMBER do
	check(Rarities.byId[id] ~= nil, "RARITY_NUMBER id exists: " .. id)
end
-- the stored scores are permanent: pin every number (add new rarities here, never change one)
local PINNED: { [string]: number } = {
	Common = 10,
	Uncommon = 20,
	Rare = 30,
	Epic = 40,
	Legendary = 50,
	Mythic = 60,
	Celestial = 70,
	Cosmic = 80,
	Astral = 90,
	Galactic = 100,
	Supernova = 110,
	Eclipse = 120,
	Quantum = 130,
	Interdimensional = 140,
	Singularity = 150,
	Void = 160,
	Transcendent = 170,
	Apex = 180,
	Secret = 190,
	Anomalous = 200,
	Flickering = 210,
	Static = 220,
	Echo = 230,
	Mirage = 240,
	Prismatic = 250,
	Abyssal = 260,
	Hollow = 270,
	Null = 280,
}
for id, n in PINNED do
	check(LeaderboardRules.RARITY_NUMBER[id] == n, "RARITY_NUMBER." .. id .. " never changes")
end
local top = Rarities.list[#Rarities.list]
check(
	LeaderboardRules.display("RarestFind", LeaderboardRules.RARITY_NUMBER[top.id] * 1e10 + 5) == top.name,
	"highest rarity displays"
)
check(LeaderboardRules.display("RarestFind", 15 * 1e10) == "-", "unknown number -> '-'")

-- readable colours on the navy screen
local function lum(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end
local allReadable = true
for _, r in Rarities.list do
	local c = LeaderboardRules.rarityColor("RarestFind", LeaderboardRules.RARITY_NUMBER[r.id] * 1e10)
	if not c or lum(c) < LeaderboardRules.MIN_LUMINANCE then
		allReadable = false
		print("unreadable colour for " .. r.id)
	end
end
check(allReadable, "every rarity colour is light enough to read")
check(
	LeaderboardRules.rarityColor("RarestFind", LeaderboardRules.RARITY_NUMBER.Rare * 1e10) == Rarities.byId.Rare.color,
	"a light rarity keeps its own colour"
)

-- missing firstCaughtAt = worst tie-break
local dated =
	LeaderboardRules.score("RarestFind", { collection = { [rare] = { caught = 1, firstCaughtAt = 1_800_000_000 } } })
local undated = LeaderboardRules.score("RarestFind", { collection = { [rare] = { caught = 1 } } })
check(undated > 0 and undated < dated, "no firstCaughtAt loses the tie")

-- QA-touched profiles never score
local touched = {
	stats = { coinsEarned = 1e9, bestAltitude = 99, debugUsed = 1 },
	collection = { [rare] = { caught = 1, firstCaughtAt = 1 } },
	rifts = { seen = { Anomaly = 5 } },
}
for _, id in { "Richest", "HighestAltitude", "RarestFind", "MostRifts", "CollectionPct" } do
	check(LeaderboardRules.score(id, touched) == 0, "debugUsed -> no score on " .. id)
end

-- MostRifts (NEXT_BOARDS)
check(LeaderboardRules.score("MostRifts", {}) == 0, "MostRifts: nil rifts -> 0")
check(LeaderboardRules.score("MostRifts", { rifts = {} }) == 0, "MostRifts: nil seen -> 0")
check(LeaderboardRules.score("MostRifts", { rifts = { seen = {} } }) == 0, "MostRifts: empty seen -> 0")
check(LeaderboardRules.score("MostRifts", { rifts = "bad" }) == 0, "MostRifts: non-table rifts -> 0")
check(LeaderboardRules.score("MostRifts", { rifts = { seen = "bad" } }) == 0, "MostRifts: non-table seen -> 0")
check(
	LeaderboardRules.score("MostRifts", { rifts = { seen = { Anomaly = 3, Flicker = 5, Static = 2 } } }) == 10,
	"MostRifts: sums several rifts"
)
local junkRifts = {
	rifts = {
		seen = {
			Anomaly = 4,
			Flicker = -3,
			Static = 0 / 0,
			Echo = math.huge,
			Mirage = -math.huge,
			Prism = "7" :: any,
			Abyssal = true :: any,
			Hollow = 2.9,
		},
	},
}
local junkScore = LeaderboardRules.score("MostRifts", junkRifts)
check(junkScore == 6 and math.floor(junkScore) == junkScore, "MostRifts: ignores junk and returns integer")
check(LeaderboardRules.display("MostRifts", 0) == "0", "MostRifts display 0")
check(LeaderboardRules.display("MostRifts", 42) == "42", "MostRifts display 42")
check(LeaderboardRules.display("MostRifts", 1234) == "1,234", "MostRifts display 1,234")
check(LeaderboardRules.display("MostRifts", 1234567) == "1,234,567", "MostRifts display 1,234,567")
check(LeaderboardRules.display("MostRifts", 0 / 0) == "0", "MostRifts display NaN -> 0")
check(LeaderboardRules.display("MostRifts", -5) == "0", "MostRifts display negative -> 0")
check(LeaderboardRules.rarityColor("MostRifts", 10) == nil, "no rarity colour on MostRifts")

-- CollectionPct (NEXT_BOARDS)
local allCounted: { string } = {}
local ch1Counted: { string } = {}
local secretId: string? = nil
for _, ch in Chapters.list do
	for _, c in Creatures.inChapter(ch.id) do
		if c.rarity == "Secret" then
			secretId = secretId or c.id
		else
			table.insert(allCounted, c.id)
			if ch.id == 1 then
				table.insert(ch1Counted, c.id)
			end
		end
	end
end
check(#allCounted > 0 and #ch1Counted > 0 and secretId ~= nil, "config has Chapter 1 creatures and a Secret")

check(LeaderboardRules.score("CollectionPct", {}) == 0, "CollectionPct: nil collection -> 0")
check(LeaderboardRules.score("CollectionPct", { collection = {} }) == 0, "CollectionPct: empty book -> 0")

local partialCol = {
	[ch1Counted[1]] = { caught = 2, maxStage = 1, firstCaughtAt = 10 },
	[ch1Counted[2]] = { caught = 1, maxStage = 1, firstCaughtAt = 20 },
}
local expectedPartial = math.floor(2 * 10000 / #allCounted)
check(
	LeaderboardRules.score("CollectionPct", { collection = partialCol }) == expectedPartial,
	"CollectionPct: partial book basis points"
)

local ch1Col: { [string]: any } = {}
for _, cid in ch1Counted do
	ch1Col[cid] = { caught = 1, maxStage = 1, firstCaughtAt = 100 }
end
local ch1Score = LeaderboardRules.score("CollectionPct", { collection = ch1Col })
check(ch1Score == math.floor(#ch1Counted * 10000 / #allCounted), "CollectionPct: full Chapter 1 book")

if secretId then
	check(
		LeaderboardRules.score("CollectionPct", {
			collection = { [secretId] = { caught = 1, maxStage = 1, firstCaughtAt = 50 } },
		}) == 0,
		"CollectionPct: Secret alone stays 0"
	)
	local ch1WithSecret = table.clone(ch1Col)
	ch1WithSecret[secretId] = { caught = 1, maxStage = 1, firstCaughtAt = 50 }
	ch1WithSecret.RobuxPetExample = { caught = 1, maxStage = 1, firstCaughtAt = 50 }
	check(
		LeaderboardRules.score("CollectionPct", { collection = ch1WithSecret }) == ch1Score,
		"CollectionPct: Secret and unknown/Robux ids do not raise percent"
	)
end

local fullCol: { [string]: any } = {}
for _, cid in allCounted do
	fullCol[cid] = { caught = 1, maxStage = 1, firstCaughtAt = 100 }
end
check(LeaderboardRules.score("CollectionPct", { collection = fullCol }) == 10000, "CollectionPct: full book -> 10000")

check(LeaderboardRules.display("CollectionPct", 0) == "0.0%", "CollectionPct display 0")
check(LeaderboardRules.display("CollectionPct", 1234) == "12.3%", "CollectionPct display 1234 -> 12.3%")
check(LeaderboardRules.display("CollectionPct", 9999) == "99.9%", "CollectionPct display 9999 -> 99.9%")
check(LeaderboardRules.display("CollectionPct", 10000) == "100%", "CollectionPct display 10000 -> 100%")
check(LeaderboardRules.display("CollectionPct", 12000) == "100%", "CollectionPct display >10000 clamped to 100%")
check(LeaderboardRules.display("CollectionPct", -10) == "0.0%", "CollectionPct display negative -> 0.0%")
check(LeaderboardRules.rarityColor("CollectionPct", 5000) == nil, "no rarity colour on CollectionPct")

-- throttle
local W = LeaderboardRules.WRITE_INTERVAL
check(LeaderboardRules.shouldWrite(10, nil, nil, 0) == true, "first write allowed")
check(LeaderboardRules.shouldWrite(0, nil, nil, 0) == false, "zero never written")
check(LeaderboardRules.shouldWrite(10, 10, 0, 1000) == false, "same value not rewritten")
check(LeaderboardRules.shouldWrite(9, 10, 0, 1000) == false, "lower value never written")
check(LeaderboardRules.shouldWrite(11, 10, 100, 100 + W - 1) == false, "higher value waits for the interval")
check(LeaderboardRules.shouldWrite(11, 10, 100, 100 + W) == true, "higher value after the interval")
check(LeaderboardRules.shouldWrite(11, 10, 100, 101, true) == true, "forced (leaving) write skips the interval")
check(LeaderboardRules.shouldWrite(10, 10, 100, 101, true) == false, "forced write still needs a higher value")

-- keys
check(LeaderboardRules.key(123) == "u_123", "key format")
check(LeaderboardRules.userIdFromKey("u_123") == 123, "key round trip")
check(LeaderboardRules.userIdFromKey("x_123") == nil, "bad key -> nil")
check(LeaderboardRules.userIdFromKey("u_12a") == nil, "non-numeric key -> nil")

print(("LeaderboardRules: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
