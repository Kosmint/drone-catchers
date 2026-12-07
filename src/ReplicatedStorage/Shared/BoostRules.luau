--!strict
-- BoostRules (Stage 6 contract): pure boost maths shared by the server (authority: income, sell
-- price, run stats, luck, modifier chance) and the client (aquarium boost display, HUD). No
-- instances: covered by scripts/tests/BoostRules.spec.luau.
--
-- Hook points for Stage 6 helper Issues (not wired here yet):
--   EconomyService: income x incomeMult, sell x sellMult, offline cap via offlineCapSeconds
--   ExpeditionService.onRequestLaunch: effective drone stats via droneStats(), luck via luck()
--     into the run (SpawnGen rarity weights via rarityWeights()), modifier chance via
--     modifierChance(), cooldown via launchCooldown(), battery back per catch
--   Evolution Lab (Stage 7): evolveTime

local Shared = script.Parent
local Boosts = require(Shared.Config.Boosts)
local Balance = require(Shared.Config.Balance)
local CollectionRules = require(Shared.CollectionRules)
local Companions = require(Shared.Config.Companions)
local Creatures = require(Shared.Config.Creatures)
local Evolution = require(Shared.Config.Evolution)
local Modifiers = require(Shared.Config.Modifiers)
local Rarities = require(Shared.Config.Rarities)
local MonetizationRules = require(Shared.MonetizationRules)

export type Totals = { [string]: number } -- summed (capped) fraction per boost stat
export type Owned = { id: string, stage: number?, origin: string? }

local BoostRules = {}

-- Placed uids that really exist (unknown / duplicate uids are ignored), at most `slots` of them.
function BoostRules.validPlaced(creatures: { [string]: Owned }, placed: { string }?, slots: number): { string }
	local out: { string } = {}
	local seen: { [string]: boolean } = {}
	if not placed then
		return out
	end
	for _, uid in placed do
		if #out >= slots then
			break
		end
		if type(uid) == "string" and creatures[uid] and not seen[uid] then
			seen[uid] = true
			table.insert(out, uid)
		end
	end
	return out
end

local function stageBoostMult(stage: number?): number
	if type(stage) ~= "number" or stage ~= stage then
		return 1
	end
	local s = math.clamp(math.floor(stage), 1, Evolution.maxStage)
	return Evolution.boostMult[s] or Boosts.stageMult[s] or 1
end

-- The boost one creature gives when placed: (stat, fraction) or nil.
function BoostRules.boostOf(owned: Owned): (string?, number)
	local c = Creatures.byId[owned.id]
	local b = c and c.boost
	if not b or not Boosts.stats[b.stat] then
		return nil, 0
	end
	local mult = stageBoostMult(owned.stage)
	return b.stat, b.amount * mult
end

-- Summed boost fractions of the placed creatures, each stat capped (Config/Boosts).
function BoostRules.totals(creatures: { [string]: Owned }, placed: { string }?, slots: number): Totals
	local t: Totals = {}
	for _, uid in BoostRules.validPlaced(creatures, placed, slots) do
		local stat, amount = BoostRules.boostOf(creatures[uid])
		if stat then
			t[stat] = (t[stat] or 0) + amount
		end
	end
	for stat, v in t do
		t[stat] = math.min(v, Boosts.stats[stat].cap)
	end
	return t
end

----------------------------------------------------------------------------
-- companions (Stage 6 #229, Config/Companions): their bonus adds into the same totals and the
-- same caps as the aquarium, so a companion never pushes a stat past its cap.
----------------------------------------------------------------------------

-- Equipped uids that really exist, at most `slots` of them (same rule as validPlaced).
function BoostRules.validCompanions(creatures: { [string]: Owned }, equipped: { string }?, slots: number): { string }
	return BoostRules.validPlaced(creatures, equipped, slots)
end

-- Companion slots: 1, +1 when the Chapter 1 Collection Book is complete, + extra (gamepass,
-- Stage 12), at most Companions.slots.max.
function BoostRules.companionSlots(collection: { [string]: any }?, extra: number?): number
	local n = Companions.slots.start
	local summary = CollectionRules.chapterSummary(Companions.slots.collectionChapter, collection)
	if summary.total > 0 and summary.caught >= summary.total then
		n += 1
	end
	local e = extra or 0
	if e == e and e > 0 then
		n += math.floor(e)
	end
	return math.clamp(n, 0, Companions.slots.max)
end

-- Same, for a player's data: collection + the "petSlots" gamepass effect (one rule for the server,
-- the client picker and every boost total).
function BoostRules.companionSlotsOf(data: any): number
	return BoostRules.companionSlots(data.collection, MonetizationRules.passTotal(data, "petSlots"))
