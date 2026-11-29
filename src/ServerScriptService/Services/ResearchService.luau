--!strict
-- ResearchService (Stage 7 #266): the Research Station's timed tech tree. The server prices,
-- times and finishes every job; the client only asks (plan/00_GAME_DESIGN.md §6b).
--
-- Remotes (Config/Research, Shared/ResearchRules):
--   StartResearch(id: string) -> { ok, endsAt?, cost?, reason? }
--     Reasons: "bad", "no_data", "locked" (station or prerequisites), "unknown", "done", "soon"
--     (its system isn't in the game yet), "busy" (a job is running), "inrun" (mid-run), "coins".
--   ClaimResearch() -> { ok, id?, reason? }   Reasons: "no_data", "none", "not_ready"
--
-- Data: research = { done = { [id] = true }, active = false | { id, endsAt } }; endsAt is os.time(),
-- so jobs keep running while the player is offline. The finished job is claimed at the station
-- (the effect starts then), never lost. Effects feed Stats via ResearchRules (ExpeditionService:
-- drone stats; EconomyService: sell price, income, offline cap).
--
-- API for the potions PR (#260): ResearchService.speedUp(player, fraction) removes that
-- fraction of the remaining time (Research Potion = 0.5).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local ResearchRules = require(Shared.ResearchRules)
local DataService = require(script.Parent.DataService)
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
	local now = os.time()
	local q = ResearchRules.canStart(data, id :: string, now)
	if not q.ok then
		return { ok = false, reason = q.reason, cost = q.cost }
	end
	local cost = q.cost :: number
	if not DataService.addCoins(player, -cost) then
		return { ok = false, reason = "coins", cost = cost }
	end
	local endsAt = now + (q.seconds :: number)
	data.research.active = { id = id :: string, endsAt = endsAt }
	DataService.changed(player, "research")
	return { ok = true, endsAt = math.floor(endsAt), cost = cost }
end

local function onClaim(player: Player): ClaimReply
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	local a = ResearchRules.active(data)
	if not a then
		return { ok = false, reason = "none" }
	end
	if not ResearchRules.isFinished(data, os.time()) then
		return { ok = false, reason = "not_ready" }
	end
	if type(data.research.done) ~= "table" then
		data.research.done = {}
	end
	data.research.done[a.id] = true
	data.research.active = false
	DataService.changed(player, "research")
	return { ok = true, id = a.id }
end

-- Research potion hook: remove `fraction` of the remaining time. Returns the new endsAt.
function ResearchService.speedUp(player: Player, fraction: number): number?
	local data = DataService.get(player)
	if not data then
		return nil
	end
	local endsAt = ResearchRules.speedUp(data, os.time(), fraction)
	if endsAt == nil then
		return nil
	end
	local a = ResearchRules.active(data)
	if a then
		data.research.active = { id = a.id, endsAt = math.floor(endsAt) }
		DataService.changed(player, "research")
	end
	return endsAt
end

function ResearchService.init()
	Net.on("StartResearch", onStart)
	Net.on("ClaimResearch", onClaim)
end

return ResearchService
