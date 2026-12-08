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
-- Companions (#229, Config/Companions, plan/00_GAME_DESIGN.md §5d):
--   EquipCompanion(uid: string)   -> { ok, equipped?, reason? }   equipped = the new list of uids
--   UnequipCompanion(uid: string) -> { ok, equipped?, reason? }
--   Reasons: "bad", "no_data", "not_owned", "already", "full", "not_equipped".
--   Slots: BoostRules.companionSlots (1, +1 with the Chapter 1 book complete, +1 with the PetSlot pass, max 3), saved in
--   data.companions.slots. A creature may be placed in the aquarium AND be a companion (the same
--   creature); EconomyService refuses to sell an equipped one. The bonus adds into the aquarium
--   totals under the same caps (BoostRules.totalsWith): income live, runs snapshot at launch.
--   Replication: character attribute "Companions" = comma-separated "<creatureId>:<stage>"
--   (e.g. "DuskManta:1,CloudPuff:3"), so every client renders everyone's companions with their
--   stage look (CreatureLook) without a remote. Character attribute "PetTrail" = true while the
--   player owns the Pet Trail pass (#682); the client draws the trail.
--
-- API: CreatureService.totals(player) -> BoostRules.Totals   (aquarium + companions right now)
--      CreatureService.equipped(player) -> { string }          equipped uids (cleaned)
--
-- QA (Studio / owner only, via DebugService): "give '<CreatureId> [count] [stage]'" adds owned
-- creatures (e.g. give "CloudPuff 5 2"), "habitat" prints the placed uids and the boost totals.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Boosts = require(Shared.Config.Boosts)
local BoostRules = require(Shared.BoostRules)
local Companions = require(Shared.Config.Companions)
local ExpansionRules = require(Shared.ExpansionRules)
local Creatures = require(Shared.Config.Creatures)
local CreatureLook = require(Shared.CreatureLook)
local MonetizationRules = require(Shared.MonetizationRules)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local TradeLocks = require(script.Parent.TradeLocks)
local ProgressEvents = require(script.Parent.ProgressEvents)

local CreatureService = {}

type Result = { ok: boolean, placed: { string }?, reason: string? }
type CompanionResult = { ok: boolean, equipped: { string }?, reason: string? }

local ATTRIBUTE = "Companions"
local VIP_TRAIL_ATTRIBUTE = "VipTrail" -- true on the character while the player owns the VIP pass (#737)
local TRAIL_ATTRIBUTE = "PetTrail" -- true on the character while the player owns the Pet Trail pass

local function slotsOf(data: any): number
	return ExpansionRules.slotsFor(data) -- habitat.slots + base expansion bonus (#270)
end

-- the placed list, cleaned of uids that no longer exist (sold / fused) and trimmed to the slots
local function cleanPlaced(data: any): { string }
	data.habitat = data.habitat or { slots = Boosts.slots.start, placed = {} }
	local clean = BoostRules.validPlaced(data.creatures, data.habitat.placed, slotsOf(data))
	data.habitat.placed = clean
	return clean
end

-- companion slots from the collection (saved so the client can show them)
local function companionSlotsOf(data: any): number
	return BoostRules.companionSlotsOf(data)
end

-- data.companions, created if missing, the equipped list cleaned of uids that no longer exist and
-- trimmed to the slots. Returns the cleaned list (the saved one) and whether anything changed.
local function cleanEquipped(data: any): ({ string }, boolean)
	local comp = data.companions
	if typeof(comp) ~= "table" then
		comp = { slots = Companions.slots.start, equipped = {} }
		data.companions = comp
	end
	local before = if typeof(comp.equipped) == "table" then comp.equipped else {}
	local slots = companionSlotsOf(data)
	local clean = BoostRules.validCompanions(data.creatures, before, slots)
	local changed = comp.slots ~= slots or #clean ~= #before
	if not changed then
		for i, uid in clean do
			if before[i] ~= uid then
				changed = true
				break
			end
		end
	end
	comp.slots = slots
	comp.equipped = clean
	return clean, changed
end

-- character attribute "Companions" = comma-separated "<creatureId>:<stage>" of the equipped companions
local function replicate(player: Player)
	local character = player.Character
	local data = DataService.get(player)
	if not character or not data then
		return
	end
	local ids: { string } = {}
	for _, uid in (cleanEquipped(data)) do
		local owned = data.creatures[uid]
		if owned and Creatures.byId[owned.id] then
			table.insert(ids, owned.id .. ":" .. tostring(CreatureLook.clampStage(owned.stage)))
		end
	end
	local value = table.concat(ids, ",")
	if character:GetAttribute(ATTRIBUTE) ~= value then
		character:SetAttribute(ATTRIBUTE, value)
	end
	-- Pet Trail pass (cosmetic, #682): the server decides, every client draws it
	local trail: boolean? = if MonetizationRules.owns(data, "PetTrail") then true else nil
	if character:GetAttribute(TRAIL_ATTRIBUTE) ~= trail then
		character:SetAttribute(TRAIL_ATTRIBUTE, trail)
	end
	-- VIP trail (cosmetic, #737): same pattern, drawn by VipCosmeticsController at the base only
	local vipTrail: boolean? = if MonetizationRules.cosmetics(data).VipTrail then true else nil
	if character:GetAttribute(VIP_TRAIL_ATTRIBUTE) ~= vipTrail then
		character:SetAttribute(VIP_TRAIL_ATTRIBUTE, vipTrail)
	end
end

-- no-yield, best effort (#769): put `uid` into a free buddy slot of the profile we hold. Returns
-- whether it joined. The caller replicates (CreatureService.refreshCompanions) once it is safe.
function CreatureService.tryEquipInMemory(player: Player, data: any, uid: string): boolean
	if type(data.creatures) ~= "table" or not data.creatures[uid] then
		return false
	end
	local equipped = cleanEquipped(data)
	if table.find(equipped, uid) or #equipped >= companionSlotsOf(data) then
		return false
	end
	table.insert(equipped, uid)
	DataService.changed(player, "companions")
	return true
end

-- after anything that may remove creatures (sell, fuse): drop missing companions and replicate
function CreatureService.refreshCompanions(player: Player)
	local data = DataService.get(player)
	if not data then
		return
	end
	local _, changed = cleanEquipped(data)
	if changed then
		DataService.changed(player, "companions")
	end
	replicate(player)
end

-- the cleaned equipped list; when cleaning changed it, the client is told and the attribute updated
local function equippedNow(player: Player, data: any): { string }
	local equipped, changed = cleanEquipped(data)
	if changed then
		DataService.changed(player, "companions")
		replicate(player)
	end
	return equipped
end

function CreatureService.totals(player: Player): BoostRules.Totals
	local data = DataService.get(player)
	if not data then
		return {}
	end
	return BoostRules.totalsWith(
		data.creatures :: any,
		data.habitat and data.habitat.placed,
		slotsOf(data),
		equippedNow(player, data),
		companionSlotsOf(data)
	)
end

function CreatureService.equipped(player: Player): { string }
	local data = DataService.get(player)
	if not data then
		return {}
	end
	return table.clone(equippedNow(player, data))
end

-- NOTE (#288, decision): a creature that is evolving in the Evolution Lab may stay in the aquarium
-- and be a buddy. Do not add an "evolving" check here.
local function onEquip(player: Player, uid: unknown): CompanionResult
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
	if TradeLocks.isLocked(player, id) then
		return { ok = false, reason = TradeLocks.REASON }
	end
	local equipped = cleanEquipped(data)
	if table.find(equipped, id) then
		return { ok = false, reason = "already" }
	end
	if #equipped >= companionSlotsOf(data) then
		return { ok = false, reason = "full" }
	end
	table.insert(equipped, id)
	DataService.changed(player, "companions")
	replicate(player)
	return { ok = true, equipped = table.clone(equipped) }
end

local function onUnequip(player: Player, uid: unknown): CompanionResult
	if not Guard.string(uid, 64) then
		return { ok = false, reason = "bad" }
	end
	local id = uid :: string
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	local equipped = cleanEquipped(data)
	local i = table.find(equipped, id)
	if not i then
		return { ok = false, reason = "not_equipped" }
	end
	table.remove(equipped, i)
	DataService.changed(player, "companions")
	replicate(player)
	return { ok = true, equipped = table.clone(equipped) }
end

-- on load: creatures without origin are caught ones; clean the list; replicate on every spawn
local function onLoaded(player: Player, data: any)
	for _, owned in data.creatures do
		if typeof(owned) == "table" and owned.origin == nil then
			owned.origin = "caught"
		end
	end
	local _, changed = cleanEquipped(data)
	if changed then
		DataService.changed(player, "companions")
	end
	replicate(player)
end

local function watchPlayer(player: Player)
	player.CharacterAdded:Connect(function()
		replicate(player)
	end)
	replicate(player)
end

-- NOTE (#288, decision): a creature that is evolving in the Evolution Lab may stay in the aquarium
-- and be a buddy. Do not add an "evolving" check here.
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
	if TradeLocks.isLocked(player, id) then
		return { ok = false, reason = TradeLocks.REASON }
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
	ProgressEvents.fire(player, "place", 1, { creatureId = data.creatures[id].id })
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
		if (Creatures.byId[id] :: any).pet then
			return "robux pet: use `receipt Pet1..3`"
		end
		local n = math.clamp(tonumber(count) or 1, 1, 100)
		local st = math.clamp(tonumber(stage) or 1, 1, #Boosts.stageMult)
		local now = os.time()
		for _ = 1, n do
			data.creatures[HttpService:GenerateGUID(false)] =
				{ id = id, stage = st, caughtAt = now, modifiers = {}, size = "Normal", origin = "caught" }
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
		local equipped = cleanEquipped(data)
		return ("%d/%d placed, %d/%d companions: %s"):format(
			#placed,
			slotsOf(data),
			#equipped,
			companionSlotsOf(data),
			table.concat(lines, ", ")
		)
	end
end

function CreatureService.init()
	Net.on("PlaceInHabitat", onPlace)
	Net.on("RemoveFromHabitat", onRemove)
	Net.on("EquipCompanion", onEquip)
	Net.on("UnequipCompanion", onUnequip)
	DataService.Loaded:Connect(onLoaded)
	DataService.Changed:Connect(function(player: Player, key: string)
		if key == "passes" then
			CreatureService.refreshCompanions(player) -- slots + trail follow a pass bought mid-session
		end
	end)
	Players.PlayerAdded:Connect(watchPlayer)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
		local data = DataService.get(player)
		if data then
			onLoaded(player, data)
		end
	end
	registerDebug()
end

return CreatureService
