--!strict
-- AchievementText (#907): what a child has to do for an achievement tier, in plain words
-- ("Catch 100 creatures", "Enter a tier 3 rift"). Display only: goals and rewards stay in
-- Config/Achievements. Pure (no Roblox services) so lune can test it.
--
--   AchievementText.task(track, goal) -> string   ("" when the track's stat has no text yet)
--
-- A rift track names the rift by its number in Config/Rifts, never by its name (it may still be a
-- secret). Covered by scripts/tests/AchievementText.spec.luau: every track of Config/Achievements
-- must have a text.

local Achievements = require(script.Parent.Config.Achievements)
local NumberFormat = require(script.Parent.Util.NumberFormat)
local Rifts = require(script.Parent.Config.Rifts)
local Tech = require(script.Parent.Config.Tech)

type Track = Achievements.Track

local AchievementText = {}

-- "a" / "an" for a word
local function article(word: string): string
	return if word:sub(1, 1):lower():match("[aeiou]") then "an" else "a"
end

-- "a creature" for one, "100 creatures" for more
local function amount(goal: number, one: string, many: string): string
	if goal <= 1 then
		return article(one) .. " " .. one
	end
	return NumberFormat.short(goal) .. " " .. many
end

local function riftNumber(riftId: string): number?
	for i, rift in Rifts.list do
		if rift.id == riftId then
			return i
		end
	end
	return nil
end

function AchievementText.task(track: Track, goal: number): string
	local filter: { [string]: any } = track.filter or {}
	local stat = track.stat
	if stat == "engineLevel" then
		return "Reach engine level " .. NumberFormat.short(goal)
	elseif stat == "tech" then
		local t = if typeof(filter.techId) == "string" then Tech.byId[filter.techId] else nil
		return if t then "Install the " .. t.name else ""
	elseif stat == "totalCatches" then
		return "Catch " .. amount(goal, "creature", "creatures")
	elseif stat == "collectionCount" then
		return "Add " .. amount(goal, "creature", "creatures") .. " to your Collection Book"
	elseif stat == "modifiersFound" then
		return "Find " .. amount(goal, "modifier", "different modifiers")
	elseif stat == "catch" then
		local rarity = filter.rarity
		if typeof(rarity) == "string" then
			return "Catch " .. amount(goal, rarity .. " creature", rarity .. " creatures")
		end
		return "Catch " .. amount(goal, "creature", "creatures")
	elseif stat == "rift" then
		local riftId = filter.riftId
		if typeof(riftId) == "string" then
			local n = riftNumber(riftId)
			return if n then "Enter a tier " .. n .. " rift" else ""
		end
		return "Enter " .. amount(goal, "rift", "rifts")
	elseif stat == "launch" and filter.perfect == true then
		return "Make " .. amount(goal, "perfect launch", "perfect launches")
	elseif stat == "hazardSurvived" then
		-- the server counts a run that flew through a sky event with 0 hits and no explosion
		return "Fly through " .. amount(goal, "sky event", "sky events") .. " without a single hit"
	elseif stat == "coinsEarned" then
		return "Earn " .. NumberFormat.short(goal) .. " coins"
	elseif stat == "sell" and filter.highDemand == true then
		return "Sell " .. amount(goal, "creature", "creatures") .. " in high demand"
	end
	return ""
end

return AchievementText
