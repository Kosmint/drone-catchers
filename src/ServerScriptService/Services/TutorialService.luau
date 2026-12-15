--!strict
-- TutorialService (Stage 10 #473): the first-run tutorial (plan/00_GAME_DESIGN.md §14).
-- data.tutorial = { step, done, skipped, started }; step = how many of Config/Tutorial.steps are
-- done. Rules: Shared/TutorialRules (the current step's event moves it on, and steps that are
-- already true are skipped, #862).
--
--   * A new player (tutorial not started, not done, stats.totalRuns == 0) gets started = true on
--     the first load. Old profiles were already marked done by ProgressDataRules.normalize.
--   * Server steps move on from ProgressEvents (launch, catch x3, recall, sell, place, a drone
--     upgrade). Catch3 counts in memory (the profile has no counter): a rejoin mid-step restarts
--     the count, which is fine for a 3-catch step.
--   * Done early (#862): a sale counts for the session, a placed creature and a drone upgrade are
--     read from the profile. Checked after every step change and on load, so a player who was stuck
--     on a step they had already done moves on when they join.
--   * The last step sets done = true and sends a Notify.
--
-- Remotes (Net.luau; every reply is { ok, reason? }):
--   TutorialReport(stepId: string) — only for a client step (WalkToConsole) that is the current
--     step. Reasons: "bad", "no_data", "inactive" (not running), "wrong_step".
--   SkipTutorial() — done = true, skipped = true. Reasons: "no_data", "inactive".
-- Nothing here pays anything: the tutorial has no reward, so a cheated step gains nothing.
-- QA (Studio / owner, via DebugCommand): `tutorial reset` starts it again from step 0,
-- `tutorial next` finishes the current step.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Tutorial = require(Shared.Config.Tutorial)
local TutorialRules = require(Shared.TutorialRules)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local ProgressEvents = require(script.Parent.ProgressEvents)

local TutorialService = {}

local stepIds: { string } = {}
for _, s in Tutorial.steps do
	table.insert(stepIds, s.id)
end

local caught: { [Player]: number } = {} -- Catch3 progress, in memory only
local sold: { [Player]: boolean } = {} -- sold a creature this session (the profile has no record)

type Reply = { ok: boolean, reason: string? }

local function tutorialOf(player: Player): any?
	local data: any = DataService.get(player)
	local t = if data then data.tutorial else nil
	return if type(t) == "table" then t else nil
end

local function running(t: any): boolean
	return t.started == true and t.done ~= true and t.skipped ~= true
end

-- skip the steps this player has already done; `home` = no flight is running
local function settle(player: Player, t: any, home: boolean)
	local facts = TutorialRules.factsOf(DataService.get(player))
	facts.sold = sold[player]
	facts.home = home
	t.step = TutorialRules.settle(stepIds, t.step, facts)
end

local function finishIfLast(player: Player, t: any)
	if t.step >= #stepIds then
		t.step = #stepIds
		t.done = true
		caught[player] = nil
		Net.fire(player, "Notify", "Tutorial complete! The sky is yours.")
	end
end

local function onLoaded(player: Player, _data: any)
	local data: any = DataService.get(player)
	if not data or type(data.tutorial) ~= "table" then
		return
	end
	local t = data.tutorial
	local runs = if type(data.stats) == "table" and type(data.stats.totalRuns) == "number"
		then data.stats.totalRuns
		else 0
	if not t.started and not t.done and runs == 0 then
		t.started = true
		DataService.changed(player, "tutorial")
	end
	caught[player] = nil
	sold[player] = nil
	if running(t) then
		local before = t.step
		settle(player, t, true)
		if t.step ~= before then
			finishIfLast(player, t)
			DataService.changed(player, "tutorial")
		end
	end
end

local function onProgress(player: Player, stat: string, amount: number, info: { [string]: any })
	if player.Parent == nil then
		return
	end
	local t = tutorialOf(player)
	if not t or not running(t) then
		return
	end
	if stat == "sell" then
		sold[player] = true
	end
	local before = t.step
	-- one call per unit, so a "catch 2" event counts two catches (capped: Catch3 needs 3)
	local n = math.clamp(if amount == amount then math.floor(amount) else 1, 1, 3)
	for _ = 1, n do
		local step, now = TutorialRules.nextStep(stepIds, t.step, stat, info, caught[player])
		caught[player] = now
		if step == t.step then
			break
		end
		t.step = step
	end
	if t.step ~= before then
		settle(player, t, false)
		finishIfLast(player, t)
		DataService.changed(player, "tutorial")
	end
end

function TutorialService.report(player: Player, stepId: unknown): Reply
	if not Guard.string(stepId, 32) then
		return { ok = false, reason = "bad" }
	end
	local t = tutorialOf(player)
	if not t then
		return { ok = false, reason = "no_data" }
	end
	if not running(t) then
		return { ok = false, reason = "inactive" }
	end
	local current = stepIds[t.step + 1]
	if current ~= stepId or not TutorialRules.isClientStep(current) then
		return { ok = false, reason = "wrong_step" }
	end
	t.step += 1
	finishIfLast(player, t)
	DataService.changed(player, "tutorial")
	return { ok = true }
end

function TutorialService.skip(player: Player): Reply
	local t = tutorialOf(player)
	if not t then
		return { ok = false, reason = "no_data" }
	end
	if not running(t) then
		return { ok = false, reason = "inactive" }
	end
	t.done = true
	t.skipped = true
	caught[player] = nil
	sold[player] = nil
	DataService.changed(player, "tutorial")
	return { ok = true }
end

local function debugTutorial(player: Player, arg: any): string
	local t = tutorialOf(player)
	if not t then
		return "no data"
	end
	if arg == "reset" then
		t.step, t.done, t.skipped, t.started = 0, false, false, true
		caught[player] = nil
		sold[player] = nil
	elseif arg == "next" then
		if not running(t) then
			return "the tutorial is not running (tutorial reset first)"
		end
		t.step += 1
		caught[player] = nil
		finishIfLast(player, t)
	else
		return "usage: tutorial <reset|next>"
	end
	DataService.changed(player, "tutorial")
	local id = stepIds[t.step + 1] or "done"
	return `tutorial step {t.step}/{#stepIds} ({id}), done {t.done}`
end

function TutorialService.init()
	Net.on("TutorialReport", TutorialService.report)
	Net.on("SkipTutorial", TutorialService.skip)
	ProgressEvents.connect(onProgress)
	DataService.Loaded:Connect(onLoaded)
	DebugService.commands.tutorial = debugTutorial
	Players.PlayerRemoving:Connect(function(player: Player)
		caught[player] = nil
		sold[player] = nil
		task.delay(30, function()
			caught[player] = nil
			sold[player] = nil
		end)
	end)
end

return TutorialService
