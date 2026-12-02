--!strict
-- Unit tests for Controllers/ModifierFx (#205; run with lune).
-- Run from the repo root:  lune run scripts/tests/ModifierFx.spec.luau
-- Verifies every Config/Modifiers id has a safe, low-rate preset, animations stay <= 3 Hz
-- (Prism >= 2 s/cycle), apply never mutates size/collisions, and cleanup restores every
-- part/highlight with zero leftover emitters or RenderStepped connections.

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Modifiers = mock.require(mock.Shared.Config.Modifiers)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function nearColor(a: any, b: any): boolean
	return math.abs(a.R - b.R) < 1e-4 and math.abs(a.G - b.G) < 1e-4 and math.abs(a.B - b.B) < 1e-4
end

local function nearNum(a: number, b: number): boolean
	return math.abs(a - b) < 1e-4
end

----------------------------------------------------------------------------
-- stub client environment for loading ModifierFx
----------------------------------------------------------------------------
local activeListeners: { () -> () } = {}

local RunServiceStub = {
	RenderStepped = {
		Connect = function(_self: any, fn: () -> ())
			table.insert(activeListeners, fn)
			local connected = true
			return {
				Disconnect = function()
					if not connected then
						return
					end
					connected = false
					local idx = table.find(activeListeners, fn)
					if idx then
						table.remove(activeListeners, idx)
					end
				end,
			}
		end,
	},
}

local fakeTime = 0
local osStub = {
	clock = function()
		return fakeTime
	end,
}

local env = {
	game = {
		GetService = function(_self: any, name: string): any
			if name == "ReplicatedStorage" then
				return { Shared = mock.Shared }
			elseif name == "RunService" then
				return RunServiceStub
			end
			error("unexpected service " .. name)
		end,
	},
	require = mock.require,
	Instance = roblox.Instance,
	Enum = roblox.Enum,
	Color3 = roblox.Color3,
	Vector3 = roblox.Vector3,
	Vector2 = roblox.Vector2,
	NumberRange = roblox.NumberRange,
	NumberSequence = roblox.NumberSequence,
	NumberSequenceKeypoint = roblox.NumberSequenceKeypoint,
	ColorSequence = roblox.ColorSequence,
	ColorSequenceKeypoint = roblox.ColorSequenceKeypoint,
	math = math,
	table = table,
	string = string,
	os = osStub,
	type = type,
	typeof = typeof,
	pairs = pairs,
	ipairs = ipairs,
	next = next,
	tostring = tostring,
	tonumber = tonumber,
	error = error,
	assert = assert,
	pcall = pcall,
	print = print,
	warn = print,
}

local path = "src/StarterPlayerScripts/Controllers/ModifierFx.luau"
if not fs.isFile(path) then
	path = "../../" .. path
end
local chunk = luau.load(luau.compile(fs.readFile(path)), {
	debugName = path,
	environment = env,
	injectGlobals = false,
})
local ModifierFx = chunk()

----------------------------------------------------------------------------
-- 1. Preset coverage & parameter safety
----------------------------------------------------------------------------
do
	for _, m in Modifiers.list do
		local p = ModifierFx.getPreset(m.id)
		check(p ~= nil, "preset exists for Config/Modifiers id " .. m.id)
		if p then
			check(p.id == m.id, "preset.id matches key for " .. m.id)
			check(#p.particles >= 1, m.id .. ": has at least one particle emitter")
			local totalRate = 0
			for _, em in p.particles do
				totalRate += em.rate
				check(em.rate > 0 and em.rate <= 12, m.id .. "/" .. em.name .. ": emitter rate in (0, 12]")
				check(em.lifetimeMin > 0 and em.lifetimeMin <= em.lifetimeMax, m.id .. "/" .. em.name .. ": lifetime")
				check(em.speedMin >= 0 and em.speedMin <= em.speedMax, m.id .. "/" .. em.name .. ": speed")
				check(em.sizeStart >= 0 and em.sizeEnd >= 0, m.id .. "/" .. em.name .. ": size >= 0")
				check(
					em.transStart >= 0 and em.transStart <= 1 and em.transEnd >= 0 and em.transEnd <= 1,
					m.id .. "/" .. em.name .. ": transparency in [0, 1]"
				)
			end
			check(totalRate <= 16, m.id .. ": total particle rate <= 16 for mobile perf")
			if p.bodyReflectance ~= nil then
				check(p.bodyReflectance >= 0 and p.bodyReflectance <= 1, m.id .. ": bodyReflectance in [0, 1]")
			end
			if p.highlight then
				check(
					p.highlight.fillTransparency >= 0 and p.highlight.fillTransparency <= 1,
					m.id .. ": highlight fillTransparency in [0, 1]"
				)
				check(
					p.highlight.outlineTransparency >= 0 and p.highlight.outlineTransparency <= 1,
					m.id .. ": highlight outlineTransparency in [0, 1]"
				)
			end
			if p.light then
				check(p.light.brightness > 0 and p.light.range > 0, m.id .. ": light brightness and range > 0")
			end
			if p.anim then
				local hz = 1 / p.anim.cyclePeriod
				check(hz <= 3.0, m.id .. ": animation frequency <= 3 Hz (got " .. tostring(hz) .. ")")
				if m.id == "Prism" then
					check(p.anim.cyclePeriod >= 2.0, "Prism: rainbow cyclePeriod >= 2 s")
				end
			end
		end
	end

	-- No stale/unknown keys in PRESETS
	for id in ModifierFx.PRESETS do
		check(Modifiers.byId[id] ~= nil, "PRESETS key exists in Config/Modifiers: " .. id)
	end
end

----------------------------------------------------------------------------
-- 2. Pure animated colour sampling
----------------------------------------------------------------------------
do
	local prism = ModifierFx.getPreset("Prism")
	local c0, a0 = ModifierFx.sampleColor(prism, 0)
	local c1, a1 = ModifierFx.sampleColor(prism, prism.anim.cyclePeriod * 0.33)
	check(c0 ~= nil and a0 ~= nil and c1 ~= nil and a1 ~= nil, "Prism sampleColor returns body + accent colours")
	check(not nearColor(c0, c1), "Prism body colour changes over its cycle")
	check(not nearColor(c0, a0), "Prism body and accent colours stay distinct")

	local nebula = ModifierFx.getPreset("Nebula")
	local nb0, na0 = ModifierFx.sampleColor(nebula, 0)
	local nb1, na1 = ModifierFx.sampleColor(nebula, nebula.anim.cyclePeriod / 3)
	local nbP = ModifierFx.sampleColor(nebula, 0, 0.3)
	check(nb0 ~= nil and na0 ~= nil and nb1 ~= nil and na1 ~= nil, "Nebula sampleColor returns body + accent colours")
	check(not nearColor(nb0, nb1) and not nearColor(na0, na1), "Nebula colours drift over its cycle")
	check(not nearColor(nb0, nbP), "Nebula body parts drift out of step (phase)")
	check(nearColor(ModifierFx.nebulaColor(0, 1), ModifierFx.nebulaColor(1, 1)), "Nebula palette loops")
	check(nearColor(ModifierFx.nebulaColor(0, 1), roblox.Color3.fromRGB(140, 90, 255)), "Nebula starts violet")
	check(nearColor(ModifierFx.nebulaColor(1 / 3, 1), roblox.Color3.fromRGB(255, 110, 200)), "Nebula passes pink")
	check(nearColor(ModifierFx.nebulaColor(2 / 3, 1), roblox.Color3.fromRGB(70, 220, 215)), "Nebula passes teal")

	local glossy = ModifierFx.getPreset("Glossy")
	local gc, ga = ModifierFx.sampleColor(glossy, 1.0)
	check(gc == nil and ga == nil, "static preset returns nil from sampleColor")
end

----------------------------------------------------------------------------
-- 3. Apply + cleanup round-trip across every preset
----------------------------------------------------------------------------
local function buildPlaceholderModel(withHighlight: boolean): (any, { any }, any?)
	local model = roblox.Instance.new("Model")
	model.Name = "CloudPuff"

	local body = roblox.Instance.new("Part")
	body.Name = "Body"
	body.Size = roblox.Vector3.new(4, 3, 4)
	body.Position = roblox.Vector3.new(0, 1, 0)
	body.Color = roblox.Color3.fromRGB(160, 210, 255)
	body.Material = roblox.Enum.Material.SmoothPlastic
	body.Reflectance = 0
	body.Transparency = 0
	body.CanCollide = false
	body.CanQuery = false
	body.CanTouch = false
	body.Anchored = true
	body.Parent = model

	local fin = roblox.Instance.new("Part")
	fin.Name = "Fin"
	fin.Size = roblox.Vector3.new(1, 1.5, 0.5)
	fin.Position = roblox.Vector3.new(0, 2.5, 0)
	fin.Color = roblox.Color3.fromRGB(120, 160, 200)
	fin.Material = roblox.Enum.Material.SmoothPlastic
	fin.Reflectance = 0
	fin.Transparency = 0.1
	fin.CanCollide = false
	fin.CanQuery = false
	fin.CanTouch = false
	fin.Anchored = false
	fin.Parent = model

	local eye = roblox.Instance.new("Part")
	eye.Name = "EyeL"
	eye.Size = roblox.Vector3.new(0.4, 0.4, 0.4)
	eye.Position = roblox.Vector3.new(1.5, 1.4, 0.8)
	eye.Color = roblox.Color3.fromRGB(20, 20, 28)
	eye.Material = roblox.Enum.Material.SmoothPlastic
	eye.Reflectance = 0
	eye.Transparency = 0
	eye.CanCollide = false
	eye.CanQuery = false
	eye.CanTouch = false
	eye.Anchored = false
	eye.Parent = model

	model.PrimaryPart = body

	local hl: any = nil
	if withHighlight then
		hl = roblox.Instance.new("Highlight")
		hl.Name = "Outline"
		hl.FillColor = roblox.Color3.fromRGB(255, 255, 255)
		hl.FillTransparency = 1
		hl.OutlineColor = roblox.Color3.fromRGB(80, 90, 110)
		hl.OutlineTransparency = 0.45
		hl.Enabled = true
		hl.Parent = model
	end

	return model, { body, fin, eye }, hl
end

do
	local model, parts, hl = buildPlaceholderModel(true)
	local body, fin, eye = parts[1], parts[2], parts[3]

	local origBodyColor = body.Color
	local origBodyMat = body.Material
	local origBodySize = body.Size
	local origFinColor = fin.Color
	local origFinTrans = fin.Transparency
	local origEyeColor = eye.Color
	local origHlOutline = hl.OutlineColor
	local origHlFillTrans = hl.FillTransparency

	for _, m in Modifiers.list do
		fakeTime = 0
		local cleanup = ModifierFx.apply(model, m.id)

		-- Size and collision flags never change
		check(body.Size == origBodySize, m.id .. ": body Size unchanged")
		check(body.CanCollide == false and body.CanQuery == false and body.CanTouch == false, m.id .. ": collisions")
		check(body.Anchored == true and fin.Anchored == false, m.id .. ": Anchored unchanged")
		-- Eye part left untouched for readability
		check(nearColor(eye.Color, origEyeColor), m.id .. ": EyeL untouched")

		-- Emitters and light attached
		local emitterCount = 0
		local lightCount = 0
		for _, desc in model:GetDescendants() do
			if desc:IsA("ParticleEmitter") then
				emitterCount += 1
			elseif desc:IsA("PointLight") then
				lightCount += 1
			end
		end
		local preset = ModifierFx.getPreset(m.id)
		check(emitterCount == #preset.particles, m.id .. ": expected emitter count attached")
		check(lightCount == (if preset.light then 1 else 0), m.id .. ": expected PointLight attached")

		-- Step animation if active
		if preset.anim then
			check(#activeListeners == 1, m.id .. ": RenderStepped listener attached")
			fakeTime = 1.25
			for _, fn in activeListeners do
				fn()
			end
		else
			check(#activeListeners == 0, m.id .. ": static preset adds no RenderStepped listener")
		end

		-- Cleanup restores everything cleanly
		cleanup()
		cleanup() -- idempotent

		local leftoverFx = 0
		for _, desc in model:GetDescendants() do
			if desc:IsA("ParticleEmitter") or desc:IsA("PointLight") then
				leftoverFx += 1
			end
		end
		check(leftoverFx == 0, m.id .. ": zero leftover emitters/lights after cleanup")
		check(#activeListeners == 0, m.id .. ": zero leftover RenderStepped listeners after cleanup")
		check(nearColor(body.Color, origBodyColor) and body.Material == origBodyMat, m.id .. ": body restored")
		check(nearNum(body.Reflectance, 0) and nearNum(body.Transparency, 0), m.id .. ": body refl/trans restored")
		check(nearColor(fin.Color, origFinColor) and nearNum(fin.Transparency, origFinTrans), m.id .. ": fin restored")
		check(
			nearColor(hl.OutlineColor, origHlOutline) and nearNum(hl.FillTransparency, origHlFillTrans),
			m.id .. ": existing Highlight restored"
		)
	end
end

----------------------------------------------------------------------------
-- 4. Model without existing Highlight + unknown / empty edge cases
----------------------------------------------------------------------------
do
	local modelNoHl = buildPlaceholderModel(false)
	local cleanup = ModifierFx.apply(modelNoHl, "Crimson")
	check(modelNoHl:FindFirstChildOfClass("Highlight") ~= nil, "creates Highlight when model lacks one")
	cleanup()
	check(modelNoHl:FindFirstChildOfClass("Highlight") == nil, "destroys created Highlight on cleanup")

	local unknownClean = ModifierFx.apply(modelNoHl, "DefinitelyNotAModifier")
	check(type(unknownClean) == "function", "unknown modifier returns safe no-op cleanup")
	unknownClean()

	local empty = roblox.Instance.new("Model")
	local emptyClean = ModifierFx.apply(empty, "Golden")
	check(type(emptyClean) == "function", "empty model returns safe no-op cleanup")
	emptyClean()
end

if failures > 0 then
	print(("ModifierFx: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("ModifierFx: %d passed"):format(passed))
