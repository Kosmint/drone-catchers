--!strict
-- PadRocketController (Stage 4 #172): keeps the rocket standing on your own plot's LaunchPad
-- (PlotLocator; other plots keep the template display) matched to the player's engine level (tier model + visible Stage1..N folders).
-- Plays a subtle upgrade puff + 0.3 s scale-free flash when the tier or stage goes up at the base.

local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Rocket = require(ReplicatedStorage.Shared.Config.Rocket)

local Controllers = script.Parent
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local PlotLocator = require(Controllers.PlotLocator)

local PadRocketController = {}

local DISPLAY_NAME = "RocketDisplay"
local SOFT_TEX = "rbxasset://textures/particles/smoke_main.dds"
local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local STEAM_COLOR = Color3.fromRGB(245, 248, 255)
local FLASH_FILL = Color3.fromRGB(255, 244, 195)
local FLASH_OUTLINE = Color3.fromRGB(130, 232, 255)
local SPARK_GOLD = Color3.fromRGB(255, 224, 120)
local SPARK_CYAN = Color3.fromRGB(130, 232, 255)
local FLASH_SECONDS = 0.3
local PUFF_LIFETIME = 1.4

local activeDisplay: Model? = nil
local shownPad: Instance? = nil
local shownTierModel: string? = nil
local shownTierRank: number? = nil -- index in Rocket.tiers (T1 < T2 < T3; T3 comes from tech)
local shownStage: number? = nil
local hasSyncedData = false
local pendingRebuild = false
local held = false -- hold(true): keep the shown rocket (Propulsion Tech buy + unlock cinematic, #337)
local rebuildWhileHeld = false

local function engineLevel(): number
	local data = DataController.get()
	local lvl = data and data.rocket and data.rocket.engine
	return if typeof(lvl) == "number" then lvl else 1
end

-- Propulsion Tech (#337): a tech with its own rocket tier (Orbital Booster = T3) shows that model
local function rocketTech(): string?
	local data = DataController.get()
	local tech = data and data.rocket and data.rocket.tech
	return if typeof(tech) == "string" then tech else nil
end

local function findPadAndMount(): (Instance?, Attachment?)
	local base = PlotLocator.root()
	local pad = base and base:FindFirstChild("LaunchPad")
	if not pad then
		return nil, nil
	end
	local mount = pad:FindFirstChild("RocketMount", true)
	if not (mount and mount:IsA("Attachment")) then
		return nil, nil
	end
	return pad, mount
end

local function rocketTemplate(modelName: string): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local rockets = assets and assets:FindFirstChild("Rockets")
	if not rockets then
		return nil
	end
	local m = rockets:FindFirstChild(modelName) or rockets:FindFirstChild("T1")
	return if m and m:IsA("Model") then m else nil
end

local function prepare(m: Model)
	for _, d in m:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
end

-- Stage1..N folders: show as many as the engine level unlocks (matches AscentController).
-- Hidden stage parts also get Transparency = 1 so ExpeditionController's setPadDisplay(true)
-- (which resets LocalTransparencyModifier to 0 on every BasePart) never reveals locked stages.
local function applyEngineVisuals(m: Model, shown: number, hidden: boolean)
	local maxStages = math.max(4, #Rocket.engineVisuals)
	for i = 1, maxStages do
		local f = m:FindFirstChild("Stage" .. i)
		if f then
			local visible = i <= shown
			for _, d in f:GetDescendants() do
				if d:IsA("BasePart") then
					d.LocalTransparencyModifier = if visible then 0 else 1
					if not visible then
						d.Transparency = 1
					end
				elseif d:IsA("Decal") then
					if not visible then
						d.Transparency = 1
					end
				elseif d:IsA("ParticleEmitter") or d:IsA("Light") or d:IsA("Beam") then
					(d :: any).Enabled = visible
				end
			end
		end
	end
	if hidden then
		for _, d in m:GetDescendants() do
			if d:IsA("BasePart") then
				d.LocalTransparencyModifier = 1
			end
		end
	end
end

local function isDisplayHidden(displays: { Instance }): boolean
	for _, display in displays do
		if display:IsA("Model") and display.PrimaryPart then
			if display.PrimaryPart.LocalTransparencyModifier >= 0.5 then
				return true
			end
		else
			for _, d in display:GetDescendants() do
				if d:IsA("BasePart") and d.Transparency < 1 then
					if d.LocalTransparencyModifier >= 0.5 then
						return true
					end
					break
				end
			end
		end
	end
	return false
end

local function playUpgradeFx(model: Model, mountCF: CFrame)
	local flashInfo = TweenInfo.new(FLASH_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	-- subtle 0.3 s scale-free flash on the rocket
	local hl = Instance.new("Highlight")
	hl.Name = "UpgradeFlash"
	hl.Adornee = model
	hl.DepthMode = Enum.HighlightDepthMode.Occluded
	hl.FillColor = FLASH_FILL
	hl.OutlineColor = FLASH_OUTLINE
	hl.FillTransparency = 0.45
	hl.OutlineTransparency = 0.2
	hl.Parent = model
	local flashTween = TweenService:Create(hl, flashInfo, { FillTransparency = 1, OutlineTransparency = 1 })
	flashTween.Completed:Once(function()
		if hl.Parent then
			hl:Destroy()
		end
	end)
	flashTween:Play()

	-- short sparkle + steam puff and warm glow at the rocket base
	local holder = Instance.new("Part")
	holder.Name = "PadUpgradeFx"
	holder.Transparency = 1
	holder.Size = Vector3.one * 0.2
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CastShadow = false
	holder.CFrame = mountCF
	holder.Parent = workspace

	local light = Instance.new("PointLight")
	light.Color = FLASH_FILL
	light.Range = 18
	light.Brightness = 2.5
	light.Shadows = false
	light.Parent = holder
	TweenService:Create(light, flashInfo, { Brightness = 0 }):Play()

	local kp = NumberSequenceKeypoint.new

	local steam = Instance.new("ParticleEmitter")
	steam.Texture = SOFT_TEX
	steam.Color = ColorSequence.new(STEAM_COLOR)
	steam.Lifetime = NumberRange.new(0.55, 0.9)
	steam.Speed = NumberRange.new(4, 9)
	steam.EmissionDirection = Enum.NormalId.Top
	steam.SpreadAngle = Vector2.new(85, 85)
	steam.Drag = 3
	steam.Size = NumberSequence.new({ kp(0, 1.4), kp(1, 4.2) })
	steam.Transparency = NumberSequence.new({ kp(0, 0.35), kp(1, 1) })
	steam.Rotation = NumberRange.new(0, 360)
	steam.RotSpeed = NumberRange.new(-40, 40)
	steam.Rate = 0
	steam.Enabled = false
	steam.Parent = holder
	steam:Emit(14)

	local sparks = Instance.new("ParticleEmitter")
	sparks.Texture = SPARK_TEX
	sparks.Color = ColorSequence.new(SPARK_GOLD, SPARK_CYAN)
	sparks.LightEmission = 1
	sparks.Lifetime = NumberRange.new(0.45, 0.85)
	sparks.Speed = NumberRange.new(6, 14)
	sparks.EmissionDirection = Enum.NormalId.Top
	sparks.SpreadAngle = Vector2.new(75, 75)
	sparks.Acceleration = Vector3.new(0, 4, 0)
	sparks.Drag = 2.5
	sparks.Size = NumberSequence.new({ kp(0, 0.9), kp(0.4, 1.2), kp(1, 0) })
	sparks.Transparency = NumberSequence.new({ kp(0, 0.1), kp(1, 1) })
	sparks.Rate = 0
	sparks.Enabled = false
	sparks.Parent = holder
	sparks:Emit(18)

	Debris:AddItem(holder, PUFF_LIFETIME)
end

local function rebuild(allowFx: boolean)
	if held then
		rebuildWhileHeld = true
		return
	end
	local pad, mount = findPadAndMount()
	if not pad or not mount then
		return
	end

	local dataReady = DataController.get() ~= nil
	local level = engineLevel()
	local tier = Rocket.tierFor(level, rocketTech())
	local stage = Rocket.visualStage(level)

	local oldDisplays: { Instance } = {}
	local hasExtra = false
	for _, child in pad:GetChildren() do
		if child.Name == DISPLAY_NAME then
			table.insert(oldDisplays, child)
			if child ~= activeDisplay then
				hasExtra = true
			end
		end
	end

	local hasCurrent = activeDisplay ~= nil and activeDisplay.Parent == pad and shownPad == pad and not hasExtra
	if hasCurrent and shownTierModel == tier.model and shownStage == stage then
		if dataReady then
			hasSyncedData = true
		end
		return
	end

	local tpl = rocketTemplate(tier.model)
	if not tpl then
		return
	end

	local hidden = isDisplayHidden(oldDisplays)
	local prevTierRank = shownTierRank
	local prevStage = shownStage
	local wasSynced = hasSyncedData

	local clone = tpl:Clone()
	clone.Name = DISPLAY_NAME
	prepare(clone)
	applyEngineVisuals(clone, stage, hidden)
	clone:PivotTo(mount.WorldCFrame)
	clone.Parent = pad

	-- remove old display only after the new one is in place (no flicker)
	for _, old in oldDisplays do
		old:Destroy()
	end

	activeDisplay = clone
	shownPad = pad
	shownTierModel = tier.model
	local rank = table.find(Rocket.tiers, tier) or 1
	shownTierRank = rank
	shownStage = stage
	if dataReady then
		hasSyncedData = true
	end

	local sameTier = prevTierRank ~= nil and rank == prevTierRank
	local tierUp = prevTierRank ~= nil and rank > prevTierRank
	local stageUp = sameTier and prevStage ~= nil and stage > prevStage
	if allowFx and wasSynced and (tierUp or stageUp) and not hidden and ExpeditionController.isAtBase() then
		playUpgradeFx(clone, mount.WorldCFrame)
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

local function isPadRelevant(inst: Instance): boolean
	if inst.Name == "LaunchPad" then
		local parent = inst.Parent
		return parent ~= nil and parent == PlotLocator.root()
	end
	if inst.Name == "RocketMount" and inst:IsA("Attachment") then
		local base = PlotLocator.root()
		local pad = base and base:FindFirstChild("LaunchPad")
		return pad ~= nil and inst:IsDescendantOf(pad)
	end
	if inst.Name == DISPLAY_NAME and inst ~= activeDisplay then
		local pad = inst.Parent
		local base = pad and pad.Parent
		return pad ~= nil and pad.Name == "LaunchPad" and base ~= nil and base == PlotLocator.root()
	end
	return false
end

-- Keep the shown pad rocket while `on` (TechUnlockController swaps it itself), then catch up.
-- WorkshopController holds it before BuyTech, so the new tier's data sync can't win the race and
-- the cinematic always starts from the old rocket.
function PadRocketController.hold(on: boolean)
	held = on
	if not on and rebuildWhileHeld then
		rebuildWhileHeld = false
		rebuild(false)
	end
end

function PadRocketController.start()
	DataController.Loaded:Connect(function()
		rebuild(false)
	end)
	DataController.Changed:Connect(function(key: unknown)
		if key == "rocket" then
			rebuild(true)
		end
	end)
	workspace.DescendantAdded:Connect(function(inst: Instance)
		if isPadRelevant(inst) then
			scheduleRebuild()
		end
	end)
	PlotLocator.Changed:Connect(scheduleRebuild) -- your plot appeared or changed
	rebuild(false)
end

return PadRocketController
