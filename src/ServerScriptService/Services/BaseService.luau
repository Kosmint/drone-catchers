--!strict
-- BaseService (Stage 5 contract): plot assignment and station unlocks.
--
-- Contract (done here):
--   * every player gets the lowest free plot index 1..Base.maxPlots on join (freed on leave);
--     it is published as the player attribute "PlotIndex" and its centre as "PlotOrigin"
--   * BaseService.plotOf(player) -> number?
--   * BaseService.plotOrigin(index) -> Vector3
--   * BaseService.stationUnlocked(data, stationId) -> boolean   (Config/Base unlock rules)
--
-- TODO (Studio + helper Issues): clone Base.templatePath per player at plotOrigin, move the
-- character there on spawn, show locked stations greyed out, expansions framework.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Base = require(Shared.Config.Base)

local BaseService = {}

local plotOwner: { [number]: Player } = {}
local plotByPlayer: { [Player]: number } = {}

function BaseService.plotOrigin(index: number): Vector3
	return Base.plotOrigin + Vector3.new((index - 1) * Base.plotSpacing, 0, 0)
end

function BaseService.plotOf(player: Player): number?
	return plotByPlayer[player]
end

function BaseService.stationUnlocked(data: any, stationId: string): boolean
	local s = Base.stationById[stationId]
	if not s then
		return false
	end
	local stats = data and data.stats or {}
	if s.unlock == "firstRun" then
		return (stats.totalRuns or 0) > 0
	elseif s.unlock == "firstCatch" then
		return (stats.totalCatches or 0) > 0
	end
	return true
end

local function assign(player: Player)
	if plotByPlayer[player] then
		return
	end
	for i = 1, Base.maxPlots do
		if not plotOwner[i] then
			plotOwner[i] = player
			plotByPlayer[player] = i
			player:SetAttribute("PlotIndex", i)
			player:SetAttribute("PlotOrigin", BaseService.plotOrigin(i))
			return
		end
	end
	warn("[BaseService] no free plot for " .. player.Name .. " (raise Base.maxPlots or lower MaxPlayers)")
end

-- TODO (plot cloning): destroy the player's plot model BEFORE freeing the index
local function release(player: Player)
	local i = plotByPlayer[player]
	if i then
		plotOwner[i] = nil
		plotByPlayer[player] = nil
	end
end

function BaseService.init()
	if Players.MaxPlayers > Base.maxPlots then
		warn(
			("[BaseService] MaxPlayers %d > Base.maxPlots %d: some players get no plot"):format(
				Players.MaxPlayers,
				Base.maxPlots
			)
		)
	end
	Players.PlayerAdded:Connect(assign)
	Players.PlayerRemoving:Connect(release)
	for _, p in Players:GetPlayers() do
		assign(p)
	end
end

return BaseService
