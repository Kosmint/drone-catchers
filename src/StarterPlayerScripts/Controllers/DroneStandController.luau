--!strict
-- DroneStandController (Stage 5, #196; #805 shared kit): places the player's drone on their own
-- Hangar Stand (PlotLocator, streaming-safe) with a slow hover bob + turn, and attaches runtime
-- low-poly upgrade visuals via DroneUpgradeKit (matching the flight drone).
-- Rebuilds without flicker on BaseEvents.UpgradeBought("drone", ...) and DataController.Changed("drone"),
-- emitting a small sparkle when any visual tier goes up. Pauses its single Heartbeat loop during flight.

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Drone = require(ReplicatedStorage.Shared.Config.Drone)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local DroneUpgradeKit = require(Controllers.DroneUpgradeKit)
local FlightController = require(Controllers.FlightController)
local PlotLocator = require(Controllers.PlotLocator)

local DroneStandController = {}

local DRONE_NAME = "StandDrone"
local HOVER_HEIGHT = 2.0 -- studs above the top of the Hangar Stand
local MIN_CLEARANCE = 0.85 -- minimum air gap under the drone feet for underside add-ons + bob
local BOB_AMPLITUDE = 0.18
local BOB_SPEED = 1.8 -- rad/s
local TURN_SPEED = 0.45 -- rad/s
local SWAY_SPEED = 1.15 -- rad/s
local SWAY_ANGLE = math.rad(2.5)
local TWO_PI = math.pi * 2

local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local SPARK_LIFETIME = 1.05
local FLASH_SECONDS = 0.28

local ACCENT_CYAN = Color3.fromRGB(57, 213, 255)
local SPARK_GOLD = Color3.fromRGB(255, 224, 120)

local activeDrone: Model? = nil
local activeKit: DroneUpgradeKit.KitHandle? = nil
local activeHangar: Instance? = nil
local activeStand: Instance? = nil
local activeStandTop = Vector3.zero
local activeHoverY = HOVER_HEIGHT

local shownTiers: DroneUpgradeKit.TierState? = nil
local shownDroneTier: string = ""
local levelOverrides: { [string]: number } = {}
local hasSyncedData = false
local pendingRebuild = false
local started = false
local paused = false
local hoverClock = 0

----------------------------------------------------------------------------
-- Level & stand helpers
----------------------------------------------------------------------------
local function readDroneLevels(): DroneUpgradeKit.DroneLevels
	local data = DataController.get()
	local drone = if data and typeof(data.drone) == "table" then (data.drone :: { [string]: unknown }) else nil
	return DroneUpgradeKit.readLevels(drone, levelOverrides)
end

local function findHangarAndStand(): (Instance?, Instance?)
	local root = PlotLocator.root()
	if not root then
		return nil, nil
	end
	local hangar = root:FindFirstChild("Hangar")
	if not hangar then
		return nil, nil
	end
	local stand = hangar:FindFirstChild("Stand") or hangar:FindFirstChild("Stand", true)
	if not stand then
		return nil, nil
	end
	if not (stand:IsA("BasePart") or stand:IsA("Model")) then
		return nil, nil
	end
	return hangar, stand
end

local function worldHalfExtent(cf: CFrame, sz: Vector3): Vector3
	local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
	local ex = (math.abs(r.X) * sz.X + math.abs(u.X) * sz.Y + math.abs(l.X) * sz.Z) * 0.5
	local ey = (math.abs(r.Y) * sz.X + math.abs(u.Y) * sz.Y + math.abs(l.Y) * sz.Z) * 0.5
	local ez = (math.abs(r.Z) * sz.X + math.abs(u.Z) * sz.Y + math.abs(l.Z) * sz.Z) * 0.5
	return Vector3.new(ex, ey, ez)
end

-- Exact world-space top center of a BasePart (handles rotated cylinders) or Model.
local function standTopPosition(stand: Instance): Vector3?
	local cf: CFrame
	local size: Vector3
	if stand:IsA("BasePart") then
		cf = stand.CFrame
		size = stand.Size
	elseif stand:IsA("Model") then
		local hasPart = false
		for _, d in stand:GetDescendants() do
			if d:IsA("BasePart") then
				hasPart = true
				break
			end
		end
		if not hasPart then
			return nil
		end
		cf, size = stand:GetBoundingBox()
	else
		return nil
	end
	local half = worldHalfExtent(cf, size)
	return Vector3.new(cf.Position.X, cf.Position.Y + half.Y, cf.Position.Z)
end

local function currentTech(): string?
	local data = DataController.get()
	local tech = data and data.rocket and data.rocket.tech
	return if typeof(tech) == "string" then tech else nil
end

local function droneTemplate(): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local drones = assets and assets:FindFirstChild("Drones")
	return Drone.resolveModel(drones, Drone.tierFor(currentTech()))
end

local function prepareClone(clone: Model)
	for _, d in clone:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("ParticleEmitter") then
			d:Destroy()
		elseif d:IsA("Light") then
			d.Enabled = false
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
end

-- Lowest Y of the model in CFrame.identity pivot space so feet always clear the stand.
local function computeHoverY(clone: Model): number
	local cf, size = clone:GetBoundingBox()
	local half = worldHalfExtent(cf, size)
	local minY = cf.Position.Y - half.Y
	return math.max(HOVER_HEIGHT, -minY + MIN_CLEARANCE)
end

----------------------------------------------------------------------------
-- Hover pose & tier-up sparkle FX
----------------------------------------------------------------------------
local function computeHoverCFrame(standTop: Vector3, hoverY: number, t: number): CFrame
	local bobY = math.sin(t * BOB_SPEED) * BOB_AMPLITUDE
	local yaw = (t * TURN_SPEED) % TWO_PI
	local swayX = math.sin(t * SWAY_SPEED) * SWAY_ANGLE
	local swayZ = math.cos(t * SWAY_SPEED * 0.8) * SWAY_ANGLE * 0.7
	local worldCenter = Vector3.new(standTop.X, standTop.Y + hoverY + bobY, standTop.Z)
	return CFrame.new(worldCenter) * CFrame.Angles(swayX, yaw, swayZ)
end

local function playTierUpSparkle(worldPos: Vector3)
	local holder = Instance.new("Part")
	holder.Name = "DroneStandSparkle"
	holder.Transparency = 1
	holder.Size = Vector3.new(0.2, 0.2, 0.2)
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CastShadow = false
	holder.CFrame = CFrame.new(worldPos)
	holder.Parent = workspace

	local light = Instance.new("PointLight")
	light.Color = ACCENT_CYAN
	light.Range = 8
	light.Brightness = 1.8
	light.Shadows = false
	light.Parent = holder
	local flashInfo = TweenInfo.new(FLASH_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(light, flashInfo, { Brightness = 0 }):Play()

	local kp = NumberSequenceKeypoint.new
	local sparks = Instance.new("ParticleEmitter")
	sparks.Texture = SPARK_TEX
	sparks.Color = ColorSequence.new(ACCENT_CYAN, SPARK_GOLD)
	sparks.LightEmission = 1
	sparks.LightInfluence = 0
	sparks.Lifetime = NumberRange.new(0.35, 0.65)
	sparks.Speed = NumberRange.new(3, 7)
	sparks.SpreadAngle = Vector2.new(180, 180)
	sparks.Acceleration = Vector3.new(0, 2.5, 0)
	sparks.Drag = 3.5
	sparks.Size = NumberSequence.new({ kp(0, 0.45), kp(0.4, 0.55), kp(1, 0) })
	sparks.Transparency = NumberSequence.new({ kp(0, 0.05), kp(1, 1) })
	sparks.Rate = 0
	sparks.Enabled = false
	sparks.Parent = holder
	sparks:Emit(14)

	Debris:AddItem(holder, SPARK_LIFETIME)
end

----------------------------------------------------------------------------
-- Rebuild (no flicker: build new model first, then remove old)
----------------------------------------------------------------------------
local function clearActive()
	if activeDrone and activeDrone.Parent then
		activeDrone:Destroy()
	end
	activeDrone = nil
	activeKit = nil
	activeHangar = nil
	activeStand = nil
end

local function rebuild(allowFx: boolean)
	local hangar, stand = findHangarAndStand()
	if not hangar or not stand then
		if activeHangar ~= hangar then
			clearActive()
		end
		return
	end

	local standTop = standTopPosition(stand)
	if not standTop then
		return
	end

	local dataReady = DataController.get() ~= nil
	local levels = readDroneLevels()
	local nextTiers = DroneUpgradeKit.computeTiers(levels)

	local oldDrones: { Instance } = {}
	local hasExtra = false
	for _, child in hangar:GetChildren() do
		if child.Name == DRONE_NAME then
			table.insert(oldDrones, child)
			if child ~= activeDrone then
				hasExtra = true
			end
		end
	end

	local hasCurrent = activeDrone ~= nil
		and activeDrone.Parent == hangar
		and activeHangar == hangar
		and activeStand == stand
		and not hasExtra

	if
		hasCurrent
		and DroneUpgradeKit.tiersEqual(shownTiers, nextTiers)
		and shownDroneTier == Drone.tierFor(currentTech()).id
	then
		activeStandTop = standTop
		if dataReady then
			hasSyncedData = true
		end
		return
	end

	local tpl = droneTemplate()
	if not tpl then
		return
	end

	local prevDrone = activeDrone
	local prevTiers = shownTiers
	local wasSynced = hasSyncedData

	local clone = tpl:Clone()
	clone.Name = DRONE_NAME
	prepareClone(clone)
	clone:PivotTo(CFrame.identity)
	if not clone.PrimaryPart then
		clone.WorldPivot = CFrame.identity
	end

	local kit = DroneUpgradeKit.attach(clone, nextTiers, { anchored = true })
	local hoverY = computeHoverY(clone)

	local targetCF = computeHoverCFrame(standTop, hoverY, hoverClock)
	clone:PivotTo(targetCF)
	clone.Parent = hangar

	-- Destroy previous stand drones only after the new one is parented (zero flicker).
	for _, old in oldDrones do
		old:Destroy()
	end
	if prevDrone and prevDrone.Parent and prevDrone ~= clone then
		prevDrone:Destroy()
	end

	activeDrone = clone
	activeKit = kit
	activeHangar = hangar
	activeStand = stand
	activeStandTop = standTop
	activeHoverY = hoverY
	shownTiers = nextTiers
	shownDroneTier = Drone.tierFor(currentTech()).id

	if dataReady then
		hasSyncedData = true
	end

	if
		allowFx
		and wasSynced
		and DroneUpgradeKit.anyTierUp(prevTiers, nextTiers)
		and not FlightController.state.active
	then
		local fxPos = Vector3.new(standTop.X, standTop.Y + hoverY, standTop.Z)
		playTierUpSparkle(fxPos)
	end
end

local function scheduleRebuild()
	if pendingRebuild then
		return
	end
	pendingRebuild = true
	task.defer(function()
		pendingRebuild = false
		rebuild(false)
	end)
end

local function isHangarRelevant(inst: Instance): boolean
	local root = PlotLocator.root()
	if not root then
		return false
	end
	if inst.Name == "Hangar" then
		return inst.Parent == root
	end
	local hangar = root:FindFirstChild("Hangar")
	if not hangar then
		return false
	end
	if inst.Name == "Stand" then
		return inst:IsDescendantOf(hangar)
	end
	if inst.Name == DRONE_NAME and inst ~= activeDrone then
		return inst.Parent == hangar
	end
	if inst:IsA("BasePart") then
		local stand = hangar:FindFirstChild("Stand") or hangar:FindFirstChild("Stand", true)
		if stand and stand:IsA("Model") and inst:IsDescendantOf(stand) then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------
-- Single Heartbeat loop (base only; pauses while flying)
----------------------------------------------------------------------------
local function step(rawDt: number)
	if FlightController.state.active then
		if not paused then
			paused = true
			if activeKit then
				activeKit.setScannerLit(false)
			end
		end
		return
	end

	if paused then
		paused = false
	end

	local drone = activeDrone
	local stand = activeStand
	if not drone or not stand then
		return
	end
	if not drone:IsDescendantOf(workspace) or not stand:IsDescendantOf(workspace) then
		clearActive()
		scheduleRebuild()
		return
	end

	local dt = math.min(rawDt, 0.1)
	hoverClock += dt

	drone:PivotTo(computeHoverCFrame(activeStandTop, activeHoverY, hoverClock))

	if activeKit then
		activeKit.updateBlink(hoverClock)
	end
end

----------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------
function DroneStandController.start()
	if started then
		return
	end
	started = true

	DataController.Loaded:Connect(function()
		table.clear(levelOverrides)
		rebuild(false)
	end)
	DataController.Changed:Connect(function(key: unknown)
		if key == "rocket" and Drone.tierFor(currentTech()).id ~= shownDroneTier then
			rebuild(true)
		elseif key == "drone" then
			table.clear(levelOverrides)
			rebuild(true)
		end
	end)
	BaseEvents.UpgradeBought:Connect(function(category: unknown, id: unknown, newLevel: unknown)
		if category ~= "drone" then
			return
		end
		if typeof(id) == "string" and typeof(newLevel) == "number" then
			local data = DataController.get()
			local cur = if data and typeof(data.drone) == "table" then data.drone[id] else nil
			if typeof(cur) ~= "number" or cur < newLevel then
				levelOverrides[id] = newLevel
			end
		end
		rebuild(true)
	end)
	workspace.DescendantAdded:Connect(function(inst: Instance)
		if isHangarRelevant(inst) then
			scheduleRebuild()
		end
	end)
	PlotLocator.Changed:Connect(scheduleRebuild)
	RunService.Heartbeat:Connect(step)

	rebuild(false)
end

return DroneStandController
