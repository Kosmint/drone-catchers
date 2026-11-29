--!strict
-- LeaderboardRules (Stage 5 social, #217): the three spawn leaderboards (plan/00_GAME_DESIGN.md §5c).
-- Pure: board list, the integer score each board stores in its OrderedDataStore, how a score is
-- shown, and when a player's score may be written. No instances; covered by
-- scripts/tests/LeaderboardRules.spec.luau. LeaderboardService (server) and
-- LeaderboardBoardsController (client) both use it.

local Shared = script.Parent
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
		icon = "🪙",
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

LeaderboardRules.TOP = 10
LeaderboardRules.WRITE_INTERVAL = 60 -- s, at most one write per player per board per minute
LeaderboardRules.REFRESH_INTERVAL = 90 -- s between top-10 reads

-- Rarest Find: rank * RANK_SCALE + (TIME_BASE - firstCaughtAt), so a higher rarity always wins and
-- for the same rarity the earlier first catch wins. firstCaughtAt is a unix time (< TIME_BASE).
local RANK_SCALE = 1e10
local TIME_BASE = 9e9

local byId: { [string]: Board } = {}
for _, b in LeaderboardRules.BOARDS do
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

-- The best rarity a collection holds: (rank, firstCaughtAt) or (0, 0) when nothing is caught.
function LeaderboardRules.bestFind(collection: any): (number, number)
	if typeof(collection) ~= "table" then
		return 0, 0
	end
	local bestRank, bestAt = 0, 0
	for creatureId, entry in collection do
		local creature = if typeof(creatureId) == "string" then Creatures.byId[creatureId] else nil
		local rarity = if creature then Rarities.byId[creature.rarity] else nil
		if rarity and typeof(entry) == "table" and finite(entry.caught) > 0 then
			local at = finite(entry.firstCaughtAt)
			if rarity.rank > bestRank or (rarity.rank == bestRank and at < bestAt) then
				bestRank, bestAt = rarity.rank, at
			end
		end
	end
	return bestRank, bestAt
end

-- The integer stored for a profile on a board (0 = nothing to show).
function LeaderboardRules.score(boardId: string, data: any): number
	if typeof(data) ~= "table" then
		return 0
	end
	local stats = if typeof(data.stats) == "table" then data.stats else {}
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
		local rarity = Rarities.list[math.floor(score / RANK_SCALE)]
		return if rarity then rarity.name else "-"
	end
	return tostring(score)
end

-- The rarity colour for a Rarest Find score (nil for other boards / unknown rank).
function LeaderboardRules.rarityColor(boardId: string, score: number): Color3?
	if boardId ~= "RarestFind" then
		return nil
	end
	local rarity = Rarities.list[math.floor(finite(score) / RANK_SCALE)]
	return rarity and rarity.color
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
