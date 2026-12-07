--!strict
-- FusionService (Stage 7 #263): server authority for Fusion in the Evolution Lab
-- (plan/00_GAME_DESIGN.md §6). 3/5/10 same-rarity creatures -> one creature of the next rarity with a
-- guaranteed modifier.
--
-- Remotes:
--   StartFusion(uids: { string }) -> { ok, job?, reason? }
--     Validated via Shared/FusionRules before anything mutates. The output (species, modifier, size)
--     is rolled HERE with a server Random at start and stored in the job, so a rejoin can't reroll.
--     The input creatures are consumed atomically; no coins are charged (Config/Fusion has no cost).
--     They leave data.creatures, so Market/overflow can never sell them mid-fusion.
--   ClaimFusion() -> { ok, creatureId?, uid?, modifiers?, size?, remaining?, reason? }
--     When os.time() >= job.endsAt, adds the rolled creature (stage 1) and clears the job.
--
-- QA (Studio / owner only, via DebugService): "fusionfinish", "fusionstatus".

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Fusion = require(Shared.Config.Fusion)
local BreweryRules = require(Shared.BreweryRules)
local FusionRules = require(Shared.FusionRules)
local Guard = require(Shared.Util.Guard)
local Stats = require(Shared.Stats)
local Types = require(Shared.Types)
local Creatures = require(Shared.Config.Creatures)
local StationRules = require(Shared.StationRules)

local BaseService = require(script.Parent.BaseService)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local TradeLocks = require(script.Parent.TradeLocks)
local ProgressEvents = require(script.Parent.ProgressEvents)

local FusionService = {}

local rng = Random.new()

type Reply = {
	ok: boolean,
	reason: string?,
	job: FusionRules.Job?,
	creatureId: string?,
	uid: string?,
	modifiers: { string }?,
	size: string?,
	remaining: number?,
}

-- Strict array of 1..maxInputsPerRequest unique-looking strings: no holes, no extra keys.
local function parseUids(raw: unknown): { string }?
	if type(raw) ~= "table" then
		return nil
	end
	local list = raw :: { any }
	local n = #list
	if n == 0 or n > Fusion.maxInputsPerRequest then
		return nil
	end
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

local function onStartFusion(player: Player, uids: unknown): Reply
	local clean = parseUids(uids)
	if not clean then
		return { ok = false, reason = "bad" }
	end
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if not BaseService.onOwnPlot(player) then
		return { ok = false, reason = "not_on_plot" } -- #687: the Lab only works at home, like the other stations
	end
	if TradeLocks.anyLocked(player, clean) then
		return { ok = false, reason = TradeLocks.REASON }
	end
	FusionRules.reconcile(data)
	local now = os.time()
	local check = FusionRules.validateStart(data, clean, now, ExpeditionService.hasRun(player))
	if not check.ok then
		return { ok = false, reason = check.reason }
	end
	local result = FusionRules.roll(
		check.inputRarity :: string,
		check.count :: number,
		Stats.maxChapter(data),
		rng :: any,
		check.floor
	)
	if not result then
		return { ok = false, reason = "no_species" }
	end

	local creaturesMap = data.creatures :: { [string]: any }
	-- what goes in, for the panel (display only; taken before the creatures leave storage)
	local inputs = FusionRules.snapshotInputs(creaturesMap, clean)
	for _, uid in clean do
		creaturesMap[uid] = nil
	end
	local job: FusionRules.Job = {
		id = HttpService:GenerateGUID(false),
		inputRarity = check.inputRarity :: string,
		count = check.count :: number,
		startedAt = now,
		endsAt = now + (check.duration :: number),
		result = result,
		inputs = inputs,
	}
	table.insert(data.lab.fusions, job)
	-- Essence now, when the creatures leave: a junked job can't be farmed (rarity only, like sales).
	local essence = check.essence or 0
	if essence > 0 then
		data.essence = BreweryRules.essenceOf(data) + essence
		DataService.changed(player, "essence")
	end
	DataService.changed(player, "creatures")
	DataService.changed(player, "lab")
	return { ok = true, job = Types.deepCopy(job) }
end

local function onClaimFusion(player: Player): Reply
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "busy" }
	end
	FusionRules.reconcile(data)
	local job = data.lab.fusions[1] :: FusionRules.Job?
	if not job then
		return { ok = false, reason = "no_job" }
	end
	local now = os.time()
	if not FusionRules.isFinished(job, now) then
		return { ok = false, reason = "not_ready", remaining = FusionRules.remaining(job, now) }
	end

	-- No storageCap check on purpose: the result is a reward, and the inputs were already removed at
	-- start. If storage filled up meanwhile this may exceed the cap by 1; the next overflow pass handles it.
	local result = job.result
	table.remove(data.lab.fusions, 1)
	local uid = HttpService:GenerateGUID(false)
	data.creatures[uid] = {
		id = result.creatureId,
		stage = 1,
		caughtAt = now,
		modifiers = table.clone(result.modifiers),
		size = result.size,
		origin = "caught", -- a fusion result is never a Robux pet (#634)
	}
	StationRules.noteModifiers(data, result.modifiers) -- the Infuser remembers it after a sale (#421)
	local entry = data.collection[result.creatureId]
	if typeof(entry) ~= "table" then
		entry = { caught = 0, maxStage = 1, firstCaughtAt = now }
		data.collection[result.creatureId] = entry
	end
	entry.caught = (if type(entry.caught) == "number" then entry.caught else 0) + 1

	DataService.changed(player, "creatures")
	DataService.changed(player, "lab")
	DataService.changed(player, "collection")
	DataService.changed(player, "modifiersFound")
	local species = Creatures.byId[result.creatureId]
	ProgressEvents.fire(player, "fuse", 1, { rarity = species and species.rarity })
	return {
		ok = true,
		uid = uid,
		creatureId = result.creatureId,
		modifiers = table.clone(result.modifiers),
		size = result.size,
	}
end

local function onLoaded(player: Player, data: any)
	if FusionRules.reconcile(data) then
		DataService.changed(player, "lab")
	end
end

local function registerDebug()
	local cmds = DebugService.commands
	cmds.fusionfinish = function(player: Player)
		local data = DataService.get(player)
		if not data then
			return "no data"
		end
		FusionRules.reconcile(data)
		local job = data.lab.fusions[1]
		if not job then
			return "no active fusion job"
		end
		job.endsAt = os.time()
		DataService.changed(player, "lab")
		return ("fusion ready to claim: %s"):format(job.result.creatureId)
	end
	cmds.fusionstatus = function(player: Player)
		local data = DataService.get(player)
		if not data then
			return "no data"
		end
		FusionRules.reconcile(data)
		local job = data.lab.fusions[1]
		if not job then
			return "no active fusion job"
		end
		return ("%dx %s -> %s [%s] %s, %ds left"):format(
			job.count,
			job.inputRarity,
			job.result.creatureId,
			table.concat(job.result.modifiers, ","),
			job.result.size,
			FusionRules.remaining(job, os.time())
		)
	end
end

function FusionService.init()
	Net.on("StartFusion", onStartFusion)
	Net.on("ClaimFusion", onClaimFusion)
	DataService.Loaded:Connect(onLoaded)
	for _, player in Players:GetPlayers() do
		local data = DataService.get(player)
		if data then
			onLoaded(player, data)
		end
	end
	registerDebug()
end

return FusionService
