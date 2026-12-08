--!strict
-- ExplosionFx: the hull-0 moment (#66). A bright cartoon "pop" at the drone (soft white
-- flash, round orange/yellow puffs, sparks, a small shake), the drone vanishes and a glowing
-- emergency capsule streaks down out of view. Kid-friendly: bright warm colours, no smoke
-- clouds, no debris. Purely visual; ExpeditionController owns the flow and the run.
--   ExplosionFx.play(position, droneModel?) -> seconds until the capsule is out of view
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local CameraController = require(script.Parent.CameraController)
local UiLayers = require(script.Parent.UiLayers)

local ExplosionFx = {}

local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local WHITE = Color3.fromRGB(255, 252, 240)
local PUFF_COLORS = {
	Color3.fromRGB(255, 214, 92), -- sunny yellow
	Color3.fromRGB(255, 158, 74), -- orange
	Color3.fromRGB(255, 236, 170), -- cream
	Color3.fromRGB(255, 128, 96), -- coral
}
local CAPSULE_COLOR = Color3.fromRGB(120, 230, 255)
local POP_TIME = 0.35 -- flash + drone vanish
local PUFF_TIME = 0.75
local CAPSULE_DELAY = 0.25 -- capsule pops out of the puff
local CAPSULE_TIME = 1.2
local CAPSULE_DROP = 48 -- studs: more than half the 62-stud view, so it leaves the screen

local rng = Random.new()

local function container(): Instance
	return workspace:FindFirstChild("FlightSpace") or workspace
end

local function ball(color: Color3, size: number, pos: Vector3, material: Enum.Material?): Part
	local p = Instance.new("Part")
	p.Name = "ExplosionFx"
	p.Shape = Enum.PartType.Ball
	p.Material = material or Enum.Material.Neon
	p.Color = color
	p.Size = Vector3.one * size
	p.CFrame = CFrame.new(pos)
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Parent = container()
	return p
end

local function tween(inst: Instance, t: number, style: Enum.EasingStyle, dir: Enum.EasingDirection, goal: any)
	TweenService:Create(inst, TweenInfo.new(t, style, dir), goal):Play()
end

local function screenFlash()
	local pg = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return
	end
	local sg = Instance.new("ScreenGui")
	sg.Name = "ExplosionFlash"
	sg.IgnoreGuiInset = true
	sg.ScreenInsets = Enum.ScreenInsets.None
	sg.DisplayOrder = UiLayers.CinematicTop
	sg.ResetOnSpawn = false
	local f = Instance.new("Frame")
	f.BackgroundColor3 = WHITE
	f.BackgroundTransparency = 0.35 -- soft, never a full white-out
	f.BorderSizePixel = 0
	f.Size = UDim2.fromScale(1, 1)
	f.Parent = sg
	sg.Parent = pg
	tween(f, POP_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, { BackgroundTransparency = 1 })
	Debris:AddItem(sg, POP_TIME + 0.1)
end

local function sparks(pos: Vector3)
	local holder = Instance.new("Part")
	holder.Name = "ExplosionSparks"
	holder.Transparency = 1
	holder.Size = Vector3.one * 0.2
	holder.CFrame = CFrame.new(pos)
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.Parent = container()
	local e = Instance.new("ParticleEmitter")
	e.Texture = SPARK_TEX
	e.Color = ColorSequence.new(Color3.fromRGB(255, 245, 160), Color3.fromRGB(255, 150, 70))
	e.Enabled = false
	e.Lifetime = NumberRange.new(0.45, 0.9)
	e.Speed = NumberRange.new(14, 30)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.1), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.7, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.LightEmission = 1
	e.Drag = 3
	e.Acceleration = Vector3.new(0, -12, 0)
	e.Parent = holder
	e:Emit(46)
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 200, 120)
	light.Range = 26
	light.Brightness = 6
	light.Parent = holder
	tween(light, PUFF_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, { Brightness = 0 })
	Debris:AddItem(holder, 1.2)
end

