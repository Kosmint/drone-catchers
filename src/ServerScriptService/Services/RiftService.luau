--!strict
-- RiftService (Stage 11 #505): the rift of a run, per the "Rift run contract" in
-- plan/01_ARCHITECTURE.md §4b. The server decides everything; the client only hears
-- RiftOpened / RiftClosed and builds the same spawns (Shared/RiftSpawns) from the seed.
--
--   rollFor(player, run)      at RequestLaunch (ExpeditionService): rolls a tier with a server
--                             Random over the tiers that have creatures (or uses a QA-forced one)
--                             and stores run.rift = { id, index, seed, forced, ... }. Not in the
--                             launch reply.
--   hit(player, run, id)      from ExpeditionService's HazardHit (#563): a reported rift hazard hit
--                             checked by RiftHazardRules against run.rift.hazards (the server's own
--                             RiftHazards.build list); counted once per hazard; at Config maxHits
--                             the rift closes with "ejected" (the drone keeps its catch). Returns
--                             the verdict and the hit count.
--   onRunEnded(player, runId) from every run-ending path (recall, hull 0, EndRun, timeout, a new
--                             launch, leaving): closes an open rift with "ended"; a rift that
--                             hasn't opened yet is lost (no open, no progress).
--   Heartbeat                 opens the rift at the run's flight start (RiftOpened, run.rift.openAt,
--                             data.rifts + the `rift` progress event unless forced; `goal` = true on
--                             the player's first Rifts.GOAL_CARDS rifts, forced too) and closes it
--                             with "time" once `duration` is over (RiftClosed, run.rift.closeAt).
--                             R3+ opens are announced through AnnounceService (#509).
--   debug `rift <1-9>`        forces that tier on the player's next launch (refused without
--                             creatures; used up by that launch). A forced rift counts for nothing.
--   debug `rift <1-9> natural` Studio only (#531): the forced tier opens as if rolled, so seen/best,
--                             the progress event and the announcement run once for testing.
--   debug `rift tips`         the goal card (RiftOpened `goal`, #580) shows again on the next
--                             Rifts.GOAL_CARDS rifts.
--
-- RiftService never requires ExpeditionService (ExpeditionService requires this module): it keeps
-- a reference to the run table it was given and reads its live clock fields.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Rifts = require(Shared.Config.Rifts)
local Rocket = require(Shared.Config.Rocket)
local LaunchRules = require(Shared.LaunchRules)
local RiftRules = require(Shared.RiftRules)
local RiftSpawns = require(Shared.RiftSpawns)
local RiftHazards = require(Shared.RiftHazards)
local RiftHazardRules = require(Shared.RiftHazardRules)
local AnnounceService = require(script.Parent.AnnounceService)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local ProgressEvents = require(script.Parent.ProgressEvents)

-- run.rift (stored in ExpeditionService's run; read by its catch / battery checks)
export type RunRift = {
	id: string,
	index: number,
	seed: number,
	forced: boolean,
	duration: number, -- seconds from openAt (RiftRules.duration), entrance included
	spawns: { RiftSpawns.RiftSpawn }, -- RiftSpawns.build(seed, tier): the server's own list
	hazards: { RiftHazards.Hazard }, -- RiftHazards.build(seed, index, duration) (#563)
	hits: { [number]: boolean }, -- hazard ids already counted
	hitCount: number,
	maxHits: number,
	openAt: number?, -- os.clock() when RiftOpened fired; nil = not open yet
	closeAt: number?, -- os.clock() when RiftClosed fired; nil = not closed yet
}

-- the fields of ExpeditionService's run this module reads (and `rift`, which it writes)
export type RunView = {
	id: number,
	luck: number,
	graded: boolean,
	startedAt: number,
	minigameAt: number,
	minigame: LaunchRules.Params,
	ascentSeconds: number,
	rift: RunRift?,
}

local RiftService = {}

local rng = Random.new()
local active: { [Player]: RunView } = {} -- runs with a rift that hasn't closed yet
local forcedNext: { [Player]: number } = {} -- QA: tier index forced on the next launch
-- QA, Studio only (#531): the forced tier opens as if it had been rolled, so the real-open path
-- (data.rifts seen/best, the `rift` progress event, announcements) can be tested once
local naturalNext: { [Player]: boolean } = {}

-- tiers that can roll: only those with creatures (contract: until rift creatures exist, nothing rolls)
local function rollableTiers(): { RiftRules.Tier }
	local out: { RiftRules.Tier } = {}
	for _, r in Rifts.list do
		if #r.creatures > 0 then
			table.insert(out, { id = r.id, odds = r.odds })
		end
	end
	return out
end

-- the run's flight start (os.clock): the deploy after a graded launch, else the same flight
-- start ExpeditionService assumes for an ungraded run
local function flightStart(run: RunView): number
	if run.graded then
		return run.startedAt
	end
	return run.minigameAt + run.minigame.timeout + Rocket.minigame.clockSlack + 1 + run.ascentSeconds
end

local function close(player: Player, run: RunView, reason: "time" | "ended" | "ejected")
	active[player] = nil
	local rift = run.rift
	if not rift or not rift.openAt or rift.closeAt then
		return -- never opened (lost) or already closed
	end
	rift.closeAt = os.clock()
	if player.Parent then
		Net.fire(player, "RiftClosed", run.id, reason)
	end
end

-- data.rifts seen / best + the `rift` progress event (only for a rolled rift, never a forced one)
local function noteSeen(player: Player, tier: Rifts.Rift)
	local data: any = DataService.get(player)
	if not data then
		return
	end
	if type(data.rifts) ~= "table" then
		data.rifts = { seen = {}, best = nil }
	end
	local rifts = data.rifts
	if type(rifts.seen) ~= "table" then
		rifts.seen = {}
	end
	local n = rifts.seen[tier.id]
	rifts.seen[tier.id] = (if type(n) == "number" and n == n and n >= 0 then math.floor(n) else 0) + 1
	local best = if type(rifts.best) == "string" then Rifts.byId[rifts.best] else nil
	if not best or tier.index > best.index then
		rifts.best = tier.id
	end
	DataService.changed(player, "rifts")
	ProgressEvents.fire(player, "rift", 1, { riftId = tier.id, index = tier.index })
end

-- The goal card (#580) on the player's first Rifts.GOAL_CARDS rifts, forced ones included (it is a
-- tip, not progress). Counted in data.rifts.goalCards; a failure only means no card.
local function takeGoalCard(player: Player): boolean
	local ok, show = pcall(function(): boolean
		local data: any = DataService.get(player)
		if not data then
			return false
		end
		if type(data.rifts) ~= "table" then
			data.rifts = { seen = {}, best = nil, goalCards = 0 }
		end
		if not RiftRules.takeGoalCard(data.rifts, Rifts.GOAL_CARDS) then
			return false
		end
		DataService.changed(player, "rifts")
		return true
	end)
	if not ok then
		warn(`[RiftService] goal card failed for {player.Name}: {show}`)
		return false
	end
	return show == true
end

local function open(player: Player, run: RunView)
	local rift = run.rift
	local tier = if rift then Rifts.byId[rift.id] else nil
	if not rift or not tier then
		active[player] = nil
		return
	end
	rift.openAt = os.clock()
	if player.Parent then
		Net.fire(player, "RiftOpened", run.id, {
			id = tier.id,
			index = tier.index,
			name = tier.name,
			seed = rift.seed,
			duration = rift.duration,
			maxHits = tier.maxHits,
			goal = takeGoalCard(player),
		})
	end
	if not rift.forced then
		noteSeen(player, tier)
		-- R3+ server banner, R6+ global (#509); a failing announcement never closes the rift
		local ok, err = pcall(function()
			AnnounceService.riftOpened(player, tier)
		end)
		if not ok then
			warn(`[RiftService] announce failed for {player.Name}: {err}`)
		end
	end
end

local function step()
	local now = os.clock()
	for player, run in active do
		local ok, err = pcall(function()
			local rift = run.rift
			if not rift then
				active[player] = nil
			elseif rift.openAt == nil then
				if now >= flightStart(run) then
					open(player, run)
				end
			elseif now >= rift.openAt + rift.duration then
				close(player, run, "time")
			end
		end)
		if not ok then
			warn(`[RiftService] step failed for {player.Name}: {err}`)
			-- a rift that opened must still close, or riftOpen stays true for the rest of the run;
			-- close() sets closeAt before it fires RiftClosed, so a failing fire can't undo that
			local closed = pcall(function()
				close(player, run, "ended")
			end)
			local rift = run.rift
			if not closed and rift and rift.openAt and not rift.closeAt then
				rift.closeAt = os.clock()
			end
			active[player] = nil
		end
	end
end

-- At RequestLaunch: roll (or use the forced tier) and store run.rift. A previous run's rift that
-- somehow is still tracked closes with "ended" first.
function RiftService.rollFor(player: Player, run: RunView)
	local prev = active[player]
	if prev then
		close(player, prev, "ended")
	end
	run.rift = nil
	local tier: Rifts.Rift? = nil
	local forced = forcedNext[player]
	local natural = naturalNext[player] == true
	naturalNext[player] = nil
	if forced then
		forcedNext[player] = nil -- used up by this launch
		local t = Rifts.list[forced]
		if t and #t.creatures > 0 then
			tier = t
		end
	else
		local tiers = rollableTiers()
		if #tiers > 0 then
			local _, id = RiftRules.roll(tiers, run.luck, function(): number
				return rng:NextNumber()
			end, Rifts.MIN_ODDS)
			tier = if id then Rifts.byId[id] else nil
		end
	end
	if not tier then
		return
	end
	local seed = rng:NextInteger(1, 2 ^ 31 - 2)
	local duration = RiftRules.duration(tier.duration)
	run.rift = {
		id = tier.id,
		index = tier.index,
		seed = seed,
		forced = forced ~= nil and not natural,
		duration = duration,
		spawns = RiftSpawns.build(seed, tier),
		hazards = RiftHazards.build(seed, tier.index, duration),
		hits = {},
		hitCount = 0,
		maxHits = tier.maxHits,
	}
	active[player] = run
end

-- A reported rift hazard hit (#563). Only for the player's tracked run while its rift is open;
-- an accepted hit is counted once, and the hit that reaches maxHits closes the rift ("ejected").
function RiftService.hit(player: Player, run: RunView, id: number): (RiftHazardRules.Verdict, number)
	local rift = run.rift
	local openAt = if rift then rift.openAt else nil
	if not rift or not openAt or rift.closeAt or active[player] ~= run then
		return "unknown" :: RiftHazardRules.Verdict, 0
	end
	local verdict = RiftHazardRules.canHit(rift.hazards, id, os.clock() - openAt, rift.hits)
	if verdict ~= "ok" then
		return verdict :: RiftHazardRules.Verdict, rift.hitCount
	end
	rift.hits[id] = true
	rift.hitCount += 1
	if RiftRules.ejected(rift.hitCount, rift.maxHits) then
		close(player, run, "ejected")
	end
	return "ok" :: RiftHazardRules.Verdict, rift.hitCount
end

-- From every run-ending path. Safe to call more than once and for runs without a rift.
function RiftService.onRunEnded(player: Player, runId: number)
	local run = active[player]
	if run and run.id == runId then
		close(player, run, "ended")
	end
end

function RiftService.init()
	DebugService.commands.rift = function(player: Player, arg: any): string
		-- "rift 3" forces tier 3 (counts for nothing); "rift 3 natural" (Studio only) makes it open
		-- like a rolled rift: seen/best, the progress event and announcements all run
		local words = if type(arg) == "string" then string.split(arg, " ") else { arg }
		-- "rift tips": the goal card shows again on the next two rifts (#580 playtests)
		if words[1] == "tips" and words[2] == nil then
			local data: any = DataService.get(player)
			if not data or type(data.rifts) ~= "table" then
				return "no profile loaded"
			end
			data.rifts.goalCards = 0
			DataService.changed(player, "rifts")
			return `the rift goal card shows again on your next {Rifts.GOAL_CARDS} rifts`
		end
		local n = if type(words[1]) == "string" then tonumber(words[1]) else words[1]
		local wantNatural = words[2] == "natural"
		if not Guard.int(n, 1, #Rifts.list) or (words[2] ~= nil and not wantNatural) or words[3] ~= nil then
			return `usage: rift <1-{#Rifts.list}> [natural] | rift tips`
		end
		if wantNatural and not RunService:IsStudio() then
			return "rift <n> natural only works in Studio"
		end
		local tier = Rifts.list[n :: number]
		if #tier.creatures == 0 then
			return `{tier.name} has no creatures yet`
		end
		forcedNext[player] = n :: number
		if wantNatural then
			naturalNext[player] = true
		else
			naturalNext[player] = nil
		end
		return if wantNatural
			then `{tier.name} opens on your next launch as if rolled (Studio: counts like a real rift)`
			else `{tier.name} forced on your next launch`
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		active[player] = nil
		forcedNext[player] = nil
		naturalNext[player] = nil
	end)
end

function RiftService.start()
	RunService.Heartbeat:Connect(step)
end

return RiftService
