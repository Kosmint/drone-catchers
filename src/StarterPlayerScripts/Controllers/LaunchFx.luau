--!strict
-- LaunchFx: countdown number, pad steam, ignition flash + smoke ring, rumble (Stage 4 #152).
-- Listens to LaunchEvents only (ExpeditionController drives the sequence). The engine flame and
-- the climb smoke trail belong to AscentController (#154); this module adds none. Exciting,
-- never scary: warm colours, soft puffs. Emitters live on ONE pooled holder part (built once per
-- launch, never per frame) and everything is removed on Deployed.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local LaunchEvents = require(script.Parent.LaunchEvents)
local CameraController = require(script.Parent.CameraController)
local AudioController = require(script.Parent.AudioController)
local SkinFx = require(script.Parent.SkinFx)
local SkinFxStyle = require(ReplicatedStorage.Shared.SkinFxStyle)
local PlotLocator = require(script.Parent.PlotLocator)
local Balance = require(ReplicatedStorage.Shared.Config.Balance)
local UiLayers = require(script.Parent.UiLayers)

local LaunchFx = {}

local SOFT_TEX = "rbxasset://textures/particles/smoke_main.dds"
local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local STEAM = Color3.fromRGB(245, 248, 255)
local GOLD = Color3.fromRGB(255, 214, 80)
local L = Balance.launch
local function pct(f: number): string
	return tostring(math.floor(f * 100 + 0.5)) .. "%"
end
-- the numbers come from Balance (the server applies the same ones), so the text never lies
-- headline (big) + detail (smaller line under it), so a long detail never shrinks the headline
local GRADES: { [string]: { text: string, detail: string?, color: Color3 } } = {
	Perfect = {
		text = "PERFECT LAUNCH!",
		detail = ("+%s max altitude, +%s battery"):format(pct(L.perfectAltitudeBonus), pct(L.perfectBatteryBonus)),
		color = GOLD,
	},
	Good = { text = "GOOD LAUNCH!", color = Color3.fromRGB(120, 230, 150) },
	-- a soft lavender, never red: the player should notice, not feel punished
	Bad = {
		text = "Wobbly launch!",
		detail = ("-%s max altitude"):format(pct(L.badAltitudePenalty)),
		color = Color3.fromRGB(196, 176, 255),
	},
}

type Pool = {
	holder: Part,
	steam: ParticleEmitter,
	ring: ParticleEmitter,
	flash: ParticleEmitter,
	burst: ParticleEmitter,
	light: PointLight,
}

local pool: Pool? = nil
local gui: ScreenGui? = nil
local label: TextLabel? = nil
local detailLabel: TextLabel? = nil
local generation = 0 -- bumps on every launch end so late tweens/tasks do nothing

-- your own plot's pad (PlotLocator)
local function padPosition(): Vector3
	local base = PlotLocator.root()
	local pad = base and base:FindFirstChild("LaunchPad")
	if pad and pad:IsA("BasePart") then
		return pad.Position + Vector3.new(0, pad.Size.Y / 2, 0)
	elseif pad and pad:IsA("Model") then
		return pad:GetPivot().Position
	end
	return Vector3.new(0, 1, 0)
end

local function fade(a: number, b: number, c: number): NumberSequence
	return NumberSequence.new({
		NumberSequenceKeypoint.new(0, a),
		NumberSequenceKeypoint.new(0.6, b),
		NumberSequenceKeypoint.new(1, c),
	})
end

local function emitter(parent: Instance, tex: string): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = tex
	e.Enabled = false
	e.Rate = 0
	e.Parent = parent
	return e
end

local function getPool(): Pool
	if pool and pool.holder.Parent then
		return pool
	end
	local holder = Instance.new("Part")
	holder.Name = "LaunchFx"
	holder.Transparency = 1
	holder.Size = Vector3.one * 0.2
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CastShadow = false
	holder.CFrame = CFrame.new(padPosition())
	holder.Parent = workspace

	-- steam puffs rising from the pad (each count grows with the countdown)
	local steam = emitter(holder, SOFT_TEX)
	steam.Color = ColorSequence.new(STEAM)
	steam.Lifetime = NumberRange.new(1.0, 1.6)
	steam.Speed = NumberRange.new(4, 9)
	steam.SpreadAngle = Vector2.new(70, 70)
	steam.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 2), NumberSequenceKeypoint.new(1, 7) })
	steam.Transparency = fade(0.3, 0.5, 1)
	steam.Acceleration = Vector3.new(0, 3, 0)
	steam.Rotation = NumberRange.new(0, 360)
	steam.RotSpeed = NumberRange.new(-40, 40)

	-- ground-hugging smoke ring spreading sideways over the pad
	local ring = emitter(holder, SOFT_TEX)
	ring.Color = ColorSequence.new(Color3.fromRGB(225, 225, 232))
	ring.Lifetime = NumberRange.new(1.2, 1.9)
	ring.Speed = NumberRange.new(14, 26)
	ring.EmissionDirection = Enum.NormalId.Top
	ring.SpreadAngle = Vector2.new(90, 90) -- flat fan: hugs the ground
	ring.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 3), NumberSequenceKeypoint.new(1, 9) })
	ring.Transparency = fade(0.2, 0.55, 1)
	ring.Drag = 2.5
	ring.Rotation = NumberRange.new(0, 360)

	local flash = emitter(holder, SPARK_TEX)
	flash.Color = ColorSequence.new(Color3.fromRGB(255, 250, 220), Color3.fromRGB(255, 190, 90))
	flash.LightEmission = 1
	flash.Lifetime = NumberRange.new(0.3, 0.6)
	flash.Speed = NumberRange.new(0, 3)
	flash.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 10), NumberSequenceKeypoint.new(1, 22) })
	flash.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })

	local burst = emitter(holder, SPARK_TEX)
	burst.Color = ColorSequence.new(GOLD, Color3.fromRGB(255, 255, 255))
	burst.LightEmission = 1
	burst.Lifetime = NumberRange.new(0.8, 1.4)
	burst.Speed = NumberRange.new(14, 30)
	burst.SpreadAngle = Vector2.new(180, 180)
	burst.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.3), NumberSequenceKeypoint.new(1, 0) })
	burst.Acceleration = Vector3.new(0, -10, 0)
	burst.Drag = 2

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 205, 130)
	light.Range = 30
	light.Brightness = 0
	light.Parent = holder

	pool = { holder = holder, steam = steam, ring = ring, flash = flash, burst = burst, light = light }
	return pool :: Pool
