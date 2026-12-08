--!strict
-- EvolutionService (Stage 7 #257): server authority for Stage Evolution in the Evolution Lab
-- (plan/00_GAME_DESIGN.md §6).
--
-- Remotes:
--   StartEvolution(uid: string, duplicateUids: { string })
--     -> { ok, job?, cost?, duration?, reason? }
--     Validates everything atomically via Shared/EvolutionRules before mutating data:
--       * not mid-run; no evolution job running (max 1 slot); character on its own plot (#278,
--         "not_on_plot");
--       * target owned, not at max stage, not in cargo;
--       * exact count of distinct, owned, same-species Stage 1 duplicates, none the target, none
--         equipped as a companion, none placed in the aquarium, none evolving;
--       * enough coins.
--     Duration is shortened by the player's `evolveTime` aquarium boost within its cap
--     (excluding sacrificed duplicates so destroyed creatures cannot boost their own evolution).
--   ClaimEvolution()
--     -> { ok, uid?, creatureId?, stage?, modifiers?, remaining?, reason? }
--     When os.time() >= job.endsAt, advances owned.stage += 1, keeps the highest modifier among
--     target + sacrificed duplicates, updates collection.maxStage, and clears the job.
--
-- QA (Studio / owner only, via DebugService):
--   "evolvefinish" — fast-forwards the active evolution timer to ready now
--   "evolvestatus" — prints the active evolution job and remaining seconds

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Evolution = require(Shared.Config.Evolution)
local EvolutionRules = require(Shared.EvolutionRules)
local Types = require(Shared.Types)
local Creatures = require(Shared.Config.Creatures)
local StationRules = require(Shared.StationRules)

local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local CreatureService = require(script.Parent.CreatureService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local TradeLocks = require(script.Parent.TradeLocks)
local BaseService = require(script.Parent.BaseService)
local ProgressEvents = require(script.Parent.ProgressEvents)

local EvolutionService = {}

type StartResult = {
	ok: boolean,
	job: Types.EvolutionJob?,
	cost: number?,
	duration: number?,
	reason: string?,
}

type ClaimResult = {
	ok: boolean,
	uid: string?,
	creatureId: string?,
	stage: number?,
	modifiers: { string }?,
	remaining: number?,
	reason: string?,
}

local function parseDuplicateList(raw: unknown): { string }?
	if type(raw) ~= "table" then
		return nil
	end
	local list = raw :: { any }
	local n = #list
	if n == 0 or n > Evolution.maxDuplicatesPerRequest then
		return nil
	end
	-- Reject tables with holes or non-array keys
	local count = 0
	for _ in list do
		count += 1
	end
	if count ~= n then
		return nil
	end
	local out: { string } = {}
	for i = 1, n do
		local item = list[i]
		if not Guard.string(item, 64) or #(item :: string) == 0 then
			return nil
		end
		out[i] = item :: string
	end
	return out
end

local function onStartEvolution(player: Player, uid: unknown, duplicateUids: unknown): StartResult
	if not Guard.string(uid, 64) or #(uid :: string) == 0 then
		return { ok = false, reason = "bad" }
	end
	local cleanDups = parseDuplicateList(duplicateUids)
	if not cleanDups then
		return { ok = false, reason = "bad" }
	end
	local targetUid = uid :: string

	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if not BaseService.onOwnPlot(player) then
		return { ok = false, reason = "not_on_plot" } -- #278: stations work at home only
	end

	if TradeLocks.isLocked(player, targetUid) or TradeLocks.anyLocked(player, cleanDups) then
		return { ok = false, reason = TradeLocks.REASON }
	end

	EvolutionRules.reconcileLab(data)
	local totals = EvolutionRules.boostTotalsExcluding(data, cleanDups)
	local check = EvolutionRules.validateStart(data, targetUid, cleanDups, totals, ExpeditionService.hasRun(player))
	if not check.ok then
		return { ok = false, reason = check.reason, cost = check.coins }
	end

	local cost = check.coins :: number
	local duration = check.duration :: number
	local creatureId = check.creatureId :: string
	local fromStage = check.fromStage :: number
	local toStage = check.toStage :: number
	local keepModifiers = check.keepModifiers :: { string }

	-- Atomic mutation: spend coins first; only mutate creatures/lab after coins succeed.
	if not DataService.addCoins(player, -cost) then
		return { ok = false, reason = "coins", cost = cost }
	end

	local creaturesMap = data.creatures :: { [string]: any }
	for _, dupUid in cleanDups do
		creaturesMap[dupUid] = nil
	end

	local now = os.time()
	local job: Types.EvolutionJob = {
		uid = targetUid,
		creatureId = creatureId,
		fromStage = fromStage,
		toStage = toStage,
		startedAt = now,
		endsAt = now + duration,
		keepModifiers = table.clone(keepModifiers),
	}
	table.insert(data.lab.evolutions, job)

	DataService.changed(player, "creatures")
	DataService.changed(player, "lab")

	return {
		ok = true,
		job = Types.deepCopy(job),
		cost = cost,
		duration = duration,
	}
end

local function onClaimEvolution(player: Player): ClaimResult
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end

	EvolutionRules.reconcileLab(data)
	local now = os.time()
	local check = EvolutionRules.validateClaim(data, now, ExpeditionService.hasRun(player))
	if not check.ok then
		if check.orphan and #data.lab.evolutions > 0 then
			-- Target creature no longer exists: drop the orphaned job so the lab isn't stuck
			table.remove(data.lab.evolutions, 1)
			DataService.changed(player, "lab")
		end
		return { ok = false, reason = check.reason, remaining = check.remaining }
	end

	local job = check.job :: Types.EvolutionJob
	local toStage = check.toStage :: number
	local keepModifiers = check.keepModifiers :: { string }
	local owned = data.creatures[job.uid]
	if not owned then
		table.remove(data.lab.evolutions, 1)
		DataService.changed(player, "lab")
		return { ok = false, reason = "not_owned" }
	end

	table.remove(data.lab.evolutions, 1)
	owned.stage = toStage
	owned.modifiers = table.clone(keepModifiers)
	StationRules.noteModifiers(data, keepModifiers) -- the Infuser remembers it after a sale (#421)

	-- Track highest evolved stage in the Collection Book
	local entry = data.collection[owned.id]
	if typeof(entry) ~= "table" then
		entry = { caught = 1, maxStage = toStage, firstCaughtAt = now }
		data.collection[owned.id] = entry
	else
		entry.maxStage = math.max(if type(entry.maxStage) == "number" then entry.maxStage else 1, toStage)
	end

	DataService.changed(player, "creatures")
	DataService.changed(player, "lab")
	DataService.changed(player, "collection")
	DataService.changed(player, "modifiersFound")

	-- If companions (#229) are present and this creature is equipped, refresh its replicated stage
	local refreshCompanions = (CreatureService :: any).refreshCompanions
	if type(refreshCompanions) == "function" then
		refreshCompanions(player)
	end
	local species = Creatures.byId[owned.id]
	ProgressEvents.fire(player, "evolve", 1, { rarity = species and species.rarity })

	return {
		ok = true,
		uid = job.uid,
		creatureId = owned.id,
		stage = owned.stage,
		modifiers = table.clone(owned.modifiers),
	}
end

-- Evolution potion hook: remove `fraction` of the remaining time of every running evolution.
-- Returns the latest new endsAt, or nil when nothing is running (nothing changed).
function EvolutionService.speedUp(player: Player, fraction: number): number?
	local data = DataService.get(player)
	if not data then
		return nil
	end
	EvolutionRules.reconcileLab(data)
	local changes = EvolutionRules.speedUp(data, os.time(), fraction)
	if #changes == 0 then
		return nil
	end
	local latest = 0
	for _, c in changes do
		local endsAt = math.floor(c.endsAt)
		data.lab.evolutions[c.index].endsAt = endsAt
		latest = math.max(latest, endsAt)
	end
	DataService.changed(player, "lab")
	return latest
end

local function onLoaded(player: Player, data: any)
	if EvolutionRules.reconcileLab(data) then
		DataService.changed(player, "lab")
	end
end

local function registerDebug()
	local cmds = DebugService.commands
	cmds.evolvefinish = function(player: Player)
		local data = DataService.get(player)
		if not data then
			return "no data"
		end
		EvolutionRules.reconcileLab(data)
		local job = data.lab.evolutions[1]
		if not job then
			return "no active evolution job"
		end
		job.endsAt = os.time()
		DataService.changed(player, "lab")
		return ("evolution ready to claim: %s (Stage %d -> %d)"):format(job.creatureId, job.fromStage, job.toStage)
	end
	cmds.evolvestatus = function(player: Player)
		local data = DataService.get(player)
		if not data then
			return "no data"
		end
		EvolutionRules.reconcileLab(data)
		local job = data.lab.evolutions[1]
		if not job then
			return "no active evolution job"
		end
		local left = math.max(0, job.endsAt - os.time())
		return ("%s (%s) Stage %d -> %d, %ds left"):format(job.creatureId, job.uid, job.fromStage, job.toStage, left)
	end
end

function EvolutionService.init()
	Net.on("StartEvolution", onStartEvolution)
	Net.on("ClaimEvolution", onClaimEvolution)
	DataService.Loaded:Connect(onLoaded)
	for _, player in Players:GetPlayers() do
		local data = DataService.get(player)
		if data then
			onLoaded(player, data)
		end
	end
	registerDebug()
end

return EvolutionService
