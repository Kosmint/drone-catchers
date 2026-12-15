--!strict
-- Deterministic creature spawn plan for one expedition.
-- Server and client both call
-- SpawnGen.build(seed, chapterId, maxAltitude, eventId?, luck?, zoneEvents?, countMult?, welcome?) and get
-- identical lists (Random is deterministic for a given seed). luck (Stage 6 #208, the run's
-- BoostRules.luck from the launch reply) multiplies the weight of Rare and rarer creatures
-- (BoostRules.rarityWeights); nil or 1 = the plan without luck.
-- zoneEvents (Stage 8 #283, Sky Events): optional per-zone inputs that replace the run-wide
-- eventId / luck in that zone only, e.g. { EdgeOfSpace = { eventId = "StarShower", luck = 1.8 } }.
-- The server builds them at launch (SkyEventRules.zoneInputs) and sends them in the launch reply,
-- so the client builds the same plan. Bad entries are ignored (never trusted for anything else).
-- countMult (#428): the run's BoostRules.creaturesPerZoneMult from the server; it scales each zone's
-- active count (rounded down, 1..1.3). The server validates catches against ITS OWN plan, so a
-- client that passes a bigger value only desyncs itself.
-- welcome (#856): true for a new player's first flights (GentleStart, decided by the server): a few
-- calm creatures next to the deploy point on top of the plan (Shared/WelcomeSpawns). Anything but
-- true = the plan without them, unchanged.
--
-- Each reachable zone has a QUEUE of spawns. The first `active` entries are in the
-- sky at deploy; every catch in a zone activates the next queued entry, so the
-- sky never empties. The server uses the queue index to check that a reported
-- catch could really have been in the sky (index <= active + caughtInZone + slack).
--
-- Packs (Stage 8 #285, Config/Packs + Shared/PackRules): while filling a zone queue, a group
-- draw becomes a pack with probability Packs.perZone[zone].chance (at most `max` per zone).
-- A pack is one group: the core member first (slot 1), then the others. Every member carries
-- `pack` (pack number in this plan, 1-based), `packKind` (Config/Packs id) and `role`. Members
-- share the group's spawn point; the client places them in formation. Only creatures that can
-- spawn in the zone without a sky event fill packs.
local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local Boosts = require(Shared.Config.Boosts)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local BoostRules = require(Shared.BoostRules)
local Packs = require(Shared.Config.Packs)
local PackRules = require(Shared.PackRules)
local WelcomeSpawns = require(Shared.WelcomeSpawns)
local WeightedRandom = require(Shared.Util.WeightedRandom)

export type Spawn = {
	id: number,
	creature: string,
	zone: string,
	index: number, -- position in its zone queue (1-based)
	group: number, -- swarm members share a group
	slot: number, -- member number inside the group
	x: number, -- spawn position (studs on the flight plane, relative to origin)
	y: number,
	phase: number,
	pack: number?, -- pack number in the plan (nil = not in a pack)
	packKind: string?, -- Config/Packs id
	role: string?, -- role inside the pack (Config/Packs core/members role)
	drift: number?, -- starting sideways drift in studs/s (nil = from the phase); WelcomeSpawns only
}

export type ZonePlan = {
	zone: string,
	from: number,
	to: number,
	active: number,
	queue: { Spawn },
}

-- per-zone input (more fields can be added; a missing field falls back to the run-wide value)
export type ZoneInput = {
	eventId: string?, -- sky event on in this zone (its conditional creatures may spawn); nil = the
	-- run-wide eventId (callers with zoneEvents pass nil there, so nil = no event)
	luck: number?, -- final luck for this zone (run luck x event luck, capped)
}
export type ZoneInputs = { [string]: ZoneInput }

export type Plan = {
	seed: number, -- run seed (EpicBlink derives per-spawn plans from it)
	zones: { ZonePlan },
	byId: { [number]: Spawn },
}

local SpawnGen = {}

local function cleanLuck(luck: any): number
	if type(luck) ~= "number" or luck ~= luck or luck < 1 then
		return 1 -- a bad value never thins out rare spawns
	end
	return math.min(luck, Balance.luck.cap)
end

-- Creatures-per-zone boost (#428): the server's BoostRules.creaturesPerZoneMult, never below 1 and
-- never above 1 + the stat's cap; junk = 1.
local function cleanCountMult(mult: any): number
	if type(mult) ~= "number" or mult ~= mult or mult < 1 then
		return 1
	end
	return math.min(mult, 1 + Boosts.stats.creaturesPerZone.cap)
end

function SpawnGen.build(
	seed: number,
	chapterId: number,
	maxAltitude: number,
	eventId: string?,
	luck: number?,
	zoneEvents: ZoneInputs?,
	countMult: number?,
	welcome: boolean?
): Plan
	local rng = Random.new(seed)
	local packRng: any = rng -- PackRules takes any NextNumber/NextInteger object (same Random)
	local runLuck = cleanLuck(luck)
	local countBoost = cleanCountMult(countMult)
	local runWeights = BoostRules.rarityWeights(Rarities.spawnWeights, runLuck)
	local inputs: any = if type(zoneEvents) == "table" then zoneEvents else nil
	local cfg = Balance.spawns
	local halfWidth = Balance.flight.halfWidth - 10
	local plan: Plan = { seed = seed, zones = {}, byId = {} }
	local nextId = 1
	local group = 0
	local packCount = 0

	for _, z in Chapters.get(chapterId).zones do
		if z.from >= maxAltitude then
			break
		end
		local lo = math.max(z.from, Balance.flight.floor) + 6
		local hi = math.min(z.to, maxAltitude) - 6
		if hi - lo < 20 then
			continue
		end

		-- per-zone sky event inputs (#283); anything malformed falls back to the run-wide value
		local zoneEvent = eventId
		local weights = runWeights
		local zi = inputs and inputs[z.id]
		if type(zi) == "table" then
			if type(zi.eventId) == "string" then
				zoneEvent = zi.eventId
			end
			if zi.luck ~= nil then
				local zl = cleanLuck(zi.luck)
				if zl ~= runLuck then
					weights = BoostRules.rarityWeights(Rarities.spawnWeights, zl)
				end
			end
		end

		-- weighted pool (Creatures.byZone keeps config order -> deterministic)
		local entries = {}
		local zoneCreatures: { Creatures.Creature }? = Creatures.byZone[z.id]
		if zoneCreatures then
			for _, c in zoneCreatures do
				-- Secrets (#602) never come from a zone table, only through the server's secret roll
				if c.rarity ~= "Secret" and (c.condition == nil or c.condition == zoneEvent) then
					local w = weights[c.rarity] or 0
					if w > 0 then
						table.insert(entries, { item = c, weight = w })
					end
				end
			end
		end
		if #entries == 0 then
			continue
		end

		-- creatures that may fill a pack here: they spawn in this zone without a sky event
		local packPool: { Creatures.Creature } = {}
		for _, e in entries do
			if e.item.condition == nil then
				table.insert(packPool, e.item)
			end
		end
		local packCfg = Packs.perZone[z.id]
		local packsHere = 0

		local baseActive = math.max(4, math.floor((hi - lo) / 100 * cfg.perHundredStuds + 0.5))
		local active = math.max(baseActive, math.floor(baseActive * countBoost + 1e-9))
		local zp: ZonePlan = { zone = z.id, from = lo, to = hi, active = active, queue = {} }
		local total = active * cfg.queueFactor
		while #zp.queue < total do
			-- a pack instead of a single creature or swarm?
			if packCfg and packsHere < packCfg.max and rng:NextNumber() < packCfg.chance then
				local def = PackRules.pickKind(packRng, z.id)
				local comp = if def then PackRules.compose(packRng, def, packPool) else nil
				if comp then
					packsHere += 1
					packCount += 1
					group += 1
					local gx = rng:NextNumber(-halfWidth, halfWidth)
					local gy = rng:NextNumber(lo, hi)
					local members = { comp.core }
					for _, m in comp.members do
						table.insert(members, m)
					end
					for slot, m in members do
						local s: Spawn = {
							id = nextId,
							creature = m.creature,
							zone = z.id,
							index = #zp.queue + 1,
							group = group,
							slot = slot,
							x = gx,
							y = gy,
							phase = rng:NextNumber(0, math.pi * 2),
							pack = packCount,
							packKind = comp.kind,
							role = m.role,
						}
						nextId += 1
						table.insert(zp.queue, s)
						plan.byId[s.id] = s
					end
					continue
				end
			end
			local c = WeightedRandom.pick(rng, entries)
			if not c then
				break
			end
			local count = if c.behavior == "Swarm" then rng:NextInteger(cfg.swarmMin, cfg.swarmMax) else 1
			group += 1
			local gx = rng:NextNumber(-halfWidth, halfWidth)
			local gy = rng:NextNumber(lo, hi)
			for slot = 1, count do
				local s: Spawn = {
					id = nextId,
					creature = c.id,
					zone = z.id,
					index = #zp.queue + 1,
					group = group,
					slot = slot,
					x = gx,
					y = gy,
					phase = rng:NextNumber(0, math.pi * 2),
				}
				nextId += 1
				table.insert(zp.queue, s)
				plan.byId[s.id] = s
			end
		end
		table.insert(plan.zones, zp)
	end
	if welcome == true then
		WelcomeSpawns.add(plan, nextId, group + 1)
	end
	return plan
end

return SpawnGen
