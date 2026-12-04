--!strict
-- BaseLowTierController (#281, base low-tier): on Quality.isLow() the base gets cheaper to draw.
--   1. every Light (Point/Spot/Surface) under the own plot is turned off, except `NightLight`s
--      (BaseDayNightController owns those and switches them off on low);
--   2. every ParticleEmitter under the own plot that emits continuously (Rate > 0) runs at
--      Quality.particleRate(Rate) (script-driven bursts already go through particleBurst);
--   3. world SurfaceGuis further than QualityRules.LOW_GUI_RADIUS studs from the camera are
--      disabled (each one is a separate texture on weak GPUs). Not while flying.
-- Everything we changed is remembered and put back when the tier leaves low. A value that some other
-- script changed in the meantime is left alone. High and mid quality: nothing happens.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Quality = require(ReplicatedStorage.Shared.Quality)
local QualityRules = require(ReplicatedStorage.Shared.QualityRules)

local Controllers = script.Parent
local FlightController = require(Controllers.FlightController)
local PlotLocator = require(Controllers.PlotLocator)

local BaseLowTierController = {}

local GUI_CHECK_INTERVAL = 1

local lightsOff: { [Instance]: boolean } = {}
local emitterOriginal: { [ParticleEmitter]: number } = {}
local emitterLowered: { [ParticleEmitter]: number } = {}
local guisOff: { [SurfaceGui]: boolean } = {}
local allGuis: { [SurfaceGui]: boolean } = {} -- every world SurfaceGui, kept up to date (no per-second scan)
local watching: RBXScriptConnection? = nil
local watchedRoot: Instance? = nil
local guiTimer = 0

local function isLight(inst: Instance): boolean
	return inst:IsA("PointLight") or inst:IsA("SpotLight") or inst:IsA("SurfaceLight")
end

-- lights tagged NightLight belong to BaseDayNightController (it also turns them off on low)
local function isNightLight(inst: Instance): boolean
	return CollectionService:HasTag(inst, "NightLight")
end

local function lowerLight(inst: Instance)
	local light = inst :: PointLight -- Light subclasses share Enabled
	if light.Enabled then
		light.Enabled = false
		lightsOff[light] = true
	end
end

local function lowerEmitter(e: ParticleEmitter)
	if emitterOriginal[e] == nil and e.Rate > 0 then
		local lowered = Quality.particleRate(e.Rate)
		emitterOriginal[e] = e.Rate
		emitterLowered[e] = lowered
		e.Rate = lowered
	end
end

local function lowerPlotItem(inst: Instance)
	if isLight(inst) then
		if not isNightLight(inst) then
			lowerLight(inst)
		end
	elseif inst:IsA("ParticleEmitter") then
		lowerEmitter(inst)
	end
end

local function guiPart(gui: SurfaceGui): BasePart?
	local adornee = gui.Adornee
	if adornee and adornee:IsA("BasePart") then
		return adornee
	end
	local parent = gui.Parent
	if parent and parent:IsA("BasePart") then
		return parent
	end
	return nil
end

local function updateGuis()
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local camPos = cam.CFrame.Position
	for inst in allGuis do
		local part = guiPart(inst)
		if part then
			local off = QualityRules.lowGuiOff((part.Position - camPos).Magnitude)
			if off and inst.Enabled then
				inst.Enabled = false
				guisOff[inst] = true
			elseif not off and guisOff[inst] then
				guisOff[inst] = nil
				inst.Enabled = true
			end
		end
	end
end

local function stopWatching()
	if watching then
		watching:Disconnect()
		watching = nil
	end
	watchedRoot = nil
end

local function restoreAll()
	stopWatching()
	for inst in lightsOff do
		if inst.Parent and not (inst :: PointLight).Enabled then
			(inst :: PointLight).Enabled = true
		end
	end
	table.clear(lightsOff)
	for e, lowered in emitterLowered do
		if e.Parent and e.Rate == lowered then
			e.Rate = emitterOriginal[e]
		end
	end
	table.clear(emitterOriginal)
	table.clear(emitterLowered)
	for gui in guisOff do
		if gui.Parent then
			gui.Enabled = true
		end
	end
	table.clear(guisOff)
end

local function applyPlot()
	local root = PlotLocator.root()
	if root == watchedRoot and watching then
		return
	end
	stopWatching()
	if not root then
		return
	end
	watchedRoot = root
	for _, d in root:GetDescendants() do
		lowerPlotItem(d)
	end
	watching = root.DescendantAdded:Connect(lowerPlotItem)
end

local function refresh()
	if Quality.isLow() then
		applyPlot()
		if not FlightController.state.active then
			updateGuis()
		end
	else
		restoreAll()
	end
end

function BaseLowTierController.init()
	for _, d in workspace:GetDescendants() do
		if d:IsA("SurfaceGui") then
			allGuis[d] = true
		end
	end
	workspace.DescendantAdded:Connect(function(d: Instance)
		if d:IsA("SurfaceGui") then
			allGuis[d] = true
		end
	end)
	workspace.DescendantRemoving:Connect(function(d: Instance)
		if d:IsA("SurfaceGui") then
			allGuis[d] = nil
			guisOff[d] = nil
		end
	end)
	Quality.Changed:Connect(refresh)
	PlotLocator.Changed:Connect(function()
		if Quality.isLow() then
			applyPlot()
		end
	end)
	RunService.Heartbeat:Connect(function(dt: number)
		if not Quality.isLow() then
			return
		end
		guiTimer += dt
		if guiTimer < GUI_CHECK_INTERVAL then
			return
		end
		guiTimer = 0
		if FlightController.state.active then
			for gui in guisOff do
				if gui.Parent then
					gui.Enabled = true
				end
			end
			table.clear(guisOff)
		else
			updateGuis()
		end
	end)
	refresh()
end

return BaseLowTierController
