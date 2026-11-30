--!strict
-- BreweryRules (Stage 7 #265): pure Potion Brewery maths shared by the server (authority) and the
-- client panel. No instances. Covered by scripts/tests/BreweryRules.spec.luau.
--   data.essence = number; data.brewery = { job = false | { potionId, startedAt, endsAt } } (os.time)
--   essenceFor(rarityId)            essence one sold creature gives
--   validateStart(data, id, now)    { ok, reason?, recipe? }
--     reasons: "unknown", "locked", "busy", "coins", "essence"
--   job / remaining / isFinished    the running job (junk counts as none)
--   reconcile(data)                 repairs junk in place, true when something changed

local Shared = script.Parent
local Brewery = require(Shared.Config.Brewery)
local Creatures = require(Shared.Config.Creatures)
local StationRules = require(Shared.StationRules)

export type Job = { potionId: string, startedAt: number, endsAt: number }
export type StartResult = { ok: boolean, reason: string?, recipe: Brewery.Recipe? }

local BreweryRules = {}

local function num(v: any): number
	return if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then v else 0
end

function BreweryRules.essenceFor(rarityId: string): number
	return Brewery.essencePerRarity[rarityId] or 0
end

-- Essence for selling this creature species (rarity only: modifiers, size, stage don't count).
function BreweryRules.essenceForCreature(creatureId: string): number
	local c = Creatures.byId[creatureId]
	return if c then BreweryRules.essenceFor(c.rarity) else 0
end

-- Essence a fusion of these owned creatures gives at start: fusionShare x the sum of their rarity
-- essence, rounded down (unknown uids/species count 0).
function BreweryRules.fusionEssence(creatures: any, uids: { string }): number
	if type(creatures) ~= "table" then
		return 0
	end
	local total = 0
	for _, uid in uids do
		local owned = creatures[uid]
		if type(owned) == "table" and type(owned.id) == "string" then
			total += BreweryRules.essenceForCreature(owned.id)
		end
	end
	return math.floor(total * Brewery.fusionShare)
end

function BreweryRules.essenceOf(data: any): number
	return math.max(0, math.floor(num(if type(data) == "table" then data.essence else 0)))
end

-- The running job or nil. A job for an unknown potion counts as none.
function BreweryRules.job(data: any): Job?
	local b = if type(data) == "table" then data.brewery else nil
	local j = if type(b) == "table" then b.job else nil
	if type(j) ~= "table" or type(j.potionId) ~= "string" or Brewery.byId[j.potionId] == nil then
		return nil
	end
	if type(j.endsAt) ~= "number" or j.endsAt ~= j.endsAt then
		return nil
	end
	return { potionId = j.potionId, startedAt = num(j.startedAt), endsAt = j.endsAt }
end

function BreweryRules.remaining(data: any, now: number): number
	local j = BreweryRules.job(data)
	if not j then
		return 0
	end
	return math.max(0, j.endsAt - now)
end

function BreweryRules.isFinished(data: any, now: number): boolean
	local j = BreweryRules.job(data)
	return j ~= nil and j.endsAt <= now
end

function BreweryRules.validateStart(data: any, potionId: string, _now: number): StartResult
	local recipe = Brewery.byId[potionId]
	if not recipe then
		return { ok = false, reason = "unknown" }
	end
	if not StationRules.unlocked(data, Brewery.stationId) then
		return { ok = false, reason = "locked", recipe = recipe }
	end
	-- a finished-but-unclaimed job still blocks a new brew
	if BreweryRules.job(data) ~= nil then
		return { ok = false, reason = "busy", recipe = recipe }
	end
	local coins = if type(data) == "table" then num(data.coins) else 0
	if coins < recipe.coins then
		return { ok = false, reason = "coins", recipe = recipe }
	end
	if BreweryRules.essenceOf(data) < recipe.essence then
		return { ok = false, reason = "essence", recipe = recipe }
	end
	return { ok = true, recipe = recipe }
end

-- Repairs data.essence and data.brewery in place (old saves, junk). True when something changed.
function BreweryRules.reconcile(data: any): boolean
	local changed = false
	if type(data.essence) ~= "number" or data.essence ~= data.essence or data.essence < 0 then
		data.essence = 0
		changed = true
	elseif data.essence ~= math.floor(data.essence) or data.essence == math.huge then
		data.essence = if data.essence == math.huge then 0 else math.floor(data.essence)
		changed = true
	end
	if type(data.brewery) ~= "table" then
		data.brewery = { job = false }
		return true
	end
	local j = data.brewery.job
	if j ~= false and BreweryRules.job(data) == nil then
		data.brewery.job = false
		changed = true
	end
	return changed
end

return BreweryRules
