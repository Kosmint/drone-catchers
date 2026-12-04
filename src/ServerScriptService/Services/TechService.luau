--!strict
-- TechService (Stage 9 #337): buying Propulsion Tech, the chapter gate (plan/02_CONTENT.md §4).
-- The server checks everything with Shared/TechRules; the client only asks.
--
-- Remote:
--   BuyTech(techId: string) -> { ok, reason?, tech?, chapter?, cost? }
--   Reasons: "bad" (types), "no_data", "busy" (mid-run / a buy in progress), "not_on_plot",
--   "locked" (the Workshop is not open yet), then TechRules: "unknown", "owned", "order",
--   "engine", "collection", "coins".
--   Rate limit: Net (1/s, burst 2) plus one buy in flight per player.
--   Coins are taken only after the install is prepared; if the install still errors, the rocket
--   is restored and the coins refunded (#376). The Workshop asks the player to confirm first.
--
-- Data: rocket.tech = the tech id and rocket.engine = 1 (TechRules.install); Stats.maxChapter(data) reads it, so ExpeditionService accepts
-- launches up to that chapter. Debug: `tech <id|none>` (Studio/owner only, DebugService).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Tech = require(Shared.Config.Tech)
local TechRules = require(Shared.TechRules)
local Stats = require(Shared.Stats)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local BaseService = require(script.Parent.BaseService)
local ProgressEvents = require(script.Parent.ProgressEvents)

local TechService = {}

local STATION_ID = "Workshop" -- the Propulsion Tech card lives in the Rocket Workshop

type BuyResult = { ok: boolean, reason: string?, tech: string?, chapter: number?, cost: number? }

local inFlight: { [Player]: boolean } = {}

local function buy(player: Player, techId: string): BuyResult
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "busy" }
	end
	if not BaseService.onOwnPlot(player) then
		return { ok = false, reason = "not_on_plot" }
	end
	if not BaseService.stationUnlocked(data, STATION_ID) then
		return { ok = false, reason = "locked" }
	end
	local q = TechRules.quote(data, techId)
	if not q.ok then
		return { ok = false, reason = q.reason, cost = q.cost }
	end
	-- prepare everything the install needs before any coins move (#376)
	local t = Tech.byId[techId]
	if not t then
		return { ok = false, reason = "unknown" }
	end
	if typeof(data.rocket) ~= "table" then
		return { ok = false, reason = "no_data" }
	end
	local prevTech, prevEngine = data.rocket.tech, data.rocket.engine
	if not DataService.addCoins(player, -q.cost) then
		return { ok = false, reason = "coins", cost = q.cost }
	end
	local okInstall, errInstall = pcall(function()
		TechRules.install(data, t.id) -- also resets the engine to Lv 1
	end)
	if not okInstall then
		-- put the rocket back and refund directly (not addCoins: a refund is not coins earned)
		data.rocket.tech, data.rocket.engine = prevTech, prevEngine
		data.coins += q.cost
		pcall(function()
			DataService.changed(player, "coins")
		end)
		error(errInstall, 0) -- Net logs it; onBuyTech releases the lock
	end
	local result: BuyResult = { ok = true, tech = t.id, chapter = Stats.maxChapter(data), cost = q.cost }
	-- coins are spent and the tech is set: a later error must not report a failed buy
	local okChanged, errChanged = pcall(function()
		DataService.changed(player, "rocket")
	end)
	if not okChanged then
		warn("[TechService] changed(rocket) failed: " .. tostring(errChanged))
	end
	local okRefresh, errRefresh = pcall(function()
		BaseService.refreshEngine(player)
	end)
	if not okRefresh then
		warn("[TechService] refreshEngine failed: " .. tostring(errRefresh))
	end
	ProgressEvents.fire(player, "tech", 1, { techId = t.id })
	return result
end

local function onBuyTech(player: Player, techId: unknown): BuyResult
	if not Guard.string(techId, 32) then
		return { ok = false, reason = "bad" }
	end
	if inFlight[player] then
		return { ok = false, reason = "busy" }
	end
	inFlight[player] = true
	local ok, res = pcall(buy, player, techId :: string)
	inFlight[player] = nil
	if not ok then
		error(res, 0) -- Net logs it; the lock is already released
	end
	return res
end

local function registerDebug()
	-- tech <id|none>: set the propulsion tech directly (none = the starter tech, Chapter 1 only)
	DebugService.commands.tech = function(player: Player, arg: any): string
		local data = DataService.get(player)
		if not data then
			return "no data"
		end
		if not Guard.string(arg, 32) then
			return "usage: tech <id|none>"
		end
		local id = if arg == "none" then Tech.starter else arg :: string
		if id ~= Tech.starter and not Tech.byId[id] then
			local ids = { "none" }
			for _, t in Tech.list do
				table.insert(ids, t.id)
			end
			return "unknown tech; use one of: " .. table.concat(ids, ", ")
		end
		TechRules.install(data, id) -- engine back to Lv 1, like a real buy
		DataService.changed(player, "rocket")
		BaseService.refreshEngine(player)
		return string.format("tech = %s, engine = 1 (max chapter %d)", id, Stats.maxChapter(data))
	end
end

function TechService.init()
	Net.on("BuyTech", onBuyTech)
	registerDebug()
	game:GetService("Players").PlayerRemoving:Connect(function(p: Player)
		inFlight[p] = nil
	end)
end

return TechService
