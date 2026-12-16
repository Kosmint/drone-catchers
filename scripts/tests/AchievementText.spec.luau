--!strict
-- Spec for Shared/AchievementText (#907): every tier of every track in Config/Achievements has a
-- "what to do" text, and the texts the lead asked for read exactly as written. Prints every text.
-- Run from the repo root:  lune run scripts/tests/AchievementText.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Achievements = mock.require(mock.Shared.Config.Achievements)
local AchievementText = mock.require(mock.Shared.AchievementText)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- every track, every tier: a text, no leftovers like "nil" or a double space
for _, track in Achievements.tracks do
	for i, tier in track.tiers do
		local text = AchievementText.task(track, tier.goal)
		check(text ~= "", ("%s tier %d (stat %s) has no text"):format(track.id, i, track.stat))
		check(not text:find("nil", 1, true), ("%s tier %d: %q"):format(track.id, i, text))
		check(not text:find("  ", 1, true), ("%s tier %d: double space in %q"):format(track.id, i, text))
		print(("%-22s %-12s %s"):format(track.id, tostring(tier.goal), text))
	end
end

local function expect(trackId: string, goal: number, want: string)
	local track = Achievements.byId[trackId]
	check(track ~= nil, "no track " .. trackId)
	if track then
		local got = AchievementText.task(track, goal)
		check(got == want, ("%s %d: want %q, got %q"):format(trackId, goal, want, got))
	end
end

expect("EngineLevel", 5, "Reach engine level 5")
expect("Catches", 100, "Catch 100 creatures")
expect("Catches", 10_000, "Catch 10K creatures")
expect("Modifiers", 3, "Find 3 different modifiers")
expect("FirstRare", 1, "Catch a Rare creature")
expect("FirstEpic", 1, "Catch an Epic creature")
expect("RiftWalker", 1, "Enter a rift")
expect("RiftWalker", 5, "Enter 5 rifts")
expect("Rift_Static", 1, "Enter a tier 3 rift")
expect("PerfectLaunches", 10, "Make 10 perfect launches")
expect("EventSurvivor", 1, "Fly through a sky event without a single hit")
expect("EventSurvivor", 3, "Fly through 3 sky events without a single hit")
expect("CoinsEarned", 1_000, "Earn 1K coins")
expect("HighDemandSale", 1, "Sell a creature in high demand")

-- a tech track names its tech
local sawTech = false
for _, track in Achievements.tracks do
	if track.stat == "tech" then
		sawTech = true
		local text = AchievementText.task(track, 1)
		check(text == "Install the " .. track.name, ("%s: %q"):format(track.id, text))
	end
end
check(sawTech, "no tech track found")

-- an unknown stat gives no text (so the check above catches a new stat without one)
check(
	AchievementText.task({ id = "X", category = "Skill", name = "X", stat = "unknownStat", tiers = {} } :: any, 1) == "",
	"unknown stat should give an empty text"
)

-- the board shows at most 5 rewards per tier (AchievementBoardController MAX_REWARDS); a sixth
-- would silently disappear. Counted like the board's rewardTiles: coins, essence, each potion, title.
local MAX_REWARDS = 5
for _, track in Achievements.tracks do
	for i, tier in track.tiers do
		local r = tier.reward :: any
		local n = 0
		if r.coins and r.coins > 0 then
			n += 1
		end
		if r.essence and r.essence > 0 then
			n += 1
		end
		if r.potions then
			for _, count in r.potions do
				if count > 0 then
					n += 1
				end
			end
		end
		if r.title then
			n += 1
		end
		check(n <= MAX_REWARDS, ("%s tier %d has %d rewards, the board shows %d"):format(track.id, i, n, MAX_REWARDS))
	end
end

print(("AchievementText: %d passed, %d failed"):format(passed, failures))
if failures > 0 then
	process.exit(1)
end
