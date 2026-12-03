--!strict
-- HazardClient: per-run hazard clock on the client (Stage 3 contract #58).
-- begin(run) builds the same schedule as the server (Shared/HazardSchedule, from the run
-- seed) and step(dt) fires HazardEvents.Telegraph / Strike / Ended at the right times.
-- Hazard modules call HazardClient.hit(event) when the drone is hit; the server validates
-- it (ExpeditionService HazardHit) and the confirmed hull goes to FlightController + HUD.
--
-- Pushes (wind etc.) go through FlightController.push(); this module never moves the drone.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Hazards = require(Shared.Config.Hazards)
local HazardSchedule = require(Shared.HazardSchedule)
local Mood = require(Shared.Mood)
local HazardEvents = require(script.Parent.HazardEvents)
local FlightController = require(script.Parent.FlightController)

local HazardClient = {}

type Phase = "pending" | "warned" | "striking" | "done"

local runId: number? = nil
local events: { HazardSchedule.Event } = {}
local phase: { [number]: Phase } = {}
local clock = 0 -- seconds since the launch reply (the server counts from RequestLaunch)
local nextIdx = 1 -- first event that isn't done yet (events are sorted by t0)
local pendingHit: { [number]: boolean } = {}
local pendingPredatorHit: { [number]: boolean } = {}
local maxTelegraph = 0
for _, h in Hazards.list do
	maxTelegraph = math.max(maxTelegraph, h.telegraph)
end

-- run = the launch reply; its chapter must reach the schedule exactly as on the server (#339)
function HazardClient.begin(run: {
	runId: number,
	seed: number,
	chapter: number,
	maxAltitude: number,
	stats: { armor: number },
})
	runId = run.runId
	events = HazardSchedule.forRun(run)
	table.clear(phase)
	table.clear(pendingHit)
	table.clear(pendingPredatorHit)
	clock = 0
	nextIdx = 1
	Mood.reset()
	FlightController.setHull(run.stats.armor, run.stats.armor)
	HazardEvents.HullChanged:Fire(run.stats.armor, run.stats.armor, nil)
end

-- Recall / tow (#357): hazards end now. Running telegraphs and strikes end (their modules fade
-- them out on Ended), nothing new starts, and no more hits are sent (the server refuses them too).
function HazardClient.stopAll()
	for _, e in events do
		local p = phase[e.id]
		if p == "warned" or p == "striking" then
			phase[e.id] = "done"
			HazardEvents.Ended:Fire(e)
		end
	end
	runId = nil
end

function HazardClient.finish()
	runId = nil
	table.clear(events)
	table.clear(phase)
	table.clear(pendingHit)
	table.clear(pendingPredatorHit)
	Mood.reset()
end

-- The run's schedule (read-only for hazard modules).
function HazardClient.events(): { HazardSchedule.Event }
	return events
end

-- Seconds since the launch reply.
function HazardClient.clock(): number
	return clock
end

-- Called once per frame by ExpeditionController with real (not slow-motion) time.
function HazardClient.step(dt: number)
	if not runId then
		return
	end
	clock += dt
	local i = nextIdx
	while i <= #events do
		local e = events[i]
		-- sorted by t0; telegraphs differ per kind, so stop only once even the longest
		-- telegraph can't have started yet
		if e.t0 - maxTelegraph > clock then
			break
		end
		if e.warnAt > clock then
			i += 1
			continue
		end
		local p = phase[e.id] or "pending"
		if p == "pending" then
			phase[e.id] = "warned"
			HazardEvents.Telegraph:Fire(e)
			p = "warned"
		end
		if p == "warned" and clock >= e.t0 then
			phase[e.id] = "striking"
			HazardEvents.Strike:Fire(e)
			p = "striking"
		end
		if p == "striking" and clock > e.t1 then
			phase[e.id] = "done"
			HazardEvents.Ended:Fire(e)
		end
		i += 1
	end
	-- advance past finished events
	while nextIdx <= #events and phase[events[nextIdx].id] == "done" do
		nextIdx += 1
	end
end

-- A hazard module says the drone was hit by `event`. Async: the server validates and
-- answers; one request per event at a time. Returns immediately.
function HazardClient.hit(event: HazardSchedule.Event)
	local id = runId
	if not id or event.damage <= 0 or pendingHit[event.id] then
		return
	end
	pendingHit[event.id] = true
	task.spawn(function()
		local ok, res = pcall(Net.invoke, "HazardHit", id, event.id)
		pendingHit[event.id] = nil
		if runId ~= id or not ok or typeof(res) ~= "table" or not res.ok then
			return
		end
		local hull = tonumber(res.hull) or 0
		local hullMax = tonumber(res.hullMax) or hull
		if hull > FlightController.state.hull then
			return -- a stale reply that arrived out of order: hull never goes up during a run
		end
		FlightController.setHull(hull, hullMax)
		HazardEvents.HullChanged:Fire(hull, hullMax, event)
		-- res.destroyed: hull reached 0. The explosion + capsule flow is #66; until then the
		-- run simply goes on at 0 hull.
	end)
end

-- An Aggressive predator bumped the drone (#64). Async: the server validates and
-- answers; one request per spawn at a time. Returns immediately.
function HazardClient.predatorHit(spawnId: number)
	local id = runId
	if not id or pendingPredatorHit[spawnId] then
		return
	end
	pendingPredatorHit[spawnId] = true
	task.spawn(function()
		local ok, res = pcall(Net.invoke, "PredatorHit", id, spawnId)
		pendingPredatorHit[spawnId] = nil
		if runId ~= id or not ok or typeof(res) ~= "table" or not res.ok then
			return
		end
		local hull = tonumber(res.hull) or 0
		local hullMax = tonumber(res.hullMax) or hull
		if hull > FlightController.state.hull then
			return -- a stale reply that arrived out of order: hull never goes up during a run
		end
		FlightController.setHull(hull, hullMax)
		HazardEvents.HullChanged:Fire(hull, hullMax, nil)
	end)
end

-- A module reports a near miss (purely cosmetic, no server call).
function HazardClient.nearMiss(event: HazardSchedule.Event)
	HazardEvents.NearMiss:Fire(event)
end

-- Studio only test hooks (like DevHooks.FakeCatch), for the lead's playtests and the MCP:
--   DevHooks.Push:Fire(ax, ay, seconds)       -> FlightController.push("dev", ...)
--   DevHooks.HazardState:Invoke()             -> { clock, hull, hullMax, events = n, next = {...} }
--   DevHooks.HazardHit:Invoke(eventId)        -> reports a hit for that event (server validates)
function HazardClient.init()
	if not RunService:IsStudio() then
		return
	end
	local folder = ReplicatedStorage:FindFirstChild("DevHooks")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "DevHooks"
		folder.Parent = ReplicatedStorage
	end
	local push = Instance.new("BindableEvent")
	push.Name = "Push"
	push.Event:Connect(function(ax: number, ay: number, seconds: number?)
		FlightController.push("dev", ax, ay, seconds)
	end)
	push.Parent = folder
	local stateFn = Instance.new("BindableFunction")
	stateFn.Name = "HazardState"
	stateFn.OnInvoke = function()
		local upcoming = {}
		for _, e in events do
			if e.t1 >= clock and #upcoming < 6 then
				table.insert(upcoming, { id = e.id, kind = e.kind, warnAt = e.warnAt, t0 = e.t0, t1 = e.t1 })
			end
		end
		local s = FlightController.state
		return { clock = clock, hull = s.hull, hullMax = s.hullMax, events = #events, next = upcoming }
	end
	stateFn.Parent = folder
	local hitFn = Instance.new("BindableFunction")
	hitFn.Name = "HazardHit"
	hitFn.OnInvoke = function(eventId: number)
		local e = events[eventId]
		if not e or not runId then
			return { ok = false, reason = "no such event or no run" }
		end
		local ok, res = pcall(Net.invoke, "HazardHit", runId, e.id)
		if ok and typeof(res) == "table" and res.ok then
			FlightController.setHull(res.hull, res.hullMax)
			HazardEvents.HullChanged:Fire(res.hull, res.hullMax, e)
		end
		return if ok then res else { ok = false, reason = tostring(res) }
	end
	hitFn.Parent = folder
end

return HazardClient
