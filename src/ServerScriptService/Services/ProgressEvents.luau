--!strict
-- ProgressEvents (Stage 10 contract #463): the server-only hub that tells achievements, missions,
-- quests and the tutorial that a player did something. Services never read each other: the
-- existing services fire here AFTER an action succeeded on the server, the Stage 10 services
-- listen. No remote ever fires this (progress only comes from server-validated actions).
--
--   ProgressEvents.fire(player, stat, amount, info?)
--     amount: a whole number > 0 (anything else is ignored); unknown stats are ignored
--   ProgressEvents.connect(fn) -> connection; fn(player, stat, amount, info) runs in its own thread
--
-- Stats and their info (filters in Config/Achievements, Quests and Missions match info keys):
--   catch          ExpeditionService, per validated catch: creatureId, rarity, modifiers (list),
--                  modifier (first modifier or nil), modified (boolean), zone, chapter, skyEvent?
--   launch         ExpeditionService, once the launch is graded: perfect (boolean), chapter
--   recall         ExpeditionService, end of a run that reached the deploy: hullLeft, hazardsHit,
--                  reason, exploded
--   hazardSurvived ExpeditionService, end of such a run with 0 hits, no explosion, not left, while
--                  a sky event was on in a zone the drone reached (RunBounds.eventFlownThrough):
--                  skyEvent
--   sell           EconomyService, Market sale (not auto-sell): count, highDemand, demandCount, coins
--   coinsEarned    DataService.addCoins (amount > 0): coins
--   place          CreatureService, aquarium: creatureId
--   upgrade        UpgradeService, per buy (amount = levels bought): kind ("drone.speed"), level
--   tech           TechService: techId
--   evolve / fuse  EvolutionService / FusionService claim: rarity
--   expansion      ExpansionService: id
--   rift           RiftService, when a rolled rift opens (not a QA-forced one): riftId, index
-- Farmable stats: `place` repeats freely (place / remove / place) and `recall` comes with every
-- run, so build no cumulative or big-reward tracks on them (at most a small daily / weekly
-- mission). `hazardSurvived` goals stay 1-3 with modest rewards.
-- This module must not require DataService (DataService requires it).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signal = require(ReplicatedStorage.Shared.Util.Signal)

local ProgressEvents = {}

ProgressEvents.stats = {
	catch = true,
	launch = true,
	recall = true,
	hazardSurvived = true,
	sell = true,
	coinsEarned = true,
	place = true,
	upgrade = true,
	tech = true,
	evolve = true,
	fuse = true,
	expansion = true,
	rift = true,
} :: { [string]: boolean }

local signal = Signal.new()

function ProgressEvents.fire(player: Player, stat: string, amount: number, info: { [string]: any }?)
	if type(stat) ~= "string" or not ProgressEvents.stats[stat] then
		return
	end
	if type(amount) ~= "number" or amount ~= amount or amount <= 0 or amount == math.huge then
		return
	end
	if math.floor(amount) ~= amount then
		return
	end
	signal:Fire(player, stat, amount, info or {})
end

function ProgressEvents.connect(fn: (Player, string, number, { [string]: any }) -> ()): Signal.Connection
	return signal:Connect(fn)
end

return ProgressEvents
