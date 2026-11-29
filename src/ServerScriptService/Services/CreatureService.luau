--!strict
-- CreatureService (Stage 6 contract): Galaxy Aquarium boost slots (plan/00_GAME_DESIGN.md §6).
-- A creature placed in a slot earns x2 income (EconomyRules.incomePerSecond already reads
-- data.habitat.placed) and gives its boost (Shared/BoostRules).
--
-- Remotes:
--   PlaceInHabitat(uid: string)    -> { ok, placed?, reason? }   placed = the new list of uids
--   RemoveFromHabitat(uid: string) -> { ok, placed?, reason? }
--   Reasons: "bad", "no_data", "not_owned", "already", "full", "not_placed".
--   Allowed during a run too (it changes nothing in the current run: run stats are snapshotted at
--   launch); the aquarium UI (Stage 6) decides where the buttons live.
--
-- API: CreatureService.totals(player) -> BoostRules.Totals   (what the boosts add right now)
--
-- QA (Studio / owner only, via DebugService): "give '<CreatureId> [count] [stage]'" adds owned
-- creatures (e.g. give "CloudPuff 5 2"), "habitat" prints the placed uids and the boost totals.

local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Boosts = require(Shared.Config.Boosts)
local BoostRules = require(Shared.BoostRules)
local Creatures = require(Shared.Config.Creatures)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)

local CreatureService = {}

type Result = { ok: boolean, placed: { string }?, reason: string? }

local function slotsOf(data: any): number
	local s = data.habitat and data.habitat.slots
	if type(s) ~= "number" or s ~= s then
		return Boosts.slots.start
	end
	return math.clamp(math.floor(s), 0, Boosts.slots.max)
end

-- the placed list, cleaned of uids that no longer exist (sold / fused) and trimmed to the slots
local function cleanPlaced(data: any): { string }
	data.habitat = data.habitat or { slots = Boosts.slots.start, placed = {} }
	local clean = BoostRules.validPlaced(data.creatures, data.habitat.placed, slotsOf(data))
	data.habitat.placed = clean
	return clean
end

function CreatureService.totals(player: Player): BoostRules.Totals
	local data = DataService.get(player)
	if not data then
		return {}
	end
	return BoostRules.totals(data.creatures :: any, data.habitat and data.habitat.placed, slotsOf(data))
end

local function onPlace(player: Player, uid: unknown): Result
	if not Guard.string(uid, 64) then
		return { ok = false, reason = "bad" }
	end
	local id = uid :: string
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if not data.creatures[id] then
		return { ok = false, reason = "not_owned" }
	end
	local placed = cleanPlaced(data)
	if table.find(placed, id) then
		return { ok = false, reason = "already" }
	end
	if #placed >= slotsOf(data) then
		return { ok = false, reason = "full" }
	end
	table.insert(placed, id)
	DataService.changed(player, "habitat")
	return { ok = true, placed = table.clone(placed) }
end

local function onRemove(player: Player, uid: unknown): Result
	if not Guard.string(uid, 64) then
		return { ok = false, reason = "bad" }
	end
	local id = uid :: string
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	local placed = cleanPlaced(data)
	local i = table.find(placed, id)
	if not i then
		return { ok = false, reason = "not_placed" }
	end
	table.remove(placed, i)
	DataService.changed(player, "habitat")
	return { ok = true, placed = table.clone(placed) }
end

local function registerDebug()
	local cmds = DebugService.commands
	cmds.give = function(player, arg)
		local data = DataService.get(player)
		if not data or not Guard.string(arg, 48) then
			return "usage: give '<CreatureId> [count] [stage]'"
		end
		local id, count, stage = string.match(arg :: string, "^(%w+)%s*(%d*)%s*(%d*)$")
		if not id or not Creatures.byId[id] then
			return "unknown creature"
		end
		local n = math.clamp(tonumber(count) or 1, 1, 100)
		local st = math.clamp(tonumber(stage) or 1, 1, #Boosts.stageMult)
		local now = os.time()
		for _ = 1, n do
			data.creatures[HttpService:GenerateGUID(false)] =
				{ id = id, stage = st, caughtAt = now, modifiers = {}, size = "Normal" }
		end
		local entry = data.collection[id]
		if typeof(entry) ~= "table" then
			entry = { caught = 0, maxStage = 1, firstCaughtAt = now }
			data.collection[id] = entry
		end
		entry.caught += n
		entry.maxStage = math.max(entry.maxStage or 1, st)
		DataService.changed(player, "creatures")
		DataService.changed(player, "collection")
		-- same storage rule as a run end: extras beyond the cap are sold at once, not later
		local economy = script.Parent:FindFirstChild("EconomyService")
		local sold = if economy and economy:IsA("ModuleScript")
			then (require(economy) :: any).enforceStorage(player)
			else 0
		return ("gave %d x %s (stage %d)%s"):format(
			n,
			id,
			st,
			if sold > 0 then (", storage full: sold " .. sold) else ""
		)
	end
	cmds.habitat = function(player)
		local data = DataService.get(player)
		if not data then
			return "no data"
		end
		local placed = cleanPlaced(data)
		local lines = BoostRules.describe(CreatureService.totals(player))
		return ("%d/%d placed: %s"):format(#placed, slotsOf(data), table.concat(lines, ", "))
	end
end

function CreatureService.init()
	Net.on("PlaceInHabitat", onPlace)
	Net.on("RemoveFromHabitat", onRemove)
	registerDebug()
end

return CreatureService
