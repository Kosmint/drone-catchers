--!strict
-- DebugService: QA commands for fast testing. Gated server-side:
-- only works in Studio, or for the game's owner in a live server.
-- Usage from the client (dev console / debug UI): Net.invoke("DebugCommand", "coins", 1000)

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Net)
local Guard = require(ReplicatedStorage.Shared.Util.Guard)
local DataService = require(script.Parent.DataService)
local BaseService = require(script.Parent.BaseService)
local ProgressEvents = require(script.Parent.ProgressEvents)

local DebugService = {}

local function isAllowed(player: Player): boolean
	if RunService:IsStudio() then
		return true
	end
	if game.CreatorType == Enum.CreatorType.User then
		return player.UserId == game.CreatorId
	end
	return false -- group-owned: add an explicit UserId allowlist here if needed
end

-- commands that don't change progress: running them doesn't mark the profile as debug-touched
-- (lbremove changes the boards, not the caller's profile)
local READ_ONLY: { [string]: boolean } = {
	help = true,
	mem = true,
	dump = true,
	habitat = true,
	save = true,
	setting = true,
	lbremove = true,
	announce = true,
}

-- Each command: (player, arg) -> string result
local commands: { [string]: (Player, any) -> string } = {}
DebugService.commands = commands -- other services register their own QA commands

commands.help = function()
	local names = {}
	for name in commands do
		table.insert(names, name)
	end
	table.sort(names)
	return "commands: " .. table.concat(names, ", ")
end

commands.mem = function()
	local Stats = game:GetService("Stats")
	local function mb(n: number): string
		return ("%.1f"):format(n)
	end
	local function tag(t: Enum.DeveloperMemoryTag): string
		return mb(Stats:GetMemoryUsageMbForTag(t))
	end
	return ("mem: total=%sMB inst=%d heap=%dKB players=%d ws=%d script=%s instances=%s signals=%s luaheap=%s"):format(
		mb(Stats:GetTotalMemoryUsageMb()),
		Stats.InstanceCount,
		gcinfo(),
		#Players:GetPlayers(),
		#workspace:GetDescendants(),
		tag(Enum.DeveloperMemoryTag.Script),
		tag(Enum.DeveloperMemoryTag.Instances),
		tag(Enum.DeveloperMemoryTag.Signals),
		tag(Enum.DeveloperMemoryTag.LuaHeap)
	)
end

commands.coins = function(player, amount)
	if not Guard.number(amount, -1e15, 1e15) then
		return "usage: coins <number>"
	end
	local ok = DataService.addCoins(player, amount)
	local data = DataService.get(player)
	return ok and ("coins = " .. tostring(data and data.coins)) or "failed"
end

commands.reset = function(player)
	DataService.resetForDebug(player)
	if player.Character then
		player.Character:SetAttribute("Companions", nil) -- no equipped buddy after a reset (#229)
	end
	BaseService.refreshEngine(player)
	return "profile reset to defaults"
end

commands.save = function(player)
	return DataService.saveNow(player) and "saved" or "save failed"
end

-- setting shake <true|false>: flip a profile setting (Studio/owner only, like every debug command).
-- Used to test the camera-shake off switch until a settings UI exists.
commands.setting = function(player, arg)
	if type(arg) ~= "string" then
		return "usage: setting shake <true|false>"
	end
	local key, value = string.match(arg, "^(%a+)%s+(%a+)$")
	if key ~= "shake" or (value ~= "true" and value ~= "false") then
		return "usage: setting shake <true|false>"
	end
	local data = DataService.get(player)
	if not data then
		return "no data"
	end
	data.settings.shake = value == "true"
	DataService.changed(player, "settings")
	return "settings.shake = " .. value
end

-- progress "<stat> <n> [key=value ...]": fire a ProgressEvents event as if the action happened
-- (#463 QA). Values: true / false, numbers, else strings. e.g. progress "catch 3 rarity=Rare"
commands.progress = function(player, arg)
	local usage = "usage: progress <stat> <n> [key=value ...]"
	if not Guard.string(arg, 200) then
		return usage
	end
	local words = string.split(arg :: string, " ")
	local stat, n = words[1], tonumber(words[2])
	if not stat or not ProgressEvents.stats[stat] then
		return usage .. " (unknown stat)"
	end
	if not Guard.int(n, 1, 1e9) then
		return usage .. " (n must be a whole number >= 1)"
	end
	local info: { [string]: any } = {}
	for i = 3, #words do
		local key, value = string.match(words[i], "^([%w_]+)=(.+)$")
		if key and value then
			if value == "true" or value == "false" then
				info[key] = value == "true"
			else
				info[key] = tonumber(value) or value
			end
		elseif words[i] ~= "" then
			return usage .. " (bad pair: " .. words[i] .. ")"
		end
	end
	ProgressEvents.fire(player, stat, n :: number, info)
	return string.format("fired %s x%d", stat, n :: number)
end

commands.dump = function(player)
	local data = DataService.get(player)
	if not data then
		return "no data"
	end
	return game:GetService("HttpService"):JSONEncode(data)
end

function DebugService.init()
	Net.on("DebugCommand", function(player: Player, name: unknown, arg: unknown)
		if not isAllowed(player) then
			return "not allowed"
		end
		if not Guard.string(name, 32) then
			return "bad command"
		end
		local cmd = commands[name :: string]
		if not cmd then
			return "unknown command (try 'help')"
		end
		-- A live-server profile changed by QA commands never reaches the global leaderboards
		-- (LeaderboardRules.score returns 0 for it), because those scores are permanent (#217).
		if not RunService:IsStudio() and not READ_ONLY[name :: string] then
			local data = DataService.get(player)
			if data and typeof(data.stats) == "table" then
				data.stats.debugUsed = 1
			end
		end
		return cmd(player, arg)
	end)
end

return DebugService
