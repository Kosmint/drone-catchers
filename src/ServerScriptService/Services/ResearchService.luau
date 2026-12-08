--!strict
-- ResearchService (Stage 7 #266): the Research Station's timed tech tree. The server prices,
-- times and finishes every job; the client only asks (plan/00_GAME_DESIGN.md §6b).
--
-- Remotes (Config/Research, Shared/ResearchRules):
--   StartResearch(id: string) -> { ok, endsAt?, cost?, reason? }
--     Reasons: "bad", "no_data", "locked" (station or prerequisites), "unknown", "done", "soon"
--     (its system isn't in the game yet), "busy" (all research slots are full), "running" (that node is already running), "inrun" (mid-run), "not_on_plot" (#278), "coins".
--   ClaimResearch(id: string) -> { ok, id?, reason? }   Reasons: "no_data", "no_job" (missing/unknown
--     id or not one of the player's jobs), "not_ready"
--
-- Data: research = { done = { [id] = true }, active = { { id, endsAt }, ... } } (max 1 + Lab Wing slots); endsAt is os.time(),
-- so jobs keep running while the player is offline. The finished job is claimed at the station
-- (the effect starts then), never lost. Effects feed Stats via ResearchRules (ExpeditionService:
-- drone stats; EconomyService: sell price, income, offline cap).
--
-- API for the potions PR (#260): ResearchService.speedUp(player, fraction) removes that
-- fraction of the remaining time of every running job (Research Potion = 0.5).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local ResearchRules = require(Shared.ResearchRules)
local DataService = require(script.Parent.DataService)
local CreatureService = require(script.Parent.CreatureService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local BaseService = require(script.Parent.BaseService)

local ResearchService = {}

type StartReply = { ok: boolean, endsAt: number?, cost: number?, reason: string? }
type ClaimReply = { ok: boolean, id: string?, reason: string? }

local STATION_ID = "ResearchStation"

local function onStart(player: Player, id: unknown): StartReply
	if not Guard.string(id, 32) then
		return { ok = false, reason = "bad" }
	end
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if not BaseService.stationUnlocked(data, STATION_ID) then
		return { ok = false, reason = "locked" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "inrun" }
	end
	if not BaseService.onOwnPlot(player) then
		return { ok = false, reason = "not_on_plot" } -- #278: stations work at home only
	end
	local now = os.time()
	local q = ResearchRules.canStart(data, id :: string, now)
	if not q.ok then
		return { ok = false, reason = q.reason, cost = q.cost }
	end
	local cost = q.cost :: number
	if not DataService.addCoins(player, -cost) then
		return { ok = false, reason = "coins", cost = cost }
	end
	-- Aquarium + companion researchTime boost (#428), capped in BoostRules.totals
	local seconds = ResearchRules.effectiveSeconds(q.seconds :: number, CreatureService.totals(player))
	local endsAt = now + seconds
	table.insert(data.research.active, { id = id :: string, endsAt = endsAt })
	DataService.changed(player, "research")
	return { ok = true, endsAt = math.floor(endsAt), cost = cost }
end

local function onClaim(player: Player, id: unknown): ClaimReply
	if not Guard.string(id, 32) then
		return { ok = false, reason = "no_job" }
	end
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	local jobId = id :: string
	if not ResearchRules.job(data, jobId) then
		return { ok = false, reason = "no_job" }
	end
	if not ResearchRules.isFinished(data, jobId, os.time()) then
		return { ok = false, reason = "not_ready" }
	end
	if type(data.research.done) ~= "table" then
		data.research.done = {}
	end
	data.research.done[jobId] = true
	local kept = {}
	for _, j in data.research.active do
		if type(j) == "table" and j.id ~= jobId then
			table.insert(kept, j)
		end
	end
	data.research.active = kept
	DataService.changed(player, "research")
	return { ok = true, id = jobId }
end

-- Research potion hook: remove `fraction` of the remaining time of every running job. Returns the
-- latest new endsAt, or nil when nothing is running.
function ResearchService.speedUp(player: Player, fraction: number): number?
	local data = DataService.get(player)
	if not data then
		return nil
	end
	local now = os.time()
	local jobs = ResearchRules.speedUp(data, now, fraction)
	-- only a job that is still running counts: if every one is already done, nothing changes
	local running = false
	for _, j in ResearchRules.jobs(data) do
		if j.endsAt > now then
			running = true
		end
	end
	if not running then
		return nil
	end
	local latest = 0
	local active = {}
	for _, j in jobs do
		local endsAt = math.floor(j.endsAt)
		latest = math.max(latest, endsAt)
		table.insert(active, { id = j.id, endsAt = endsAt })
	end
	data.research.active = active
	DataService.changed(player, "research")
	return latest
end

function ResearchService.init()
	Net.on("StartResearch", onStart)
	Net.on("ClaimResearch", onClaim)
end

return ResearchService