end

local function getLabel(): TextLabel?
	if label and label.Parent then
		return label
	end
	local pg = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local sg = Instance.new("ScreenGui")
	sg.Name = "LaunchFx"
	sg.IgnoreGuiInset = true
	sg.DisplayOrder = UiLayers.Cinematic
	sg.ResetOnSpawn = false
	local l = Instance.new("TextLabel")
	l.AnchorPoint = Vector2.new(0.5, 0.5)
	l.Position = UDim2.fromScale(0.5, 0.38)
	l.Size = UDim2.fromScale(0.6, 0.3) -- scale based: readable on phones
	l.BackgroundTransparency = 1
	l.Font = Enum.Font.FredokaOne
	l.TextScaled = true
	l.TextColor3 = Color3.new(1, 1, 1)
	l.TextStrokeTransparency = 0
	l.TextStrokeColor3 = Color3.fromRGB(30, 40, 80)
	l.TextTransparency = 1
	l.TextStrokeTransparency = 1
	l.Text = ""
	l.Parent = sg
	local cap = Instance.new("UITextSizeConstraint")
	cap.MaxTextSize = 200
	cap.Parent = l
	-- the grade's detail line (bonus / penalty) under the headline
	local d = Instance.new("TextLabel")
	d.Name = "Detail"
	d.AnchorPoint = Vector2.new(0.5, 0.5)
	d.Position = UDim2.fromScale(0.5, 0.36)
	d.Size = UDim2.fromScale(0.6, 0.075)
	d.BackgroundTransparency = 1
	d.Font = Enum.Font.FredokaOne
	d.TextScaled = true
	d.TextStrokeColor3 = Color3.fromRGB(30, 40, 80)
	d.TextTransparency = 1
	d.TextStrokeTransparency = 1
	d.Text = ""
	d.Parent = sg
	local dcap = Instance.new("UITextSizeConstraint")
	dcap.MaxTextSize = 64
	dcap.Parent = d
	sg.Parent = pg
	gui, label, detailLabel = sg, l, d
	return l
