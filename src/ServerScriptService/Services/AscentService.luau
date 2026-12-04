--!strict
-- AscentService (Stage 4 #155): server side of the ascent debris dodge.
--  * Publishes the run's id/seed/chapter as player attributes while debris is on for it
--    (Chapter >= Rocket.debris.fromChapter), so AscentDebris (client) needs no other source.
--    The seed is not secret: the client already gets it with the launch reply.
--  * AscentDebrisHit(runId, index) -> { ok, maxAltitude? }: validates the run, the index, once per
--    index, at most Rocket.debris.maxHits per run, and only inside the ascent window
--    [startedAt - run.ascentSeconds, startedAt]; then lowers the run's max altitude by
--    Rocket.debris.altitudePenalty.
-- Studio only: workspace attribute ForceAscentDebris = true turns debris on in every chapter.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Rocket = require(Shared.Config.Rocket)
local ExpeditionService = require(script.Parent.ExpeditionService)

local AscentService = {}

local WINDOW_SLACK = 0.75 -- s of network / frame jitter around the ascent window
local PUBLISH_EVERY = 0.25 -- s between attribute refreshes

-- per player: the hits already accepted for one run
local hits: { [Player]: { runId: number, seen: { [number]: boolean }, count: number } } = {}

local function debrisOn(chapter: number): boolean
	if RunService:IsStudio() and workspace:GetAttribute("ForceAscentDebris") == true then
		return true
	end
	return chapter >= Rocket.debris.fromChapter
end

local function onHit(player: Player, runId: unknown, index: unknown): { ok: boolean, maxAltitude: number? }
	local run = ExpeditionService.runFor(player)
	if not run or runId ~= run.id or not run.graded or not debrisOn(run.chapter) then
		return { ok = false }
	end
	if not Guard.int(index, 1, Rocket.debris.count) then
		return { ok = false }
	end
	local now = os.clock()
	if now < run.startedAt - run.ascentSeconds - WINDOW_SLACK or now > run.startedAt + WINDOW_SLACK then
		return { ok = false }
	end
	local existing = hits[player]
	local h = if existing and existing.runId == run.id then existing else { runId = run.id, seen = {}, count = 0 }
	hits[player] = h
	local i = index :: number
	if h.seen[i] then
		return { ok = true, maxAltitude = run.maxAltitude } -- a retry: same answer, no second penalty
	end
	if h.count >= Rocket.debris.maxHits then
		return { ok = false }
	end
	h.seen[i] = true
	h.count += 1
	local newMax = ExpeditionService.lowerMaxAltitude(player, Rocket.debris.altitudePenalty)
	return { ok = newMax ~= nil, maxAltitude = newMax }
end

local function publish(player: Player)
	local run = ExpeditionService.runFor(player)
	if run and debrisOn(run.chapter) then
		player:SetAttribute("AscentRunId", run.id)
		player:SetAttribute("AscentSeed", run.seed)
		player:SetAttribute("AscentChapter", run.chapter)
	elseif player:GetAttribute("AscentRunId") ~= nil then
		player:SetAttribute("AscentRunId", nil)
		player:SetAttribute("AscentSeed", nil)
		player:SetAttribute("AscentChapter", nil)
	end
end

function AscentService.init()
	Net.on("AscentDebrisHit", onHit)
	Players.PlayerRemoving:Connect(function(p)
		hits[p] = nil
	end)
end

function AscentService.start()
	while true do
		for _, p in Players:GetPlayers() do
			local ok, err = pcall(function(): any
				publish(p)
				return nil
			end)
			if not ok then
				warn(`[AscentService] publish failed for {p.Name}: {err}`)
			end
		end
		task.wait(PUBLISH_EVERY)
	end
end

return AscentService
