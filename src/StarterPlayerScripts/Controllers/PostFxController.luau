--!strict
-- PostFxController (#281): on the "low" quality tier the GPU-heavy lighting extras are off:
-- BloomEffect, SunRaysEffect, DepthOfFieldEffect and Lighting.GlobalShadows. ColorCorrectionEffect
-- stays (the zone presets need it for the SurfaceGui art). Anything that turns them back on while the
-- tier is low (FlightController restoring its snapshot after a flight) is switched off again at once.
-- Going back to mid/high restores what each one had before we touched it.

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Quality = require(ReplicatedStorage.Shared.Quality)

local PostFxController = {}

local hooked: { [Instance]: boolean } = {}
local saved: { [Instance]: boolean } = {} -- value before we forced it off

local function isTarget(inst: Instance): boolean
	return inst:IsA("BloomEffect") or inst:IsA("SunRaysEffect") or inst:IsA("DepthOfFieldEffect")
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
	if Quality.allowPostFx() then
		local was = saved[inst]
		if was ~= nil then
			saved[inst] = nil
			setFlag(inst, was)
		end
	elseif getFlag(inst) then
		if saved[inst] == nil then
			saved[inst] = true
		end
		setFlag(inst, false)
	end
end

local function hook(inst: Instance)
	if hooked[inst] then
		return
	end
	hooked[inst] = true
	local prop = if inst == Lighting then "GlobalShadows" else "Enabled"
	inst:GetPropertyChangedSignal(prop):Connect(function()
		-- only react to others turning it back on while low; our own setFlag(false) lands here too
		if not Quality.allowPostFx() and getFlag(inst) then
			apply(inst)
		end
	end)
	apply(inst)
end

local function applyAll()
	for inst in hooked do
		apply(inst)
	end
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
