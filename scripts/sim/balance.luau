--!nonstrict
-- Balance simulation (#468): plays the economy forward with a greedy player and reports how long
-- Chapter 1 and Chapter 2 take, where the grind walls are, and what starting with 2 or 3 aquarium
-- boost slots changes. It reads the real Config and the pure rule modules (EconomyRules, Stats,
-- BoostRules, SpawnGen, EpicBlink, TechRules, ExpansionRules, ...); only the player is modelled.
-- Run from the repo root:  lune run scripts/sim/balance.luau [-- --seeds N --hours H --skill weak|average|good]
-- See scripts/sim/README.md for the model and its limits.

local process = require("@lune/process")
local MockShared = require("../tests/lib/MockShared")

local mock = MockShared.create()
local function load(node)
	return mock.require(node)
end
local S_ = mock.Shared
local Balance = load(S_.Config.Balance)
local Chapters = load(S_.Config.Chapters)
local Creatures = load(S_.Config.Creatures)
local Rarities = load(S_.Config.Rarities)
local Modifiers = load(S_.Config.Modifiers)
local Rocket = load(S_.Config.Rocket)
local Expansions = load(S_.Config.Expansions)
local SkyEvents = load(S_.Config.SkyEvents)
local Tech = load(S_.Config.Tech)
local Types = load(S_.Types)
local Stats = load(S_.Stats)
local EconomyRules = load(S_.EconomyRules)
local BoostRules = load(S_.BoostRules)
local SpawnGen = load(S_.SpawnGen)
local CatchRules = load(S_.CatchRules)
local EpicBlink = load(S_.EpicBlink)
local TechRules = load(S_.TechRules)
local ExpansionRules = load(S_.ExpansionRules)
local StationRules = load(S_.StationRules)
local ResearchRules = load(S_.ResearchRules)
local SkyEventRules = load(S_.SkyEventRules)
local EvolutionRules = load(S_.EvolutionRules)

local F = Balance.flight

----------------------------------------------------------------------------
-- options
----------------------------------------------------------------------------
local opts = { seeds = 2, hours = 12, skill = nil, events = "both", evolve = true, slots = { 2, 3 }, set = {} }
do
	local a = process.args
	local i = 1
	while i <= #a do
		if a[i] == "--seeds" then
			opts.seeds = math.max(1, math.floor(tonumber(a[i + 1]) or 2))
			i += 1
		elseif a[i] == "--events" then
			opts.events = a[i + 1] -- off | on | both
			i += 1
		elseif a[i] == "--set" then
			local k, v = string.match(a[i + 1] or "", "^(%w+)=([%d%.eE+-]+)$")
			assert(k and tonumber(v), "--set needs name=number")
			opts.set[k] = tonumber(v)
			i += 1
		elseif a[i] == "--evolve" then
			opts.evolve = a[i + 1] ~= "off"
			i += 1
		elseif a[i] == "--slots" then
			local n = math.floor(tonumber(a[i + 1]) or 3)
			opts.slots = { n }
			i += 1
		elseif a[i] == "--hours" then
			opts.hours = tonumber(a[i + 1]) or 12
			i += 1
		elseif a[i] == "--skill" then
			opts.skill = a[i + 1]
			i += 1
		end
		i += 1
	end
end
local HORIZON = opts.hours * 3600

-- what-if tunables (--set name=value): change the loaded Config in memory, never the files
do
	local Upgrades = load(S_.Config.Upgrades)
	local Tech_ = load(S_.Config.Tech)
	local known = {
		engineGrowth = function(v)
			Upgrades.rocket.engine.growth = v
		end,
		droneGrowth = function(v)
			for _, u in Upgrades.drone do
				u.growth = v
			end
		end,
		techCost = function(v)
			Tech_.list[1].cost = v
		end,
		techEngineMult = function(v)
			Tech_.list[1].engineCostMult = v
		end,
		incomeDivisor = function(v)
			Balance.economy.incomeDivisor = v
		end,
		collectionPct = function(v)
			Tech_.list[1].collectionPct = v
		end,
	}
	for k, v in opts.set do
		assert(known[k], "unknown --set name: " .. k)
		known[k](v)
	end
end

----------------------------------------------------------------------------
-- player skill profiles
----------------------------------------------------------------------------
-- speedEff: share of max drone speed actually flown; pullFactor: beam time vs the ideal resist /
-- beamStrength (losing the target, struggles); aim: fixed seconds per catch; reserve: share of the
-- battery left unused (recalls early); noise: how sloppy target picking is; handling: seconds spent
-- on the base between runs (selling, buying); perfect / bad: launch mini-game grade odds.
local SKILLS = {
	{
		id = "weak",
		speedEff = 0.45,
		pullFactor = 1.8,
		aim = 1.2,
		reserve = 0.15,
		noise = 0.5,
		handling = 25,
		perfect = 0.05,
		bad = 0.40,
	},
	{
		id = "average",
		speedEff = 0.6,
		pullFactor = 1.3,
		aim = 0.8,
		reserve = 0.08,
		noise = 0.2,
		handling = 15,
		perfect = 0.2,
		bad = 0.25,
	},
	{
		id = "good",
		speedEff = 0.75,
		pullFactor = 1.1,
		aim = 0.5,
		reserve = 0.04,
		noise = 0,
		handling = 8,
		perfect = 0.5,
		bad = 0.05,
	},
}

-- seconds of a run that are not flight: countdown + launch bar + ascent + re-entry clouds
local R = Balance.reentry
local FIXED_OVERHEAD = Rocket.countdownSeconds
	+ 2
	+ Rocket.ascentSeconds
	+ R.diveSeconds
	+ R.coverSeconds
	+ R.holdSeconds
	+ R.revealSeconds

local MIN_ZONE_SPAN = 32 -- SpawnGen needs the rocket 32 studs into a zone before it spawns anything there
local BUCKET = 600 -- coins/min buckets, seconds

----------------------------------------------------------------------------
-- small helpers
----------------------------------------------------------------------------
local function newRng(seed)
	local s = (seed * 2654435761) % 2147483647
	if s <= 0 then
		s = 12345
	end
	return function()
		s = (s * 48271) % 2147483647
		return s / 2147483647
	end
end

local function median(list)
	if #list == 0 then
		return nil
	end
	local c = table.clone(list)
	table.sort(c)
	local n = #c
	if n % 2 == 1 then
		return c[(n + 1) // 2]
	end
	return (c[n // 2] + c[n // 2 + 1]) / 2
end

local function fmtMin(m)
	if m == nil then
		return "-"
	end
	if m >= 120 then
		return ("%dh%02d"):format(m // 60, math.floor(m % 60))
	end
	return ("%.0f"):format(m)
end

local function fmtCoins(n)
	if n == nil then
		return "-"
	end
	local abs = math.abs(n)
	if abs >= 1e9 then
		return ("%.2fB"):format(n / 1e9)
	elseif abs >= 1e6 then
		return ("%.2fM"):format(n / 1e6)
	elseif abs >= 1e3 then
		return ("%.1fk"):format(n / 1e3)
	end
	return ("%.1f"):format(n)
end

local modPool = {}
for _, m in Modifiers.list do
	if not m.riftOnly then
		table.insert(modPool, m)
	end
end

local function rollModifiers(data, chapter, rng)
	local chance = BoostRules.modifierChance(data.upgrades.modifierInfuser or 0)
	if rng() >= chance then
		return {}
	end
	local total = 0
	for _, m in modPool do
		if (m.minChapter or 1) <= chapter then
			total += m.weight
		end
	end
	local roll = rng() * total
	for _, m in modPool do
		if (m.minChapter or 1) <= chapter then
			roll -= m.weight
			if roll <= 0 then
				return { m.id }
			end
		end
	end
	return {}
end

local function rollSize(rng)
	local total = 0
	for _, s in Balance.sizes.list do
		total += s.weight
	end
	local roll = rng() * total
	for _, s in Balance.sizes.list do
		roll -= s.weight
		if roll <= 0 then
			return s.id
		end
	end
	return "Normal"
end

----------------------------------------------------------------------------
-- one simulated player
----------------------------------------------------------------------------
local EPOCH = SkyEvents.schedule.epoch
local techDef = Tech.list[1]

local function newState(skill, startSlots, eventsOn, seed)
	local data = Types.deepCopy(Types.DEFAULT_PROFILE)
	data.habitat.slots = startSlots
	data.research = { active = {}, done = {} }
	return {
		skill = skill,
		events = eventsOn,
		rng = newRng(seed),
		seed = seed * 100003,
		data = data,
		t = 0,
		uid = 0,
		earnedByBucket = {},
		purchases = {},
		mile = {},
		runs = 0,
		savingForTech = false,
		lab = nil, -- the running evolution { uid, endsAt, toStage } (one lab slot)
	}
end

local function gain(S, coins)
	S.data.coins += coins
	local b = math.floor(S.t / BUCKET)
	S.earnedByBucket[b] = (S.earnedByBucket[b] or 0) + coins
end

local function mark(S, key)
	if S.mile[key] == nil then
		S.mile[key] = S.t / 60
	end
end

local function valueOf(o)
	return Stats.creatureValue(o.id, o.modifiers, o.size, o.stage)
end

local function incomeRate(S)
	local d = S.data
	local totals = EconomyRules.boostTotals(d)
	return EconomyRules.incomePerSecond(d.creatures, d.habitat.placed)
		* BoostRules.incomeMult(totals)
		* ResearchRules.incomeMult(ResearchRules.effects(d))
end

local function sortedUids(S, descending)
	local list = {}
	for uid, o in S.data.creatures do
		table.insert(list, { uid = uid, v = valueOf(o) })
	end
	table.sort(list, function(a, b)
		if a.v ~= b.v then
			if descending then
				return a.v > b.v
			end
			return a.v < b.v
		end
		return a.uid < b.uid
	end)
	return list
end

-- the best creatures sit in the aquarium (x2 income + their boost)
local function placeHabitat(S)
	local d = S.data
	local slots = ExpansionRules.slotsFor(d)
	local placed = {}
	for _, e in sortedUids(S, true) do
		if #placed >= slots then
			break
		end
		table.insert(placed, e.uid)
	end
	d.habitat.placed = placed
end

local function demandBoard(S)
	if not S.events then
		return {}
	end
	return EconomyRules.demandBoard(EconomyRules.slotAt(EPOCH + S.t))
end

local function sellOne(S, uid, board, sellMult)
	local o = S.data.creatures[uid]
	gain(S, EconomyRules.sellPrice(o, board, sellMult))
	S.data.creatures[uid] = nil
end

-- creatures that can be sold, in the order the player sells them: High Demand matches first (events
-- on), then the lowest value. Aquarium creatures stay.
local function sellOrder(S, board)
	local placed = {}
	for _, uid in S.data.habitat.placed do
		placed[uid] = true
	end
	if S.lab then
		placed[S.lab.uid] = true -- the creature in the lab can't be sold
	end
	local list = {}
	for uid, o in S.data.creatures do
		if not placed[uid] then
			table.insert(list, {
				uid = uid,
				v = valueOf(o),
				demand = EconomyRules.demandBonus(o, board) > 0,
			})
		end
	end
	table.sort(list, function(a, b)
		if a.demand ~= b.demand then
			return a.demand
		end
		if a.v ~= b.v then
			return a.v < b.v
		end
		return a.uid < b.uid
	end)
	return list
end

-- sell just enough (in sell order) to reach `need` coins; false (and nothing sold) if it can't
local function sellFor(S, need)
	if S.data.coins >= need then
		return true
	end
	local board = demandBoard(S)
	local mult = EconomyRules.sellMultFor(S.data, nil, 0)
	local order = sellOrder(S, board)
	local sum = S.data.coins
	local count = 0
	for _, e in order do
		sum += EconomyRules.sellPrice(S.data.creatures[e.uid], board, mult)
		count += 1
		if sum >= need then
			break
		end
	end
	if sum < need then
		return false
	end
	for i = 1, count do
		sellOne(S, order[i].uid, board, mult)
	end
	return true
end

local function storageOverflow(S)
	local d = S.data
	local over = EconomyRules.creatureCount(d.creatures) - EconomyRules.storageCap(d)
	if over <= 0 then
		return
	end
	local board = demandBoard(S)
	local mult = EconomyRules.sellMultFor(d, nil, 0)
	local order = sellOrder(S, board)
	table.sort(order, function(a, b)
		if a.v ~= b.v then
			return a.v < b.v
		end
		return a.uid < b.uid
	end)
	for i = 1, math.min(over, #order) do
		sellOne(S, order[i].uid, board, mult)
	end
end

----------------------------------------------------------------------------
-- evolution (one lab slot): the player evolves the creature that adds the most income, when the
-- coins pay back within EVOLVE_PAYBACK seconds of that extra income
----------------------------------------------------------------------------
local EVOLVE_PAYBACK = 30 * 60

local function finishEvolution(S)
	local job = S.lab
	if not job or S.t < job.endsAt then
		return
	end
	S.lab = nil
	local o = S.data.creatures[job.uid]
	if o then
		o.stage = job.toStage
		S.evolutions = (S.evolutions or 0) + 1
	end
end

local function startEvolution(S)
	if not opts.evolve or S.lab then
		return
	end
	local d = S.data
	local placed = {}
	for _, uid in d.habitat.placed do
		placed[uid] = true
	end
	-- stage-1 duplicates per species that are free to sacrifice (not in the aquarium)
	local free = {}
	for uid, o in d.creatures do
		if (o.stage or 1) == 1 and not placed[uid] then
			free[o.id] = free[o.id] or {}
			table.insert(free[o.id], { uid = uid, v = valueOf(o) })
		end
	end
	local totals = EconomyRules.boostTotals(d)
	local divisor = Balance.economy.incomeDivisor
	local best, bestGain = nil, 0
	for uid, o in d.creatures do
		local stage = o.stage or 1
		local q = EvolutionRules.quoteFor(o.id, stage, totals)
		local pool = free[o.id]
		if q and pool then
			local n = #pool
			if stage == 1 and not placed[uid] then
				n -= 1 -- the target itself is in the pool
			end
			if n >= q.duplicates and d.coins >= q.coins then
				local now = valueOf(o)
				local after = Stats.creatureValue(o.id, o.modifiers, o.size, q.toStage)
				local extra = (after - now) / divisor * (if placed[uid] then 2 else 1)
				if extra * EVOLVE_PAYBACK >= q.coins and extra > bestGain then
					best, bestGain = { uid = uid, q = q }, extra
				end
			end
		end
	end
	if not best then
		return
	end
	local target = d.creatures[best.uid]
	local pool = {}
	for _, e in free[target.id] do
		if e.uid ~= best.uid then
			table.insert(pool, e)
		end
	end
	table.sort(pool, function(a, b)
		if a.v ~= b.v then
			return a.v < b.v
		end
		return a.uid < b.uid
	end)
	for i = 1, best.q.duplicates do
		d.creatures[pool[i].uid] = nil
	end
	d.coins -= best.q.coins
	S.lab = { uid = best.uid, endsAt = S.t + best.q.duration, toStage = best.q.toStage }
	table.insert(
		S.purchases,
		{ t = S.t, label = ("Evolve %s to %d"):format(target.id, best.q.toStage), cost = best.q.coins }
	)
end

----------------------------------------------------------------------------
-- one flight
----------------------------------------------------------------------------
local function pullSeconds(S, st, plan, spawn, creature)
	local rarity = Rarities.byId[creature.rarity]
	local resist = CatchRules.resistFor(creature, rarity)
	local base = resist / math.max(st.beamStrength, 1e-3)
	if EpicBlink.applies(creature.rarity) then
		local blinks = EpicBlink.plan(plan.seed, spawn.id).count
		base = EpicBlink.minCatchTime(resist, st.beamStrength, blinks) / Balance.epicBlink.minTimeFactor
	end
	return base * S.skill.pullFactor + S.skill.aim
end

local function runFlight(S)
	local d = S.data
	local skill = S.skill
	local rng = S.rng
	local chapter = Stats.maxChapter(d)
	local totals = EconomyRules.boostTotals(d)
	local st = BoostRules.droneStats(Stats.drone(d), totals)
	local luck = BoostRules.luck(d.upgrades.luckReactor or 0, totals)
	local maxAlt = Stats.maxAltitude(d, chapter)
	local battery = st.battery

	local roll = rng()
	if roll < skill.perfect then
		maxAlt = math.floor(maxAlt * (1 + Balance.launch.perfectAltitudeBonus))
		battery *= 1 + Balance.launch.perfectBatteryBonus
	elseif roll > 1 - skill.bad then
		maxAlt = math.floor(maxAlt * (1 - Balance.launch.badAltitudePenalty))
	end

	-- milestones: which zones can the rocket reach now
	for _, z in Chapters.get(chapter).zones do
		if maxAlt >= z.from + MIN_ZONE_SPAN then
			mark(S, z.id)
		end
	end
	d.stats.bestAltitude = math.max(d.stats.bestAltitude, Chapters.toKm(chapter, maxAlt))

	local now = EPOCH + S.t
	local zoneInputs = nil
	if S.events then
		local ev = SkyEventRules.snapshot(chapter, now, 1800)
		zoneInputs = SkyEventRules.zoneInputs(ev, chapter, now + Rocket.ascentSeconds, luck)
	end
	S.seed += 1
	local plan = SpawnGen.build(
		S.seed,
		chapter,
		math.floor(maxAlt),
		nil,
		luck,
		zoneInputs,
		BoostRules.creaturesPerZoneMult(totals)
	)

	local batteryMax = battery
	local bat = battery * (1 - skill.reserve)
	local drain = Balance.beam.batteryDrainMult
	local sunMult = BoostRules.sunlightDrainMult(totals)
	local zoneSunlit = {}
	for _, z in Chapters.get(chapter).zones do
		zoneSunlit[z.id] = z.sunlight == true
	end
	local spd = F.maxSpeed * st.speed * skill.speedEff
	local reach = st.beamRange * 0.7
	local onCatch = BoostRules.batteryOnCatch(totals)

	local px, py = 0, math.min(F.deployAltitude, maxAlt)
	local cargo, caught, zoneCaught = {}, {}, {}
	local lastGroup = nil
	local elapsed = 0
	while #cargo < st.cargo do
		local best, bestScore, bestTravel, bestPull, bestCost = nil, -1, 0, 0, 0
		for _, zp in plan.zones do
			local limit = math.min(zp.active + (zoneCaught[zp.zone] or 0), #zp.queue)
			local mult = if zoneSunlit[zp.zone] then sunMult else 1
			for i = 1, limit do
				local sp = zp.queue[i]
				if not caught[sp.id] then
					local c = Creatures.byId[sp.creature]
					local dx, dy = sp.x - px, sp.y - py
					local dist = math.sqrt(dx * dx + dy * dy)
					local travel = math.max(0, dist - reach) / spd
					local pull = pullSeconds(S, st, plan, sp, c)
					if sp.group == lastGroup then
						travel = 0
						pull *= 0.4
					end
					local cost = (travel + pull * drain) * mult
					if cost <= bat then
						local score = Stats.creatureValue(c.id, nil, nil, 1) / (travel + pull)
						if skill.noise > 0 then
							score *= 1 - skill.noise / 2 + skill.noise * rng()
						end
						if score > bestScore then
							best, bestScore, bestTravel, bestPull, bestCost = sp, score, travel, pull, cost
						end
					end
				end
			end
		end
		if not best then
			break
		end
		bat -= bestCost
		elapsed += bestTravel + bestPull
		if onCatch > 0 then
			bat = math.min(batteryMax, bat + onCatch * batteryMax)
		end
		caught[best.id] = true
		zoneCaught[best.zone] = (zoneCaught[best.zone] or 0) + 1
		lastGroup = best.group
		px, py = best.x, best.y
		table.insert(cargo, {
			id = best.creature,
			stage = 1,
			caughtAt = 0,
			modifiers = rollModifiers(d, chapter, rng),
			size = rollSize(rng),
		})
	end
	return cargo, elapsed, chapter
end

----------------------------------------------------------------------------
-- purchases
----------------------------------------------------------------------------
local USEFUL_DRONE = { "battery", "speed", "beamStrength", "beamRange", "cargo" }

local function levelBucket(d, category)
	if category == "drone" then
		return d.drone
	elseif category == "rocket" then
		return d.rocket
	end
	return d.upgrades
end

local function candidates(S)
	local d = S.data
	local list = {}
	local function addUpgrade(category, id)
		local q = EconomyRules.quote(d, category, id)
		if q.reason == "max" or q.reason == "unknown" then
			return
		end
		local def = EconomyRules.upgradeDef(category, id)
		table.insert(list, {
			label = ("%s %d"):format(def.name, q.level + 1),
			cost = q.cost,
			buy = function()
				local bucket = levelBucket(d, category)
				bucket[id] = (bucket[id] or 0) + 1
			end,
		})
	end
	for _, id in USEFUL_DRONE do
		addUpgrade("drone", id)
	end
	addUpgrade("rocket", "engine")
	addUpgrade("base", "luckReactor")
	addUpgrade("base", "modifierInfuser")
	if EconomyRules.creatureCount(d.creatures) >= 0.8 * EconomyRules.storageCap(d) then
		addUpgrade("base", "storage")
	end
	-- the next land deed (+1 boost slot each)
	local nextId = ExpansionRules.nextId(d)
	if nextId then
		local e = Expansions.byId[nextId]
		local ok, reason = ExpansionRules.validateBuy(d, nextId, d.stats.bestAltitude >= StationRules.edgeOfSpaceKm)
		if ok or reason == "coins" then
			table.insert(list, {
				label = e.name,
				cost = e.cost,
				buy = function()
					d.base.expansions[nextId] = true
				end,
			})
		end
	end
	-- the propulsion tech
	local next = TechRules.nextTech(d)
	if next then
		local q = TechRules.quote(d, next.id)
		if q.reason == "coins" or q.ok then
			table.insert(list, {
				label = next.name,
				cost = next.cost,
				isTech = true,
				buy = function()
					TechRules.install(d, next.id)
					mark(S, "tech")
				end,
			})
		end
	end
	table.sort(list, function(a, b)
		return a.cost < b.cost
	end)
	return list
end

-- engine is maxed for the current tech and only the tech is missing: save for it
local function savingForTech(S)
	local next = TechRules.nextTech(S.data)
	if not next then
		return false
	end
	local q = TechRules.quote(S.data, next.id)
	return q.missing.engine == 0
end

local function buyLoop(S)
	while true do
		local list = candidates(S)
		local pick = nil
		local saving = savingForTech(S)
		for _, c in list do
			if not saving or c.isTech or c.cost <= 0.1 * techDef.cost then
				pick = c
				break
			end
		end
		if not pick then
			return
		end
		if not sellFor(S, pick.cost) then
			return
		end
		S.data.coins -= pick.cost
		pick.buy()
		table.insert(S.purchases, { t = S.t, label = pick.label, cost = pick.cost })
		placeHabitat(S)
	end
end

----------------------------------------------------------------------------
-- the whole session
----------------------------------------------------------------------------
local function simulate(skill, startSlots, eventsOn, seed)
	local S = newState(skill, startSlots, eventsOn, seed)
	local d = S.data
	local cooldown = Balance.launch.cooldownSeconds
	while S.t < HORIZON do
		S.runs += 1
		local cargo, elapsed, chapter = runFlight(S)
		local cycle = math.max(FIXED_OVERHEAD + elapsed + skill.handling, cooldown)
		local rate = incomeRate(S)
		S.t += cycle
		gain(S, rate * cycle)
		for _, o in cargo do
			S.uid += 1
			d.creatures["u" .. S.uid] = o
			local entry = d.collection[o.id]
			if entry then
				entry.caught += 1
			else
				d.collection[o.id] = { caught = 1, maxStage = 1, firstCaughtAt = 1 }
			end
		end
		finishEvolution(S)
		storageOverflow(S)
		placeHabitat(S)
		startEvolution(S)
		placeHabitat(S)
		buyLoop(S)
		if S.mile.collection == nil then
			local sum = TechRules.quote(d, techDef.id)
			if sum.missing.collection == 0 then
				mark(S, "collection")
			end
		end
		if chapter == 1 and d.rocket.engine >= 30 then
			mark(S, "engine1")
		end
		if chapter == 2 and d.rocket.engine >= 30 then
			mark(S, "engine2")
			break
		end
	end
	S.finalCoinsPerMin = nil
	return S
end

----------------------------------------------------------------------------
-- reporting
----------------------------------------------------------------------------
local MILESTONES = {
	{ key = "LowSky", label = "Low Sky (start)" },
	{ key = "SunsetHeights", label = "reach Sunset Heights" },
	{ key = "EdgeOfSpace", label = "reach Edge of Space" },
	{ key = "collection", label = "Ch1 Collection 60%" },
	{ key = "engine1", label = "Ch1 Engine Lv 30" },
	{ key = "tech", label = "buy Orbital Booster (Ch1 done)" },
	{ key = "LowOrbit", label = "reach Low Orbit" },
	{ key = "MoonApproach", label = "reach Moon Approach" },
	{ key = "AsteroidBelt", label = "reach Asteroid Belt" },
	{ key = "engine2", label = "Ch2 Engine Lv 30" },
}

local WINDOWS = {
	{ 0, 10 },
	{ 10, 20 },
	{ 20, 30 },
	{ 30, 40 },
	{ 40, 50 },
	{ 50, 60 },
	{ 60, 90 },
	{ 90, 120 },
	{ 120, 180 },
	{ 180, 240 },
	{ 240, 360 },
	{ 360, 480 },
	{ 480, 720 },
}

local function topGaps(S, n)
	local gaps = {}
	local prev = 0
	for _, p in S.purchases do
		table.insert(gaps, { gap = (p.t - prev) / 60, at = p.t / 60, label = p.label, cost = p.cost })
		prev = p.t
	end
	table.sort(gaps, function(a, b)
		return a.gap > b.gap
	end)
	local out = {}
	for i = 1, math.min(n, #gaps) do
		out[i] = gaps[i]
	end
	return out
end

local evModes = if opts.events == "off" then { false } elseif opts.events == "on" then { true } else { false, true }

local function runAll()
	local results = {} -- results[events][slots][skill] = list of states
	local skills = {}
	for _, sk in SKILLS do
		if opts.skill == nil or opts.skill == sk.id then
			table.insert(skills, sk)
		end
	end
	for _, ev in evModes do
		results[ev] = {}
		for _, slots in opts.slots do
			results[ev][slots] = {}
			for _, sk in skills do
				local list = {}
				for seed = 1, opts.seeds do
					table.insert(list, simulate(sk, slots, ev, seed))
				end
				results[ev][slots][sk.id] = list
			end
		end
	end
	return results, skills
end

local function milestoneTable(results, skills, ev, slots)
	local header = "| Milestone (min) |"
	local sep = "|---|"
	for _, sk in skills do
		header ..= (" %s |"):format(sk.id)
		sep ..= "---:|"
	end
	print(header)
	print(sep)
	for _, m in MILESTONES do
		local row = ("| %s |"):format(m.label)
		for _, sk in skills do
			local vals = {}
			for _, S in results[ev][slots][sk.id] do
				if S.mile[m.key] then
					table.insert(vals, S.mile[m.key])
				end
			end
			-- a median only counts when most seeds got there
			local v = if #vals * 2 > opts.seeds then median(vals) else nil
			row ..= (" %s |"):format(fmtMin(v))
		end
		print(row)
	end
end

local function compareTable(results, skills, ev)
	print("| Milestone (min) | skill | 2 slots | 3 slots | diff |")
	print("|---|---|---:|---:|---:|")
	for _, key in { "EdgeOfSpace", "tech", "AsteroidBelt" } do
		local label
		for _, m in MILESTONES do
			if m.key == key then
				label = m.label
			end
		end
		for _, sk in skills do
			local cells = {}
			for _, slots in { 2, 3 } do
				local vals = {}
				for _, S in results[ev][slots][sk.id] do
					if S.mile[key] then
						table.insert(vals, S.mile[key])
					end
				end
				cells[slots] = if #vals * 2 > opts.seeds then median(vals) else nil
			end
			local diff = if cells[2] and cells[3] then ("%+.0f"):format(cells[3] - cells[2]) else "-"
			print(("| %s | %s | %s | %s | %s |"):format(label, sk.id, fmtMin(cells[2]), fmtMin(cells[3]), diff))
		end
	end
end

local function wallsTable(results, skills, ev, slots)
	print("| skill | longest waits between purchases (minutes, then what was bought, at minute) |")
	print("|---|---|")
	for _, sk in skills do
		-- first seed only: a wall is a story, not a statistic
		local S = results[ev][slots][sk.id][1]
		local parts = {}
		for _, g in topGaps(S, 3) do
			table.insert(parts, ("%.0f min -> %s (%s) at min %.0f"):format(g.gap, g.label, fmtCoins(g.cost), g.at))
		end
		print(("| %s | %s |"):format(sk.id, table.concat(parts, "; ")))
	end
end

local function coinsTable(results, skills, ev, slots)
	local header = "| minute |"
	local sep = "|---|"
	for _, sk in skills do
		header ..= (" %s coins/min |"):format(sk.id)
		sep ..= "---:|"
	end
	print(header)
	print(sep)
	for _, w in WINDOWS do
		local row = ("| %d-%d |"):format(w[1], w[2])
		for _, sk in skills do
			local vals = {}
			for _, S in results[ev][slots][sk.id] do
				-- skip windows the session never reached
				if S.t / 60 >= w[2] then
					local sum = 0
					for b = w[1] * 60 // BUCKET, w[2] * 60 // BUCKET - 1 do
						sum += S.earnedByBucket[b] or 0
					end
					table.insert(vals, sum / (w[2] - w[1]))
				end
			end
			row ..= (" %s |"):format(fmtCoins(median(vals)))
		end
		print(row)
	end
end

-- Chapter lengths: Ch1 = start -> Orbital Booster, Ch2 = Orbital Booster -> Ch2 Engine Lv 30
local function chapterTable(res, skillList, ev, slots)
	-- seeds that never finished a chapter (12 h cap) are shown as "n/N done" so a median over the
	-- finishers can't hide them
	print("| skill | Chapter 1 (min) | Ch1 done | Chapter 2 (min) | Ch2 done | evolutions (median) |")
	print("|---|---:|---:|---:|---:|---:|")
	for _, sk in skillList do
		local c1, c2, evo = {}, {}, {}
		for _, S in res[ev][slots][sk.id] do
			if S.mile.tech then
				table.insert(c1, S.mile.tech)
				if S.mile.engine2 then
					table.insert(c2, S.mile.engine2 - S.mile.tech)
				end
			end
			table.insert(evo, S.evolutions or 0)
		end
		local m1 = if #c1 * 2 > opts.seeds then median(c1) else nil
		local m2 = if #c2 * 2 > opts.seeds then median(c2) else nil
		print(
			("| %s | %s | %d/%d | %s | %d/%d | %.1f |"):format(
				sk.id,
				fmtMin(m1),
				#c1,
				opts.seeds,
				fmtMin(m2),
				#c2,
				opts.seeds,
				median(evo) or 0
			)
		)
	end
end

local started = os.clock()
local results, skills = runAll()

print(
	("# Balance simulation (%d seeds per cell, %g h cap, greedy player, evolution %s)"):format(
		opts.seeds,
		opts.hours,
		if opts.evolve then "on" else "off"
	)
)
for k, v in opts.set do
	print(("what-if: %s = %g"):format(k, v))
end
print("Targets: Chapter 1 = 45-75 min (until Orbital Booster), Chapter 2 = 2-3 h." .. string.char(10))
for _, ev in evModes do
	local evLabel = if ev then "events ON (High Demand board + sky events)" else "events OFF"
	for _, slots in opts.slots do
		print(("## %s, start slots = %d: chapter lengths"):format(evLabel, slots))
		chapterTable(results, skills, ev, slots)
		print("")
		print(("## %s, start slots = %d: milestones"):format(evLabel, slots))
		milestoneTable(results, skills, ev, slots)
		print("")
	end
	if #opts.slots == 2 then
		print(("## %s: start slots 2 vs 3"):format(evLabel))
		compareTable(results, skills, ev)
		print("")
	end
	for _, slots in opts.slots do
		print(("## %s, start slots = %d: grind walls (seed 1)"):format(evLabel, slots))
		wallsTable(results, skills, ev, slots)
		print("")
		print(("## %s, start slots = %d: coins per minute (income + sales, median)"):format(evLabel, slots))
		coinsTable(results, skills, ev, slots)
		print("")
	end
end
print(("(simulated in %.1f s)"):format(os.clock() - started))
