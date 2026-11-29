--!strict
-- Unit tests for Shared/LeaderboardRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/LeaderboardRules.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local LeaderboardRules = mock.require(mock.Shared.LeaderboardRules)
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

-- boards
check(#LeaderboardRules.BOARDS == 3, "three boards")
for _, id in { "Richest", "HighestAltitude", "RarestFind" } do
	check(LeaderboardRules.board(id) ~= nil, "board " .. id .. " exists")
end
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
check(LeaderboardRules.rarityColor("RarestFind", sRare) == Rarities.byId.Rare.color, "rarity colour")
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
-- the top rarity still fits
local top = Rarities.list[#Rarities.list]
check(LeaderboardRules.display("RarestFind", #Rarities.list * 1e10 + 5) == top.name, "highest rank displays")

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
