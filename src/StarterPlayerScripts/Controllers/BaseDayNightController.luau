--!strict
-- BaseDayNightController (#180): the base's day -> sunset -> night -> sunrise cycle.
--   * phase from the server clock (Shared/DayNight), so every player sees the same sky;
--   * writes Lighting (ClockTime, Brightness, ambients), the Atmosphere colours and the colour
--     correction tint a few times a second, only at the base: while flying it doesn't touch
--     anything (FlightController owns the lighting then and restores it at the end);
--   * base lamps (`Lamp` models with a PointLight in their `Bulb`) glow brighter at night;
--   * shop night lights (#247), set up in Studio with CollectionService tags:
--       `NightLight` on a PointLight/SpotLight/SurfaceLight: off by day, fades up to its
--         `NightBrightness` attribute (default 1) as night falls;
--       `NightGlow` on a part (neon sign edge): invisible by day, fades in to its
--         `NightTransparency` attribute (default 0) at night.
--     Studio keeps them in their day state (light disabled, part Transparency 1), so the place
--     looks the same by day with or without this controller.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Config = require(Shared.Config.DayNight)
local DayNight = require(Shared.DayNight)
local Quality = require(Shared.Quality)
local QualityRules = require(Shared.QualityRules)

local FlightController = require(script.Parent.FlightController)
local CloudTransition = require(script.Parent.CloudTransition)

local BaseDayNightController = {}

local lamps: { PointLight } = {}
local hooked: { [PointLight]: boolean } = {}
local nightLights: { [Light]: boolean } = {}
local nightGlows: { [BasePart]: boolean } = {}
local lastNight: number? = nil -- skip rewriting tagged lights/parts while the night value holds
local acc = 0
local wasFlying = false

local function isLampLight(inst: Instance): boolean
	if not inst:IsA("PointLight") then
		return false
	end
	local bulb = inst.Parent
	local lamp = bulb and bulb.Parent
	return bulb ~= nil and bulb.Name == "Bulb" and lamp ~= nil and lamp.Name == "Lamp"
end

local function hookLamp(inst: Instance)
	if isLampLight(inst) then
		local light = inst :: PointLight
		if not hooked[light] then
			hooked[light] = true
			table.insert(lamps, light)
		end
	end
end

-- one owner for NightLight `Enabled`: dark by day, and always off on the low tier (#281)
local function applyNightLights(night: number)
	local tier: QualityRules.Tier = if Quality.isLow() then "low" else "high"
	for light in nightLights do
		local full = light:GetAttribute("NightBrightness")
		light.Brightness = night * (if typeof(full) == "number" then full else 1)
		light.Enabled = QualityRules.nightLightOn(night, tier)
	end
end

local function apply(s: DayNight.Sample)
	Lighting.ClockTime = s.clockTime
	Lighting.Brightness = s.brightness
	Lighting.Ambient = s.ambient
	Lighting.OutdoorAmbient = s.outdoorAmbient
	local atmos = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmos then
		atmos.Color = s.atmosColor
		atmos.Decay = s.atmosDecay
	end
	local cc = Lighting:FindFirstChild("ColorCorrection")
	if cc and cc:IsA("ColorCorrectionEffect") then
		cc.TintColor = s.tint
	end
	local night = math.clamp(s.night, 0, 1)
	if night ~= lastNight then
		lastNight = night
		applyNightLights(night)
		for part in nightGlows do
			local target = part:GetAttribute("NightTransparency")
			local t = if typeof(target) == "number" then target else 0
			part.Transparency = 1 - night * (1 - t)
		end
	end
	for i = #lamps, 1, -1 do
		local l = lamps[i]
		if l.Parent then
			l.Brightness = s.lampBrightness
			l.Range = s.lampRange
		else
			hooked[l] = nil
			table.remove(lamps, i)
		end
	end
end

-- QA in Studio only: a number attribute `DebugDayPhase` (0..1) on Workspace pins the phase,
-- e.g. 0.82 = middle of the night. Live servers always use the shared clock.
local function currentPhase(): number
	if RunService:IsStudio() then
		local pinned = workspace:GetAttribute("DebugDayPhase")
		if typeof(pinned) == "number" then
			return pinned % 1
		end
	end
	return DayNight.phaseAt(workspace:GetServerTimeNow())
end

local function step(dt: number)
	-- not while CloudTransition eases the atmosphere toward the flight sky (the climb), and not in
	-- flight (FlightController owns the lighting then); the results card and the base are ours
	if FlightController.state.active or CloudTransition.isActive() then
		wasFlying = true
		return
	end
	acc += dt
	-- right after landing FlightController restores the lighting from launch time (maybe minutes
	-- old): apply the current values on that same frame instead of up to one period later
	if acc < 1 / Config.updateHz and not wasFlying then
		return
	end
	acc = 0
	wasFlying = false
	apply(DayNight.sample(currentPhase()))
end

local function track(tag: string, add: (Instance) -> ())
	for _, inst in CollectionService:GetTagged(tag) do
		add(inst)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(add)
end

function BaseDayNightController.start()
	for _, d in workspace:GetDescendants() do
		hookLamp(d)
	end
	workspace.DescendantAdded:Connect(hookLamp)
	track("NightLight", function(inst: Instance)
		if inst:IsA("Light") then
			nightLights[inst] = true
			lastNight = nil -- a new plot's lights: apply on the next tick
		end
	end)
	track("NightGlow", function(inst: Instance)
		if inst:IsA("BasePart") then
			nightGlows[inst] = true
			lastNight = nil
		end
	end)
	CollectionService:GetInstanceRemovedSignal("NightLight"):Connect(function(inst: Instance)
		nightLights[inst :: any] = nil
	end)
	CollectionService:GetInstanceRemovedSignal("NightGlow"):Connect(function(inst: Instance)
		nightGlows[inst :: any] = nil
	end)
	Quality.Changed:Connect(function()
		if lastNight ~= nil then
			applyNightLights(lastNight)
		end
	end)
	RunService.Heartbeat:Connect(step)
	step(math.huge) -- set the right light at once, not after the first period
end

return BaseDayNightController