end

-- The bonus one creature gives as a companion: (stat, fraction) or nil.
function BoostRules.companionBonusOf(owned: Owned): (string?, number)
	local c = Creatures.byId[owned.id]
	if not c then
		return nil, 0
	end
	local amount: number
	if owned.origin == "robux" then
		amount = Companions.robuxBonus
	else
		local r = Rarities.byId[c.rarity]
		local legendary = Rarities.byId.Legendary
		amount = Companions.bonusByRarity[c.rarity]
			or (if r and legendary and r.rank > legendary.rank then Companions.bonusAboveLegendary else 0)
	end
	local family = c.boost and c.boost.family
	local stat = (family and Companions.statByFamily[family]) or Companions.defaultStat
	if amount <= 0 or not Boosts.stats[stat] then
		return nil, 0
	end
	return stat, amount
end

-- Aquarium boosts + companion bonuses, summed then capped per stat (Config/Boosts caps).
function BoostRules.totalsWith(
	creatures: { [string]: Owned },
	placed: { string }?,
	slots: number,
	equipped: { string }?,
	companionSlots: number
): Totals
	local t: Totals = {}
	for _, uid in BoostRules.validPlaced(creatures, placed, slots) do
		local stat, amount = BoostRules.boostOf(creatures[uid])
		if stat then
			t[stat] = (t[stat] or 0) + amount
		end
	end
	for _, uid in BoostRules.validCompanions(creatures, equipped, companionSlots) do
		local stat, amount = BoostRules.companionBonusOf(creatures[uid])
		if stat then
			t[stat] = (t[stat] or 0) + amount
		end
	end
	for stat, v in t do
		t[stat] = math.min(v, Boosts.stats[stat].cap)
	end
	return t
end

local function more(t: Totals, stat: string): number
	return 1 + (t[stat] or 0)
end

local function less(t: Totals, stat: string): number
	return math.max(0, 1 - (t[stat] or 0))
end

function BoostRules.incomeMult(t: Totals): number
	return more(t, "income")
end

function BoostRules.sellMult(t: Totals): number
	return more(t, "sellPrice")
end

function BoostRules.offlineCapSeconds(t: Totals): number
	return Balance.economy.offlineCapSeconds * more(t, "offlineCap")
end

-- Boost-capped cooldown first, then `passMult` (MonetizationRules.launchCooldownMult(data), Stage 12;
-- 1 = no pass). A junk passMult counts as 1.
function BoostRules.launchCooldown(t: Totals, passMult: number?): number
	local base = Balance.launch.cooldownSeconds * less(t, "launchCooldown")
	local m = 1
	if type(passMult) == "number" and passMult == passMult then
		m = math.clamp(passMult, 0.25, 1) -- same floor as MonetizationRules.launchCooldownMult
	end
	return base * m
end

function BoostRules.evolveTimeMult(t: Totals): number
	return less(t, "evolveTime")
end

-- A boost fraction that is safe to use: junk (NaN, negative, not a number) = 0, capped at the
-- stat's cap even if a caller built the totals by hand. Used by the Chapter 2 helpers below.
local function cleanFraction(t: Totals, stat: string): number
	local v = t[stat]
	if type(v) ~= "number" or v ~= v or v <= 0 then
		return 0
	end
	return math.min(v, Boosts.stats[stat].cap)
end

-- Research Station job time multiplier (Time, less, cap 0.5): x(1 - researchTime).
function BoostRules.researchTimeMult(t: Totals): number
	return 1 - cleanFraction(t, "researchTime")
end

-- Ascent speed multiplier (Speed, more, cap 0.3): the climb takes Rocket.ascentSeconds / this.
function BoostRules.ascentSpeedMult(t: Totals): number
	return 1 + cleanFraction(t, "ascentSpeed")
