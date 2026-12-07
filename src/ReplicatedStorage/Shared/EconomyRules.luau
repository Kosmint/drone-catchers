--!strict
-- EconomyRules (Stage 5 contract): pure economy maths shared by the server (EconomyService,
-- UpgradeService) and the client (Market / Hangar / Workshop / Storage UIs). No instances, no
-- data writes: covered by scripts/tests/EconomyRules.spec.luau.
--   * High Demand board: rolled from the rotation slot, identical everywhere
--   * sell price (value x demand bonus x sell multiplier), income per second, offline earnings
--   * upgrade quotes (where a level lives in PlayerData, its cost, can the player buy it)
--   * storage cap and counts

local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local Market = require(Shared.Config.Market)
local Creatures = require(Shared.Config.Creatures)
local Evolution = require(Shared.Config.Evolution)
local Rarities = require(Shared.Config.Rarities)
local Modifiers = require(Shared.Config.Modifiers)
local Upgrades = require(Shared.Config.Upgrades)
local Tech = require(Shared.Config.Tech)
local BoostRules = require(Shared.BoostRules)
local ExpansionRules = require(Shared.ExpansionRules)
local MonetizationRules = require(Shared.MonetizationRules)
local PotionRules = require(Shared.PotionRules)
local ResearchRules = require(Shared.ResearchRules)
local Stats = require(Shared.Stats)
local Types = require(Shared.Types)

export type DemandEntry = { kind: string, key: string, bonus: number }
export type Owned = { id: string, stage: number?, modifiers: { string }?, size: string? }
export type Category = "drone" | "rocket" | "base"
export type Quote = { ok: boolean, reason: string?, level: number, maxLevel: number, cost: number }

export type BulkPlan = { levels: number, spent: number, level: number, reason: string? }

local EconomyRules = {}

----------------------------------------------------------------------------
-- High Demand board
----------------------------------------------------------------------------
function EconomyRules.slotAt(serverTime: number): number
	return math.floor(serverTime / Market.rotationSeconds)
end

-- server time at which `slot` ends (the countdown target)
function EconomyRules.slotEndsAt(slot: number): number
	return (slot + 1) * Market.rotationSeconds
end

local function pickKind(rng: Random): string
	local total = 0
	for _, w in Market.kindWeights do
		total += w
	end
	local r = rng:NextNumber() * total
	for _, kind in { "creature", "rarity", "modifier" } do
		r -= Market.kindWeights[kind] or 0
		if r <= 0 then
			return kind
		end
	end
	return "creature"
end