local function puffs(pos: Vector3)
	-- the white core flash
	local core = ball(WHITE, 2, pos)
	tween(core, POP_TIME, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, {
		Size = Vector3.one * 11,
		Transparency = 1,
	})
	Debris:AddItem(core, POP_TIME + 0.1)
	-- round cartoon puffs bubbling outward, then shrinking away (no lingering smoke)
	for i = 1, 9 do
		local a = (i / 9) * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
		local r = rng:NextNumber(1.5, 3.4)
		local offset = Vector3.new(math.cos(a) * r, math.sin(a) * r, rng:NextNumber(-1, 1))
		local size = rng:NextNumber(2.6, 4.6)
		local p = ball(PUFF_COLORS[(i - 1) % #PUFF_COLORS + 1], 0.6, pos, Enum.Material.SmoothPlastic)
		local grow = PUFF_TIME * 0.4
		local delay = rng:NextNumber(0, 0.08)
		task.delay(delay, function()
			tween(p, grow, Enum.EasingStyle.Back, Enum.EasingDirection.Out, {
				Size = Vector3.one * size,
				CFrame = CFrame.new(pos + offset),
			})
			task.delay(grow, function()
				tween(p, PUFF_TIME - grow, Enum.EasingStyle.Quad, Enum.EasingDirection.In, {
					Size = Vector3.one * 0.2,
					CFrame = CFrame.new(pos + offset * 1.5 + Vector3.new(0, 1.2, 0)),
					Transparency = 0.6,
				})
			end)
		end)
		Debris:AddItem(p, PUFF_TIME + delay + 0.1)
	end
end

local function capsule(pos: Vector3)
	local c = ball(CAPSULE_COLOR, 0.2, pos)
	c.Name = "EmergencyCapsule"
	local a0 = Instance.new("Attachment")
	a0.Position = Vector3.new(0, 0.35, 0)
	a0.Parent = c
	local a1 = Instance.new("Attachment")
	a1.Position = Vector3.new(0, -0.35, 0)
	a1.Parent = c
	local trail = Instance.new("Trail")
	trail.Attachment0, trail.Attachment1 = a0, a1
	trail.Color = ColorSequence.new(Color3.fromRGB(255, 255, 255), CAPSULE_COLOR)
	trail.Transparency = NumberSequence.new(0.1, 1)
	trail.Lifetime = 0.35
	trail.LightEmission = 1
	trail.FaceCamera = true
	trail.WidthScale = NumberSequence.new(1, 0.2)
	trail.Parent = c
	local light = Instance.new("PointLight")
	light.Color = CAPSULE_COLOR
	light.Range = 10
	light.Brightness = 3
	light.Parent = c
	-- pop out of the puff, then streak home (down, drifting slightly sideways)
	tween(c, 0.18, Enum.EasingStyle.Back, Enum.EasingDirection.Out, { Size = Vector3.one * 1.3 })
	local target = pos + Vector3.new(rng:NextNumber(-6, 6), -CAPSULE_DROP, 0)
	task.delay(0.15, function()
		tween(c, CAPSULE_TIME - 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.In, { CFrame = CFrame.new(target) })
	end)
	Debris:AddItem(c, CAPSULE_TIME + 0.4)
end

local function playSound()
	local mod = script.Parent:FindFirstChild("AudioController")
	if mod and mod:IsA("ModuleScript") then
		pcall(function()
			local audio = require(mod) :: any
			audio.play("Explosion")
		end)
	end
end

-- Hide the drone (FlightController destroys the model when the flight ends).
local function hideDrone(model: Model?)
	if model and model.Parent then
		model.Parent = nil
	end
end

function ExplosionFx.play(position: Vector3, droneModel: Model?): number
	playSound()
	screenFlash()
	CameraController.shake(0.35) -- CameraController skips it when the shake setting is off
	puffs(position)
	sparks(position)
	task.delay(0.06, hideDrone, droneModel)
	task.delay(CAPSULE_DELAY, capsule, position)
	return CAPSULE_DELAY + CAPSULE_TIME
end

return ExplosionFx
