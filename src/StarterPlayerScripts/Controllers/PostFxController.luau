--!strict
-- PostFxController (#281): single owner of the four GPU-heavy lighting flags: BloomEffect,
-- SunRaysEffect, DepthOfFieldEffect (Enabled) and Lighting.GlobalShadows. ColorCorrectionEffect is
-- not touched (the zone presets need it for the SurfaceGui art).
-- Wanted value = authored and quality allows post fx and not (flying and flag is flight-off).
-- "Authored" is read once in hook(), before we change anything. Flight-off flags: GlobalShadows,
-- SunRays, DoF (the flat 2.5D sky gains nothing from them); Bloom stays on in flight.
-- FlightController calls setFlying() and never touches these flags itself.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Quality = require(ReplicatedStorage.Shared.Quality)
local QualityRules = require(ReplicatedStorage.Shared.QualityRules)

local PostFxController = {}

local hooked: { [Instance]: boolean } = {}
local authored: { [Instance]: boolean } = {}
local flying = false

local function isTarget(inst: Instance): boolean
	return inst:IsA("BloomEffect") or inst:IsA("SunRaysEffect") or inst:IsA("DepthOfFieldEffect")
end

local function isFlightOff(inst: Instance): boolean
	return inst == Lighting or inst:IsA("SunRaysEffect") or inst:IsA("DepthOfFieldEffect")
end

local function getFlag(inst: Instance): boolean
	return if inst == Lighting then Lighting.GlobalShadows else (inst :: any).Enabled
end

local function setFlag(inst: Instance, v: boolean)
	if inst == Lighting then
		Lighting.GlobalShadows = v
	else
		(inst :: any).Enabled = v
	end
end

local function apply(inst: Instance)
	local wanted = QualityRules.postFxWanted(authored[inst], Quality.tier(), flying, isFlightOff(inst))
	if getFlag(inst) ~= wanted then
		setFlag(inst, wanted)
	end
end

local function hook(inst: Instance)
	if hooked[inst] then
		return
	end
	hooked[inst] = true
	authored[inst] = getFlag(inst)
	local prop = if inst == Lighting then "GlobalShadows" else "Enabled"
	inst:GetPropertyChangedSignal(prop):Connect(function()
		apply(inst) -- no-op when the value already is the wanted one (our own set lands here too)
	end)
	apply(inst)
end

local function applyAll()
	for inst in hooked do
		apply(inst)
	end
end

function PostFxController.setFlying(on: boolean)
	if flying == on then
		return
	end
	flying = on
	applyAll()
end

function PostFxController.init()
	hook(Lighting)
	for _, c in Lighting:GetChildren() do
		if isTarget(c) then
			hook(c)
		end
	end
	Lighting.ChildAdded:Connect(function(c: Instance)
		if isTarget(c) then
			hook(c)
		end
	end)
	Quality.Changed:Connect(applyAll)
end

return PostFxController