local function candidates(kind: string): { string }
	local out = {}
	if kind == "creature" then
		-- the board is server-wide and the same for every player, so it stays on Chapter 1
		-- (like the modifiers below); adding later chapters must not reshuffle it (#336)
		for _, c in Creatures.upTo(1) do
			-- no sky-event-only creatures (they may not spawn this rotation), no Secrets (#602: a 1 in
			-- 2000 roll nobody can plan a sale around)
			if not c.condition and c.rarity ~= "Secret" then
				table.insert(out, c.id)
			end
		end
	elseif kind == "rarity" then
		for _, r in Rarities.list do
			if r.rank <= Market.rarityMaxRank and not r.rift then
				table.insert(out, r.id)
			end
		end
	else
		for _, m in Modifiers.list do
			if not m.riftOnly and (m.minChapter or 1) <= 1 then
				table.insert(out, m.id)
			end
		end
	end
	return out
end

-- The board for one rotation slot: Market.slots distinct entries, same result everywhere.
function EconomyRules.demandBoard(slot: number): { DemandEntry }
	local rng = Random.new(slot * 7919 + 5)
	local B = Market.bonus
	local steps = math.floor((B.max - B.min) / B.step + 0.5)
	local board: { DemandEntry } = {}
	local used: { [string]: boolean } = {}
	local tries = 0
	while #board < Market.slots and tries < 50 do
		tries += 1
		local kind = pickKind(rng)
		local list = candidates(kind)
		if #list > 0 then
			local key = list[rng:NextInteger(1, #list)]
			local tag = kind .. ":" .. key
			if not used[tag] then
				used[tag] = true
				table.insert(board, { kind = kind, key = key, bonus = B.min + rng:NextInteger(0, steps) * B.step })
			end
		end
	end
	return board
end

-- The biggest bonus on the board that matches this creature (0 = none). Entries never stack.
function EconomyRules.demandBonus(owned: Owned, board: { DemandEntry }): number
	local c = Creatures.byId[owned.id]
	if not c then
		return 0
	end
	local best = 0
	for _, e in board do
		local match = false
		if e.kind == "creature" then
			match = e.key == owned.id
		elseif e.kind == "rarity" then
			match = e.key == c.rarity
		elseif owned.modifiers then
			match = table.find(owned.modifiers, e.key) ~= nil
		end
		if match then
			best = if Market.stack then best + e.bonus else math.max(best, e.bonus)
		end
	end
	return best
end

----------------------------------------------------------------------------
-- prices and income
----------------------------------------------------------------------------
-- Overall cap on the income / sell multiplier (Balance.economy.maxBoostMult, #288).
function EconomyRules.capBoost(mult: number): number
	if mult ~= mult then
		return 1
	end
	return math.min(mult, Balance.economy.maxBoostMult)
end

-- Stage 12: the paid coin multiplier (2x Coins, VIP) goes on AFTER the cap, so it is never clipped.
-- Used for online / offline income and sales; not for rewards, codes or coin packs.
function EconomyRules.withCoinPass(rawMult: number, data: any): number
	return EconomyRules.capBoost(rawMult) * MonetizationRules.coinMult(data)
end

-- Equipped companion uids that are still valid (same rule on server and client).
function EconomyRules.equippedOf(data: any): { string }
	local comp = data.companions
	local list = if typeof(comp) == "table" then comp.equipped else nil
	return BoostRules.validCompanions(data.creatures, list, BoostRules.companionSlots(data.collection))
end

-- Aquarium boosts + companion bonuses, capped per stat. `excluded`: uids being sold; they leave
-- the aquarium for this calculation, so a creature never counts toward its own sell bonus (#288).
function EconomyRules.boostTotals(data: any, excluded: { [string]: boolean }?): BoostRules.Totals
	local placed = data.habitat and data.habitat.placed
	if excluded and placed then
		local kept: { string } = {}
		for _, uid in placed do
			if not excluded[uid] then
				table.insert(kept, uid)
			end
		end
		placed = kept
	end
	return BoostRules.totalsWith(
		data.creatures,
		placed,
		ExpansionRules.slotsFor(data),
		EconomyRules.equippedOf(data),
		BoostRules.companionSlots(data.collection)
	)
end

-- Coin potion multiplier at `now` (os.time-style seconds); 1 = none.
function EconomyRules.coinMult(data: any, now: number): number
	local p = data.potions
	if type(p) ~= "table" or type(p.active) ~= "table" then
		return 1
	end
	return PotionRules.mult(PotionRules.effects(p, now), "coin")
end

-- The sell multiplier the server pays: aquarium (excluded uids removed) x research x Coin potion,
-- capped overall. High Demand is added on top in sellPrice. Used by EconomyService and the
-- Market preview so the price shown is the price paid (#291).
function EconomyRules.sellMultFor(data: any, excluded: { [string]: boolean }?, now: number): number
	return EconomyRules.capBoost(
		BoostRules.sellMult(EconomyRules.boostTotals(data, excluded))
			* ResearchRules.sellMult(ResearchRules.effects(data))
			* EconomyRules.coinMult(data, now)
	)
end

-- Coins for selling one creature now. sellMult: aquarium x research x Coin potion (1 = none);
-- capped here so every caller (server and client previews) agrees. High Demand comes on top.
-- coinPassMult (Stage 12, default 1): MonetizationRules.coinMult(data), applied after the cap.
function EconomyRules.sellPrice(owned: Owned, board: { DemandEntry }, sellMult: number?, coinPassMult: number?): number
	local value = Stats.creatureValue(owned.id, owned.modifiers, owned.size, owned.stage)
	local pass = coinPassMult or 1
	if pass ~= pass or pass < 1 then
		pass = 1
	end
	local mult = (1 + EconomyRules.demandBonus(owned, board)) * EconomyRules.capBoost(sellMult or 1) * pass
	return math.max(0, math.floor(value * mult + 0.5))
end

-- Stage income multiplier (Config/Evolution.incomeMult; falls back to Balance.economy.stageMult).
function EconomyRules.stageIncomeMult(stage: number?): number
	if type(stage) ~= "number" or stage ~= stage then
		return 1
	end
	local s = math.clamp(math.floor(stage), 1, Evolution.maxStage)
	return Evolution.incomeMult[s] or Balance.economy.stageMult[s] or 1
end

-- Coins per second from one owned creature (stage 1 value x stage income mult / incomeDivisor;
-- habitat-placed creatures earn x boostSlotIncomeMult).
function EconomyRules.creatureIncomePerSecond(owned: Owned, inHabitat: boolean?): number
	local E = Balance.economy
	local base = Stats.creatureValue(owned.id, owned.modifiers, owned.size, 1)
	local v = (base * EconomyRules.stageIncomeMult(owned.stage)) / E.incomeDivisor
	return if inHabitat then v * E.boostSlotIncomeMult else v
end

-- Coins per second from owned creatures (value x stage income mult / incomeDivisor; habitat x2).
function EconomyRules.incomePerSecond(creatures: { [string]: Owned }, placed: { string }?): number
	local inHabitat: { [string]: boolean } = {}
	if placed then
		for _, uid in placed do
			inHabitat[uid] = true
		end
	end
	local total = 0
	for uid, o in creatures do
		total += EconomyRules.creatureIncomePerSecond(o, inHabitat[uid])
	end
	return total
end

-- Coins earned while away: min(seconds, cap) x income x offline rate, whole coins.
function EconomyRules.offlineEarnings(seconds: number, incomePerSec: number, capSeconds: number?): number
	if seconds ~= seconds or seconds <= 0 or incomePerSec <= 0 then
		return 0
	end
	local E = Balance.economy
	local t = math.min(seconds, capSeconds or E.offlineCapSeconds)
	return math.floor(t * incomePerSec * E.offlineRate)
end

----------------------------------------------------------------------------
-- upgrades
----------------------------------------------------------------------------
local TABLES: { [Category]: { [string]: Upgrades.Upgrade } } = {
	drone = Upgrades.drone,
	rocket = Upgrades.rocket,
	base = Upgrades.base,
}

function EconomyRules.upgradeDef(category: string, id: string): Upgrades.Upgrade?
	local t = TABLES[category :: Category]
	return if t then t[id] else nil
end

-- Where a level lives in PlayerData: drone.<id>, rocket.<id>, upgrades.<id> (base).
function EconomyRules.levelOf(data: any, category: Category, id: string): number
	local bucket: { [string]: number } = if category == "drone"
		then data.drone
		elseif category == "rocket" then data.rocket
		else data.upgrades
	local v = bucket and bucket[id]
	return if type(v) == "number" then v else 0
end

-- The level a new player starts at (1 for most, 0 for heat shield, storage, luck reactor ...).
function EconomyRules.startLevel(category: Category, id: string): number
	return EconomyRules.levelOf(Types.DEFAULT_PROFILE, category, id)
end

-- Engine price multiplier of a tech (Config/Tech.engineCostMult; unknown / nil tech = starter = 1).
function EconomyRules.engineCostMult(techId: any): number
	local t = if type(techId) == "string" then Tech.byId[techId] else nil
	return if t then t.engineCostMult else Tech.starterEngineCostMult
end

-- Price multiplier for one upgrade: only rocket.engine scales, with the player's current tech.
local function costMult(data: any, category: string, id: string): number
	if category == "rocket" and id == "engine" then
		local rocket = if type(data) == "table" then data.rocket else nil
		return EconomyRules.engineCostMult(if type(rocket) == "table" then rocket.tech else nil)
	end
	return 1
end

-- Can this player buy the next level? The first purchase always costs the base price, whether
-- the upgrade starts at level 0 or 1: cost = Upgrades.cost(u, level - start + 1).
-- Reasons: "unknown", "max", "coins".
function EconomyRules.quote(data: any, category: string, id: string): Quote
	local u = EconomyRules.upgradeDef(category, id)
	if not u then
		return { ok = false, reason = "unknown", level = 0, maxLevel = 0, cost = 0 }
	end
	local level = EconomyRules.levelOf(data, category :: Category, id)
	if level >= u.maxLevel then
		return { ok = false, reason = "max", level = level, maxLevel = u.maxLevel, cost = 0 }
	end
	local start = EconomyRules.startLevel(category :: Category, id)
	local cost = Upgrades.cost(u, math.max(1, level - start + 1)) * costMult(data, category, id)
	local coins = if type(data.coins) == "number" then data.coins else 0
	if coins < cost then
		return { ok = false, reason = "coins", level = level, maxLevel = u.maxLevel, cost = cost }
	end
	return { ok = true, level = level, maxLevel = u.maxLevel, cost = cost }
end

-- Coins to buy every level step from `fromLevel` up to `toLevel`, priced exactly like quote()
-- (#376: the Propulsion Tech confirm shows what re-buying the engine costs). Bad input -> 0;
-- the range is clamped to [start level, maxLevel]. `techId`: the tech the engine is priced for
-- (nil = starter; the confirm passes the tech being installed, #400).
function EconomyRules.upgradeTotal(
	category: string,
	id: string,
	fromLevel: number,
	toLevel: number,
	techId: string?
): number
	local u = EconomyRules.upgradeDef(category, id)
	if not u or type(fromLevel) ~= "number" or type(toLevel) ~= "number" then
		return 0
	end
	if fromLevel ~= fromLevel or toLevel ~= toLevel or math.abs(fromLevel) == math.huge then
		return 0
	end
	local start = EconomyRules.startLevel(category :: Category, id)
	local from = math.max(start, math.floor(fromLevel))
	local to = math.min(u.maxLevel, math.floor(toLevel))
	local mult = costMult({ rocket = { tech = techId } }, category, id)
	local total = 0
	for level = from, to - 1 do
		total += Upgrades.cost(u, math.max(1, level - start + 1)) * mult
	end
	return total
end

-- Bulk buy plan (#400): how many levels (up to `count`; math.huge = Max) the player can buy in a
-- row, level by level, each priced by quote() on the level reached so far. Pure: `data` is not
-- changed. Returns { levels, spent, level (after), reason (why it stopped early, or nil) }.
function EconomyRules.bulkPlan(data: any, category: string, id: string, count: number): BulkPlan
	local q = EconomyRules.quote(data, category, id)
	local plan: BulkPlan = { levels = 0, spent = 0, level = q.level, reason = nil }
	if type(count) ~= "number" or count ~= count or count < 1 then
		plan.reason = "bad"
		return plan
	end
	local coins = if type(data.coins) == "number" then data.coins else 0
	local rocket = if type(data.rocket) == "table" then data.rocket else nil
	local scratch: any = {
		coins = coins,
		rocket = { tech = if rocket then rocket.tech else nil },
		drone = {},
		upgrades = {},
	}
	local bucket = if category == "drone"
		then scratch.drone
		elseif category == "rocket" then scratch.rocket
		else scratch.upgrades
	bucket[id] = q.level
	while plan.levels < count do
		local step = EconomyRules.quote(scratch, category, id)
		if not step.ok then
			plan.reason = step.reason
			break
		end
		scratch.coins -= step.cost
		bucket[id] = step.level + 1
		plan.levels += 1
		plan.spent += step.cost
		plan.level = step.level + 1
	end
	return plan
end

----------------------------------------------------------------------------
-- storage
----------------------------------------------------------------------------
function EconomyRules.storageCap(data: any): number
	local level = EconomyRules.levelOf(data, "base", "storage")
	local pass = math.floor(MonetizationRules.passTotal(data, "storage"))
	return math.floor(Upgrades.base.storage.value(level)) + ExpansionRules.storageBonus(data) + pass
end

function EconomyRules.creatureCount(creatures: { [string]: any }): number
	local n = 0
	for _ in creatures do
		n += 1
	end
	return n
end

return EconomyRules
