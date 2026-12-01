--!strict
-- BaseService (Stage 5): per-player plots and station unlocks.
--
-- Contract:
--   * every player gets the lowest free plot index 1..Base.maxPlots on join (freed on leave);
--     it is published as the player attribute "PlotIndex" and its centre as "PlotOrigin"
--   * BaseService.plotOf(player) -> number?
--   * BaseService.plotOrigin(index) -> Vector3
--   * BaseService.stationUnlocked(data, stationId) -> boolean   (Config/Base unlock rules)
--   * BaseService.onPlotCreated(fn(player, plot))   runs before a new plot is parented (#270)
--   * BaseService.plotModelOf(player) -> Model?                  (Workspace.Plots["<index>"])
--   * BaseService.onOwnPlot(player) -> boolean                   character stands on its own plot
--     (station remotes reply "not_on_plot" otherwise, #278)
--   * BaseService.moveToPlot(player, owner) -> boolean           put player's character on owner's
--     PlotSpawn (owner == player sends them home); false without a character or plot (#216 visits)
--   * BaseService.refreshEngine(player)                          sync LaunchEngine + LaunchTech attributes on plot
--   * BaseService.setInFlight(player, inFlight)                  set InFlight attribute on plot (#215)
--   * BaseService.noteLaunch(player, grade)                      set InFlight + bump LaunchSeq / LaunchGrade / LaunchEngine (#215)
--
-- Plots (#189): at init the template is built ONCE from what designers edit in Studio:
-- clones of Workspace.Base's children + Workspace.Map.Plateau + Workspace.SpawnLocation (renamed
-- "PlotSpawn"), kept in ServerStorage (Base.templatePath). The originals are then removed, so
-- nobody stands on a shared base. Each player's plot is a clone at Workspace.Plots["<index>"],
-- pivoted to plotOrigin(index), with attribute OwnerUserId. Characters spawn on their own
-- PlotSpawn (Player.RespawnLocation, plus a move on CharacterAdded if they landed elsewhere).
-- Workspace.Map.CloudSea stays shared.
--
-- TODO (helper Issues): show locked stations greyed out, expansions framework.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Base = require(Shared.Config.Base)
local PlotRules = require(Shared.PlotRules)
local StationRules = require(Shared.StationRules)
local DataService = require(script.Parent.DataService)

local BaseService = {}

local SPAWN_NAME = "PlotSpawn"
local SPAWN_LIFT = 4 -- studs above the PlotSpawn top
local plotOwner: { [number]: Player } = {}
local plotByPlayer: { [Player]: number } = {}
local plotModel: { [Player]: Model } = {}
local charConn: { [Player]: RBXScriptConnection } = {}
local template: Model? = nil
local plotHooks: { (player: Player, plot: Model) -> any } = {}

-- Runs `fn(player, plot)` for every new plot BEFORE it is parented to Workspace (so e.g. locked
-- expansion land (#270) is never seen by clients). Register in init().
function BaseService.onPlotCreated(fn: (player: Player, plot: Model) -> any)
	table.insert(plotHooks, fn)
end

function BaseService.plotOrigin(index: number): Vector3
	return PlotRules.origin(index)
end

function BaseService.plotOf(player: Player): number?
	return plotByPlayer[player]
end

function BaseService.stationUnlocked(data: any, stationId: string): boolean
	return StationRules.unlocked(data, stationId)
end

----------------------------------------------------------------------------
-- template
----------------------------------------------------------------------------
local function templateParent(): (Instance?, string)
	local path = Base.templatePath
	local node: Instance? = game:GetService(path[1] :: any)
	for i = 2, #path - 1 do
		local nxt = node and node:FindFirstChild(path[i])
		if not nxt then
			local f = Instance.new("Folder")
			f.Name = path[i]
			f.Parent = node
			nxt = f
		end
		node = nxt
	end
	return node, path[#path]
end

local function addClone(model: Model, inst: Instance, name: string?): boolean
	local ok, c = pcall(function()
		return inst:Clone()
	end)
	if not ok or not c then
		warn("[BaseService] can't clone " .. inst:GetFullName() .. " into the plot template")
		return false
	end
	if name then
		c.Name = name
	end
	c.Parent = model
	return true
end

-- Build the plot template from Workspace (single source, never stale) and remove the originals.
-- Falls back to an existing template in ServerStorage (e.g. a saved place without Workspace.Base).
local function buildTemplate(): Model?
	local parent, name = templateParent()
	if not parent then
		warn("[BaseService] bad Base.templatePath")
		return nil
	end
	local base = workspace:FindFirstChild("Base")
	local map = workspace:FindFirstChild("Map")
	local plateau = map and map:FindFirstChild("Plateau")
	local spawn = workspace:FindFirstChild("SpawnLocation")

	if not base then
		local existing = parent:FindFirstChild(name)
		if existing and existing:IsA("Model") then
			-- the saved template already has the island and spawn: drop Workspace copies
			if plateau then
				plateau:Destroy()
			end
			if spawn then
				spawn:Destroy()
			end
			return existing
		end
		warn("[BaseService] no Workspace.Base and no plot template: players get no plot")
		return nil
	end

	local model = Instance.new("Model")
	model.Name = name
	for _, child in base:GetChildren() do
		addClone(model, child)
	end
	if plateau then
		addClone(model, plateau)
	else
		warn("[BaseService] no Workspace.Map.Plateau: plots have no island")
	end
	if spawn and spawn:IsA("SpawnLocation") then
		addClone(model, spawn, SPAWN_NAME)
	else
		warn("[BaseService] no Workspace.SpawnLocation: plots have no spawn point")
	end
	-- pivot at the plot origin: plot 1 stays exactly where designers placed the base
	model.WorldPivot = CFrame.new(Base.plotOrigin)

	local old = parent:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	model.Parent = parent

	base:Destroy()
	if plateau then
		plateau:Destroy()
	end
	if spawn then
		spawn:Destroy()
	end
	return model
end

----------------------------------------------------------------------------
-- plots and spawning
----------------------------------------------------------------------------
local function plotsFolder(): Folder
	local f = workspace:FindFirstChild("Plots")
	if f and f:IsA("Folder") then
		return f
	end
	local folder = Instance.new("Folder")
	folder.Name = "Plots"
	folder.Parent = workspace
	return folder
end

local function spawnOf(player: Player): SpawnLocation?
	local m = plotModel[player]
	local s = m and m:FindFirstChild(SPAWN_NAME)
	return if s and s:IsA("SpawnLocation") then s else nil
end

-- RespawnLocation picks the spawn; if the character still lands off its own plot (spawn not
-- ready yet, plot assigned late), move it onto its PlotSpawn.
local function placeCharacter(player: Player, character: Model)
	local index = plotByPlayer[player]
	local spawn = spawnOf(player)
	if not index or not spawn then
		return
	end
	local root = character:WaitForChild("HumanoidRootPart", 10)
	-- let the engine finish placing the character at its spawn before checking where it is
	RunService.Heartbeat:Wait()
	if not (root and root:IsA("BasePart")) or player.Character ~= character or plotByPlayer[player] ~= index then
		return
	end
	if PlotRules.indexAt(root.Position) == index then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local lift = spawn.Size.Y / 2 + SPAWN_LIFT + (if humanoid then humanoid.HipHeight else 2)
	character:PivotTo(CFrame.new(spawn.Position + Vector3.new(0, lift, 0)))
end

function BaseService.plotModelOf(player: Player): Model?
	return plotModel[player]
end

-- Station remotes (#278): the player's living character must stand on its own plot (not while
-- visiting someone else's). The plot area is checked, not the distance to the station.
function BaseService.onOwnPlot(player: Player): boolean
	local index = plotByPlayer[player]
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (index and root and root:IsA("BasePart") and humanoid and humanoid.Health > 0) then
		return false
	end
	return PlotRules.indexAt(root.Position) == index
end

local function engineOf(player: Player): number
	local data = DataService.get(player)
	local rocket = data and data.rocket
	local lvl = rocket and rocket.engine
	return if typeof(lvl) == "number" and lvl >= 1 then math.floor(lvl) else 1
end

-- the player's Propulsion Tech id (#337; other clients pick the rocket tier with it)
local function techOf(player: Player): string
	local data = DataService.get(player)
	local rocket = data and data.rocket
	local tech = rocket and rocket.tech
	return if typeof(tech) == "string" then tech else ""
end

function BaseService.refreshEngine(player: Player)
	local plot = plotModel[player]
	if plot then
		plot:SetAttribute("LaunchEngine", engineOf(player))
		plot:SetAttribute("LaunchTech", techOf(player))
	end
end

function BaseService.setInFlight(player: Player, inFlight: boolean)
	local plot = plotModel[player]
	if plot then
		plot:SetAttribute("InFlight", inFlight)
	end
end

-- Social launches (#215): replicate launch grade, engine level, flight state and sequence via plot
-- attributes. LaunchGrade, LaunchEngine, LaunchTech and InFlight are set before LaunchSeq so clients reading
-- them in the LaunchSeq changed signal always see the matching values.
function BaseService.noteLaunch(player: Player, grade: string)
	local plot = plotModel[player]
	if not plot then
		return
	end
	local validGrade = if grade == "Perfect" or grade == "Bad" then grade else "Good"
	local prev = plot:GetAttribute("LaunchSeq")
	local nextSeq = (if typeof(prev) == "number" then prev else 0) + 1
	plot:SetAttribute("LaunchGrade", validGrade)
	plot:SetAttribute("LaunchEngine", engineOf(player))
	plot:SetAttribute("LaunchTech", techOf(player))
	plot:SetAttribute("InFlight", true)
	plot:SetAttribute("LaunchSeq", nextSeq)
end

-- Social visits (#216): teleport `player`'s character onto `owner`'s PlotSpawn.
function BaseService.moveToPlot(player: Player, owner: Player): boolean
	local spawn = spawnOf(owner)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (spawn and character and humanoid and humanoid.Health > 0) then
		return false
	end
	local lift = spawn.Size.Y / 2 + SPAWN_LIFT + humanoid.HipHeight
	character:PivotTo(CFrame.new(spawn.Position + Vector3.new(0, lift, 0)))
	return true
end

local function createPlot(player: Player, index: number)
	local tpl = template
	if not tpl then
		return
	end
	local plot = tpl:Clone()
	plot.Name = tostring(index)
	plot:SetAttribute("OwnerUserId", player.UserId)
	plot:SetAttribute("LaunchEngine", engineOf(player))
	plot:SetAttribute("LaunchTech", techOf(player))
	plot:SetAttribute("InFlight", false)
	plot:SetAttribute("LaunchSeq", 0)
	plot:PivotTo(CFrame.new(PlotRules.origin(index)))
	local spawn = plot:FindFirstChild(SPAWN_NAME)
	if spawn and spawn:IsA("SpawnLocation") then
		-- neutral so RespawnLocation works without teams; other players never pick it because
		-- every player has their own RespawnLocation (and placeCharacter fixes the rest)
		spawn.Neutral = true
		spawn.Enabled = true
	end
	for _, hook in plotHooks do
		local ok, err = pcall(hook, player, plot)
		if not ok then
			warn("[BaseService] plot hook failed: " .. tostring(err))
		end
	end
	plot.Parent = plotsFolder()
	plotModel[player] = plot
	if spawn and spawn:IsA("SpawnLocation") then
		player.RespawnLocation = spawn
	end
end

local function assign(player: Player)
	if plotByPlayer[player] then
		return
	end
	local i = PlotRules.firstFree(plotOwner, Base.maxPlots)
	if not i then
		warn("[BaseService] no free plot for " .. player.Name .. " (raise Base.maxPlots or lower MaxPlayers)")
		return
	end
	plotOwner[i] = player
	plotByPlayer[player] = i
	-- attributes before the plot appears, so clients know which Plots child is theirs
	player:SetAttribute("PlotIndex", i)
	player:SetAttribute("PlotOrigin", PlotRules.origin(i))
	createPlot(player, i)
	charConn[player] = player.CharacterAdded:Connect(function(character: Model)
		placeCharacter(player, character)
	end)
	local character = player.Character
	if character then
		task.spawn(placeCharacter, player, character)
	end
end

local function release(player: Player)
	-- destroy the plot model BEFORE freeing the index, so a new player never shares it
	local plot = plotModel[player]
	plotModel[player] = nil
	if plot then
		plot:Destroy()
	end
	local conn = charConn[player]
	charConn[player] = nil
	if conn then
		conn:Disconnect()
	end
	local i = plotByPlayer[player]
	if i then
		plotOwner[i] = nil
		plotByPlayer[player] = nil
		-- a player who joined while every plot was taken gets the freed one
		for _, p in Players:GetPlayers() do
			if p ~= player and not plotByPlayer[p] then
				assign(p) -- also moves their character onto the new plot
				break
			end
		end
	end
end

function BaseService.init()
	-- Studio playtests report the place file's MaxPlayers (60), not the live server size set in the
	-- Creator Dashboard (8), so the warning only means something on a live server.
	if Players.MaxPlayers > Base.maxPlots and not RunService:IsStudio() then
		warn(
			("[BaseService] MaxPlayers %d > Base.maxPlots %d: some players get no plot"):format(
				Players.MaxPlayers,
				Base.maxPlots
			)
		)
	end
	template = buildTemplate()
	DataService.Loaded:Connect(function(player: Player)
		BaseService.refreshEngine(player)
	end)
	Players.PlayerAdded:Connect(assign)
	Players.PlayerRemoving:Connect(release)
	for _, p in Players:GetPlayers() do
		assign(p)
	end
end

return BaseService
