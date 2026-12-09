--!strict
-- PotionService (Stage 7, plan/00_GAME_DESIGN.md §11b): owning, using and timing potions.
--
-- Remote:
--   UsePotion(id: string) -> { ok, reason?, active?, remaining? }
--   Reasons: "bad", "no_data", "unknown", "none" (not owned), "unavailable", "max", "otherRunning" (same effect already running; `other` = that potion id), and for the
--   Evolution / Research potions "nothing_running" (potion kept). `remaining` = seconds left after a speed-up. On success one potion is spent and the buff is
--   extended (stacks duration, never strength). `active` = data.potions.active.
--
-- Data: data.potions = { owned = { [id] = count }, active = { [id] = { endsAt?, runsLeft? } } }
-- (Shared/PotionRules). Time buffs store `endsAt` (os.time), so they tick offline too.
--
-- Effects are read where they matter: ExpeditionService (luck, modifier chance, speed, battery,
-- beam range, snapshotted at launch; run buffs use one run per launch) and EconomyService (coins).
-- API: PotionService.effects(player) -> PotionRules.Effects ; PotionService.give(player, id, n)
-- (Brewery / shop hook, later Issues).
--
-- QA (Studio / owner only, DebugService): potion "<id> <count>" gives potions, e.g. potion "Luck1 2".

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Potions = require(Shared.Config.Potions)
local PotionRules = require(Shared.PotionRules)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local EvolutionService = require(script.Parent.EvolutionService)
local ResearchService = require(script.Parent.ResearchService)

local PotionService = {}

local PRUNE_SECONDS = 20

type Result = {
	ok: boolean,
	reason: string?,
	active: { [string]: PotionRules.Active }?,
	other: string?, -- reason "otherRunning": the id of the potion that is running
	remaining: number?, -- once potions: seconds left on the longest job that was sped up
}

-- the profile's potions table, normalized in place (old saves, junk) and cleaned of expired buffs
local function potionsOf(player: Player): PotionRules.PotionData?
	local data = DataService.get(player)
	if not data then
		return nil
	end
	local d: any = data
	if type(d.potions) ~= "table" then
		d.potions = { owned = {}, active = {} }
	end
	PotionRules.normalizeInPlace(d.potions)
	PotionRules.prune(d.potions, os.time())
	return d.potions
end

function PotionService.effects(player: Player): PotionRules.Effects
	local p = potionsOf(player)
	return PotionRules.effects(p, os.time())
end

function PotionService.give(player: Player, id: string, count: number): boolean
	local p = potionsOf(player)
	if not p or not PotionRules.give(p, id, count) then
		return false
	end
	DataService.changed(player, "potions")
	return true
end

local function onUse(player: Player, id: unknown): Result
	if not Guard.string(id, 32) then
		return { ok = false, reason = "bad" }
	end
	local p = potionsOf(player)
	if not p then
		return { ok = false, reason = "no_data" }
	end
	local potionId = id :: string
	local def = Potions.byId[potionId]
	local remaining: number? = nil
	if def and def.once and def.available and (p.owned[potionId] or 0) >= 1 then
		-- the hook runs only after the potion is known to be owned and usable, and the potion is
		-- spent only if the hook changed something (no yield between the two)
		local latest: number? = nil
		if def.stat == "evolution" then
			latest = EvolutionService.speedUp(player, def.mult)
		elseif def.stat == "research" then
			latest = ResearchService.speedUp(player, def.mult)
		end
		if not latest then
			return { ok = false, reason = "nothing_running" }
		end
		remaining = math.max(0, latest - os.time())
	end
	local ok, reason = PotionRules.use(p, potionId, os.time())
	if not ok then
		return {
			ok = false,
			reason = reason,
			other = if reason == "otherRunning" then PotionRules.otherRunning(p, potionId, os.time()) else nil,
		}
	end
	DataService.changed(player, "potions")
	return { ok = true, active = p.active, remaining = remaining }
end

function PotionService.init()
	Net.on("UsePotion", onUse)

	DataService.Loaded:Connect(function(player: Player)
		-- deferred: EconomyService reads a Coin potion's endsAt for offline pay before this prunes it
		task.defer(function()
			if player.Parent and potionsOf(player) then
				DataService.changed(player, "potions")
			end
		end)
	end)

	DebugService.commands.potion = function(player, arg)
		if not Guard.string(arg, 48) then
			return "usage: potion '<id> <count>'"
		end
		local id, n = string.match(arg :: string, "^(%w+)%s*(%d*)$")
		if not id or not Potions.byId[id] then
			local ids = {}
			for _, d in Potions.list do
				table.insert(ids, d.id)
			end
			return "usage: potion '<id> <count>', ids: " .. table.concat(ids, ", ")
		end
		local count = math.clamp(tonumber(n) or 1, 1, 99)
		if not PotionService.give(player, id, count) then
			return "failed"
		end
		return ("gave %d x %s"):format(count, id)
	end
end

function PotionService.start()
	-- expired buffs leave the saved data (the client hides them by itself at endsAt)
	while true do
		task.wait(PRUNE_SECONDS)
		for _, player in Players:GetPlayers() do
			-- one bad save must never end this loop
			local ok, err = xpcall(function()
				local data = DataService.get(player)
				local p: any = data and (data :: any).potions
				if type(p) ~= "table" then
					return true
				end
				PotionRules.normalizeInPlace(p)
				if PotionRules.prune(p, os.time()) then
					DataService.changed(player, "potions")
				end
				return true
			end, function(e: any)
				return tostring(e)
			end)
			if not ok then
				warn("PotionService prune failed:", err)
			end
		end
	end
end

return PotionService
