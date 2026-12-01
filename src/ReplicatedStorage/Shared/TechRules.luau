--!strict
-- TechRules (Stage 9 #337): pure Propulsion Tech rules, shared by the server (TechService, the
-- authority) and the Workshop card. No Roblox instances; covered by scripts/tests/TechRules.spec.luau.
--
-- quote(data, techId) -> {
--   ok, reason?, cost,
--   missing = { engine = levels short, coins = coins short, collection = creatures short },
--   caught, need, total,   -- the Collection Book check (creatures of `collectionChapter`)
-- }
-- reason: "unknown" (no such tech), "owned" (the player has it or a later one), "order" (needs an
-- earlier tech first), then the first missing piece: "engine", "collection", "coins".
-- `missing` always lists every missing piece, so the card can show all of them at once.

local Shared = script.Parent
local Tech = require(Shared.Config.Tech)
local Upgrades = require(Shared.Config.Upgrades)
local Stats = require(Shared.Stats)
local CollectionRules = require(Shared.CollectionRules)

export type Missing = { engine: number, coins: number, collection: number }

export type Quote = {
	ok: boolean,
	reason: string?,
	cost: number,
	missing: Missing,
	caught: number,
	need: number,
	total: number,
}

local TechRules = {}

local function num(v: any, default: number): number
	if typeof(v) ~= "number" or v ~= v or math.abs(v) == math.huge then
		return default
	end
	return v
end

-- creatures needed for `pct` of `total` (exact edge: 60 % of 10 = 6, not 7 from float error)
function TechRules.needFor(total: number, pct: number): number
	return math.max(0, math.ceil(total * pct - 1e-9))
end

-- the next tech after the player's current one (nil once there is none)
function TechRules.nextTech(data: any): Tech.Tech?
	local current = data and data.rocket and data.rocket.tech
	if typeof(current) ~= "string" then
		current = Tech.starter
	end
	for _, t in Tech.list do
		if t.requires == current then
			return t
		end
	end
	return nil
end

function TechRules.quote(data: any, techId: string): Quote
	local missing: Missing = { engine = 0, coins = 0, collection = 0 }
	local t = Tech.byId[techId]
	if not t then
		return { ok = false, reason = "unknown", cost = 0, missing = missing, caught = 0, need = 0, total = 0 }
	end

	local rocket = data and data.rocket
	local engineMax = Upgrades.rocket.engine.maxLevel
	local engine = math.clamp(math.floor(num(rocket and rocket.engine, 1)), 1, engineMax)
	local coins = math.max(0, num(data and data.coins, 0))
	local summary = CollectionRules.chapterSummary(t.collectionChapter, data and data.collection)
	local need = TechRules.needFor(summary.total, t.collectionPct)

	missing.engine = engineMax - engine
	missing.coins = math.max(0, t.cost - coins)
	missing.collection = math.max(0, need - summary.caught)

	local q: Quote = {
		ok = false,
		cost = t.cost,
		missing = missing,
		caught = summary.caught,
		need = need,
		total = summary.total,
	}
	if Stats.maxChapter(data) >= t.chapter then
		q.reason = "owned"
	elseif (if rocket and typeof(rocket.tech) == "string" then rocket.tech else Tech.starter) ~= t.requires then
		q.reason = "order"
	elseif missing.engine > 0 then
		q.reason = "engine"
	elseif missing.collection > 0 then
		q.reason = "collection"
	elseif missing.coins > 0 then
		q.reason = "coins"
	else
		q.ok = true
	end
	return q
end

-- Switch the player's propulsion tech (the caller has already checked and charged for it).
-- Engine levels belong to the current tech (Stats.maxAltitude), so the engine goes back to Lv 1:
-- the new chapter starts low, lower chapters stay fully open.
function TechRules.install(data: any, techId: string)
	if typeof(data) ~= "table" then
		return
	end
	if typeof(data.rocket) ~= "table" then
		data.rocket = {}
	end
	data.rocket.tech = techId
	data.rocket.engine = 1
end

return TechRules
