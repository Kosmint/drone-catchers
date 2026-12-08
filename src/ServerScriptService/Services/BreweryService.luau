--!strict
-- BreweryService (Stage 7 #265): the Potion Brewery. Coins + creature essence -> a potion after a
-- timer. The server prices, times and finishes every job; the client only asks.
--
-- Remotes (Config/Brewery, Shared/BreweryRules):
--   StartBrew(potionId: string) -> { ok, endsAt?, reason? }
--     Reasons: "bad", "no_data", "unknown", "locked", "busy" (a job is running or unclaimed),
--     "inrun" (mid-run), "coins", "essence".
--   ClaimBrew() -> { ok, potionId?, reason? }   Reasons: "no_data", "none", "not_ready"
--
-- Data: essence = number (earned by EconomyService when creatures are sold), brewery = { job =
-- false | { potionId, startedAt, endsAt } } (os.time, so brews finish offline). Claiming adds one
-- potion to potions.owned (the inventory, not the active buff). Essence is never tradable.
-- Fusion inputs give Config/Brewery.fusionShare of their essence at fusion start (FusionService).
-- QA (Studio / owner only): brewfinish ends the running brew now.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local BreweryRules = require(Shared.BreweryRules)
local BaseService = require(script.Parent.BaseService)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local PotionService = require(script.Parent.PotionService)

local BreweryService = {}

type StartReply = { ok: boolean, endsAt: number?, reason: string? }
type ClaimReply = { ok: boolean, potionId: string?, reason: string? }

local function onStart(player: Player, potionId: unknown): StartReply
	if not Guard.string(potionId, 32) then
		return { ok = false, reason = "bad" }
	end
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "inrun" }
	end
	if not BaseService.onOwnPlot(player) then
		return { ok = false, reason = "not_on_plot" } -- #687: the Brewery only works at home
	end
	BreweryRules.reconcile(data)
	local now = os.time()
	local q = BreweryRules.validateStart(data, potionId :: string, now)
	if not q.ok or not q.recipe then
		return { ok = false, reason = q.reason }
	end
	local recipe = q.recipe
	-- spend both before the job is written; coins first, essence is only checked above (no yield
	-- between the check and the spend, so nothing can slip in)
	if not DataService.addCoins(player, -recipe.coins) then
		return { ok = false, reason = "coins" }
	end
	data.essence = BreweryRules.essenceOf(data) - recipe.essence
	local endsAt = now + recipe.seconds
	data.brewery.job = { potionId = recipe.potionId, startedAt = now, endsAt = endsAt }
	DataService.changed(player, "essence")
	DataService.changed(player, "brewery")
	return { ok = true, endsAt = endsAt }
end

local function onClaim(player: Player): ClaimReply
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end
	BreweryRules.reconcile(data)
	local job = BreweryRules.job(data)
	if not job then
		return { ok = false, reason = "none" }
	end
	if not BreweryRules.isFinished(data, os.time()) then
		return { ok = false, reason = "not_ready" }
	end
	if not PotionService.give(player, job.potionId, 1) then
		return { ok = false, reason = "none" }
	end
	data.brewery.job = false
	DataService.changed(player, "brewery")
	return { ok = true, potionId = job.potionId }
end

function BreweryService.init()
	Net.on("StartBrew", onStart)
	Net.on("ClaimBrew", onClaim)

	DataService.Loaded:Connect(function(player: Player, data: any)
		if BreweryRules.reconcile(data) then
			DataService.changed(player, "essence")
			DataService.changed(player, "brewery")
		end
	end)

	DebugService.commands.brewfinish = function(player)
		local data = DataService.get(player)
		local job = data and BreweryRules.job(data)
		if not data or not job then
			return "no brew running"
		end
		data.brewery.job = { potionId = job.potionId, startedAt = job.startedAt, endsAt = os.time() }
		DataService.changed(player, "brewery")
		return "brew finished: claim it at the Brewery"
	end

	DebugService.commands.essence = function(player, amount)
		local data = DataService.get(player)
		if not data or not Guard.number(amount, 0, 1e9) then
			return "usage: essence <number>"
		end
		data.essence = BreweryRules.essenceOf(data) + math.floor(amount :: number)
		DataService.changed(player, "essence")
		return "essence = " .. data.essence
	end
end

return BreweryService
