--!strict
-- LeaderboardRules (Stage 5 social, #217): the three spawn leaderboards (plan/00_GAME_DESIGN.md §5c).
-- Pure: board list, the integer score each board stores in its OrderedDataStore, how a score is
-- shown, and when a player's score may be written. No instances; covered by
-- scripts/tests/LeaderboardRules.spec.luau. LeaderboardService (server) and
-- LeaderboardBoardsController (client) both use it.

local Shared = script.Parent
local CollectionRules = require(Shared.CollectionRules)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local NumberFormat = require(Shared.Util.NumberFormat)

export type Board = {
	id: string,
	title: string,
	subtitle: string,
	accent: Color3,
	icon: string,
}

export type Entry = {
	rank: number,
	userId: number,
	name: string,
	score: number,
}

local LeaderboardRules = {}

-- Order = left to right on the plaza. Ids match the `Board` attribute of the tagged screens.
LeaderboardRules.BOARDS = {
	{
		id = "Richest",
		title = "RICHEST",
		subtitle = "coins earned",
		accent = Color3.fromRGB(255, 196, 64),
		icon = "💰",
	},
	{
		id = "HighestAltitude",
		title = "HIGHEST ALTITUDE",
		subtitle = "best flight",
		accent = Color3.fromRGB(79, 216, 255),
		icon = "🚀",
	},
	{
		id = "RarestFind",
		title = "RAREST FIND",
		subtitle = "best catch",
		accent = Color3.fromRGB(192, 139, 255),
		icon = "✨",
	},
} :: { Board }

-- Stage 12 (#611): prepared boards (plan/01_ARCHITECTURE.md §4d), not live yet.
-- A later Issue moves them into BOARDS alongside the server + plaza screens.
LeaderboardRules.NEXT_BOARDS = {
	{
		id = "MostRifts",
		title = "MOST RIFTS",
		subtitle = "rifts entered",
		accent = Color3.fromRGB(255, 96, 176),
		icon = "🌀",
	},
	{
		id = "CollectionPct",
		title = "COLLECTION",
		subtitle = "book complete",
		accent = Color3.fromRGB(102, 224, 152),
		icon = "📖",
	},
} :: { Board }

LeaderboardRules.TOP = 10
LeaderboardRules.WRITE_INTERVAL = 60 -- s, at most one write per player per board per minute
LeaderboardRules.REFRESH_INTERVAL = 90 -- s between top-10 reads

-- Rarest Find: number * RANK_SCALE + (TIME_BASE - firstCaughtAt), so a higher rarity always wins and
-- for the same rarity the earlier first catch wins. firstCaughtAt is a unix time (< TIME_BASE).
local RANK_SCALE = 1e10
local TIME_BASE = 9e9

-- Fixed leaderboard number per rarity. Stored scores are permanent, so these numbers must NEVER
-- change: a rarity added later gets a free number between its neighbours (the gaps of 10 are for
-- that). The spec checks every rarity has one and that they rise with Rarities rank.
LeaderboardRules.RARITY_NUMBER = {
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
} :: { [string]: number }

local rarityOfNumber: { [number]: Rarities.Rarity } = {}
for id, n in LeaderboardRules.RARITY_NUMBER do
	local r = Rarities.byId[id]
	if r then
		rarityOfNumber[n] = r
	end
end

local function rarityOfScore(score: number): Rarities.Rarity?
	return rarityOfNumber[math.floor(score / RANK_SCALE)]
end

local byId: { [string]: Board } = {}
for _, b in LeaderboardRules.BOARDS do
	byId[b.id] = b
end
for _, b in LeaderboardRules.NEXT_BOARDS do
	byId[b.id] = b
end

function LeaderboardRules.board(id: string): Board?
	return byId[id]
end

local function finite(n: any): number
	if typeof(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then
		return 0
	end
	return n
end

-- The best rarity a collection holds: (leaderboard number, firstCaughtAt) or (0, 0) when nothing
-- is caught. An entry without firstCaughtAt counts as caught last (worst tie-break).
function LeaderboardRules.bestFind(collection: any): (number, number)
	if typeof(collection) ~= "table" then
		return 0, 0
	end
	local bestRank, bestAt = 0, 0
	for creatureId, entry in collection do
		local creature = if typeof(creatureId) == "string" then Creatures.byId[creatureId] else nil
		local number = if creature then LeaderboardRules.RARITY_NUMBER[creature.rarity] else nil
		if number and typeof(entry) == "table" and finite(entry.caught) > 0 then
			local at = finite(entry.firstCaughtAt)
			if at <= 0 then
				at = TIME_BASE - 1
			end
			if number > bestRank or (number == bestRank and at < bestAt) then
				bestRank, bestAt = number, at
			end
		end
	end
	return bestRank, bestAt
end

-- The integer stored for a profile on a board (0 = nothing to show). A profile touched by QA
-- commands in a live server (stats.debugUsed, set by DebugService) never scores.
function LeaderboardRules.score(boardId: string, data: any): number
	if typeof(data) ~= "table" then
		return 0
	end
	local stats = if typeof(data.stats) == "table" then data.stats else {}
	if finite(stats.debugUsed) > 0 then
		return 0
	end
	if boardId == "Richest" then
		return math.max(0, math.floor(finite(stats.coinsEarned)))
	elseif boardId == "HighestAltitude" then
		-- km with one decimal, stored as tenths so the store keeps an integer
		return math.max(0, math.floor(finite(stats.bestAltitude) * 10 + 0.5))
	elseif boardId == "RarestFind" then
		local rank, at = LeaderboardRules.bestFind(data.collection)
		if rank <= 0 then
			return 0
		end
		local timePart = math.clamp(TIME_BASE - math.floor(at), 0, RANK_SCALE - 1)
		return rank * RANK_SCALE + timePart
	elseif boardId == "MostRifts" then
		local rifts = data.rifts
		local seen = if typeof(rifts) == "table" then rifts.seen else nil
		if typeof(seen) ~= "table" then
			return 0
		end
		local sum = 0
		for _, count in seen do
			local n = finite(count)
			if n > 0 then
				sum += math.floor(n)
			end
		end
		return sum
	elseif boardId == "CollectionPct" then
		local caught = 0
		local total = 0
		for _, ch in Chapters.list do
			local sum = CollectionRules.chapterSummary(ch.id, data.collection)
			caught += sum.caught
			total += sum.total
		end
		if total <= 0 or caught <= 0 then
			return 0
		end
		return math.clamp(math.floor(caught * 10000 / total), 0, 10000)
	end
	return 0
end

-- Text shown on the board for a stored score.
function LeaderboardRules.display(boardId: string, score: number): string
	score = finite(score)
	if boardId == "Richest" then
		return NumberFormat.short(score)
	elseif boardId == "HighestAltitude" then
		return string.format("%.1f km", math.floor(score) / 10)
	elseif boardId == "RarestFind" then
		local rarity = rarityOfScore(score)
		return if rarity then rarity.name else "-"
	elseif boardId == "MostRifts" then
		return NumberFormat.commas(math.max(0, math.floor(score)))
	elseif boardId == "CollectionPct" then
		local bp = math.clamp(math.floor(score), 0, 10000)
		if bp >= 10000 then
			return "100%"
		end
		return string.format("%.1f%%", math.floor(bp / 10) / 10)
	end
	return tostring(score)
end

local function luminance(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end
LeaderboardRules.MIN_LUMINANCE = 0.35 -- darker text can't be read on the navy board screen
local LIGHT_FALLBACK = Color3.fromRGB(225, 230, 245)

-- The rarity colour for a Rarest Find score, made readable on a dark screen: a dark rarity colour
-- (Secret, Void, Null, …) uses its second colour if that is light enough, else a light grey.
-- nil for other boards / unknown numbers.
function LeaderboardRules.rarityColor(boardId: string, score: number): Color3?
	if boardId ~= "RarestFind" then
		return nil
	end
	local rarity = rarityOfScore(finite(score))
	if not rarity then
		return nil
	end
	if luminance(rarity.color) >= LeaderboardRules.MIN_LUMINANCE then
		return rarity.color
	end
	local second = rarity.color2
	if second and luminance(second) >= LeaderboardRules.MIN_LUMINANCE then
		return second
	end
	return LIGHT_FALLBACK
end

-- Write a new score only when it went up and the last write is old enough.
function LeaderboardRules.shouldWrite(
	value: number,
	lastWritten: number?,
	lastWriteAt: number?,
	now: number,
	force: boolean?
): boolean
	if value <= 0 or value <= (lastWritten or 0) then
		return false
	end
	if force or lastWriteAt == nil then
		return true
	end
	return now - lastWriteAt >= LeaderboardRules.WRITE_INTERVAL
end

-- OrderedDataStore keys: "u_<userId>" (same scheme as DataService).
function LeaderboardRules.key(userId: number): string
	return "u_" .. tostring(userId)
end

function LeaderboardRules.userIdFromKey(key: string): number?
	local id = tonumber(string.match(key, "^u_(%d+)$"))
	return id
end

return LeaderboardRules