end

-- pop in (scale down from big, fade in), hold, fade out
local function showText(text: string, color: Color3, holdSeconds: number, detail: string?)
	local l = getLabel()
	if not l then
		return
	end
	local mine = generation
	l.Text = text
	l.TextColor3 = color
	l.TextTransparency = 0
	l.TextStrokeTransparency = 0
	-- with a detail line the headline sits higher and slimmer (clear of the minigame bar)
	local finalSize = if detail then UDim2.fromScale(0.6, 0.16) else UDim2.fromScale(0.6, 0.3)
	l.Position = if detail then UDim2.fromScale(0.5, 0.24) else UDim2.fromScale(0.5, 0.38)
	l.Size = if detail then UDim2.fromScale(0.85, 0.26) else UDim2.fromScale(0.9, 0.5)
	TweenService:Create(l, TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Size = finalSize })
		:Play()
	local d = detailLabel
	if d then
		d.Text = detail or ""
		d.TextColor3 = color
		d.TextTransparency = if detail then 0 else 1
		d.TextStrokeTransparency = if detail then 0 else 1
	end
	task.delay(holdSeconds, function()
		if mine ~= generation or not l.Parent then
			return
		end
		local fadeOut = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
		TweenService:Create(l, fadeOut, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		local dl = detailLabel
		if dl and dl.Parent then
			TweenService:Create(dl, fadeOut, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

function LaunchFx.cleanup()
	generation += 1
	if pool then
		pool.holder:Destroy()
		pool = nil
	end
	if gui then
		gui:Destroy()
		gui, label, detailLabel = nil, nil, nil
	end
end

local function onCountdown(n: number)
	if typeof(n) ~= "number" then
		return
	end
	local p = getPool()
	p.steam:Emit(math.floor(6 + (4 - n) * 6)) -- grows each second
	CameraController.shake(0.05 * (4 - n))
	AudioController.play("LaunchCountdown", { pitch = 0.9 + 0.08 * (4 - n) })
	if n == 3 then
		AudioController.play("LaunchRumble")
	end
	showText(tostring(n), Color3.fromRGB(255, 244, 200), 0.65)
end

local function onResult(grade: string)
	local g = GRADES[grade] or GRADES.Good
	showText(g.text, g.color, if grade == "Good" then 1.0 else 1.6, g.detail)
	if grade == "Perfect" then
		getPool().burst:Emit(40)
	end
end

local function onIgnition()
	local p = getPool()
	p.flash:Emit(3)
	p.burst:Emit(14)
	p.ring:Emit(40)
	p.steam:Emit(30)
	p.light.Brightness = 8
	local mine = generation
	TweenService
		:Create(p.light, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 })
		:Play()
	CameraController.shake(0.5)
	AudioController.play("LaunchIgnition")
	AudioController.play("LaunchRumble")
	-- Skin Bay (#656): the rocket skin's sound accent (the Default skin plays nothing extra)
	local snd = SkinFx.presets(Players.LocalPlayer, "rocket").sound
	if snd and not SkinFx.isDefault("sound", snd) then
		local key = SkinFxStyle.accentKey("rocket", snd.style)
		if key then
			AudioController.play(key, { pitch = snd.pitch or 1, volume = SkinFxStyle.ACCENT_VOLUME })
		end
	end
	task.delay(5, function()
		if mine == generation then
			LaunchFx.cleanup() -- safety net if Deployed never fires (run aborted)
		end
	end)
end

function LaunchFx.init()
	LaunchEvents.Countdown:Connect(onCountdown)
	LaunchEvents.MinigameResult:Connect(onResult)
	LaunchEvents.Ignition:Connect(onIgnition)
	LaunchEvents.Deployed:Connect(LaunchFx.cleanup)
end

return LaunchFx
