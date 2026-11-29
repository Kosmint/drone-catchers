--!strict
-- LeaderboardService (Stage 5 social, #217): global top 10 for Richest, Highest Altitude and
-- Rarest Find (plan/00_GAME_DESIGN.md §5c), one OrderedDataStore per board.
--  * Writes: a player's score is written only when it went up, at most once per
--    LeaderboardRules.WRITE_INTERVAL per board, plus once more when they leave (DataService.Releasing,
--    also fired from BindToClose) if the request budget allows. UpdateAsync keeps the higher value,
--    so a slow server can never lower a score.
--  * Reads: every REFRESH_INTERVAL the top 10 of each board is read (with retries) and published to
--    ReplicatedStorage.Leaderboards.<boardId> as attributes (Entries = JSON list, UpdatedAt).
--    Clients render it (LeaderboardBoardsController); no remote is needed.
--  * Studio uses separate stores, so playtests never touch the live boards.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local LeaderboardRules = require(Shared.LeaderboardRules)

local Services = script.Parent
local DataService = require(Services.DataService)

local LeaderboardService = {}

local IS_STUDIO = RunService:IsStudio()
local STORE_SUFFIX = if IS_STUDIO then "_v1_studio" else "_v1"
local WRITE_CHECK_SECONDS = 15
local NAME_CACHE_MAX = 200

type PlayerState = { written: { [string]: number }, writtenAt: { [string]: number } }

local stores: { [string]: OrderedDataStore } = {}
local state: { [Player]: PlayerState } = {}
local names: { [number]: string } = {}
local nameCount = 0
local folder: Folder? = nil

local function storeFor(boardId: string): OrderedDataStore?
	local s = stores[boardId]
	if s then
		return s
	end
	local ok, res = pcall(function()
		return DataStoreService:GetOrderedDataStore("LB_" .. boardId .. STORE_SUFFIX)
	end)
	if ok and res then
		stores[boardId] = res
		return res
	end
	warn("[LeaderboardService] no store for " .. boardId .. ": " .. tostring(res))
	return nil
end

local function hasBudget(kind: Enum.DataStoreRequestType): boolean
	local ok, n = pcall(function()
		return DataStoreService:GetRequestBudgetForRequestType(kind)
	end)
	return ok and typeof(n) == "number" and n > 0
end

local function stateOf(player: Player): PlayerState
	local s = state[player]
	if not s then
		s = { written = {}, writtenAt = {} }
		state[player] = s
	end
	return s
end

-- Write every board whose score went up (and whose throttle allows it).
local function writePlayer(player: Player, data: any, force: boolean?)
	if typeof(data) ~= "table" then
		return
	end
	local s = stateOf(player)
	local now = os.clock()
	for _, board in LeaderboardRules.BOARDS do
		local value = LeaderboardRules.score(board.id, data)
		if LeaderboardRules.shouldWrite(value, s.written[board.id], s.writtenAt[board.id], now, force) then
			if not hasBudget(Enum.DataStoreRequestType.SetIncrementSortedAsync) then
				return -- try again next round
			end
			local store = storeFor(board.id)
			if not store then
				continue
			end
			s.writtenAt[board.id] = now
			local ok, err = pcall(function()
				store:UpdateAsync(
					LeaderboardRules.key(player.UserId),
					function(old: any): any -- nil = cancel (OrderedDataStore types say number)
						local prev = if typeof(old) == "number" then old else 0
						if value <= prev then
							return nil -- keep the higher score already stored
						end
						return value
					end
				)
			end)
			if ok then
				s.written[board.id] = value
			else
				warn(("[LeaderboardService] write %s failed: %s"):format(board.id, tostring(err)))
			end
		end
	end
end

local function nameOf(userId: number): string
	local cached = names[userId]
	if cached then
		return cached
	end
	local online = Players:GetPlayerByUserId(userId)
	local name: string? = online and online.DisplayName or nil
	if not name then
		local ok, res = pcall(function()
			return Players:GetNameFromUserIdAsync(userId)
		end)
		name = if ok and typeof(res) == "string" then res else nil
	end
	if not name then
		return "Player" -- not cached: try again on the next refresh
	end
	if nameCount >= NAME_CACHE_MAX then
		table.clear(names)
		nameCount = 0
	end
	names[userId] = name
	nameCount += 1
	return name
end

local function publish(boardId: string, entries: { LeaderboardRules.Entry })
	local f = folder
	if not f then
		return
	end
	local holder = f:FindFirstChild(boardId)
	if not holder then
		local c = Instance.new("Configuration")
		c.Name = boardId
		c.Parent = f
		holder = c
	end
	assert(holder, "leaderboard holder")
	holder:SetAttribute("Entries", HttpService:JSONEncode(entries))
	holder:SetAttribute("UpdatedAt", os.time())
end

local function readBoard(boardId: string): { LeaderboardRules.Entry }?
	local store = storeFor(boardId)
	if not store then
		return nil
	end
	for attempt = 1, 3 do
		if hasBudget(Enum.DataStoreRequestType.GetSortedAsync) then
			local ok, res = pcall(function()
				local pages = store:GetSortedAsync(false, LeaderboardRules.TOP, 1)
				return pages:GetCurrentPage()
			end)
			if ok and typeof(res) == "table" then
				local entries: { LeaderboardRules.Entry } = {}
				for i, item in res do
					local userId = if typeof(item.key) == "string"
						then LeaderboardRules.userIdFromKey(item.key)
						else nil
					if userId and typeof(item.value) == "number" then
						table.insert(entries, { rank = i, userId = userId, name = nameOf(userId), score = item.value })
					end
				end
				return entries
			end
			warn(("[LeaderboardService] read %s attempt %d failed: %s"):format(boardId, attempt, tostring(res)))
		end
		task.wait(2 ^ attempt)
	end
	return nil
end

local function refreshAll()
	for _, board in LeaderboardRules.BOARDS do
		local entries = readBoard(board.id)
		if entries then
			publish(board.id, entries)
		end
	end
end

function LeaderboardService.init()
	local f = ReplicatedStorage:FindFirstChild("Leaderboards")
	if not (f and f:IsA("Folder")) then
		local nf = Instance.new("Folder")
		nf.Name = "Leaderboards"
		nf.Parent = ReplicatedStorage
		f = nf
	end
	folder = f :: Folder
end

function LeaderboardService.start()
	DataService.Releasing:Connect(function(player: Player, data: any)
		writePlayer(player, data, true)
		state[player] = nil
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		-- Releasing normally clears it; this covers a player whose profile never loaded
		task.defer(function()
			state[player] = nil
		end)
	end)

	task.spawn(function()
		while true do
			for _, player in Players:GetPlayers() do
				local data = DataService.get(player)
				if data then
					writePlayer(player, data)
				end
			end
			task.wait(WRITE_CHECK_SECONDS)
		end
	end)

	task.spawn(function()
		task.wait(5) -- let the first profiles load and write
		while true do
			refreshAll()
			task.wait(LeaderboardRules.REFRESH_INTERVAL)
		end
	end)
end

return LeaderboardService