end

-- Battery drain multiplier in a sunlit zone (Protection, cap 0.2): solar cells offset that share
-- of the drain. 1 = no change.
function BoostRules.sunlightDrainMult(t: Totals): number
	return 1 - cleanFraction(t, "sunlightRegen")
end

-- Creature count multiplier per zone (Luck, more, cap 0.3): x(1 + creaturesPerZone).
function BoostRules.creaturesPerZoneMult(t: Totals): number
	return 1 + cleanFraction(t, "creaturesPerZone")
end

-- Fraction of max battery given back per catch (0 = none).
function BoostRules.batteryOnCatch(t: Totals): number
	return t.batteryOnCatch or 0
end

-- Effective drone stats: base stats (Stats.drone) with the boosts applied.
function BoostRules.droneStats(base: { [string]: number }, t: Totals): { [string]: number }
	local out = table.clone(base)
	if out.speed then
		out.speed *= more(t, "droneSpeed")
	end
	if out.scanner then
		out.scanner *= more(t, "scannerRange")
	end
	if out.armor then
		out.armor += math.floor((t.armor or 0) / 0.1 + 1e-9)
	end
	return out
end

-- Total luck multiplier: (1 + reactor levels x 5 %) x creature luck x luck potion, capped
-- (Balance.luck.cap). potionMult = PotionRules.effects().luck (strongest potion, never stacked).
-- extraMult (Stage 12, default 1): pass / Server Luck multiplier, multiplied in before the cap.
function BoostRules.luck(reactorLevel: number, t: Totals, potionMult: number?, extraMult: number?): number
	local lvl = math.max(0, math.floor(reactorLevel))
	local p = potionMult or 1
	if p ~= p or p < 1 then
		p = 1
	end
	local x = extraMult or 1
	if x ~= x or x < 1 then
		x = 1 -- a bad multiplier never lowers luck
	end
	local m = (1 + lvl * Boosts.luckPerReactorLevel) * more(t, "luck") * p * x
	return math.min(m, Balance.luck.cap)
end

-- Spawn weights with luck: Rare and rarer get luck x their weight (Rarities.spawnWeights order).
function BoostRules.rarityWeights(base: { [string]: number }, luck: number): { [string]: number }
	local out: { [string]: number } = {}
	for id, w in base do
		local r = Rarities.byId[id]
		out[id] = if r and r.rank >= Boosts.luckFromRank then w * luck else w
	end
	return out
end

-- Chance a catch gets a modifier: base x (1 + 4 % x infuser level), capped at MAX_CHANCE.
function BoostRules.modifierChance(infuserLevel: number, extraMult: number?): number
	local lvl = math.max(0, math.floor(infuserLevel))
	local extra = extraMult or 1
	if extra ~= extra or extra < 0 then
		extra = 1 -- a bad multiplier never breaks the roll
	end
	local c = Modifiers.BASE_CHANCE * (1 + lvl * Boosts.modifierPerInfuserLevel) * extra
	return math.clamp(c, 0, Modifiers.MAX_CHANCE)
end

-- Short lines for the boost display: { "+6% income", ... } sorted by family then stat.
function BoostRules.describe(t: Totals): { string }
	local keys = {}
	for stat in t do
		table.insert(keys, stat)
	end
	table.sort(keys, function(a, b)
		local fa, fb = Boosts.stats[a].family, Boosts.stats[b].family
		if fa ~= fb then
			return fa < fb
		end
		return a < b
	end)
	local out = {}
	for _, stat in keys do
		local def = Boosts.stats[stat]
		local v = t[stat]
		local soon = if def.live == false then " (soon)" else "" -- no system reads it yet
		if def.mode == "hits" then
			local hits = math.floor(v / 0.1 + 1e-9)
			if hits > 0 then
				table.insert(out, ("+%d %s%s"):format(hits, def.label, soon))
			end
		else
			local sign = if def.mode == "less" then "-" else "+"
			table.insert(out, ("%s%d%% %s%s"):format(sign, math.floor(v * 100 + 0.5), def.label, soon))
		end
	end
	return out
end

return BoostRules
