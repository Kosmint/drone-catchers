--!strict
-- EvolutionRules (Stage 7 #257): pure Stage Evolution maths and validation helpers shared by the
-- server (EvolutionService) and client (EvolutionLabController). No Roblox instances: covered by
-- scripts/tests/EvolutionRules.spec.luau.
--   * Costs (duplicates, coins) and real-time duration by rarity & stage, shortened by `evolveTime`
--     boost within its cap (Config/Boosts).
--   * Highest modifier kept across target + sacrificed duplicates (Config/Modifiers order/mult).
--   * Start & Claim validation (atomic checks before mutating player data) + old-save lab reconcile.

local Shared = script.Parent
local Boosts = require(Shared.Config.Boosts)
local BoostRules = require(Shared.BoostRules)
local Creatures = require(Shared.Config.Creatures)
local ExpansionRules = require(Shared.ExpansionRules)
local Evolution = require(Shared.Config.Evolution)
local Modifiers = require(Shared.Config.Modifiers)
local Rarities = require(Shared.Config.Rarities)
local Types = require(Shared.Types)

export type Quote = {
	fromStage: number,
	toStage: number,
	duplicates: number,
	coins: number,
	baseDuration: number,
	duration: number,
}

export type StartValidation = {
	ok: boolean,
	reason: string?,
	fromStage: number?,
	toStage: number?,
	creatureId: string?,
	coins: number?,
	baseDuration: number?,
	duration: number?,
	keepModifiers: { string }?,
}

export type ClaimValidation = {
	ok: boolean,
	reason: string?,
	remaining: number?,
	orphan: boolean?,
	job: Types.EvolutionJob?,
	toStage: number?,
	keepModifiers: { string }?,
}

local EvolutionRules = {}

local MODIFIER_ORDER: { [string]: number } = {}
for i, m in Modifiers.list do
	MODIFIER_ORDER[m.id] = i
end

local function clampStage(stage: unknown, maxVal: number): number
	if typeof(stage) ~= "number" or stage ~= stage then
		return 1
	end
	return math.clamp(math.floor(stage :: number), 1, maxVal)
end

local function finiteNumber(v: unknown): number?
	if typeof(v) ~= "number" then
		return nil
	end
	local n = v :: number
	if n ~= n or math.abs(n) == math.huge then
		return nil
	end
	return n
end

function EvolutionRules.stageOf(owned: any): number
	if typeof(owned) ~= "table" then
		return 1
	end
	return clampStage(owned.stage, Evolution.maxStage)
end

function EvolutionRules.boostMult(stage: unknown): number
	local s = clampStage(stage, #Evolution.boostMult)
	return Evolution.boostMult[s] or 1
end

function EvolutionRules.incomeMult(stage: unknown): number
	local s = clampStage(stage, #Evolution.incomeMult)
	return Evolution.incomeMult[s] or 1
end

function EvolutionRules.stepFor(fromStage: unknown): Evolution.StageStep?
	local n = finiteNumber(fromStage)
	if not n or math.floor(n) ~= n then
		return nil
	end
	if n < 1 or n >= Evolution.maxStage then
		return nil
	end
	return Evolution.steps[n]
end

function EvolutionRules.coinCost(rarityId: string, fromStage: number): number?
	local step = EvolutionRules.stepFor(fromStage)
	local rarity = Rarities.byId[rarityId]
	if not step or not rarity then
		return nil
	end
	local base = Evolution.baseCoinsByRarity[rarityId]
	if not base then
		base = math.max(1, math.floor(rarity.mult * Evolution.fallbackCoinPerMult + 0.5))
	end
	return math.max(1, math.floor(base * step.coinMult + 0.5))
end

function EvolutionRules.baseDuration(rarityId: string, fromStage: number): number?
	local step = EvolutionRules.stepFor(fromStage)
	local rarity = Rarities.byId[rarityId]
	if not step or not rarity then
		return nil
	end
	local base = Evolution.baseTimeByRarity[rarityId] or Evolution.fallbackBaseTimeSeconds
	local total = math.floor(base * step.timeMult + 0.5)
	return math.clamp(total, Evolution.minDurationSeconds, Evolution.maxDurationSeconds)
end

-- Applies the Time-family `evolveTime` boost (capped at Boosts.stats.evolveTime.cap).
function EvolutionRules.effectiveDuration(baseSeconds: number, totals: BoostRules.Totals?): number
	local base = finiteNumber(baseSeconds)
	if not base or base <= 0 then
		return Evolution.minDurationSeconds
	end
	local rawReduction = if totals and typeof(totals.evolveTime) == "number" then totals.evolveTime else 0
	if rawReduction ~= rawReduction or rawReduction < 0 then
		rawReduction = 0
	end
	local cap = if Boosts.stats.evolveTime then Boosts.stats.evolveTime.cap else 0.5
	local clampedTotals: BoostRules.Totals = { evolveTime = math.min(rawReduction, cap) }
	local mult = BoostRules.evolveTimeMult(clampedTotals)
	return math.max(Evolution.minDurationSeconds, math.floor(base * mult + 0.5))
end

function EvolutionRules.quoteFor(creatureId: string, fromStage: number, totals: BoostRules.Totals?): Quote?
	local def = Creatures.byId[creatureId]
	local step = EvolutionRules.stepFor(fromStage)
	if not def or not step then
		return nil
	end
	local coins = EvolutionRules.coinCost(def.rarity, fromStage)
	local baseDuration = EvolutionRules.baseDuration(def.rarity, fromStage)
	if not coins or not baseDuration then
		return nil
	end
	return {
		fromStage = step.fromStage,
		toStage = step.toStage,
		duplicates = step.duplicates,
		coins = coins,
		baseDuration = baseDuration,
		duration = EvolutionRules.effectiveDuration(baseDuration, totals),
	}
end

----------------------------------------------------------------------------
-- Modifiers (highest kept across target + sacrificed duplicates)
----------------------------------------------------------------------------
function EvolutionRules.modifierMult(modId: string): number
	local m = Modifiers.byId[modId]
	return if m then m.mult else 0
end

local function compareModIds(a: string, b: string): boolean
	local ma = EvolutionRules.modifierMult(a)
	local mb = EvolutionRules.modifierMult(b)
	if ma ~= mb then
		return ma > mb
	end
	return (MODIFIER_ORDER[a] or 0) > (MODIFIER_ORDER[b] or 0)
end

local function collectValidMods(list: any, into: { [string]: boolean }): number
	if typeof(list) ~= "table" then
		return 0
	end
	local validCount = 0
	for _, id in list do
		if typeof(id) == "string" and Modifiers.byId[id] then
			if not into[id] then
				into[id] = true
			end
			validCount += 1
		end
	end
	return validCount
end

-- Returns the highest valid modifier(s) from target + all sacrificed duplicates.
-- Normal 0/1-modifier creatures keep the single highest modifier; multi-modifier targets keep up
-- to their existing modifier count so a double-modifier creature never loses a slot.
function EvolutionRules.bestModifiers(targetMods: { string }?, duplicateModLists: { { string }? }?): { string }
	local seen: { [string]: boolean } = {}
	local targetValid = collectValidMods(targetMods, seen)
	if duplicateModLists then
		for _, mods in duplicateModLists do
			collectValidMods(mods, seen)
		end
	end
	local all: { string } = {}
	for id in seen do
		table.insert(all, id)
	end
	if #all == 0 then
		return {}
	end
	table.sort(all, compareModIds)
	local keepCount = math.min(#all, math.max(1, targetValid))
	local out: { string } = {}
	for i = 1, keepCount do
		out[i] = all[i]
	end
	return out
end

----------------------------------------------------------------------------
-- State readers & old-save reconciliation
----------------------------------------------------------------------------
function EvolutionRules.equippedCompanionSet(data: any): { [string]: boolean }
	local set: { [string]: boolean } = {}
	local comp = if typeof(data) == "table" then data.companions else nil
	local equipped = if typeof(comp) == "table" then comp.equipped else nil
	if typeof(equipped) == "table" then
		for _, uid in equipped do
			if typeof(uid) == "string" then
				set[uid] = true
			end
		end
	end
	return set
end

function EvolutionRules.habitatSet(data: any): { [string]: boolean }
	local set: { [string]: boolean } = {}
	local habitat = if typeof(data) == "table" then data.habitat else nil
	local placed = if typeof(habitat) == "table" then habitat.placed else nil
	if typeof(placed) == "table" then
		for _, uid in placed do
			if typeof(uid) == "string" then
				set[uid] = true
			end
		end
	end
	return set
end

function EvolutionRules.evolvingUidSet(data: any): { [string]: boolean }
	local set: { [string]: boolean } = {}
	local lab = if typeof(data) == "table" then data.lab else nil
	local evos = if typeof(lab) == "table" then lab.evolutions else nil
	if typeof(evos) == "table" then
		for _, job in evos do
			if typeof(job) == "table" and typeof(job.uid) == "string" then
				set[job.uid] = true
			end
		end
	end
	return set
end

-- Normalizes `data.lab` and `data.lab.evolutions` on old or partial saves. Returns true if changed.
function EvolutionRules.reconcileLab(data: any): boolean
	if typeof(data) ~= "table" then
		return false
	end
	local changed = false
	if typeof(data.lab) ~= "table" then
		data.lab = { evolutions = {}, fusions = {} }
		return true
	end
	local lab = data.lab
	if typeof(lab.fusions) ~= "table" then
		lab.fusions = {}
		changed = true
	end
	if typeof(lab.evolutions) ~= "table" then
		lab.evolutions = {}
		changed = true
		return changed
	end

	local creatures = if typeof(data.creatures) == "table" then data.creatures else {}
	local clean: { Types.EvolutionJob } = {}
	local raw = lab.evolutions
	for i = 1, #raw do
		local entry = raw[i]
		if typeof(entry) == "table" and typeof(entry.uid) == "string" and #entry.uid > 0 then
			local owned = creatures[entry.uid]
			local fromStage = finiteNumber(entry.fromStage)
			if not fromStage then
				fromStage = if typeof(owned) == "table" then EvolutionRules.stageOf(owned) else 1
				changed = true
			else
				fromStage = clampStage(fromStage, Evolution.maxStage - 1)
			end
			local toStage = finiteNumber(entry.toStage)
			if not toStage then
				toStage = math.min(Evolution.maxStage, (fromStage :: number) + 1)
				changed = true
			else
				toStage = clampStage(toStage, Evolution.maxStage)
			end
			local startedAt = finiteNumber(entry.startedAt) or 0
			local endsAt = finiteNumber(entry.endsAt)
			if not endsAt then
				endsAt = startedAt
				changed = true
			end
			local creatureId = if typeof(entry.creatureId) == "string" and #entry.creatureId > 0
				then entry.creatureId
				elseif typeof(owned) == "table" and typeof(owned.id) == "string" then owned.id
				else ""
			if creatureId ~= entry.creatureId then
				changed = true
			end
			local keepMods: { string }
			if typeof(entry.keepModifiers) == "table" then
				keepMods = EvolutionRules.bestModifiers(entry.keepModifiers, nil)
			else
				keepMods = if typeof(owned) == "table" then EvolutionRules.bestModifiers(owned.modifiers, nil) else {}
				changed = true
			end
			table.insert(clean, {
				uid = entry.uid,
				creatureId = creatureId,
				fromStage = fromStage :: number,
				toStage = toStage :: number,
				startedAt = startedAt,
				endsAt = endsAt :: number,
				keepModifiers = keepMods,
			})
		else
			changed = true
		end
	end
	if #clean ~= #raw then
		changed = true
	end
	lab.evolutions = clean
	return changed
end

----------------------------------------------------------------------------
-- Duplicate auto-picker helper (shared by UI + specs)
----------------------------------------------------------------------------
local SIZE_ORDER: { [string]: number } = {
	Tiny = 1,
	Normal = 2,
	Big = 3,
	Huge = 4,
	Colossal = 5,
}

local function maxModMultOf(owned: any): number
	local best = 0
	if typeof(owned) == "table" and typeof(owned.modifiers) == "table" then
		for _, id in owned.modifiers do
			if typeof(id) == "string" then
				best = math.max(best, EvolutionRules.modifierMult(id))
			end
		end
	end
	return best
end

-- Returns eligible duplicate UIDs for `targetUid` (Stage 1, not in the aquarium, not evolving),
-- sorted least-precious first (weakest modifier, smallest size, newest catch), plus how many
-- same-species creatures were skipped because they are equipped as companions.
-- Aquarium + companion boost totals as the Start check sees them: the placed list minus the
-- duplicates about to be sacrificed, habitat slots + expansion bonus, equipped companions. Used by
-- EvolutionService and the Evolution Lab panel so the quoted time matches the server's.
function EvolutionRules.boostTotalsExcluding(data: any, excludedUids: { string }?): BoostRules.Totals
	if typeof(data) ~= "table" or typeof(data.creatures) ~= "table" then
		return {}
	end
	local skip: { [string]: boolean } = {}
	for _, uid in (excludedUids or {}) :: { string } do
		skip[uid] = true
	end
	local filtered: { string } = {}
	local habitat = data.habitat
	local placed = if typeof(habitat) == "table" then habitat.placed else nil
	if typeof(placed) == "table" then
		for _, uid in placed do
			if typeof(uid) == "string" and not skip[uid] then
				table.insert(filtered, uid)
			end
		end
	end
	local compSlots = BoostRules.companionSlotsOf(data)
	local comp = data.companions
	local equipped = BoostRules.validCompanions(
		data.creatures :: any,
		if typeof(comp) == "table" then comp.equipped else nil,
		compSlots
	)
	return BoostRules.totalsWith(data.creatures :: any, filtered, ExpansionRules.slotsFor(data), equipped, compSlots)
end

function EvolutionRules.eligibleDuplicates(data: any, targetUid: string): ({ string }, number)
	if typeof(data) ~= "table" or typeof(data.creatures) ~= "table" then
		return {}, 0
	end
	local target = data.creatures[targetUid]
	if typeof(target) ~= "table" or typeof(target.id) ~= "string" then
		return {}, 0
	end

	local companions = EvolutionRules.equippedCompanionSet(data)
	local habitat = EvolutionRules.habitatSet(data)
	local evolving = EvolutionRules.evolvingUidSet(data)
	local speciesId = target.id

	local list: { string } = {}
	local skippedCompanions = 0
	for uid, owned in data.creatures do
		if
			typeof(uid) == "string"
			and uid ~= targetUid
			and typeof(owned) == "table"
			and owned.id == speciesId
			and not (owned :: any).inCargo
			and not evolving[uid]
			and not habitat[uid]
			and EvolutionRules.stageOf(owned) == 1
		then
			if companions[uid] then
				skippedCompanions += 1
			else
				table.insert(list, uid)
			end
		end
	end

	table.sort(list, function(a: string, b: string): boolean
		local oa, ob = data.creatures[a], data.creatures[b]
		local ma, mb = maxModMultOf(oa), maxModMultOf(ob)
		if ma ~= mb then
			return ma < mb -- keep shiny/rare modifiers unless needed
		end
		local za = SIZE_ORDER[if typeof(oa.size) == "string" then oa.size else "Normal"] or 2
		local zb = SIZE_ORDER[if typeof(ob.size) == "string" then ob.size else "Normal"] or 2
		if za ~= zb then
			return za < zb
		end
		local ca = finiteNumber(oa.caughtAt) or 0
		local cb = finiteNumber(ob.caughtAt) or 0
		if ca ~= cb then
			return ca > cb -- newest first
		end
		return a < b
	end)

	return list, skippedCompanions
end

----------------------------------------------------------------------------
-- Validation (pure, atomic — nothing mutates data)
----------------------------------------------------------------------------
function EvolutionRules.validateStart(
	data: any,
	targetUid: string,
	duplicateUids: { string },
	totals: BoostRules.Totals?,
	inRun: boolean?
): StartValidation
	if inRun then
		return { ok = false, reason = "busy" }
	end
	if typeof(data) ~= "table" or typeof(data.creatures) ~= "table" then
		return { ok = false, reason = "no_data" }
	end

	local lab = data.lab
	local evos = if typeof(lab) == "table" and typeof(lab.evolutions) == "table" then lab.evolutions else {}
	if #evos >= Evolution.maxSlots then
		return { ok = false, reason = "job_running" }
	end

	local target = data.creatures[targetUid]
	if typeof(target) ~= "table" or typeof(target.id) ~= "string" then
		return { ok = false, reason = "not_owned" }
	end
	if (target :: any).inCargo == true then
		return { ok = false, reason = "in_cargo" }
	end
	if (target :: any).origin == "robux" then
		return { ok = false, reason = "robux" } -- Robux pets are not evolvable (#634)
	end

	local evolving = EvolutionRules.evolvingUidSet(data)
	if evolving[targetUid] then
		return { ok = false, reason = "already_evolving" }
	end

	local def = Creatures.byId[target.id]
	if not def then
		return { ok = false, reason = "unknown_species" }
	end

	local fromStage = EvolutionRules.stageOf(target)
	if fromStage >= Evolution.maxStage then
		return { ok = false, reason = "max_stage" }
	end

	local quote = EvolutionRules.quoteFor(target.id, fromStage, totals)
	if not quote then
		return { ok = false, reason = "max_stage" }
	end

	if #duplicateUids < quote.duplicates then
		return { ok = false, reason = "not_enough_duplicates" }
	end
	if #duplicateUids > quote.duplicates then
		return { ok = false, reason = "too_many_duplicates" }
	end

	local companions = EvolutionRules.equippedCompanionSet(data)
	local habitat = EvolutionRules.habitatSet(data)
	local seen: { [string]: boolean } = {}
	local dupModLists: { { string }? } = {}

	for i = 1, #duplicateUids do
		local dupUid = duplicateUids[i]
		if typeof(dupUid) ~= "string" or #dupUid == 0 then
			return { ok = false, reason = "bad" }
		end
		if dupUid == targetUid then
			return { ok = false, reason = "duplicate_is_target" }
		end
		if seen[dupUid] then
			return { ok = false, reason = "duplicate_uid" }
		end
		seen[dupUid] = true

		local dup = data.creatures[dupUid]
		if typeof(dup) ~= "table" or typeof(dup.id) ~= "string" then
			return { ok = false, reason = "duplicate_not_owned" }
		end
		if (dup :: any).inCargo == true then
			return { ok = false, reason = "in_cargo" }
		end
		if (dup :: any).origin == "robux" then
			return { ok = false, reason = "robux" } -- never sacrificed (#634)
		end
		if dup.id ~= target.id then
			return { ok = false, reason = "wrong_species" }
		end
		if companions[dupUid] then
			return { ok = false, reason = "companion_equipped" }
		end
		if evolving[dupUid] then
			return { ok = false, reason = "already_evolving" }
		end
		-- creatures in aquarium boost slots and already-evolved ones are never sacrificed: the
		-- player removes / picks them on purpose (lead review on #264)
		if habitat[dupUid] then
			return { ok = false, reason = "in_aquarium" }
		end
		if EvolutionRules.stageOf(dup) > 1 then
			return { ok = false, reason = "duplicate_evolved" }
		end
		table.insert(dupModLists, dup.modifiers)
	end

	local coins = finiteNumber(data.coins) or 0
	if coins < quote.coins then
		return { ok = false, reason = "coins", coins = quote.coins }
	end

	return {
		ok = true,
		fromStage = quote.fromStage,
		toStage = quote.toStage,
		creatureId = target.id,
		coins = quote.coins,
		baseDuration = quote.baseDuration,
		duration = quote.duration,
		keepModifiers = EvolutionRules.bestModifiers(target.modifiers, dupModLists),
	}
end

function EvolutionRules.validateClaim(data: any, now: number, inRun: boolean?): ClaimValidation
	if inRun then
		return { ok = false, reason = "busy" }
	end
	if typeof(data) ~= "table" or typeof(data.creatures) ~= "table" then
		return { ok = false, reason = "no_data" }
	end
	local lab = data.lab
	local evos = if typeof(lab) == "table" and typeof(lab.evolutions) == "table" then lab.evolutions else {}
	local job = evos[1]
	if typeof(job) ~= "table" or typeof(job.uid) ~= "string" then
		return { ok = false, reason = "no_job" }
	end
	local endsAt = finiteNumber(job.endsAt) or 0
	local t = finiteNumber(now) or 0
	if t < endsAt then
		return {
			ok = false,
			reason = "not_ready",
			remaining = math.max(1, math.ceil(endsAt - t)),
		}
	end
	local owned = data.creatures[job.uid]
	if typeof(owned) ~= "table" or typeof(owned.id) ~= "string" then
		return { ok = false, reason = "not_owned", orphan = true, job = job }
	end
	local curStage = EvolutionRules.stageOf(owned)
	local toStage = math.min(Evolution.maxStage, curStage + 1)
	local keepMods = EvolutionRules.bestModifiers(owned.modifiers, { job.keepModifiers })
	return {
		ok = true,
		job = job,
		toStage = toStage,
		keepModifiers = keepMods,
	}
end

-- Evolution potion hook (#731): `fraction` of the remaining time of every RUNNING evolution
-- (endsAt in the future) removed. Returns { { index, endsAt } } (index into data.lab.evolutions);
-- empty when nothing is running (jobs already done are left alone).
function EvolutionRules.speedUp(data: any, now: number, fraction: number): { { index: number, endsAt: number } }
	local out: { { index: number, endsAt: number } } = {}
	local t = finiteNumber(now) or 0
	local f = math.clamp(finiteNumber(fraction) or 0, 0, 1)
	local lab = if typeof(data) == "table" then data.lab else nil
	local evos = if typeof(lab) == "table" and typeof(lab.evolutions) == "table" then lab.evolutions else {}
	for i, job in evos do
		local endsAt = if typeof(job) == "table" then finiteNumber(job.endsAt) else nil
		if endsAt and endsAt > t then
			table.insert(out, { index = i, endsAt = t + (endsAt - t) * (1 - f) })
		end
	end
	return out
end

return EvolutionRules
