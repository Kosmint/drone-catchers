--!strict
-- EvolutionService (Stage 7 #257): server authority for Stage Evolution in the Evolution Lab
-- (plan/00_GAME_DESIGN.md §6).
--
-- Remotes:
--   StartEvolution(uid: string, duplicateUids: { string })
--     -> { ok, job?, cost?, duration?, reason? }
--     Validates everything atomically via Shared/EvolutionRules before mutating data:
--       * not mid-run; no evolution job running (max 1 slot);
--       * target owned, not at max stage, not in cargo;
--       * exact count of distinct, owned, same-species duplicates, none the target, none equipped
--         as a companion; any duplicate currently in an aquarium boost slot is pulled out;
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
local Boosts = require(Shared.Config.Boosts)
local BoostRules = require(Shared.BoostRules)
local Evolution = require(Shared.Config.Evolution)
local EvolutionRules = require(Shared.EvolutionRules)
local Types = require(Shared.Types)

local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local CreatureService = require(script.Parent.CreatureService)
local ExpeditionService = require(script.Parent.ExpeditionService)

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

local function slotsOf(data: any): number
	local s = data.habitat and data.habitat.slots
	if type(s) ~= "number" or s ~= s then
		return Boosts.slots.start
	end
	return math.clamp(math.floor(s), 0, Boosts.slots.max)
end

-- Computes aquarium boost totals excluding the duplicate uids about to be sacrificed.
local function totalsExcluding(data: any, excludedUids: { string }): BoostRules.Totals
	local excluded: { [string]: boolean } = {}
	for _, uid in excludedUids do
		excluded[uid] = true
	end
	local filteredPlaced: { string } = {}
	local placed = data.habitat and data.habitat.placed
	if type(placed) == "table" then
		for _, uid in placed do
			if type(uid) == "string" and not excluded[uid] then
				table.insert(filteredPlaced, uid)
			end
		end
	end
	return BoostRules.totals(data.creatures :: any, filteredPlaced, slotsOf(data))
end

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

	EvolutionRules.reconcileLab(data)
	local totals = totalsExcluding(data, cleanDups)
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

	-- Atomic mutation: spend coins first; only mutate creatures/habitat/lab after coins succeed.
	if not DataService.addCoins(player, -cost) then
		return { ok = false, reason = "coins", cost = cost }
	end

	local removed: { [string]: boolean } = {}
	local creaturesMap = data.creatures :: { [string]: any }
	for _, dupUid in cleanDups do
		creaturesMap[dupUid] = nil
		removed[dupUid] = true
	end

	-- Pull any sacrificed duplicates out of aquarium boost slots
	local habitatChanged = false
	local placed = data.habitat and data.habitat.placed
	if type(placed) == "table" then
		for i = #placed, 1, -1 do
			if removed[placed[i]] then
				table.remove(placed, i)
				habitatChanged = true
			end
		end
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
	if habitatChanged then
		DataService.changed(player, "habitat")
	end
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

	-- If companions (#229) are present and this creature is equipped, refresh its replicated stage
	local refreshCompanions = (CreatureService :: any).refreshCompanions
	if type(refreshCompanions) == "function" then
		refreshCompanions(player)
	end

	return {
		ok = true,
		uid = job.uid,
		creatureId = owned.id,
		stage = owned.stage,
		modifiers = table.clone(owned.modifiers),
	}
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
