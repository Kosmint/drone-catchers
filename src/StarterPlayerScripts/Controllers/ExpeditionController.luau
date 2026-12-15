--!strict
-- ExpeditionController: the client side of a run.
--   base --Launch--> launching --server ok--> flight --Recall/battery--> returning --> results --> base
--   (Recall or an empty battery: the exit dive out of the frame, the launch clouds cover, the
--   world swaps back to the base behind them and they part, #357)
--                                              flight --hull 0--> exploding --> results (#66)
-- Owns the single per-frame flight loop so update order is explicit:
--   drone sim -> beam -> camera -> creatures (render culling uses the camera) -> HUD.
-- Stage 1: no rocket yet (Stage 4); launch = fade into the sky with a drone deploy.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Balance = require(Shared.Config.Balance)
local SpawnGen = require(Shared.SpawnGen)
local Rocket = require(Shared.Config.Rocket)
local Rifts = require(Shared.Config.Rifts)
local Rarities = require(Shared.Config.Rarities)
local RiftRules = require(Shared.RiftRules)
local RiftSpawns = require(Shared.RiftSpawns)
local SecretSpawns = require(Shared.SecretSpawns)

local Controllers = script.Parent
local InputController = require(Controllers.InputController)
local CameraController = require(Controllers.CameraController)
local FlightController = require(Controllers.FlightController)
local CreatureSimClient = require(Controllers.CreatureSimClient)
local AudioController = require(Controllers.AudioController)
local BeamController = require(Controllers.BeamController)
local HUDController = require(Controllers.HUDController)
local SkyController = require(Controllers.SkyController)
local CatchEvents = require(Controllers.CatchEvents)
local TimeScale = require(Controllers.TimeScale)
local ScannerController = require(Controllers.ScannerController)
local HazardClient = require(Controllers.HazardClient)
local HazardEvents = require(Controllers.HazardEvents)
local ExplosionFx = require(Controllers.ExplosionFx)
local LaunchEvents = require(Controllers.LaunchEvents)
local CloudTransition = require(Controllers.CloudTransition)
local AscentDebris = require(Controllers.AscentDebris)
local SilhouetteController = require(Controllers.SilhouetteController)
local SkyEventChip = require(Controllers.SkyEventChip)
local SkyEventFx = require(Controllers.SkyEventFx)
local PlotLocator = require(Controllers.PlotLocator)
local TechUnlockController = require(Controllers.TechUnlockController)
local ModalState = require(Controllers.ModalState)
local RechargeOfferController = require(Controllers.RechargeOfferController)
local RiftClientController = require(Controllers.RiftClientController)
local RiftHazardController = require(Controllers.RiftHazardController)

local player = Players.LocalPlayer
local ORIGIN = Balance.flight.origin
local CYAN = Color3.fromRGB(79, 216, 255)
local PEACH = Color3.fromRGB(255, 179, 138)
local DANGER = Color3.fromRGB(255, 90, 110)

local ExpeditionController = {}

-- base | launching (countdown, minigame, ascent: Stage 4 #150) | flight | rechargeOffer |
-- returning | exploding | closing | results
local phase = "base"
local run: any = nil
local cargoColors: { Color3 } = {}
local loopConn: RBXScriptConnection? = nil
local cooldownUntil = 0
local hudTimer = 0
local lowBatteryWarned = false
local rechargesThisRun = 0
local forcedResults: any = nil
-- rift (#505): RiftOpened can arrive just before this client's deploy; it waits here until then
local pendingRift: { runId: number, info: any, at: number }? = nil
local inRift = false
-- the run's rift for the debrief (display only): tier + client-measured seconds inside
local lastRiftTier: any = nil
local lastRiftStart = 0
local lastRiftSeconds = 0
local lastRiftClosedBy: string? = nil -- RiftClosed reason ("time" | "ended"); nil = closed by the client only
local riftCaught = 0 -- rift creatures caught (server-confirmed) in the current rift: CAUGHT: N (#580)

-- Freeze the character at the base while the drone flies (WASD/Space drive the
-- drone). Works with or without the default PlayerModule (this place has none).
local savedMove: { walk: number, jump: number, jumpPower: number }? = nil
local baseView: { cf: CFrame, fov: number }? = nil -- the base camera at launch (#357)
local function setCharacterControls(enabled: boolean)
	-- Roblox's own walking thumbstick and jump button do nothing while the character is frozen (our
	-- stick steers the drone) and their idle ring sat on the cargo bay (phone test 2026-12-03)
	GuiService.TouchControlsEnabled = enabled
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local hrp = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum then
		return
	end
	if not enabled then
		if not savedMove then
			savedMove = { walk = hum.WalkSpeed, jump = hum.JumpHeight, jumpPower = hum.JumpPower }
		end
		hum.WalkSpeed = 0
		hum.JumpHeight = 0
		hum.JumpPower = 0
		if hrp then
			hrp.Anchored = true
		end
	else
		local s = savedMove
		if s then
			hum.WalkSpeed = s.walk
			hum.JumpHeight = s.jump
			hum.JumpPower = s.jumpPower
		end
		savedMove = nil
		if hrp then
			hrp.Anchored = false
		end
	end
end

-- <your plot>.LaunchPad.RocketDisplay (#151, PlotLocator) stands on the pad at the base; the ascent
-- (#154) flies its own clone, so the display hides during a launch and comes back at the base.
local function setPadDisplay(visible: boolean)
	local base = PlotLocator.root()
	local pad = base and base:FindFirstChild("LaunchPad")
	local display = pad and pad:FindFirstChild("RocketDisplay")
	if not display then
		return
	end
	for _, d in display:GetDescendants() do
		if d:IsA("BasePart") then
			d.LocalTransparencyModifier = if visible then 0 else 1
		end
	end
end

local function phaseIs(p: string): boolean
	return phase == p
end

----------------------------------------------------------------------------
-- per-frame flight loop
----------------------------------------------------------------------------
local function stepFlight(rawDt: number)
	TimeScale.update(rawDt)
	local dt = math.min(rawDt, 1 / 20) * TimeScale.get() -- catch slow motion
	local fs = FlightController.state
	if not phaseIs("exploding") then -- the drone is gone: freeze it under the explosion
		FlightController.update(dt, InputController.move(), rawDt) -- physics on dt, battery on real time
	end
	-- hazards end at Recall (#357): none on the way home, none once it explodes
	if phaseIs("flight") then
		HazardClient.step(rawDt) -- hazard clock runs on real time, like the server's
	end

	local nozzle = FlightController.nozzleWorld()
	local aim = InputController.aimPoint(nozzle)
	BeamController.update(dt, phaseIs("flight") and InputController.beamHeld(), aim, fs, nozzle)

	CameraController.updateFlight(dt, FlightController.cameraTarget())
	-- rift hazards project onto the screen: only after the camera moved, since before that this
	-- frame's CurrentCamera.CFrame can still be the engine's reset default (#580 playtest)
	if inRift and phaseIs("flight") then
		RiftHazardController.update(fs.x, fs.y)
	end
	FlightController.updateSky()
	SkyController.update(dt)
	SilhouetteController.update(dt)
	SkyEventFx.update(dt)
	local camPos = workspace.CurrentCamera.CFrame.Position
	local speed = math.sqrt(fs.vx * fs.vx + fs.vy * fs.vy)
	CreatureSimClient.update(dt, fs.x, fs.y, speed, nozzle, camPos.X - ORIGIN.X, camPos.Y - ORIGIN.Y)

	hudTimer -= rawDt
	if hudTimer <= 0 then
		hudTimer = 1 / 20
		HUDController.updateFlight(fs, os.clock())
		if not lowBatteryWarned and fs.battery / fs.batteryMax < Balance.battery.lowThreshold and not fs.diving then
			lowBatteryWarned = true
			HUDController.toast("Battery low: Recall soon", DANGER, true)
		end
	end

	ScannerController.update(dt, fs, run)
end

local function connectLoop()
	local ok, signal = pcall(function()
		return (RunService :: any).PreRender
	end)
	loopConn = (if ok and signal then signal else RunService.RenderStepped):Connect(stepFlight)
end

----------------------------------------------------------------------------
-- launch / end
----------------------------------------------------------------------------
local function refreshLaunchButton()
	-- also while the results card is up, so the button behind it doesn't keep saying
	-- "LAUNCHING..." (launch() itself only works in "base")
	if not (phaseIs("base") or phaseIs("results")) then
		return
	end
	HUDController.setPickerLocked(false)
	local left = cooldownUntil - os.clock()
	if left > 0 then
		HUDController.setLaunch(false, string.format("REFUELLING  %ds", math.ceil(left)))
	else
		HUDController.setLaunch(true, "LAUNCH")
	end
end

-- Timing mini-game (Stage 4 #150): returns pressAt (seconds after the bar started) or nil.
-- The UI (#153) fires LaunchEvents.MinigamePressed; until it exists, Space / click / tap /
-- gamepad A count as the press here too (the first press wins either way).
local function runMinigame(params: { speed: number, timeout: number }): number?
	local pressAt: number? = nil
	local startedAt = os.clock()
	local conns = {
		LaunchEvents.MinigamePressed:Connect(function(t: unknown)
			if pressAt == nil and typeof(t) == "number" then
				pressAt = t
			end
		end),
		UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
			if gameProcessed then
				return -- typing in chat or tapping a HUD button isn't the launch press
			end
			local k = input.KeyCode
			local t = input.UserInputType
			if
				pressAt == nil
				and (
					k == Enum.KeyCode.Space
					or k == Enum.KeyCode.ButtonA
					or t == Enum.UserInputType.MouseButton1
					or t == Enum.UserInputType.Touch
				)
			then
				pressAt = os.clock() - startedAt
				LaunchEvents.MinigamePressed:Fire(pressAt)
			end
		end),
	}
	LaunchEvents.MinigameStart:Fire({ speed = params.speed, timeout = params.timeout, startedAt = startedAt })
	while pressAt == nil and os.clock() - startedAt < params.timeout do
		task.wait()
	end
	for _, c in conns do
		c:Disconnect()
	end
	return pressAt
end

----------------------------------------------------------------------------
-- rift (#505): the server opens / closes it (RiftOpened / RiftClosed); the client only shows it
----------------------------------------------------------------------------
-- Enter the rift for the current run. `at` = os.clock() when RiftOpened arrived.
local function enterRift(info: any, at: number)
	local tier = if typeof(info) == "table" and typeof(info.id) == "string" then Rifts.byId[info.id] else nil
	local seed = if typeof(info) == "table" then tonumber(info.seed) else nil
	if not tier or not seed or seed ~= seed then
		return
	end
	local duration = RiftRules.duration(tonumber(info.duration) or tier.duration)
	local spawns = RiftSpawns.build(seed, tier) -- the same list the server checks catches against
	local fs = FlightController.state
	inRift = true
	lastRiftTier = tier
	lastRiftStart = at
	lastRiftSeconds = 0
	lastRiftClosedBy = nil
	riftCaught = 0
	CreatureSimClient.beginRift(spawns, HazardClient.clock() - (os.clock() - at), duration, fs.x, fs.y)
	FlightController.setBatteryPaused(true)
	-- the same hazard list the server has; its clock starts when RiftOpened arrived (#578)
	RiftHazardController.begin({
		runId = run.runId,
		seed = seed,
		index = tier.index,
		duration = duration,
		maxHits = tier.maxHits,
		at = at,
		anchorX = fs.x,
		anchorY = fs.y,
	})
	RiftClientController.setCaught(0)
	local rarity = Rarities.byId[tier.rarity]
	RiftClientController.show(
		tier.index,
		tier.name,
		duration - (os.clock() - at),
		if rarity then rarity.color else CYAN,
		if rarity then rarity.color2 else nil,
		RiftHazardController.entranceDone,
		typeof(info) == "table" and info.goal == true -- the goal card, first rifts only (#580)
	)
	SkyEventFx.suppress(true) -- no sky event inside a rift
	SilhouetteController.suppress(true)
	SkyEventChip.suppress(true)
end

local function leaveRift()
	pendingRift = nil
	if not inRift then
		return
	end
	inRift = false
	lastRiftSeconds = math.max(0, os.clock() - lastRiftStart)
	CreatureSimClient.endRift()
	FlightController.setBatteryPaused(false)
	RiftClientController.hide()
	RiftHazardController.finish()
	SkyEventFx.suppress(false)
	SilhouetteController.suppress(false)
	SkyEventChip.suppress(false)
end

-- forward declarations: defined below, needed by the launch error recovery
local finishFlight: () -> ()
local endRun: (reason: string) -> ()

-- Everything after a successful RequestLaunch reply (countdown, minigame, ascent, flight start).
local function flyAfterReply(res: any)
	local myRun = res
	setCharacterControls(false)
	InputController.setMode("none")

	-- Stage 4 launch sequence (#150): countdown -> timing mini-game -> ignition -> ascent.
	-- Placeholder visuals (toasts + a fade) until #152 FX, #153 minigame UI, #154 ascent camera.
	for n = Rocket.countdownSeconds, 1, -1 do
		LaunchEvents.Countdown:Fire(n) -- the big number, steam and rumble are LaunchFx's (#152)
		task.wait(1)
	end
	local params = if typeof(res.minigame) == "table"
		then res.minigame
		else { speed = Rocket.minigame.baseSpeed, timeout = Rocket.minigame.timeout }
	local pressAt = runMinigame(params)
	local reply: any = nil
	for _ = 1, 2 do -- the grade decides the max altitude, so retry once
		local okT, r = pcall(Net.invoke, "ReportLaunchTiming", res.runId, pressAt)
		if okT and typeof(r) == "table" and r.ok then
			reply = r
			break
		end
		task.wait(0.3)
	end
	local grade = if reply then tostring(reply.grade) else "Good"
	if reply then
		res.maxAltitude = tonumber(reply.maxAltitude) or res.maxAltitude
		res.stats.battery = tonumber(reply.battery) or res.stats.battery
	end
	-- LaunchFx (#152) shows the grade with its bonus/penalty, AscentController flies it.
	-- QA (Studio only, visuals only: the server already applied the real grade):
	-- workspace:SetAttribute("ForceLaunchGrade", "Perfect" | "Good" | "Bad")
	local shownGrade = grade
	local forced = if RunService:IsStudio() then workspace:GetAttribute("ForceLaunchGrade") else nil
	if forced == "Perfect" or forced == "Good" or forced == "Bad" then
		shownGrade = forced
	end
	LaunchEvents.MinigameResult:Fire(shownGrade)
	LaunchEvents.Ignition:Fire()
	setPadDisplay(false) -- the ascent (#154) flies its own clone from here on
	-- the server's ascent length (#428: ascent speed boost); display only, the server judges the window
	local reported = tonumber(res.ascentSeconds) or Rocket.ascentSeconds
	local ascentSeconds = if reported == reported
		then math.clamp(reported, Rocket.ascentSeconds / 1.3, Rocket.ascentSeconds)
		else Rocket.ascentSeconds
	LaunchEvents.AscentStart:Fire(nil, ascentSeconds)
	local ascentT0 = os.clock()
	while os.clock() - ascentT0 < ascentSeconds do
		LaunchEvents.AscentProgress:Fire(math.min(1, (os.clock() - ascentT0) / ascentSeconds))
		task.wait()
	end
	LaunchEvents.AscentProgress:Fire(1)
	LaunchEvents.Separation:Fire()
	if run ~= myRun or not phaseIs("launching") or forcedResults then
		-- the server closed the run meanwhile (or it was replaced): back to the base
		CloudTransition.abort()
		phase = "base"
		setPadDisplay(true)
		setCharacterControls(true)
		InputController.setMode("base")
		refreshLaunchButton()
		return
	end
	-- the plan is built with the graded max altitude, lowered by any ascent debris hits (#155);
	-- the server rebuilt its world the same way
	local debrisMax = AscentDebris.settledMaxAltitude()
	if debrisMax then
		res.maxAltitude = math.min(res.maxAltitude, debrisMax)
	end
	-- luck, per-zone sky event inputs (#208, #283) and welcome (#856) from the launch reply: the server built
	-- its plan with the same values
	local plan = SpawnGen.build(
		res.seed,
		res.chapter,
		res.maxAltitude,
		nil,
		tonumber(res.luck),
		res.zoneEvents,
		tonumber(res.countMult),
		res.welcome == true
	)

	-- the screen is covered by clouds now: give the base its own light back before the flight
	-- snapshots it (so the base looks right again after landing)
	CloudTransition.restoreBase()
	FlightController.begin(res)
	HazardClient.begin(res)
	SkyController.begin()
	SilhouetteController.begin(res.seed) -- giant sky silhouettes (#162)
	SkyEventFx.begin() -- Sky Event visuals (#284)
	CreatureSimClient.begin(plan, SecretSpawns.fromReply(res.secret)) -- the server's Secret roll (#602)
	BeamController.begin(res, FlightController.nozzleAttachment())
	-- the world swap happens while CloudTransition covers the screen (end of the ascent); the
	-- ascent camera (#154) carries its framing of the drone into the flight view
	CameraController.blendToFlight(Rocket.blendSeconds, FlightController.cameraTarget())
	HUDController.beginFlight(res)
	HUDController.setMode("flight")
	connectLoop()

	phase = "flight"
	-- every window closed for the launch: drop any reason a broken close left behind, so LAUNCH
	-- and its key can never stay dead after this run
	ModalState.clear()
	InputController.setMode("flight")
	HUDController.toast("Drone deployed", CYAN)
	LaunchEvents.Deployed:Fire()
	local pr = pendingRift
	if pr and pr.runId == myRun.runId then
		pendingRift = nil
		enterRift(pr.info, pr.at)
	end
end

-- Something threw after the launch reply (#396): get back to the base, never stay "launching".
local function recoverFromLaunchError(myRun: any)
	if run == myRun and (phaseIs("flight") or loopConn ~= nil) then
		-- the flight had started: leave through the normal path (EndRun, results card)
		phase = "flight"
		task.spawn(endRun, "recall")
		HUDController.toast("Launch failed, try again", DANGER)
		return
	end
	if phaseIs("launching") then
		-- not flying yet: undo whatever begin() calls got through, close the server run
		pcall(finishFlight)
		pcall(CloudTransition.abort)
		phase = "base"
		local view = baseView
		if view then
			local cam = workspace.CurrentCamera
			cam.CFrame = view.cf
			cam.FieldOfView = view.fov
		end
		HUDController.setMode("base")
		setPadDisplay(true)
		setCharacterControls(true)
		InputController.setMode("base")
		refreshLaunchButton()
		if run == myRun and myRun and myRun.runId ~= nil then
			task.spawn(function()
				pcall(Net.invoke, "EndRun", myRun.runId, "recall", 0)
			end)
		end
		HUDController.toast("Launch failed, try again", DANGER)
	end
end

local function launch(chapterId: number?)
	if not phaseIs("base") or TechUnlockController.isPlaying() then
		return -- not during the Propulsion Tech unlock cinematic (#337) either
	end
	if os.clock() < cooldownUntil then
		HUDController.toast("The rocket is still refuelling", PEACH)
		return
	end
	phase = "launching"
	-- the camera the player had before launch, put back when the exit clouds part (#357)
	local cam = workspace.CurrentCamera
	baseView = { cf = cam.CFrame, fov = cam.FieldOfView }
	HUDController.setLaunch(false, "LAUNCHING...")
	HUDController.setPickerLocked(true)
	local ok, res = pcall(Net.invoke, "RequestLaunch", chapterId or 1)
	if not ok or typeof(res) ~= "table" or not res.ok then
		phase = "base"
		if ok and typeof(res) == "table" and res.reason == "cooldown" then
			cooldownUntil = os.clock() + (tonumber(res.wait) or 5)
		elseif ok and typeof(res) == "table" and res.reason == "loading" then
			HUDController.toast("Loading your save, try again in a moment", PEACH)
		else
			HUDController.toast("Launch failed, try again", DANGER)
		end
		refreshLaunchButton()
		return
	end

	run = res
	forcedResults = nil
	lowBatteryWarned = false
	rechargesThisRun = 0
	cargoColors = {}
	-- the server's cooldown for this launch (aquarium launchCooldown boost, #208)
	local cd = tonumber(res.cooldown)
	cooldownUntil = os.clock()
		+ (
			if cd
					and cd == cd
					and cd >= 0
				then math.min(cd, Balance.launch.cooldownSeconds)
				else Balance.launch.cooldownSeconds
		)
	local err: string = ""
	local okFly = xpcall(flyAfterReply, function(e: any)
		err = debug.traceback(tostring(e), 2)
		return nil
	end, res)
	if not okFly then
		warn("[ExpeditionController] launch failed after the reply:\n" .. tostring(err))
		recoverFromLaunchError(res)
	end
	if phaseIs("launching") then
		phase = "base" -- never stay on LAUNCHING...
		refreshLaunchButton()
	end
end

function finishFlight()
	-- first: an error in a finish() below must never leave the player frozen without touch controls
	setCharacterControls(true)
	RechargeOfferController.hide()
	leaveRift()
	if loopConn then
		loopConn:Disconnect()
	end
	loopConn = nil
	TimeScale.reset()
	BeamController.finish()
	SkyController.finish()
	SilhouetteController.finish()
	SkyEventFx.finish()
	CreatureSimClient.finish()
	HazardClient.finish()
	FlightController.finish()
	CameraController.exitFlight()
end

-- Ask the server for the results (unless it already sent them), back to the base. `covered` =
-- the exit clouds already cover the screen (#357): swap behind them, then part them on the base;
-- otherwise (an explosion) fade to black and back as before.
local function closeRun(reason: string, covered: boolean?)
	-- once per run: an explosion and a landing/tow can race (both yield before closing)
	if phaseIs("closing") or phaseIs("results") or phaseIs("base") then
		return
	end
	phase = "closing" -- not flight/returning: no more hazards, explosions or catches
	local coveredAt = os.clock()
	if not covered then
		HUDController.fade(1, 0.5)
	end

	local results = forcedResults
	if not results then
		local ok, res = pcall(Net.invoke, "EndRun", run.runId, reason, FlightController.state.peak)
		results = if ok and typeof(res) == "table" then res else nil
	end
	if not results then
		-- outcome unknown (the invoke failed): don't claim a capsule result
		results = { cargo = {}, total = 0, fee = 0, towed = reason == "battery" }
	end

	finishFlight()
	-- back to the camera the player had before launch (the character never moved: anchored)
	local view = baseView
	if view then
		local cam = workspace.CurrentCamera
		cam.CFrame = view.cf
		cam.FieldOfView = view.fov
	end
	HUDController.setMode("base")
	phase = "results"
	setPadDisplay(true) -- the rocket is back on the pad behind the results card
	if covered then
		-- stay covered at least holdSeconds (the swap above), then the clouds part on the base
		local left = Balance.reentry.holdSeconds - (os.clock() - coveredAt)
		if left > 0 then
			task.wait(left)
		end
		CloudTransition.exitReveal(Balance.reentry.revealSeconds)
		task.wait(Balance.reentry.revealSeconds) -- the results card comes once the base is in view
	else
		-- an explosion (or the maxSeconds fallback) can land while the exit clouds were already
		-- coming in: part them behind the black, or they would stay on the base until the next launch
		if CloudTransition.isActive() then
			CloudTransition.exitReveal(0.3)
		end
		HUDController.fade(0, 0.5)
	end
	local riftTier = lastRiftTier
	lastRiftTier = nil -- one debrief per rift
	if not results.exploded then
		AudioController.play("DebriefShow") -- the explosion debrief already had the Explosion sound
	end
	HUDController.showResults(results, function()
		phase = "base"
		InputController.setMode("base")
		refreshLaunchButton()
	end, if riftTier then { tier = riftTier, seconds = lastRiftSeconds, closedBy = lastRiftClosedBy } else nil)
end

function endRun(reason: string)
	if not (phaseIs("flight") or phaseIs("rechargeOffer")) then
		return
	end
	RechargeOfferController.hide()
	phase = "returning"
	-- Recall or an empty battery (#357): the drone dives out of the frame while the camera holds,
	-- the launch clouds cover the screen, the world swaps back behind them and they part on the base.
	-- Hazards end now (the server refuses hits after Recall too); controls are off.
	local myRun = run
	local RE = Balance.reentry
	InputController.setMode("none")
	HazardClient.stopAll()
	if reason == "battery" then
		HUDController.toast("Battery empty: Emergency Tow", DANGER, true)
	else
		task.spawn(function()
			-- the server stops the battery clock here; retry once if the call failed
			for _ = 1, 2 do
				local ok, res = pcall(Net.invoke, "StartReturn", myRun.runId)
				if (ok and typeof(res) == "table" and res.ok) or run ~= myRun then
					return
				end
				task.wait(0.5)
			end
		end)
	end
	FlightController.startExit(CameraController.flightFocus())
	AudioController.play("Recall")
	local started = os.clock()
	local function still(): boolean
		return phaseIs("returning") and run == myRun
	end
	while still() and os.clock() - started < RE.diveSeconds do
		task.wait()
	end
	if not still() then
		return -- the run was replaced or closed meanwhile
	end
	CloudTransition.exitCover(RE.coverSeconds)
	while still() and not CloudTransition.isCovered() and os.clock() - started < RE.maxSeconds do
		task.wait()
	end
	if not still() then
		return
	end
	closeRun(reason, CloudTransition.isCovered())
end

-- Empty battery (#650): offer Instant Recharge next to the free Emergency Tow once per flight
-- when visible; otherwise start the tow immediately.
local function onBatteryEmpty()
	if not phaseIs("flight") then
		return
	end
	if not RechargeOfferController.canOffer(rechargesThisRun) then
		endRun("battery")
		return
	end
	local myRun = run
	phase = "rechargeOffer"
	InputController.setMode("none")
	local fs = FlightController.state
	fs.locked = true
	fs.beaming = false
	RechargeOfferController.show(function()
		if run == myRun and phaseIs("rechargeOffer") then
			task.spawn(endRun, "battery")
		end
	end)
end

-- Hull 0 (server-confirmed through HazardEvents.HullChanged): controls off, the drone pops
-- and the emergency capsule streaks home; the server decides what the capsule saved.
local function explode()
	if not (phaseIs("flight") or phaseIs("rechargeOffer") or phaseIs("returning")) then
		return
	end
	RechargeOfferController.hide()
	phase = "exploding" -- not "flight": the beam switches off, Recall/battery are ignored
	InputController.setMode("none")
	local fs = FlightController.state
	fs.locked = true
	fs.vx, fs.vy = 0, 0
	local nozzle = FlightController.nozzleAttachment()
	local model = nozzle and nozzle:FindFirstAncestorOfClass("Model")
	HUDController.toast("Hull broken: emergency capsule!", DANGER, true)
	task.wait(ExplosionFx.play(FlightController.dronePosition(), model))
	closeRun("exploded") -- no-op if the run already closed meanwhile
end

----------------------------------------------------------------------------
-- feedback
----------------------------------------------------------------------------
-- A caught creature reached the drone: fill the cargo slot and bounce the drone.
-- The toast, shake and celebration are CelebrationController's (CatchEvents.Landed).
local function onLanded(info: CatchEvents.CatchInfo)
	if info.isTest or not run or not (phaseIs("flight") or phaseIs("rechargeOffer") or phaseIs("returning")) then
		return
	end
	table.insert(cargoColors, info.rarity.color)
	HUDController.setCargo(cargoColors, run.stats.cargo)
	FlightController.bounce()

	if cargoColors[run.stats.cargo] then
		HUDController.toast(
			if InputController.hasTouchControls() then "Cargo full: tap RECALL" else "Cargo full: press R to Recall",
			PEACH
		)
	end
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
-- true only at the base (not launching, flying, closing or on the results card): the launch
-- console (#156) uses it to show its prompt
function ExpeditionController.isAtBase(): boolean
	return phase == "base"
end

function ExpeditionController.init()
	InputController.action("Launch").Pressed:Connect(function()
		if ModalState.isCovered() then
			return -- LAUNCH is hidden under an open window: its key must not launch from behind it
		end
		task.spawn(launch, HUDController.launchChapter()) -- the HUD chapter picker (#337)
	end)
	-- the launch console (#156) picks the chapter
	LaunchEvents.ChapterChosen:Connect(function(chapterId: unknown)
		if typeof(chapterId) == "number" then
			task.spawn(launch, chapterId)
		end
	end)
	InputController.action("Recall").Pressed:Connect(function()
		task.spawn(endRun, "recall")
	end)
	FlightController.BatteryEmpty:Connect(function()
		task.spawn(onBatteryEmpty)
	end)
	FlightController.ZoneChanged:Connect(function(zone, first)
		if first then
			HUDController.setZoneName(zone.name)
		else
			HUDController.zoneBanner(zone.name)
		end
	end)
	FlightController.CeilingHit:Connect(function()
		HUDController.toast("Rocket limit reached: upgrade the Engine to fly higher", PEACH)
	end)
	CatchEvents.Landed:Connect(onLanded)
	-- CAUGHT: N in a rift (#580): server-confirmed catches of this rift's own creatures
	CatchEvents.Caught:Connect(function(info: CatchEvents.CatchInfo, live: any)
		if not inRift or info.isTest then
			return
		end
		local spawn = if typeof(live) == "table" then live.spawn else nil
		if typeof(spawn) ~= "table" or not RiftSpawns.isRiftId(spawn.id) then
			return
		end
		riftCaught += 1
		RiftClientController.setCaught(riftCaught)
		RiftHazardController.setCaught(riftCaught)
	end)
	BeamController.CargoFull:Connect(function()
		HUDController.toast(
			if InputController.hasTouchControls() then "Cargo full: tap RECALL" else "Cargo full: press R to Recall",
			PEACH
		)
	end)
	BeamController.Struggle:Connect(function()
		CameraController.shake(0.08)
	end)
	HazardEvents.HullChanged:Connect(function(hull: number)
		if hull <= 0 and (phaseIs("flight") or phaseIs("rechargeOffer") or phaseIs("returning")) then
			task.spawn(explode)
		end
	end)
	-- Instant Recharge (#650): server grants a full battery bar; refill and continue the flight.
	Net.on("BatteryRecharged", function(payload: unknown)
		if typeof(payload) ~= "table" or not run then
			return
		end
		if not (phaseIs("flight") or phaseIs("rechargeOffer")) then
			return
		end
		local p = payload :: { runId: unknown, battery: unknown }
		if p.runId ~= run.runId then
			return
		end
		local battery = p.battery
		if typeof(battery) ~= "number" or battery ~= battery or battery <= 0 or battery == math.huge then
			return
		end
		rechargesThisRun += 1
		local fs = FlightController.state
		fs.batteryMax = math.max(fs.batteryMax, battery)
		fs.battery = math.min(fs.batteryMax, battery)
		fs.batteryFired = false
		lowBatteryWarned = false
		if phaseIs("rechargeOffer") then
			RechargeOfferController.hide()
			phase = "flight"
			fs.locked = false
			InputController.setMode("flight")
		end
		HUDController.updateFlight(fs, os.clock())
		HUDController.toast("Battery recharged!", CYAN, true)
	end)
	Net.on("RiftOpened", function(runId: unknown, info: unknown)
		if not run or runId ~= run.runId or inRift then
			return
		end
		if phaseIs("flight") then
			enterRift(info, os.clock())
		elseif phaseIs("launching") then
			pendingRift = { runId = runId :: number, info = info, at = os.clock() }
		end
	end)
	Net.on("RiftClosed", function(runId: unknown, reason: unknown)
		if run and runId == run.runId then
			if inRift and typeof(reason) == "string" then
				lastRiftClosedBy = reason -- the debrief says "the rift closed" or "you left" from this
				if reason == "ejected" then
					RiftHazardController.eject()
				end
			end
			leaveRift()
		end
	end)
	Net.on("RunEnded", function(results)
		forcedResults = results
		-- the server closed the run (timeout); at hull 0 it is an explosion
		local exploded = typeof(results) == "table" and results.exploded == true
		if exploded then
			task.spawn(explode)
		else
			task.spawn(endRun, "battery")
		end
	end)
end

function ExpeditionController.start()
	while true do
		task.wait(0.25)
		refreshLaunchButton()
	end
end

return ExpeditionController
