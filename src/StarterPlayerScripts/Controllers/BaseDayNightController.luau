--!strict
-- BaseDayNightController (#180): the base's day -> sunset -> night -> sunrise cycle.
--   * phase from the server clock (Shared/DayNight), so every player sees the same sky;
--   * writes Lighting (ClockTime, Brightness, ambients), the Atmosphere colours and the colour
--     correction tint a few times a second, only at the base: while flying it doesn't touch
--     anything (FlightController owns the lighting then and restores it at the end);
--   * base lamps (`Lamp` models with a PointLight in their `Bulb`) glow brighter at night.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Config = require(Shared.Config.DayNight)
local DayNight = require(Shared.DayNight)

local FlightController = require(script.Parent.FlightController)
local CloudTransition = require(script.Parent.CloudTransition)

local BaseDayNightController = {}

local lamps: { PointLight } = {}
local hooked: { [PointLight]: boolean } = {}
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
	apply(DayNight.sample(DayNight.phaseAt(workspace:GetServerTimeNow())))
end

function BaseDayNightController.start()
	for _, d in workspace:GetDescendants() do
		hookLamp(d)
	end
	workspace.DescendantAdded:Connect(hookLamp)
	RunService.Heartbeat:Connect(step)
	step(math.huge) -- set the right light at once, not after the first period
end

return BaseDayNightController
