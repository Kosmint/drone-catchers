--!strict
-- ExpansionService (Stage 7 #270): buying base expansions (East Terrace, Sky Garden, Lab Wing).
-- The server prices, checks and applies everything; the client only asks.
--
-- Remote:
--   BuyExpansion(id: string) -> { ok, reason?, id? }
--   Reasons: "bad" (types), "no_data", "unknown", "owned", "requires", "locked" (best altitude has
--   not reached the Edge of Space), "coins", "busy" (mid-run), "not_on_plot" (#278).
--   Coins are spent first, then data.base.expansions[id] = true. Buying an owned id costs nothing.
--
-- Bonuses are derived from the owned flags (Shared/ExpansionRules): boost slots
-- (ExpansionRules.slotsFor, read by CreatureService / EconomyService), storage cap
-- (EconomyRules.storageCap), research slots (ResearchRules.slots) and the offline cap
-- (EconomyService, Sky Garden +1 h).
--
-- Sky Garden storage kept (#430): Sky Garden gave +25 storage before it gave +1 h offline cap. On
-- the first load after that change an owner gets data.base.skyGardenStorageKept = just enough of the
-- old 25 that every creature they have still fits (ExpansionRules.keepOnLoad), so overflow never
-- sells a creature because of the change. Worked out once (the field is nil until then); a player
-- who buys Sky Garden later gets 0. EconomyService.enforceStorage sells nothing for an owner whose
-- field is still nil (fail safe if this service never ran).
-- Deploy note: publish with "Shut down all servers" (not migrate): a player who settles on a new
-- server and then fills up to the old cap on an old one would lose the extra on return. If this is
-- ever reverted and shipped again, rename the field so it is worked out again.
--
-- Plot visuals: Workspace.Base.Expansions.<id> (Model, built in Studio) is cloned into every plot.
-- New plots start with every expansion moved to a per-plot holder in ServerStorage; the owned ones
-- come back once the owner's data is loaded, and a model returns the moment it is bought.
-- Optional inverse model Workspace.Base.Expansions.<id>_Locked (e.g. a barrier and edge stone where
-- a bridge leads to the land): shown while <id> is not owned, moved to the holder once it is bought
-- or loaded as owned. It is optional, so a missing one never warns.
-- A missing folder or model warns once and everything else keeps working.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Expansions = require(Shared.Config.Expansions)
local ExpansionRules = require(Shared.ExpansionRules)
local EconomyRules = require(Shared.EconomyRules)
local StationRules = require(Shared.StationRules)
local DataService = require(script.Parent.DataService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local BaseService = require(script.Parent.BaseService)
local ProgressEvents = require(script.Parent.ProgressEvents)

local ExpansionService = {}

type BuyResult = { ok: boolean, reason: string?, id: string? }

local HOLDERS_NAME = "ExpansionHolders"
local holders: { [Player]: Folder } = {} -- hidden land models per plot owner
local plotOf: { [Player]: Model } = {}
local warned: { [string]: boolean } = {}

local function warnOnce(key: string, msg: string)
	if not warned[key] then
		warned[key] = true
		warn("[ExpansionService] " .. msg)
	end
end

local function holderFor(player: Player): Folder
	local h = holders[player]
	if h then
		return h
	end
	local root = ServerStorage:FindFirstChild(HOLDERS_NAME)
	if not root then
		root = Instance.new("Folder")
		root.Name = HOLDERS_NAME
		root.Parent = ServerStorage
	end
	local f = Instance.new("Folder")
	f.Name = tostring(player.UserId)
	f.Parent = root
	holders[player] = f
	return f
end

-- show / hide one expansion model of `plot` (moves it between the plot's folder and the holder)
local function setShown(player: Player, plot: Model, id: string, shown: boolean, optional: boolean?)
	local folder = plot:FindFirstChild(Expansions.folderName)
	local holder = holderFor(player)
	local inPlot = folder and folder:FindFirstChild(id)
	local inHolder = holder:FindFirstChild(id)
	if shown then
		if inPlot then
			return
		end
		if folder and inHolder then
			inHolder.Parent = folder
		elseif optional then
			return
		elseif not folder then
			warnOnce("folder", "no Workspace.Base." .. Expansions.folderName .. " folder (land not built yet)")
		else
			warnOnce(id, "no Workspace.Base." .. Expansions.folderName .. "." .. id .. " model (land not built yet)")
		end
	elseif inPlot then
		inPlot.Parent = holder
	end
end

-- Where the "For Sale" deed of a not-yet-owned expansion stands: a BasePart named `Deed` inside the
-- model (it moves with the plot clone), else the model's pivot. Published as the plot attribute
-- "Deed_<id>" (Vector3, world space) because the hidden model itself is not visible to clients.
local function deedPosition(model: Instance): Vector3?
	local d = model:FindFirstChild("Deed", true)
	if d and d:IsA("BasePart") then
		return d.Position
	end
	return if model:IsA("Model") then model:GetPivot().Position else nil
end

local function setOwned(player: Player, plot: Model, id: string, owned: boolean)
	setShown(player, plot, id, owned)
	setShown(player, plot, id .. "_Locked", not owned, true)
end

local function publishDeed(plot: Model, id: string)
	local folder = plot:FindFirstChild(Expansions.folderName)
	local model = folder and folder:FindFirstChild(id)
	if model then
		plot:SetAttribute("Deed_" .. id, deedPosition(model))
	end
end

local function onPlotCreated(player: Player, plot: Model)
	plotOf[player] = plot
	if not plot:FindFirstChild(Expansions.folderName) then
		warnOnce("folder", "no Workspace.Base." .. Expansions.folderName .. " folder (land not built yet)")
		return
	end
	for _, id in Expansions.order do
		publishDeed(plot, id)
		setOwned(player, plot, id, false)
	end
	local data = DataService.get(player)
	if data then -- data loaded before the plot existed
		for _, id in ExpansionRules.ownedList(data) do
			setOwned(player, plot, id, true)
		end
	end
end

local function showOwned(player: Player, data: any)
	local plot = plotOf[player] or BaseService.plotModelOf(player)
	if not plot then
		return
	end
	for _, id in ExpansionRules.ownedList(data) do
		setOwned(player, plot, id, true)
	end
end

-- Once per profile (#430): how much of Sky Garden's old +25 storage this owner keeps.
local function settleKeptStorage(player: Player, data: any)
	local base = data.base
	if type(base) ~= "table" or base.skyGardenStorageKept ~= nil then
		return
	end
	if not ExpansionRules.owned(data, Expansions.keptStorageId) then
		return -- not an owner: nothing to keep (a later purchase sets 0)
	end
	-- the field is nil here, so storageCap counts none of the kept storage yet; unclaimed fusion
	-- results count too (their inputs already left storage)
	local count = EconomyRules.creatureCount(data.creatures) + ExpansionRules.pendingCreatures(data)
	local keep = ExpansionRules.keepOnLoad(count, EconomyRules.storageCap(data))
	base.skyGardenStorageKept = keep
	if keep > 0 then
		print(string.format("[ExpansionService] Sky Garden storage kept: %d (%d creatures)", keep, count))
		DataService.changed(player, "base") -- the client's storage cap includes it
	end
end

local function onBuy(player: Player, id: unknown): BuyResult
	if not Guard.string(id, 32) or not Expansions.byId[id :: string] then
		return { ok = false, reason = "unknown" }
	end
	local expansionId = id :: string
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "busy" }
	end
	if not BaseService.onOwnPlot(player) then
		return { ok = false, reason = "not_on_plot" } -- #278: stations work at home only
	end
	local reached = StationRules.edgeOfSpaceKm
	local stats = (data :: any).stats
	local best = if type(stats) == "table" and type(stats.bestAltitude) == "number" then stats.bestAltitude else 0
	local ok, reason = ExpansionRules.validateBuy(data, expansionId, best >= reached)
	if not ok then
		return { ok = false, reason = reason, id = expansionId }
	end
	local e = Expansions.byId[expansionId]
	if not DataService.addCoins(player, -e.cost) then
		return { ok = false, reason = "coins", id = expansionId }
	end
	local base = (data :: any).base
	if type(base) ~= "table" then
		base = { unlockedStations = {}, expansions = {} }
		(data :: any).base = base
	end
	if type(base.expansions) ~= "table" then
		base.expansions = {}
	end
	base.expansions[expansionId] = true
	if expansionId == Expansions.keptStorageId and base.skyGardenStorageKept == nil then
		base.skyGardenStorageKept = 0 -- bought after #430: the +1 h land, no old storage to keep
	end
	DataService.changed(player, "base")
	local plot = plotOf[player] or BaseService.plotModelOf(player)
	if plot then
		setOwned(player, plot, expansionId, true)
	end
	ProgressEvents.fire(player, "expansion", 1, { id = expansionId })
	return { ok = true, id = expansionId }
end

function ExpansionService.init()
	BaseService.onPlotCreated(onPlotCreated)
	Net.on("BuyExpansion", onBuy)
	DataService.Loaded:Connect(function(player: Player, data: any)
		settleKeptStorage(player, data)
		showOwned(player, data)
	end)
	-- profiles that loaded before this service connected (settle is once-only, so this is safe)
	for _, player in Players:GetPlayers() do
		local data = DataService.get(player)
		if data then
			settleKeptStorage(player, data)
		end
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		plotOf[player] = nil
		local h = holders[player]
		holders[player] = nil
		if h then
			h:Destroy()
		end
	end)
end

return ExpansionService
