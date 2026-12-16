--!strict
-- ExpeditionService: server authority over a run (plan/01_ARCHITECTURE.md §3).
--  RequestLaunch(chapterId)        -> run { runId, seed, chapter, maxAltitude, stats, minigame,
--                                           luck, cooldown, batteryOnCatch, skyEvents, zoneEvents }
--  ReportLaunchTiming(runId, pressAt?) -> { grade, maxAltitude, battery } (once; Stage 4 #150)
--  ReportCatch(runId, spawnId)     -> { modifiers, size, value, batteryAllowance } (server rolls
--                                     both; batteryAllowance = run's total flight seconds)
--                                     (spawnId > EventSpawns.ID_OFFSET = sky-event spawn, #142;
--                                     RiftSpawns ids above Rifts.ID_OFFSET = rift spawn, #505;
--                                     SecretSpawns.ID = this run's Secret, #602)
--  EndRun(runId, reason, peakAlt)  -> results; cargo moves into the inventory
--                                     (hull 0 = exploded: the capsule saves half, #66)
-- The client simulates flight; the server validates every catch against the same
-- deterministic spawn plan (SpawnGen) and plausible timings.
--
-- Aquarium boosts (Stage 6 #208, Shared/BoostRules) are snapshotted at launch: effective drone
-- stats (speed, scanner, armor), luck (spawn plan rarity weights, sent to the client so both
-- build the same plan), modifier chance (Modifier Infuser), battery back per catch and the
-- launch cooldown before the next launch. Placing/removing creatures mid-run changes nothing
-- until the next launch.
--
-- Sky Events (Stage 8 #283, Shared/SkyEventRules): the server snapshots the world schedule at
-- launch (plus any QA `skyevent` forced for this player) and keeps it in the run; the client
-- never sends one. At launch it becomes SpawnGen per-zone inputs (conditional creatures + luck
-- per zone, sent as `zoneEvents` so the client builds the same plan); each catch boosts modifier
-- rolls with the events on in the spawn's zone at that moment.
--
-- Rifts (Stage 11 #505, contract plan/01_ARCHITECTURE.md §4b): RiftService rolls at launch into
-- run.rift and opens / closes it on the server clock. While it is open only its own spawns
-- (Shared/RiftSpawns) can be caught, normal hazard / predator hits are refused and the battery
-- pauses: every battery deadline adds the measured closeAt - openAt (riftPause).
--
-- Secrets (Stage 11 #602, Shared/SecretSpawns): once per run, at launch, the server rolls the
-- chapter's Secret when the planned route reaches its zone and its sky event is on there in the
-- server's own snapshot (SecretRules.eligible + roll, server luck, server Random). A hit is kept in
-- run.secret and sent in the launch reply (`secret`) so the client can show it; a catch of
-- SecretSpawns.ID is accepted only when run.secret exists, once, then the usual catch checks run.
-- QA: debug `secret` forces this player's next eligible roll to hit.

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local WeightedRandom = require(Shared.Util.WeightedRandom)
local Balance = require(Shared.Config.Balance)
local Chapters = require(Shared.Config.Chapters)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local Modifiers = require(Shared.Config.Modifiers)
local StationRules = require(Shared.StationRules)
local Stats = require(Shared.Stats)
local Monetization = require(Shared.Config.Monetization)
local MonetizationRules = require(Shared.MonetizationRules)
local Social = require(Shared.Config.Social)
local SpawnGen = require(Shared.SpawnGen)
local SpawnWindow = require(Shared.SpawnWindow)
local EpicBlink = require(Shared.EpicBlink)
local RunBounds = require(Shared.RunBounds)
local HazardSchedule = require(Shared.HazardSchedule)
local HazardRules = require(Shared.HazardRules)
local LaunchRules = require(Shared.LaunchRules)
local Rocket = require(Shared.Config.Rocket)
local EventSpawns = require(Shared.EventSpawns)
local HazardRewards = require(Shared.HazardRewards)
local CatchRules = require(Shared.CatchRules)
local CapsuleRules = require(Shared.CapsuleRules)
local BoostRules = require(Shared.BoostRules)
local PackRules = require(Shared.PackRules)
local PotionRules = require(Shared.PotionRules)
local ResearchRules = require(Shared.ResearchRules)
local SkyEventRules = require(Shared.SkyEventRules)
local SkyEventSchedule = require(Shared.SkyEventSchedule)
local SkyEvents = require(Shared.Config.SkyEvents)
local Rifts = require(Shared.Config.Rifts)
local RiftSpawns = require(Shared.RiftSpawns)
local RiftHazards = require(Shared.RiftHazards)
local SecretSpawns = require(Shared.SecretSpawns)
local GentleStart = require(Shared.GentleStart)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local CreatureService = require(script.Parent.CreatureService)
local BaseService = require(script.Parent.BaseService)
local TradeLocks = require(script.Parent.TradeLocks)
local ProgressEvents = require(script.Parent.ProgressEvents)
local SkinService = require(script.Parent.SkinService)
local SkinRules = require(Shared.SkinRules)
local RiftService = require(script.Parent.RiftService)

type CargoItem = { spawnId: number, creature: string, modifiers: { string }, size: string, value: number }

type Run = {
	id: number,
	seed: number,
	chapter: number,
	maxAltitude: number,
	stats: Stats.DroneStats,
	plan: SpawnGen.Plan,
	startedAt: number,
	caught: { [number]: boolean },
	nextIndex: { [string]: number }, -- per zone: first queue index the client hasn't activated (SpawnWindow)
	cargo: { CargoItem },
	lastCatchAt: number,
	lastGroup: number,
	burstStart: number, -- first catch of the current same-group burst (swarm multi-pull)
	burstCount: number, -- catches in that burst
	hull: number, -- hull points left (armor stat at launch)
	hazards: { HazardSchedule.Event }, -- this run's timed hazards (same schedule as the client)
	hazardHits: HazardRules.HitLog, -- accepted hits per hazard event
	hitCount: number, -- accepted hazard + predator hits this run (ProgressEvents, #463)
	events: EventSpawns.Plan, -- conditional spawns from this run's sky events (#142)
	predatorHits: { [number]: number }, -- last accepted predator bump time per spawnId
	-- highest flight-space y (studs) of an accepted catch, hazard or predator hit: the server's
	-- evidence that bounds the reported peak (RunBounds.evidenceCeiling, #278); nil = none yet
	evidenceY: number?,
	recallAt: number?, -- os.clock() when the player recalled (the exit, #357); nil = still flying
	-- launch sequence (Stage 4 #150): the timing mini-game is graded once, before the deploy
	minigame: LaunchRules.Params,
	minigameAt: number, -- os.clock() when the client's bar starts (launch reply + countdown)
	graded: boolean,
	potionRuns: { string }, -- run potions this launch used up (refunded when the launch never flies)
	launchReply: { ok: boolean, grade: string?, maxAltitude: number?, battery: number? }?, -- repeated on a retry
	-- aquarium boosts snapshotted at launch (#208)
	luck: number, -- spawn plan rarity weights (BoostRules.luck)
	modifierChance: number, -- chance a catch rolls a modifier (BoostRules.modifierChance)
	batteryOnCatch: number, -- fraction of the max battery given back per accepted catch
	ascentSeconds: number, -- the climb length (Rocket.ascentSeconds / BoostRules.ascentSpeedMult, #428)
	countMult: number, -- creatures-per-zone multiplier for SpawnGen (BoostRules.creaturesPerZoneMult, #428)
	welcome: boolean, -- new player (GentleStart): SpawnGen adds the creatures near the deploy point (#856)
	drainFloor: number, -- slowest the battery can drain, s per s (1 - sunlightRegen in a sunlit chapter, else 1)
	batteryMax: number, -- the max battery that fraction is taken from (after the launch grade)
	-- sky events (Stage 8 #283), snapshotted at launch
	skyEvents: { SkyEventSchedule.Occurrence }, -- occurrences that can be on during this run
	zoneEvents: SpawnGen.ZoneInputs, -- SpawnGen per-zone inputs at launch (also sent to the client)
	rift: RiftService.RunRift?, -- this run's rift (#505), set by RiftService.rollFor; never sent at launch
	secret: SecretSpawns.Secret?, -- this run's Secret (#602), rolled once at launch by the server
	secretForgeLogged: boolean?, -- an unplanned secret catch was already logged this run
	recharges: number, -- Instant Recharge purchases applied this run (MonetizationRules.rechargeOffer, #639)
}

local ExpeditionService = {}

local runs: { [Player]: Run } = {}
local lastLaunch: { [Player]: number } = {}
local launchCooldown: { [Player]: number } = {} -- cooldown after the last launch (boosts at that launch)
local rng = Random.new()
local nextRunId = 0
-- swarm members pulled together by one beam finish within this many seconds of each other
local SWARM_BURST_WINDOW = 0.3
local PREDATOR_COOLDOWN = 2 -- minimum seconds between bumps from the same Aggressive spawn
-- Recall (#67/#357): catches the client finished just before Recall may arrive this late
local RETURN_CATCH_GRACE = 1
-- hazards end at Recall (#357): a hit still in flight may land this long after it, then none
local RECALL_HIT_GRACE = 0.3

local function recalled(run: Run, now: number): boolean
	local recallAt = run.recallAt
	return recallAt ~= nil and now - recallAt > RECALL_HIT_GRACE
end
-- sky event snapshot horizon past the battery: countdown, mini-game, ascent and catch refills
local SKY_EVENT_HORIZON_EXTRA = 300
-- QA (`skyevent` debug command): occurrences forced into this player's next snapshots
local forcedSkyEvents: { [Player]: { SkyEventSchedule.Occurrence } } = {}
-- QA (`secret` debug command): this player's next eligible secret roll hits (#602)
local forcedSecret: { [Player]: boolean } = {}
-- os.clock() of each player's last eligible secret roll: SecretSpawns.ROLL_GAP between rolls, so
-- abort-and-relaunch can't reroll the secret (#606 review)
local lastSecretRoll: { [Player]: number } = {}

-- The run's sky event snapshot (#283): forced QA occurrences first (they win conditionAt), then
-- the world schedule. Built only here, never from client data.
local function skyEventSnapshot(player: Player, chapter: number, now: number, horizon: number)
	local out: { SkyEventSchedule.Occurrence } = {}
	local forced = forcedSkyEvents[player]
	if forced then
		local keep: { SkyEventSchedule.Occurrence } = {}
		for _, o in forced do
			if o.endsAt > now then
				table.insert(keep, o)
				if o.chapter == chapter and o.startsAt <= now + horizon then
					table.insert(out, table.clone(o))
				end
			end
		end
		if #keep > 0 then
			forcedSkyEvents[player] = keep
		else
			forcedSkyEvents[player] = nil
		end
	end
	for _, o in SkyEventRules.snapshot(chapter, now, horizon) do
		table.insert(out, o)
	end
	return out
end

----------------------------------------------------------------------------
-- rolls (server RNG only)
----------------------------------------------------------------------------
-- riftIndex: the rift tier a rift catch was made in (#505): riftOnly modifiers of that tier or
-- lower can roll; nil = a normal catch (no riftOnly modifiers)
local function riftAllows(m: Modifiers.Modifier, riftIndex: number?): boolean
	if m.riftOnly == nil then
		return true
	end
	local tier = Rifts.byId[m.riftOnly]
	return riftIndex ~= nil and tier ~= nil and riftIndex >= tier.index
end

local function rollModifiers(
	chapter: number,
	chance: number,
	mults: { [string]: number },
	riftIndex: number?
): { string }
	-- chance = BoostRules.modifierChance (Modifier Infuser, #208); potions/events hook in later
	if rng:NextNumber() >= math.min(chance, Modifiers.MAX_CHANCE) then
		return {}
	end
	local entries = {}
	for _, m in Modifiers.list do
		if riftAllows(m, riftIndex) and (m.minChapter == nil or m.minChapter <= chapter) then
			table.insert(entries, { item = m.id, weight = m.weight * (mults[m.id] or 1) })
		end
	end
	local id = WeightedRandom.pick(rng, entries)
	return if id then { id } else {}
end

local function rollSize(): string
	if not Balance.sizes.enabled then
		return "Normal"
	end
	local entries = {}
	for _, s in Balance.sizes.list do
		table.insert(entries, { item = s.id, weight = s.weight })
	end
	return WeightedRandom.pick(rng, entries) or "Normal"
end

----------------------------------------------------------------------------
-- run lifecycle
----------------------------------------------------------------------------
local function zonePlan(run: Run, zoneId: string): SpawnGen.ZonePlan?
	for _, zp in run.plan.zones do
		if zp.zone == zoneId then
			return zp
		end
	end
	return nil
end

export type Results = {
	runId: number,
	reason: string,
	towed: boolean,
	cargo: { CargoItem },
	total: number,
	fee: number,
	exploded: boolean,
	lost: { CargoItem }, -- creatures lost in the explosion (empty otherwise)
	saved: number?, -- spawnId the capsule always saves (the rarest), exploded runs only
}

-- Seconds between startedAt and the battery clock. After a graded launch (#150) startedAt is
-- already the deploy moment, so no deploy grace; without a report the old grace applies.
local function deployGraceFor(run: Run): number
	return if run.graded then 0 else Balance.expedition.deployGrace
end

-- The slowest the client's battery can drain (#428): sunlit Chapter 2 zones cut the drain by
-- sunlightRegen, so the bar can last 1 / floor times longer than the plain battery seconds. Every
-- server battery deadline below uses batterySeconds, so a real player is never cut short.
-- Sunlight is all or none per chapter (Chapters.spec checks it), so one sunlit zone cuts the whole run.
local function drainFloorFor(chapter: number, totals: BoostRules.Totals): number
	for _, z in Chapters.get(chapter).zones do
		if z.sunlight then
			return math.max(0.01, BoostRules.sunlightDrainMult(totals))
		end
	end
	return 1
end

local function batterySeconds(run: Run): number
	return run.stats.battery / run.drainFloor
end

-- Seconds the battery was paused inside the rift (#505): the measured closeAt - openAt (up to
-- `now` while it is still open), 0 without an opened rift. Added to every battery deadline.
local function riftPause(run: Run, now: number): number
	local rift = run.rift
	local openAt = if rift then rift.openAt else nil
	if not rift or not openAt then
		return 0
	end
	return math.max(0, math.min(rift.closeAt or now, now) - openAt)
end

-- The rift is open right now (opened and not closed yet).
local function riftOpen(run: Run): boolean
	local rift = run.rift
	return rift ~= nil and rift.openAt ~= nil and rift.closeAt == nil
end

-- Still in the launch sequence (countdown, minigame, ascent): nothing can be caught or hit yet.
local function launching(run: Run, now: number): boolean
	local M = Rocket.minigame
	return not run.graded and now < run.minigameAt + run.minigame.timeout + M.clockSlack + 1
end

-- Moves cargo into the inventory and closes the run. Generous by design:
-- leaving or timing out still keeps every creature (plan: "never lose everything").
-- Hull 0 (server-tracked, never the client's word) = exploded: the emergency capsule
-- brings back only CapsuleRules.keep's half (the rarest always), and there is no tow fee.
local function finalize(player: Player, reason: string, peakAltitude: number?): Results?
	local run = runs[player]
	if not run then
		return nil
	end
	runs[player] = nil
	BaseService.setInFlight(player, false)
	RiftService.onRunEnded(player, run.id) -- an open rift closes "ended"; one not open yet is lost

	-- the battery stops counting at Recall (#67): a player who recalled in time is never towed
	-- because the exit took a moment
	local recallAt = run.recallAt
	local endAt = if recallAt then recallAt else os.clock()
	local elapsed = endAt - run.startedAt
	local exploded = run.hull <= 0
	local batteryLimit = batterySeconds(run)
		+ deployGraceFor(run)
		+ Balance.expedition.batteryGrace
		+ riftPause(run, endAt)
	local towed = not exploded
		and (reason == "battery" or elapsed > batteryLimit or (reason == "timeout" and recallAt == nil))

	local cargo, lost = run.cargo, {}
	local saved: number? = nil
	if exploded then
		local rarest = CapsuleRules.rarestIndex(run.cargo)
		saved = if rarest then run.cargo[rarest].spawnId else nil
		cargo, lost = CapsuleRules.keep(run.cargo, Balance.economy.explodeKeepFraction, rng)
		reason = "exploded"
	end

	local total = 0
	for _, item in cargo do
		total += item.value
	end
	local fee = if towed then math.floor(total * Balance.economy.towFee) else 0

	-- left / timed out during the countdown, before the mini-game: the launch never flew, so the
	-- run potions it used up (Battery) come back
	if (reason == "left" or reason == "timeout") and not run.graded and os.clock() < run.minigameAt then
		local d: any = DataService.get(player)
		if d and type(d.potions) == "table" and #run.potionRuns > 0 then
			PotionRules.normalizeInPlace(d.potions)
			PotionRules.refundRuns(d.potions, run.potionRuns)
			DataService.changed(player, "potions")
		end
	end

	local data = DataService.get(player)
	if data then
		local now = os.time()
		for _, item in cargo do
			local uid = HttpService:GenerateGUID(false)
			data.creatures[uid] =
				{ id = item.creature, stage = 1, caughtAt = now, modifiers = item.modifiers, size = item.size }
			StationRules.noteModifiers(data, item.modifiers) -- the Infuser remembers it after a sale (#421)
			local entry = data.collection[item.creature]
			if typeof(entry) ~= "table" then
				entry = { caught = 0, maxStage = 1, firstCaughtAt = now }
				data.collection[item.creature] = entry
			end
			entry.caught += 1
		end
		local st = data.stats
		st.totalRuns = (st.totalRuns or 0) + 1
		st.totalCatches = (st.totalCatches or 0) + #cargo
		if Guard.number(peakAltitude, 0, 1e6) then
			-- capped by the rocket limit, by how high the drone can have flown in this time and by
			-- the highest zone with server evidence (accepted catch or hit, #278)
			local peak = math.min(
				RunBounds.clampPeak(peakAltitude :: number, elapsed, run.stats.speed, run.maxAltitude),
				RunBounds.evidenceCeiling(Chapters.get(run.chapter).zones, run.evidenceY)
			)
			local km = Chapters.toKm(run.chapter, peak)
			st.bestAltitude = math.max(st.bestAltitude or 0, math.floor(km * 10) / 10)
		end
		if fee > 0 then
			fee = math.min(fee, data.coins) -- never push coins below zero
			if fee > 0 then
				DataService.addCoins(player, -fee)
			end
		end
		DataService.changed(player, "creatures")
		DataService.changed(player, "collection")
		DataService.changed(player, "modifiersFound")
		DataService.changed(player, "stats")
		-- storage overflow (#176): sell the cheapest extras. Lazy require found at run time:
		-- EconomyService requires this module, so a static require would be a cycle.
		local economy = script.Parent:FindFirstChild("EconomyService")
		if economy and economy:IsA("ModuleScript") then
			(require(economy) :: any).enforceStorage(player)
		end
		-- progress (#463), only for a run that reached the deploy (run.startedAt = the deploy
		-- moment after grading; a recall during the ascent or before the launch report never flew):
		--   recall: every such run end
		--   hazardSurvived: nothing hit the drone, it didn't explode, the player didn't leave, and
		--   a sky event of the launch snapshot was on during [deploy, end) in a zone the server has
		--   evidence the drone reached (RunBounds.eventFlownThrough, covered by RunBounds.spec)
		local nowUnix, nowClock = os.time(), os.clock()
		local endClock = recallAt or nowClock
		if run.launchReply ~= nil and endClock > run.startedAt then
			ProgressEvents.fire(player, "recall", 1, {
				hullLeft = run.hull,
				hazardsHit = run.hitCount,
				reason = reason,
				exploded = exploded,
			})
			if run.hitCount == 0 and not exploded and reason ~= "left" then
				local eventId = RunBounds.eventFlownThrough(
					run.skyEvents,
					Chapters.get(run.chapter).zones,
					nowUnix - (nowClock - run.startedAt),
					nowUnix - (nowClock - endClock),
					run.evidenceY
				)
				if eventId then
					ProgressEvents.fire(player, "hazardSurvived", 1, { skyEvent = eventId })
				end
			end
		end
	end

	return {
		runId = run.id,
		reason = reason,
		towed = towed,
		cargo = cargo,
		total = total,
		fee = fee,
		exploded = exploded,
		lost = lost,
		saved = saved,
	}
end

type LaunchReply =
	{
		ok: boolean,
		runId: number,
		seed: number,
		chapter: number,
		maxAltitude: number,
		stats: Stats.DroneStats,
		minigame: LaunchRules.Params,
		luck: number,
		cooldown: number,
		batteryOnCatch: number,
		ascentSeconds: number,
		countMult: number,
		welcome: boolean,
		sunlightDrain: number,
		skyEvents: { SkyEventSchedule.Occurrence },
		zoneEvents: SpawnGen.ZoneInputs,
		secret: SecretSpawns.Secret?,
	}
	| { ok: boolean, reason: string, wait: number? }

type CatchReply =
	{ ok: boolean, modifiers: { string }, size: string, value: number, batteryAllowance: number }
	| { ok: boolean, reason: string }

local function onRequestLaunch(player: Player, chapterId: unknown): LaunchReply
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "loading" }
	end
	if TradeLocks.isCommitting(player) then
		return { ok = false, reason = TradeLocks.REASON }
	end
	if runs[player] then
		-- a stale run (client lost it) is closed generously before a new one starts
		local r = runs[player]
		local now = os.clock()
		if now - r.startedAt < batterySeconds(r) + deployGraceFor(r) + riftPause(r, now) then
			return { ok = false, reason = "inflight" }
		end
		finalize(player, "timeout")
	end
	if not Guard.int(chapterId, 1, #Chapters.list) then
		return { ok = false, reason = "bad chapter" }
	end
	local chapter = chapterId :: number
	if chapter > Stats.maxChapter(data) then
		return { ok = false, reason = "locked" }
	end

	-- the cooldown the client was told at the last launch (boosts at that launch)
	local since = os.clock() - (lastLaunch[player] or -math.huge)
	local cooldown = launchCooldown[player] or Balance.launch.cooldownSeconds
	if since < cooldown then
		return { ok = false, reason = "cooldown", wait = math.ceil(cooldown - since) }
	end

	-- aquarium boosts, snapshotted for this run (#208)
	local totals = CreatureService.totals(player)
	local upgrades = if typeof(data.upgrades) == "table" then data.upgrades else {}
	local function level(id: string): number
		local v = upgrades[id]
		return if type(v) == "number" and v == v then v else 0
	end
	-- potions (Stage 7): strongest per stat, snapshotted now; run-based ones use one run below
	if type((data :: any).potions) ~= "table" then
		(data :: any).potions = { owned = {}, active = {} }
	end
	local potions: PotionRules.PotionData = (data :: any).potions
	PotionRules.normalizeInPlace(potions)
	local fx = PotionRules.effects(potions, os.time())
	-- paid luck (Stage 12): Luck passes x Server Luck (MonetizationService publishes it as attributes)
	-- x group luck (RetentionService sets GroupMember from IsInGroup; a server attribute, #623)
	local groupLuck = if player:GetAttribute(Social.memberAttribute) == true then 1 + Social.group.luck else 1
	local paidLuck = groupLuck
		* MonetizationRules.luckMult(data)
		* MonetizationRules.serverLuckMult(
			ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckMult),
			ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckEndsAt),
			os.time()
		)
	local luck = BoostRules.luck(level("luckReactor"), totals, PotionRules.mult(fx, "luck"), paidLuck)
	-- Fast Launch pass (#735): the paid multiplier on top of the boost-capped cooldown
	local nextCooldown = BoostRules.launchCooldown(totals, MonetizationRules.launchCooldownMult(data))

	nextRunId += 1
	local seed = rng:NextInteger(1, 2 ^ 31 - 2)
	local stats: Stats.DroneStats = ResearchRules.droneStats(
		BoostRules.droneStats(Stats.drone(data) :: any, totals),
		ResearchRules.effects(data)
	) :: any
	stats.speed *= PotionRules.mult(fx, "droneSpeed")
	stats.beamRange *= PotionRules.mult(fx, "beamRange")
	stats.battery *= PotionRules.mult(fx, "battery")
	-- new-player safety net (#748): the server reads the profile; more hull, battery, creatures, and
	-- a few of them next to the deploy point (#856)
	local gentle = GentleStart.isActive(data)
	local gentleCount = if gentle then GentleStart.apply(stats, 1) else 1
	local maxAltitude = Stats.maxAltitude(data, chapter)
	-- sky events (#283): snapshot now, per-zone spawn inputs from the events on at launch
	local nowUnix = os.time()
	local skyEvents = skyEventSnapshot(
		player,
		chapter,
		nowUnix,
		stats.battery / drainFloorFor(chapter, totals)
			+ Balance.expedition.deployGrace
			+ Balance.expedition.timeoutExtra
			+ SKY_EVENT_HORIZON_EXTRA
	)
	local zoneEvents: SpawnGen.ZoneInputs = SkyEventRules.zoneInputs(skyEvents, chapter, nowUnix, luck)
	local countMult = BoostRules.creaturesPerZoneMult(totals)
	countMult = math.max(countMult, gentleCount)
	local plan = SpawnGen.build(seed, chapter, maxAltitude, nil, luck, zoneEvents, countMult, gentle)
	local nextIndex: { [string]: number } = {}
	for _, zp in plan.zones do
		-- same deploy activation as CreatureSimClient.begin
		nextIndex[zp.zone] = SpawnWindow.initial(zp.queue, zp.active)
	end
	-- the Secret roll (#602): once per run, server snapshot + server luck + server Random only
	-- (a QA force skips the ROLL_GAP throttle)
	local forceSecret = forcedSecret[player] == true
	local secret: SecretSpawns.Secret?, secretRolled = nil, false
	if forceSecret or SecretSpawns.rollAllowed(lastSecretRoll[player], os.clock()) then
		secret, secretRolled = SecretSpawns.roll(chapter, plan, skyEvents, nowUnix, luck, function(): number
			return rng:NextNumber()
		end, forceSecret)
	end
	if secretRolled then
		forcedSecret[player] = nil -- a QA force is used up by the first eligible roll, hit or not
		lastSecretRoll[player] = os.clock()
	end
	if secret then
		print(
			`[ExpeditionService] secret {secret.creature} planned in {secret.zone} for {player.Name} (run {nextRunId})`
		)
	end
	local minigame = LaunchRules.params(chapter)
	local hazards = HazardSchedule.forRun({ seed = seed, maxAltitude = maxAltitude, chapter = chapter })
	local run: Run = {
		id = nextRunId,
		seed = seed,
		chapter = chapter,
		maxAltitude = maxAltitude,
		stats = stats,
		plan = plan,
		startedAt = os.clock(),
		caught = {},
		nextIndex = nextIndex,
		cargo = {},
		lastCatchAt = -math.huge,
		lastGroup = -1,
		burstStart = -math.huge,
		burstCount = 0,
		hull = stats.armor,
		hazards = hazards,
		hazardHits = {},
		hitCount = 0,
		events = EventSpawns.build(plan, hazards),
		predatorHits = {},
		minigame = minigame,
		minigameAt = os.clock() + Rocket.countdownSeconds,
		graded = false,
		potionRuns = PotionRules.runIds(potions),
		luck = luck,
		modifierChance = BoostRules.modifierChance(level("modifierInfuser"), PotionRules.mult(fx, "modifierChance")),
		batteryOnCatch = BoostRules.batteryOnCatch(totals),
		ascentSeconds = Rocket.ascentSeconds / BoostRules.ascentSpeedMult(totals),
		countMult = countMult,
		welcome = gentle,
		drainFloor = drainFloorFor(chapter, totals),
		batteryMax = stats.battery,
		skyEvents = skyEvents,
		zoneEvents = zoneEvents,
		secret = secret,
		recharges = 0,
	}
	runs[player] = run
	RiftService.rollFor(player, run) -- run.rift (#505); the client hears of it only on RiftOpened
	if PotionRules.consumeRun(potions) then
		DataService.changed(player, "potions")
	end
	lastLaunch[player] = os.clock()
	launchCooldown[player] = nextCooldown
	return {
		ok = true,
		runId = run.id,
		seed = seed,
		chapter = chapter,
		maxAltitude = maxAltitude,
		stats = table.clone(stats),
		minigame = minigame,
		luck = luck,
		cooldown = nextCooldown,
		batteryOnCatch = run.batteryOnCatch,
		ascentSeconds = run.ascentSeconds,
		countMult = run.countMult,
		welcome = run.welcome, -- same plan on the client (#856); the server validates with its own
		sunlightDrain = BoostRules.sunlightDrainMult(totals),
		skyEvents = table.clone(skyEvents),
		zoneEvents = table.clone(zoneEvents),
		secret = if secret then table.clone(secret) else nil, -- display only; the server keeps its own
	}
end

-- (Re)build the run's deterministic world for its max altitude: spawn plan, zone windows and
-- hazard schedule. Called again when the launch grade changes the max altitude, before deploy.
local function rebuildWorld(run: Run)
	run.plan = SpawnGen.build(
		run.seed,
		run.chapter,
		run.maxAltitude,
		nil,
		run.luck,
		run.zoneEvents,
		run.countMult,
		run.welcome
	)
	table.clear(run.nextIndex)
	for _, zp in run.plan.zones do
		run.nextIndex[zp.zone] = SpawnWindow.initial(zp.queue, zp.active)
	end
	run.hazards = HazardSchedule.forRun(run)
	run.events = EventSpawns.build(run.plan, run.hazards) -- meteor riders follow the new schedule (#142)
end

-- Stage 4 (#150): the client reports when it pressed in the timing mini-game (nil = no press).
-- The server grades it itself (LaunchRules.serverGrade clamps implausible reports to Good),
-- applies Perfect/Bad once, and starts the run clock at the deploy moment (after the ascent),
-- so hazards, catches and the battery line up with the flight. No report = Good, clock unchanged.
local function onReportLaunchTiming(
	player: Player,
	runId: unknown,
	pressAt: unknown
): { ok: boolean, grade: string?, maxAltitude: number?, battery: number? }
	local run = runs[player]
	if not run or runId ~= run.id then
		return { ok = false }
	end
	local stored = run.launchReply
	if stored then
		return stored -- a retry after a lost reply gets the same answer (client = server)
	end
	local now = os.clock()
	local M = Rocket.minigame
	local deadline = run.minigameAt + run.minigame.timeout + M.clockSlack + 1
	if now > deadline or run.recallAt or next(run.caught) ~= nil or #run.cargo > 0 then
		-- too late to be a real launch report: Good, nothing changes (the clock stays at launch)
		local late = { ok = true, grade = "Good", maxAltitude = run.maxAltitude, battery = run.batteryMax }
		run.launchReply = late
		BaseService.noteLaunch(player, "Good")
		ProgressEvents.fire(player, "launch", 1, { perfect = false, chapter = run.chapter })
		return late
	end
	local press: number? = if Guard.number(pressAt, 0, 60) then pressAt :: number else nil
	local grade = LaunchRules.serverGrade(press, now - run.minigameAt, run.minigame)
	-- compute first, commit at the end (a throw must not leave half a launch applied)
	local L = Balance.launch
	local maxAltitude, battery = run.maxAltitude, run.stats.battery
	if grade == "Perfect" then
		maxAltitude = math.floor(maxAltitude * (1 + L.perfectAltitudeBonus))
		battery *= 1 + L.perfectBatteryBonus
	elseif grade == "Bad" then
		maxAltitude = math.floor(maxAltitude * (1 - L.badAltitudePenalty))
	end
	if maxAltitude ~= run.maxAltitude then
		run.maxAltitude = maxAltitude
		rebuildWorld(run) -- nothing was caught or hit yet (launching() refused it)
	end
	run.stats.battery = battery
	run.batteryMax = battery -- battery back per catch is a fraction of this (the client's bar max)
	-- the run clock starts when the drone deploys (never later than the minigame could end)
	run.startedAt = math.min(now, deadline) + run.ascentSeconds
	run.graded = true
	local reply = { ok = true, grade = grade, maxAltitude = run.maxAltitude, battery = run.stats.battery }
	run.launchReply = reply
	BaseService.noteLaunch(player, grade)
	ProgressEvents.fire(player, "launch", 1, { perfect = grade == "Perfect", chapter = run.chapter })
	return reply
end

-- Raise the run's evidence altitude (#278) after an accepted catch or hit at flight-space `y`.
local function noteEvidence(run: Run, y: number)
	local cur = run.evidenceY
	if not cur or y > cur then
		run.evidenceY = y
	end
end

local function onReportCatch(player: Player, runId: unknown, spawnId: unknown): CatchReply
	local run = runs[player]
	if not run or runId ~= run.id then
		return { ok = false, reason = "norun" }
	end
	if launching(run, os.clock()) then
		return { ok = false, reason = "early" }
	end
	if run.hull <= 0 then
		return { ok = false, reason = "destroyed" } -- the drone exploded: no more catches
	end
	-- the bound covers rift ids (#505): Rifts.ID_OFFSET + 10000
	if not Guard.int(spawnId, 1, RiftSpawns.MAX_ID) then
		return { ok = false, reason = "bad" }
	end
	local id = spawnId :: number
	local now = os.clock()
	local spawn: SpawnGen.Spawn
	local zp: SpawnGen.ZonePlan? = nil
	local nextIndex: number? = nil
	local reachFrom: number? = nil -- nil = no altitude check (rift spawns)
	local appearAt: number? = nil -- event spawns: when it entered the sky (run clock)
	local packMult = 1 -- pack role bonus on the modifier chance (#285), from the server's own plan
	local riftIndex: number? = nil -- set for a rift catch (#505)
	local riftId: string? = nil
	-- rift spawns first: their ids are above EventSpawns.ID_OFFSET too (#505)
	if id > Rifts.ID_OFFSET then
		local rift = run.rift
		local openAt = if rift then rift.openAt else nil
		local rs = if rift then RiftSpawns.get(rift.spawns, id) else nil
		if not rift or not openAt or not rs then
			return { ok = false, reason = "gone" } -- no such rift spawn in this run (or never opened)
		end
		if run.caught[id] then
			return { ok = false, reason = "gone" }
		end
		local shown = openAt + rs.appearAt
		local closesAt = math.min(rift.closeAt or (openAt + rift.duration), shown + rs.lifetime)
		if now < shown - EventSpawns.SLACK_EARLY then
			return { ok = false, reason = "early" }
		end
		if now > closesAt + EventSpawns.SLACK_LATE then
			return { ok = false, reason = "late" }
		end
		local def = Creatures.byId[rs.creatureId]
		if not def then
			return { ok = false, reason = "gone" }
		end
		spawn = {
			id = id,
			creature = rs.creatureId,
			zone = def.zone,
			index = 0, -- not in a zone queue
			group = id, -- never a swarm burst
			slot = 1,
			x = rs.x,
			y = rs.y,
			phase = rs.phase,
		}
		appearAt = shown - run.startedAt -- on the run clock, like an event spawn
		riftIndex = rift.index
		riftId = rift.id
	elseif riftOpen(run) then
		-- inside the rift only its own creatures can be caught (normal plan and sky events wait)
		return { ok = false, reason = "rift" }
	elseif SecretSpawns.isSecretId(id) then
		-- the Secret (#602): only when the server planned one for this run (its own roll), once, and
		-- while its zone is still in the plan; no zone queue (a catch refills nothing)
		local s, why = SecretSpawns.canCatch(run.secret, run.plan, id, run.caught)
		if not s then
			if not run.secret and not run.secretForgeLogged then
				run.secretForgeLogged = true -- once per run: a spamming client can't flood the log
				warn(`[ExpeditionService] refused secret catch from {player.Name} (run {run.id}): none planned`)
			end
			return { ok = false, reason = why or "gone" }
		end
		spawn = s
		local szp = zonePlan(run, s.zone)
		if not szp then
			return { ok = false, reason = "gone" }
		end
		reachFrom = szp.from
	elseif EventSpawns.isEventId(id) then
		-- conditional spawn (#142): it must exist in this run's event list, be in the sky by
		-- the server clock (its window + slack) and not be caught yet; no zone queue
		local verdict = EventSpawns.canCatch(run.events, id, now - run.startedAt, run.caught)
		if verdict ~= "ok" then
			-- "unknown"/"gone" -> gone (final); "late" is final too, "early" lets the beam retry
			return { ok = false, reason = if verdict == "unknown" then "gone" else verdict }
		end
		local es = run.events.byId[id]
		spawn = es.spawn
		reachFrom = es.from
		appearAt = es.appearAt
	else
		local s = run.plan.byId[id]
		if not s or run.caught[s.id] then
			return { ok = false, reason = "gone" }
		end
		spawn = s
		-- pack kind and role come from the server's plan entry, never from the client
		local kind, role = s.packKind, s.role
		if kind and role then
			packMult = PackRules.modifierChanceMult(kind, role)
		end
		-- TODO(#285, design line 331): "catch a Guarded Giant" achievement hook (kind GuardedGiant,
		-- role giant) once achievements exist
		-- could this creature really be in the sky yet? (the client activates whole groups,
		-- one group per catch in the zone; swarmMax = slack for timing)
		zp = zonePlan(run, s.zone)
		nextIndex = run.nextIndex[s.zone]
		if not zp or not nextIndex or not SpawnWindow.allows(s.index, nextIndex, Balance.spawns.swarmMax) then
			return { ok = false, reason = "inactive" }
		end
		reachFrom = zp.from
	end
	if #run.cargo >= run.stats.cargo then
		return { ok = false, reason = "full" }
	end

	-- plausible timing: pulling takes resist / beamStrength seconds
	-- no catching on the way home (the beam is off during the exit)
	local recallAt = run.recallAt
	if recallAt and now - recallAt > RETURN_CATCH_GRACE then
		return { ok = false, reason = "returning" }
	end
	local creature = Creatures.byId[spawn.creature]
	local rarity = Rarities.byId[creature.rarity]
	if now - run.startedAt < 1 then
		return { ok = false, reason = "early" }
	end
	-- could the drone have climbed to this zone yet? (beam range reaches above the drone)
	if
		reachFrom ~= nil
		and not RunBounds.canReachZone(reachFrom, now - run.startedAt, run.stats.speed, run.stats.beamRange)
	then
		return { ok = false, reason = "unreachable" }
	end
	-- Heavy creatures resist longer (Config/Creatures resistMult, #68); same rule as the beam
	local gap = RunBounds.minCatchGap(CatchRules.resistFor(creature, rarity), run.stats.beamStrength)
	-- swarm multi-pull: up to swarmMultiPull members of one group, pulled by the same beam,
	-- finish together; they need no gap within SWARM_BURST_WINDOW of the burst's first catch.
	-- Pack groups (#285) mix roles and rarities: no burst, every member needs its own pull.
	local inBurst = spawn.group == run.lastGroup
		and spawn.pack == nil
		and run.burstCount < Balance.beam.swarmMultiPull
		and now - run.burstStart <= SWARM_BURST_WINDOW
	if inBurst then
		gap = 0
	end
	if now - run.lastCatchAt < gap then
		return { ok = false, reason = "fast" }
	end
	-- an event spawn can't have been pulled for longer than it has been in the sky
	if appearAt and now - run.startedAt < appearAt - EventSpawns.SLACK_EARLY + gap then
		return { ok = false, reason = "fast" }
	end
	if EpicBlink.applies(rarity.id) then
		-- Epics blink away while pulled (count from the run seed, never from the client):
		-- the pull can't be shorter than the full pull + lost progress + re-grab delays,
		-- counted from the last catch and from the launch.
		local blinks = EpicBlink.plan(run.seed, spawn.id).count
		local need = EpicBlink.minCatchTime(rarity.resist, run.stats.beamStrength, blinks)
		if math.min(now - run.lastCatchAt, now - run.startedAt) < need then
			return { ok = false, reason = "fast" }
		end
	end

	run.caught[spawn.id] = true
	if zp and nextIndex then
		-- mirrors CreatureSimClient.activateNext (event spawns don't refill a zone queue)
		run.nextIndex[spawn.zone] = SpawnWindow.advance(zp.queue, nextIndex)
	end
	run.lastCatchAt = now
	run.lastGroup = spawn.group
	if riftIndex == nil then
		noteEvidence(run, spawn.y) -- a rift's y is no altitude (#505)
	end
	if inBurst then
		run.burstCount += 1
	else
		run.burstStart, run.burstCount = now, 1
	end

	local mults: { [string]: number } = {}
	if riftIndex == nil then
		-- hazards on now + sky events on in this spawn's zone now (#283; overlaps take the max)
		mults = SkyEventRules.mergeMults(
			HazardRewards.modifierMults(run.hazards, now - run.startedAt, spawn.y),
			SkyEventRules.modifierMults(run.skyEvents, spawn.zone, os.time())
		)
		-- a long run (battery refills) can outlast the launch snapshot: the world event on right now
		-- counts too (server clock and timetable only; duplicates merge by max)
		mults = SkyEventRules.mergeMults(
			mults,
			SkyEventRules.modifierMults(SkyEventRules.snapshot(run.chapter, os.time(), 0), spawn.zone, os.time())
		)
	end
	local modifiers = rollModifiers(run.chapter, run.modifierChance * packMult, mults, riftIndex)
	local size = rollSize()
	local value = Stats.creatureValue(spawn.creature, modifiers, size, 1)
	table.insert(
		run.cargo,
		{ spawnId = spawn.id, creature = spawn.creature, modifiers = modifiers, size = size, value = value }
	)
	-- the event on in this zone now: the launch snapshot, else the live timetable (long runs)
	local catchSkyEvent = if riftId
		then nil
		else SkyEventRules.conditionAt(run.skyEvents, spawn.zone, os.time()) or SkyEventRules.conditionAt(
			SkyEventRules.snapshot(run.chapter, os.time(), 0),
			spawn.zone,
			os.time()
		)
	ProgressEvents.fire(player, "catch", 1, {
		creatureId = spawn.creature,
		rarity = rarity.id,
		modifiers = table.clone(modifiers),
		modifier = modifiers[1], -- first modifier: lets a filter like { modifier = "Glossy" } match
		modified = #modifiers > 0,
		zone = if riftId then nil else spawn.zone, -- a rift catch has no zone, it has riftId (#505)
		chapter = run.chapter,
		riftId = riftId,
		skyEvent = catchSkyEvent,
	})
	-- event skins (Aurora Night etc.): only the server's own event info counts
	if catchSkyEvent then
		for _, skinId in SkinRules.skinsFromEvent(catchSkyEvent) do
			local _, isNew = SkinService.grant(player, skinId, "event")
			if isNew then
				Net.fire(player, "PurchaseGranted", { key = "skin:" .. skinId, late = true }) -- after the catch card
			end
		end
	end
	-- battery back (#208): the allowance grows by the seconds the client adds to its bar
	-- (FlightController.addBattery), capped at a full bar right now: allowance <= elapsed + max,
	-- so a modified client can't bank bonus from catches made at full battery.
	-- Never costs a real player: the client drains at least 1 s/s (idle 1, beam and cold more),
	-- so before the catch bar <= allowance - elapsed, and after it
	-- min(max, bar + bonus) <= min(allowance + bonus, elapsed + max) - elapsed.
	-- elapsed doesn't subtract the deploy grace, so the cap is a bit more lenient still.
	if run.batteryOnCatch > 0 then
		local battery = run.stats.battery
		-- the battery doesn't drain inside the rift (#505): its paused seconds don't count
		local full = (now - run.startedAt - riftPause(run, now)) * run.drainFloor + run.batteryMax
		run.stats.battery = math.max(battery, math.min(battery + run.batteryOnCatch * run.batteryMax, full))
	end
	return { ok = true, modifiers = modifiers, size = size, value = value, batteryAllowance = run.stats.battery }
end

-- Stage 3 contract #58: the client says "hazard #id hit me"; the server checks it against
-- the run's own schedule (HazardRules) and removes hull. Position can't be checked (no
-- server flight sim); skipping reports only helps the cheater's own run.
-- Rift hazards (#563): ids in RiftHazards' range go to RiftService.hit while this run's rift is
-- open (its own seed-built schedule, once per hazard, server-clock window + slack). A rift hit
-- costs no hull: maxHits of them close the rift with "ejected" and the drone keeps its catch.
type HazardReply =
	{
		ok: boolean,
		hull: number,
		hullMax: number,
		destroyed: boolean,
		riftHits: number?,
		ejected: boolean?,
	}
	| { ok: boolean, reason: string }

local function onHazardHit(player: Player, runId: unknown, hazardId: unknown): HazardReply
	local run = runs[player]
	if not run or runId ~= run.id then
		return { ok = false, reason = "norun" }
	end
	if launching(run, os.clock()) then
		return { ok = false, reason = "early" }
	end
	if run.hull <= 0 then
		return { ok = false, reason = "destroyed" }
	end
	if recalled(run, os.clock()) then
		return { ok = false, reason = "returning" }
	end
	if Guard.int(hazardId, RiftHazards.ID_OFFSET + 1, RiftHazards.MAX_ID) then
		-- a rift hazard (#563): only while this run's rift is open
		if not riftOpen(run) then
			return { ok = false, reason = "gone" }
		end
		local verdict, count = RiftService.hit(player, run, hazardId :: number)
		if verdict ~= "ok" then
			return { ok = false, reason = verdict }
		end
		local rift = run.rift
		return {
			ok = true,
			hull = run.hull,
			hullMax = run.stats.armor,
			destroyed = false,
			riftHits = count,
			ejected = rift ~= nil and rift.closeAt ~= nil,
		}
	end
	if not Guard.int(hazardId, 1, 100000) then
		return { ok = false, reason = "bad" }
	end
	if riftOpen(run) then
		return { ok = false, reason = "rift" } -- the normal sky's hazards don't reach the rift (#505)
	end
	local id = hazardId :: number
	local elapsed = os.clock() - run.startedAt
	local verdict = HazardRules.canHit(run.hazards, id, elapsed, run.hazardHits)
	if verdict ~= "ok" then
		return { ok = false, reason = verdict }
	end
	HazardRules.record(run.hazardHits, id, elapsed)
	noteEvidence(run, run.hazards[id].y)
	run.hitCount += 1
	run.hull = math.max(0, run.hull - run.hazards[id].damage)
	if run.hull <= 0 then
		RiftService.onRunEnded(player, run.id) -- hull 0 ends the run (#505)
	end
	-- destroyed = hull 0: the client plays the explosion and ends the run; finalize then
	-- applies the emergency capsule (#66) whatever reason the client sends
	return { ok = true, hull = run.hull, hullMax = run.stats.armor, destroyed = run.hull <= 0 }
end

-- Stage 3 (#64): the client says an Aggressive predator spawn bumped the drone.
-- Validates spawn existence, Aggressive behaviour, active window, per-spawn cooldown
-- and remaining hull. Position can't be checked (no server flight sim, as with HazardHit).
local function onPredatorHit(player: Player, runId: unknown, spawnId: unknown): HazardReply
	local run = runs[player]
	if not run or runId ~= run.id then
		return { ok = false, reason = "norun" }
	end
	if launching(run, os.clock()) then
		return { ok = false, reason = "early" }
	end
	if run.hull <= 0 then
		return { ok = false, reason = "destroyed" }
	end
	if recalled(run, os.clock()) then
		return { ok = false, reason = "returning" }
	end
	if not Guard.int(spawnId, 1, 100000) then
		return { ok = false, reason = "bad" }
	end
	if riftOpen(run) then
		return { ok = false, reason = "rift" } -- the normal sky's predators don't reach the rift (#505)
	end
	local spawn = run.plan.byId[spawnId :: number]
	if not spawn or run.caught[spawn.id] then
		return { ok = false, reason = "gone" }
	end
	local creature = Creatures.byId[spawn.creature]
	if not creature or creature.behavior ~= "Aggressive" then
		return { ok = false, reason = "notpredator" }
	end
	local zp = zonePlan(run, spawn.zone)
	local nextIndex = run.nextIndex[spawn.zone]
	if not zp or not nextIndex or not SpawnWindow.allows(spawn.index, nextIndex, Balance.spawns.swarmMax) then
		return { ok = false, reason = "inactive" }
	end
	local now = os.clock()
	local last = run.predatorHits[spawn.id]
	if last and now - last < PREDATOR_COOLDOWN then
		return { ok = false, reason = "cooldown" }
	end
	run.predatorHits[spawn.id] = now
	noteEvidence(run, spawn.y)
	run.hitCount += 1
	run.hull = math.max(0, run.hull - 1)
	if run.hull <= 0 then
		RiftService.onRunEnded(player, run.id) -- hull 0 ends the run (#505)
	end
	return { ok = true, hull = run.hull, hullMax = run.stats.armor, destroyed = run.hull <= 0 }
end

-- Stage 3 (#67/#357): the player pressed Recall and the exit starts. Only the time
-- is recorded (server clock, once per run); the run itself ends with EndRun on landing.
local function onStartReturn(player: Player, runId: unknown): { ok: boolean }
	local run = runs[player]
	if not run or runId ~= run.id then
		return { ok = false }
	end
	if not run.recallAt then
		run.recallAt = os.clock()
	end
	RiftService.onRunEnded(player, run.id) -- a recall ends the rift ("ended", #505)
	return { ok = true }
end

local function onEndRun(player: Player, runId: unknown, reason: unknown, peakAltitude: unknown): Results?
	local run = runs[player]
	if not run or runId ~= run.id then
		return nil
	end
	-- "exploded" only counts at hull 0 (finalize forces it there anyway); otherwise a recall
	local why = if reason == "battery"
		then "battery"
		elseif reason == "exploded" and run.hull <= 0 then "exploded"
		else "recall"
	return finalize(player, why, if Guard.number(peakAltitude, 0, 1e6) then peakAltitude :: number else nil)
end

----------------------------------------------------------------------------
-- debug (Studio / owner only, gated by DebugService)
----------------------------------------------------------------------------
local function registerDebug()
	local cmds = DebugService.commands
	cmds.engine = function(player, level)
		local data = DataService.get(player)
		if not data or not Guard.int(level, 1, 30) then
			return "usage: engine <1-30>"
		end
		data.rocket.engine = level
		DataService.changed(player, "rocket")
		BaseService.refreshEngine(player)
		return "engine = " .. tostring(level) .. " (max altitude " .. tostring(Stats.maxAltitude(data, 1)) .. ")"
	end
	-- "drone battery 5"  ->  arg = "battery 5"
	cmds.drone = function(player, arg)
		local data = DataService.get(player)
		if not data or not Guard.string(arg, 32) then
			return "usage: drone '<stat> <level>'"
		end
		local stat, lvl = string.match(arg :: string, "^(%a+)%s+(%d+)$")
		if not stat or data.drone[stat] == nil then
			return "unknown stat"
		end
		data.drone[stat] = math.clamp(tonumber(lvl) or 1, 1, 25)
		DataService.changed(player, "drone")
		return stat .. " = " .. tostring(data.drone[stat])
	end
	cmds.cooldown = function(player)
		lastLaunch[player] = nil
		launchCooldown[player] = nil
		return "launch cooldown cleared"
	end
	-- skyevent "<id> <zone> <minutes>": an occurrence from now on, put into this player's next
	-- launch snapshots until it ends (QA for #283). skyevent "clear" removes them.
	cmds.skyevent = function(player, arg)
		if arg == "clear" then
			forcedSkyEvents[player] = nil
			return "forced sky events cleared"
		end
		local usage = "usage: skyevent '<id> <zone> <minutes 1-60>' or 'clear'"
		if not Guard.string(arg, 64) then
			return usage
		end
		local id, zone, minutes = string.match(arg :: string, "^(%w+)%s+(%w+)%s+(%d+)$")
		local mins = tonumber(minutes)
		if not id or not zone or not mins or mins < 1 or mins > 60 then
			return usage
		end
		local e = SkyEvents.byId[id]
		if not e then
			return "unknown sky event " .. id
		end
		local inChapter = false
		for _, z in Chapters.get(e.chapter).zones do
			if z.id == zone then
				inChapter = true
			end
		end
		if not inChapter then
			return `zone {zone} is not in chapter {e.chapter}`
		end
		local now = os.time()
		local list = forcedSkyEvents[player] or {}
		table.insert(list, {
			id = id,
			chapter = e.chapter,
			zone = zone,
			startsAt = now,
			endsAt = now + mins * 60,
			window = -1, -- not from the timetable
		})
		forcedSkyEvents[player] = list
		return `{id} in {zone} for {mins} min (next launches)`
	end
	-- secret: this player's next ELIGIBLE secret roll hits (#602 QA). Eligible = the launch's route
	-- reaches the chapter's secret zone and its sky event is on there (e.g. skyevent
	-- 'AuroraNight EdgeOfSpace 10' first). secret 'clear' drops the force.
	cmds.secret = function(player, arg)
		if arg == "clear" then
			forcedSecret[player] = nil
			return "secret force cleared"
		end
		if arg ~= nil and arg ~= "" then
			return "usage: secret  or  secret 'clear'"
		end
		forcedSecret[player] = true
		return "next eligible secret roll hits (needs the secret's zone on the route and its sky event on)"
	end
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
function ExpeditionService.init()
	Net.on("RequestLaunch", onRequestLaunch)
	Net.on("ReportCatch", onReportCatch)
	Net.on("EndRun", onEndRun)
	Net.on("HazardHit", onHazardHit)
	Net.on("PredatorHit", onPredatorHit)
	Net.on("StartReturn", onStartReturn)
	Net.on("ReportLaunchTiming", onReportLaunchTiming)
	registerDebug()

	-- leaving mid-run: cargo is kept (finalize before the final save)
	DataService.Releasing:Connect(function(player: Player)
		if runs[player] then
			finalize(player, "left")
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		-- connection order vs DataService is not guaranteed: finalize here too
		if runs[player] then
			finalize(player, "left")
		else
			BaseService.setInFlight(player, false)
		end
		lastLaunch[player] = nil
		launchCooldown[player] = nil
		forcedSkyEvents[player] = nil
		forcedSecret[player] = nil
		lastSecretRoll[player] = nil
	end)
end

function ExpeditionService.start()
	-- safety net: close runs whose battery must be long empty
	while true do
		task.wait(5)
		local now = os.clock()
		for player, run in runs do
			local ok, err = pcall(function()
				if
					now - run.startedAt
					> batterySeconds(run)
						+ deployGraceFor(run)
						+ Balance.expedition.timeoutExtra
						+ riftPause(run, now)
				then
					local results = finalize(player, "timeout")
					if results and player.Parent then
						Net.fire(player, "RunEnded", results)
					end
				end
			end)
			if not ok then
				warn(`[ExpeditionService] timeout check failed for {player.Name}: {err}`)
			end
		end
	end
end

-- Read-only view of a player's run for AscentService (Stage 4 #155); nil = no run.
function ExpeditionService.runFor(player: Player): {
	id: number,
	seed: number,
	chapter: number,
	startedAt: number,
	ascentSeconds: number,
	maxAltitude: number,
	graded: boolean,
}?
	local run = runs[player]
	if not run then
		return nil
	end
	return {
		id = run.id,
		seed = run.seed,
		chapter = run.chapter,
		startedAt = run.startedAt,
		ascentSeconds = run.ascentSeconds,
		maxAltitude = run.maxAltitude,
		graded = run.graded,
	}
end

-- Ascent debris hit (#155): lowers the run's max altitude by a fraction and rebuilds the world
-- (accepted only during the ascent, before deploy, so nothing was caught yet; the client builds
-- its plan with the same value). Returns the new value, or nil without a run.
function ExpeditionService.lowerMaxAltitude(player: Player, fraction: number): number?
	local run = runs[player]
	if not run then
		return nil
	end
	run.maxAltitude = math.max(1, math.floor(run.maxAltitude * (1 - math.clamp(fraction, 0, 0.5))))
	rebuildWorld(run)
	return run.maxAltitude
end

-- Instant Recharge (#639, plan §4d). Applies one paid recharge to the player's live run: a run that
-- was not recalled, at most perRunMax times (MonetizationRules.rechargeAllowed; the "battery empty"
-- offer rule is the client UI's, see rechargeAllowed). Refills one full bar from now and tells the
-- client (BatteryRecharged). Returns true when applied; false + reason ("no_run", "recalled",
-- "launching", "limit") otherwise. Never called from a remote.
function ExpeditionService.applyRecharge(player: Player, entry: any): (boolean, string?)
	local run = runs[player]
	if not run then
		return false, "no_run"
	end
	local now = os.clock()
	if run.recallAt ~= nil then
		return false, "recalled"
	end
	if launching(run, now) then
		return false, "launching" -- still on the pad: nothing to refill yet (the buyer gets the fallback)
	end
	if not MonetizationRules.rechargeAllowed(entry, run.recharges) then
		return false, "limit"
	end
	-- deadline = startedAt + grace + battery / drainFloor + pause: set it one full bar past now
	local fresh = (now - run.startedAt - deployGraceFor(run) - riftPause(run, now)) * run.drainFloor + run.batteryMax
	run.stats.battery = math.max(run.stats.battery, fresh)
	run.recharges += 1
	local runId, battery = run.id, run.batteryMax
	task.defer(function() -- after the receipt is recorded; a failed fire never undoes the refill
		if player.Parent then
			pcall(Net.fire, player, "BatteryRecharged", { runId = runId, battery = battery })
		end
	end)
	return true, nil
end

function ExpeditionService.hasRun(player: Player): boolean
	return runs[player] ~= nil
end

return ExpeditionService
