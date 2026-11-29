--!strict
-- LeaderboardService (Stage 5 social, #217): global top 10 for Richest, Highest Altitude and
-- Rarest Find (plan/00_GAME_DESIGN.md §5c), one OrderedDataStore per board.
--  * Writes: a player's score is written only when it went up, at most once per
--    LeaderboardRules.WRITE_INTERVAL per board, plus once more when they leave (DataService.Releasing,
--    also fired from BindToClose; a second Releasing for the same player is ignored) if the request
--    budget allows. UpdateAsync keeps the higher value, so a slow server can never lower a score.
--    BindToClose waits a few seconds for writes still in flight.
--  * Profiles touched by QA commands in a live server never score (LeaderboardRules.score), and
--    the debug command `lbremove [userId]` removes an entry from all boards (cleanup, bans).
--  * Reads: every REFRESH_INTERVAL the top 10 of each board is read (with retries) and published to
--    ReplicatedStorage.Leaderboards.<boardId> as attributes (Entries = JSON list, UpdatedAt).
--    Names are DisplayNames, fetched in one batch per refresh and cached.
--    Clients render it (LeaderboardBoardsController); no remote is needed.
--  * Studio uses separate stores, so playtests never touch the live boards.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserService = game:GetService("UserService")

local Shared = ReplicatedStorage.Shared
local LeaderboardRules = require(Shared.LeaderboardRules)
local Guard = require(Shared.Util.Guard)

local Services = script.Parent
local DataService = require(Services.DataService)
local DebugService = require(Services.DebugService)

local LeaderboardService = {}

local IS_STUDIO = RunService:IsStudio()
local STORE_SUFFIX = if IS_STUDIO then "_v1_studio" else "_v1"
local WRITE_CHECK_SECONDS = 15
local NAME_CACHE_MAX = 200
local CLOSE_WAIT_SECONDS = if IS_STUDIO then 3 else 8
local READ_ATTEMPTS = 3

type PlayerState = { written: { [string]: number }, writtenAt: { [string]: number } }

local stores: { [string]: OrderedDataStore } = {}
local state: { [Player]: PlayerState } = {}
local released: { [Player]: boolean } = {}
local names: { [number]: string } = {}
local nameCount = 0
local pendingWrites = 0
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

-- Write every board whose score went up (and whose throttle allows it). `force` = the final
-- write when the player leaves (skips the interval, not the "went up" rule).
local function writePlayer(player: Player, data: any, force: boolean?)
	if typeof(data) ~= "table" then
		return
	end
	if not force and (player.Parent == nil or released[player]) then
		return -- left (or leaving): only the Releasing write runs, so no state is recreated
	end
	local s = state[player]
	if not s then
		s = { written = {}, writtenAt = {} }
		state[player] = s
	end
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
			pendingWrites += 1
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
			pendingWrites -= 1
			if ok then
				s.written[board.id] = value
			else
				warn(("[LeaderboardService] write %s failed: %s"):format(board.id, tostring(err)))
			end
		end
	end
end

local function cacheName(userId: number, name: string)
	if names[userId] == nil then
		if nameCount >= NAME_CACHE_MAX then
			table.clear(names)
			nameCount = 0
		end
		nameCount += 1
	end
	names[userId] = name
end

-- DisplayNames for every listed id that isn't cached yet, in one request.
local function fetchNames(userIds: { number })
	local missing: { number } = {}
	for _, id in userIds do
		if names[id] == nil then
			table.insert(missing, id)
		end
	end
	if #missing == 0 then
		return
	end
	if nameCount + #missing > NAME_CACHE_MAX then
		table.clear(names) -- clear before the batch, so no name of this batch is lost
		nameCount = 0
	end
	local ok, infos = pcall(function()
		return UserService:GetUserInfosByUserIdsAsync(missing)
	end)
	if ok and typeof(infos) == "table" then
		for _, info in infos do
			if typeof(info) == "table" and typeof(info.Id) == "number" and typeof(info.DisplayName) == "string" then
				cacheName(info.Id, info.DisplayName)
			end
		end
	else
		warn("[LeaderboardService] name lookup failed: " .. tostring(infos))
	end
end

local function nameOf(userId: number): string
	local cached = names[userId]
	if cached then
		return cached
	end
	local online = Players:GetPlayerByUserId(userId)
	return if online then online.DisplayName else "Player" -- not cached: retried next refresh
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
	for attempt = 1, READ_ATTEMPTS do
		if hasBudget(Enum.DataStoreRequestType.GetSortedAsync) then
			local ok, res = pcall(function()
				local pages = store:GetSortedAsync(false, LeaderboardRules.TOP, 1)
				return pages:GetCurrentPage()
			end)
			if ok and typeof(res) == "table" then
				local rows: { { userId: number, score: number } } = {}
				local ids: { number } = {}
				for _, item in res do
					local userId = if typeof(item.key) == "string"
						then LeaderboardRules.userIdFromKey(item.key)
						else nil
					if userId and typeof(item.value) == "number" then
						table.insert(rows, { userId = userId, score = item.value })
						table.insert(ids, userId)
					end
				end
				fetchNames(ids)
				local entries: { LeaderboardRules.Entry } = {}
				for i, row in rows do
					table.insert(
						entries,
						{ rank = i, userId = row.userId, name = nameOf(row.userId), score = row.score }
					)
				end
				return entries
			end
			warn(("[LeaderboardService] read %s attempt %d failed: %s"):format(boardId, attempt, tostring(res)))
		end
		if attempt < READ_ATTEMPTS then
			task.wait(2 ^ attempt)
		end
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

-- QA / moderation: `lbremove [userId]` (default: yourself) removes that entry from every board.
local function registerDebugCommand()
	DebugService.commands.lbremove = function(player: Player, arg: any): string
		local userId = player.UserId
		if arg ~= nil and arg ~= "" then
			local n = tonumber(arg)
			if not Guard.int(n, 1, 2 ^ 53) then
				return "usage: lbremove [userId]"
			end
			userId = n :: number
		end
		local removed = 0
		for _, board in LeaderboardRules.BOARDS do
			local store = storeFor(board.id)
			if store then
				local ok, err = pcall(function()
					store:RemoveAsync(LeaderboardRules.key(userId))
				end)
				if ok then
					removed += 1
				else
					warn(("[LeaderboardService] lbremove %s failed: %s"):format(board.id, tostring(err)))
				end
			end
		end
		-- an online target is flagged too, or the next write loop would put the score straight back
		-- (offline players are flagged only if they are QA-touched; a ban keeps them out anyway)
		local online = Players:GetPlayerByUserId(userId)
		if online then
			local data = DataService.get(online)
			if data and typeof(data.stats) == "table" then
				data.stats.debugUsed = 1
			end
			state[online] = nil
		end
		return ("lbremove %d: removed from %d/%d boards (shows after the next refresh)"):format(
			userId,
			removed,
			#LeaderboardRules.BOARDS
		)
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
	registerDebugCommand()
end

function LeaderboardService.start()
	DataService.Releasing:Connect(function(player: Player, data: any)
		-- BindToClose and PlayerRemoving can both release the same player: write once
		if released[player] then
			return
		end
		released[player] = true
		writePlayer(player, data, true)
		state[player] = nil
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		-- covers a player whose profile never loaded; Releasing (task.spawn) runs before this
		task.delay(30, function()
			state[player] = nil
			released[player] = nil
		end)
	end)
	game:BindToClose(function()
		-- give the final writes (Releasing handlers) a moment to land
		local start = os.clock()
		task.wait(0.5)
		while pendingWrites > 0 and os.clock() - start < CLOSE_WAIT_SECONDS do
			task.wait(0.1)
		end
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
