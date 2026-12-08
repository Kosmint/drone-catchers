--!strict
-- CelebrationController: plays the rarity celebration when a catch lands (T0..T10,
-- Config/Celebrations, plan/02_CONTENT.md §1b).
-- Input: CatchEvents.Landed. Outputs: CatchEvents.CardRequested, HUDController.toast,
-- CameraController.shake, CameraController.setFovOffset, TimeScale.pulse.
-- Sounds: AudioController.play(tier.sound, opts).
--
-- T0 pop | T1 pop + sparkles | T2 ring burst + flash | T3 burst + purple edge glow + camera punch
-- T4 slow-mo + golden rays + flash | T5 slow-mo + color-grade shift + particle storm
-- T6 slow-mo + FOV punch-in + screen warp ripple | T7 + rarity screen tint
-- T8 + world dim | T9 + white shockwave ring from drone + heavy slow-mo
-- T10 Null: black-and-white beat + silence, then shockwave + deep sting + card.
-- World VFX are short-lived parts (Debris). Screen VFX use one ScreenGui and one
-- ColorCorrectionEffect created once and reused (only tweens are created per catch for T6+);
-- Lighting and camera FOV are restored after every effect (overlapping catches use generation
-- counters) and on run end.

local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Celebrations = require(Shared.Config.Celebrations)
local Modifiers = require(Shared.Config.Modifiers)
local Quality = require(Shared.Quality)

local Controllers = script.Parent
local CatchEvents = require(Controllers.CatchEvents)
local AudioController = require(Controllers.AudioController)
local CameraController = require(Controllers.CameraController)
local HUDController = require(Controllers.HUDController)
local TimeScale = require(Controllers.TimeScale)
local FlightController = require(Controllers.FlightController)
local UiLayers = require(script.Parent.UiLayers)

local SPARK_TEX = "rbxasset://textures/particles/sparkles_main.dds"
local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)
local PURPLE = Color3.fromRGB(170, 90, 255)
local GOLD = Color3.fromRGB(255, 205, 80)

local TINT_ALPHA = 0.35 -- T7+ full-screen rarity colour fade peak opacity
local NULL_BEAT_SECONDS = 0.9 -- T10 silent black-and-white beat before reveal

local CelebrationController = {}

type ScreenRing = { frame: Frame, stroke: UIStroke }

local gui: ScreenGui? = nil
local flashFrame: Frame? = nil
local tintFrame: Frame? = nil
local glowFrames: { Frame } = {}
local warpRings: { ScreenRing } = {}
local shockwaveRings: { ScreenRing } = {}
local grade: ColorCorrectionEffect? = nil

-- Generation counters so overlapping catches or run-end resets never fight each other.
-- runGen only bumps on resetScreen() (leaving flight), cancelling delayed card/sound callbacks.
local runGen = 0
local gradeGen = 0
local glowGen = 0
local tintGen = 0
local warpGen = 0
local shockwaveGen = 0

local flashTween: Tween? = nil
local tintTween: Tween? = nil
local gradeTween: Tween? = nil
local glowTweens: { Tween } = {}
local warpTweens: { Tween } = {}
local shockwaveTweens: { Tween } = {}

local zoomConn: RBXScriptConnection? = nil
local zoomActive = false
local camConn: RBXScriptConnection? = nil

----------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------
local function cancelTween(tw: Tween?): nil
	if tw then
		tw:Cancel()
		tw:Destroy()
	end
	return nil
end

local function cancelTweens(list: { Tween })
	for _, tw in list do
		tw:Cancel()
		tw:Destroy()
	end
	table.clear(list)
end

local function smoothstep01(u: number): number
	local c = math.clamp(u, 0, 1)
	return c * c * (3 - 2 * c)
end

local function screenPoint(worldPos: Vector3): (Vector2, Vector2)
	local cam = workspace.CurrentCamera
	if not cam then
		return Vector2.new(640, 360), Vector2.new(1280, 720)
	end
	local vp = cam.ViewportSize
	local v, onScreen = cam:WorldToViewportPoint(worldPos)
	if v.Z <= 0 or not onScreen then
		return Vector2.new(vp.X * 0.5, vp.Y * 0.5), vp
	end
	return Vector2.new(math.clamp(v.X, 0, vp.X), math.clamp(v.Y, 0, vp.Y)), vp
end

local function makeScreenRing(parent: ScreenGui, name: string, zIndex: number): ScreenRing
	local fr = Instance.new("Frame")
	fr.Name = name
	fr.AnchorPoint = Vector2.new(0.5, 0.5)
	fr.Position = UDim2.fromScale(0.5, 0.5)
	fr.Size = UDim2.fromOffset(0, 0)
	fr.BackgroundTransparency = 1
	fr.BorderSizePixel = 0
	fr.Active = false
	fr.Visible = false
	fr.ZIndex = zIndex
	fr.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = fr
	local stroke = Instance.new("UIStroke")
	stroke.Color = WHITE
	stroke.Thickness = 6
	stroke.Transparency = 1
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = fr
	return { frame = fr, stroke = stroke }
end

----------------------------------------------------------------------------
-- Screen layer (created once and reused)
----------------------------------------------------------------------------
type GlowEdge = { size: UDim2, pos: UDim2, rot: number }

local function ensureScreen(): ScreenGui
	if gui and gui.Parent then
		return gui
	end
	local g = Instance.new("ScreenGui")
	g.Name = "Celebration"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.ScreenInsets = Enum.ScreenInsets.None
	g.DisplayOrder = UiLayers.Celebration
	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui = g

	local tint = Instance.new("Frame")
	tint.Name = "RarityTint"
	tint.Size = UDim2.fromScale(1, 1)
	tint.BackgroundColor3 = WHITE
	tint.BackgroundTransparency = 1
	tint.BorderSizePixel = 0
	tint.Active = false
	tint.Visible = false
	tint.ZIndex = 1
	tint.Parent = g
	tintFrame = tint

	local f = Instance.new("Frame")
	f.Name = "Flash"
	f.Size = UDim2.fromScale(1, 1)
	f.BackgroundColor3 = WHITE
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Active = false
	f.ZIndex = 5
	f.Parent = g
	flashFrame = f

	-- screen-edge glow: four edge strips fading toward the centre
	glowFrames = {}
	local edges: { GlowEdge } = {
		{ size = UDim2.fromScale(1, 0.3), pos = UDim2.fromScale(0, 0), rot = 90 }, -- top
		{ size = UDim2.fromScale(1, 0.3), pos = UDim2.fromScale(0, 0.7), rot = 270 }, -- bottom
		{ size = UDim2.fromScale(0.18, 1), pos = UDim2.fromScale(0, 0), rot = 0 }, -- left
		{ size = UDim2.fromScale(0.18, 1), pos = UDim2.fromScale(0.82, 0), rot = 180 }, -- right
	}
	for _, e in edges do
		local fr = Instance.new("Frame")
		fr.Name = "Glow"
		fr.Size = e.size
		fr.Position = e.pos
		fr.BackgroundColor3 = WHITE
		fr.BackgroundTransparency = 1
		fr.BorderSizePixel = 0
		fr.Active = false
		fr.ZIndex = 2
		fr.Parent = g
		local grad = Instance.new("UIGradient")
		grad.Rotation = e.rot
		-- Transparency here is the shape: opaque at the screen edge, clear toward the centre
		grad.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
		grad.Parent = fr
		table.insert(glowFrames, fr)
	end

	-- T6+ radial/ripple warp rings (reused across catches)
	warpRings = {
		makeScreenRing(g, "WarpRing1", 3),
		makeScreenRing(g, "WarpRing2", 3),
	}

	-- T9+ white shockwave rings expanding from the drone's screen position (reused)
	shockwaveRings = {
		makeScreenRing(g, "ShockwaveRing1", 4),
		makeScreenRing(g, "ShockwaveRing2", 4),
	}

	return g
end

local function ensureGrade(): ColorCorrectionEffect
	if grade and grade.Parent then
		return grade
	end
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Name = "CelebrationGrade"
	cc.Enabled = false
	cc.Parent = Lighting
	grade = cc
	return cc
end

local function resetGrade()
	gradeGen += 1
	gradeTween = cancelTween(gradeTween)
	local cc = grade
	if cc and cc.Parent then
		cc.Enabled = false
		cc.Saturation, cc.Contrast, cc.Brightness = 0, 0, 0
		cc.TintColor = WHITE
	end
end

local function resetGlow()
	glowGen += 1
	cancelTweens(glowTweens)
	for _, fr in glowFrames do
		fr.BackgroundTransparency = 1
	end
end

local function resetTint()
	tintGen += 1
	tintTween = cancelTween(tintTween)
	local tf = tintFrame
	if tf then
		tf.BackgroundTransparency = 1
		tf.Visible = false
	end
end

local function resetWarp()
	warpGen += 1
	cancelTweens(warpTweens)
	for _, r in warpRings do
		r.frame.Visible = false
		r.stroke.Transparency = 1
	end
end

local function resetShockwave()
	shockwaveGen += 1
	cancelTweens(shockwaveTweens)
	for _, r in shockwaveRings do
		r.frame.Visible = false
		r.stroke.Transparency = 1
	end
end

local function resetZoom()
	if zoomConn then
		zoomConn:Disconnect()
		zoomConn = nil
	end
	if zoomActive then
		zoomActive = false
		if CameraController.isFlight() then
			CameraController.setFovOffset(0)
		end
	end
end

local function resetScreen()
	runGen += 1
	flashTween = cancelTween(flashTween)
	if flashFrame then
		flashFrame.BackgroundTransparency = 1
	end
	resetGlow()
	resetTint()
	resetWarp()
	resetShockwave()
	resetGrade()
	resetZoom()
end

local function screenFlash(color: Color3, strength: number, seconds: number)
	ensureScreen()
	flashTween = cancelTween(flashTween)
	local f = flashFrame :: Frame
	f.BackgroundColor3 = color
	f.BackgroundTransparency = 1 - math.clamp(strength * 0.6, 0, 1) * 0.85
	local tw = TweenService:Create(
		f,
		TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ BackgroundTransparency = 1 }
	)
	flashTween = tw
	tw:Play()
end

local function edgeGlow(color: Color3, strength: number, seconds: number)
	ensureScreen()
	glowGen += 1
	local mine = glowGen
	cancelTweens(glowTweens)
	for _, fr in glowFrames do
		fr.BackgroundColor3 = color
		fr.BackgroundTransparency = 1 - math.clamp(strength, 0, 1)
		local tw = TweenService:Create(
			fr,
			TweenInfo.new(seconds, Enum.EasingStyle.Sine, Enum.EasingDirection.In),
			{ BackgroundTransparency = 1 }
		)
		table.insert(glowTweens, tw)
		tw:Play()
	end
	task.delay(seconds + 0.1, function()
		if mine == glowGen then
			resetGlow() -- the grade and flash keep their own timers
		end
	end)
end

-- T7+: smooth full-screen fade to the rarity colour at `alpha`, brief hold, then back out.
local function screenTint(color: Color3, alpha: number, seconds: number)
	ensureScreen()
	tintGen += 1
	local mine = tintGen
	tintTween = cancelTween(tintTween)
	local tf = tintFrame :: Frame
	local peakTrans = 1 - math.clamp(alpha, 0, 0.55)
	local inTime = math.min(0.22, seconds * 0.25)
	local holdTime = math.max(0.15, seconds * 0.3)
	local outTime = math.max(0.25, seconds - inTime - holdTime)

	tf.BackgroundColor3 = color
	tf.BackgroundTransparency = 1
	tf.Visible = true
	local twIn = TweenService:Create(
		tf,
		TweenInfo.new(inTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		{ BackgroundTransparency = peakTrans }
	)
	tintTween = twIn
	twIn:Play()

	task.delay(inTime + holdTime, function()
		if mine ~= tintGen then
			return
		end
		local twOut = TweenService:Create(
			tf,
			TweenInfo.new(outTime, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut),
			{ BackgroundTransparency = 1 }
		)
		tintTween = twOut
		twOut:Play()
		task.delay(outTime + 0.05, function()
			if mine == tintGen then
				resetTint()
			end
		end)
	end)
end

-- T6+: concentric radial ripple rings expanding from the drone's screen position.
local function screenWarp(worldPos: Vector3, color: Color3, seconds: number)
	ensureScreen()
	warpGen += 1
	local mine = warpGen
	cancelTweens(warpTweens)
	local pt, vp = screenPoint(worldPos)
	local maxDiam = math.max(vp.X, vp.Y) * 1.45
	local ringDur = math.max(0.45, seconds * 0.72)

	for i, ringObj in warpRings do
		local stagger = (i - 1) * 0.11
		local startDiam = if i == 1 then 44 else 24
		local endDiam = maxDiam * (if i == 1 then 1 else 0.85)
		local startThick = if i == 1 then 14 else 9
		local startTrans = if i == 1 then 0.22 else 0.34
		ringObj.frame.Position = UDim2.fromOffset(pt.X, pt.Y)
		ringObj.frame.Size = UDim2.fromOffset(startDiam, startDiam)
		ringObj.frame.Visible = true
		ringObj.stroke.Color = if i == 1 then color:Lerp(WHITE, 0.35) else color
		ringObj.stroke.Thickness = startThick
		ringObj.stroke.Transparency = startTrans

		local ti = TweenInfo.new(ringDur, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, stagger)
		local twFrame = TweenService:Create(ringObj.frame, ti, { Size = UDim2.fromOffset(endDiam, endDiam) })
		local twStroke = TweenService:Create(ringObj.stroke, ti, { Thickness = 2, Transparency = 1 })
		table.insert(warpTweens, twFrame)
		table.insert(warpTweens, twStroke)
		twFrame:Play()
		twStroke:Play()
	end
	task.delay(ringDur + 0.22, function()
		if mine == warpGen then
			resetWarp()
		end
	end)
end

-- T9+: crisp white shockwave ring + trailing echo blasting outward from the drone's screen position.
local function screenShockwave(worldPos: Vector3, seconds: number)
	ensureScreen()
	shockwaveGen += 1
	local mine = shockwaveGen
	cancelTweens(shockwaveTweens)
	local pt, vp = screenPoint(worldPos)
	-- Distance to the farthest viewport corner so the ring clears the whole screen cleanly.
	local dx = math.max(pt.X, vp.X - pt.X)
	local dy = math.max(pt.Y, vp.Y - pt.Y)
	local maxDiam = math.sqrt(dx * dx + dy * dy) * 2.15
	local ringDur = math.max(0.55, seconds * 0.8)

	for i, ringObj in shockwaveRings do
		local stagger = (i - 1) * 0.14
		local startDiam = if i == 1 then 28 else 18
		local startThick = if i == 1 then 18 else 8
		local startTrans = if i == 1 then 0.06 else 0.25
		ringObj.frame.Position = UDim2.fromOffset(pt.X, pt.Y)
		ringObj.frame.Size = UDim2.fromOffset(startDiam, startDiam)
		ringObj.frame.Visible = true
		ringObj.stroke.Color = WHITE
		ringObj.stroke.Thickness = startThick
		ringObj.stroke.Transparency = startTrans

		local ti = TweenInfo.new(ringDur, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, stagger)
		local twFrame = TweenService:Create(ringObj.frame, ti, { Size = UDim2.fromOffset(maxDiam, maxDiam) })
		local twStroke = TweenService:Create(ringObj.stroke, ti, { Thickness = 2, Transparency = 1 })
		table.insert(shockwaveTweens, twFrame)
		table.insert(shockwaveTweens, twStroke)
		twFrame:Play()
		twStroke:Play()
	end
	task.delay(ringDur + 0.25, function()
		if mine == shockwaveGen then
			resetShockwave()
		end
	end)
end

-- T6+: short flight-camera FOV punch-in (35 deg -> 35 - deg -> 35). Always restored on finish or flight exit.
local function zoomPunch(deg: number, seconds: number)
	if deg <= 0 or not CameraController.isFlight() then
		return
	end
	resetZoom()
	local targetDeg = math.clamp(deg, 0, 10)
	local totalDur = math.max(0.7, seconds)
	local inDur = math.min(0.22, totalDur * 0.2)
	local holdDur = math.max(0.2, totalDur * 0.32)
	local outDur = math.max(0.3, totalDur - inDur - holdDur)
	local elapsed = 0
	zoomActive = true

	zoomConn = RunService.RenderStepped:Connect(function(dt: number)
		if not CameraController.isFlight() then
			resetZoom()
			return
		end
		elapsed += dt
		local cur: number
		if elapsed < inDur then
			local u = math.clamp(elapsed / inDur, 0, 1)
			local easeOut = 1 - (1 - u) * (1 - u) * (1 - u)
			cur = targetDeg * easeOut
		elseif elapsed < inDur + holdDur then
			cur = targetDeg
		elseif elapsed < totalDur then
			local u = (elapsed - inDur - holdDur) / outDur
			cur = targetDeg * (1 - smoothstep01(u))
		else
			resetZoom()
			return
		end
		CameraController.setFovOffset(-cur)
	end)
end

-- Temporary color-grade shift: tint + saturation/contrast, eased back after `seconds`.
local function colorGrade(tint: Color3, seconds: number)
	local cc = ensureGrade()
	gradeGen += 1
	local mine = gradeGen
	gradeTween = cancelTween(gradeTween)
	cc.Enabled = true
	cc.TintColor = tint
	cc.Saturation, cc.Contrast, cc.Brightness = 0.2, 0.1, 0
	local tw = TweenService:Create(cc, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
		TintColor = WHITE,
		Saturation = 0,
		Contrast = 0,
		Brightness = 0,
	})
	gradeTween = tw
	tw:Play()
	task.delay(seconds + 0.05, function()
		if mine == gradeGen then
			resetGrade()
		end -- a newer grade owns the effect otherwise
	end)
end

-- T8/T9: dims the world (ColorCorrection Brightness & Saturation down) for `seconds`, then restores.
local function dimWorld(amount: number, seconds: number)
	local cc = ensureGrade()
	gradeGen += 1
	local mine = gradeGen
	gradeTween = cancelTween(gradeTween)
	local clamped = math.clamp(amount, 0, 1)
	local inTime = math.min(0.22, seconds * 0.2)
	local holdTime = math.max(0.25, seconds * 0.42)
	local outTime = math.max(0.3, seconds - inTime - holdTime)

	cc.Enabled = true
	cc.TintColor = WHITE
	cc.Brightness, cc.Saturation, cc.Contrast = 0, 0, 0
	local inInfo = TweenInfo.new(inTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local twIn = TweenService:Create(cc, inInfo, {
		Brightness = -0.45 * clamped,
		Saturation = -0.7 * clamped,
		Contrast = 0.08 * clamped,
	})
	gradeTween = twIn
	twIn:Play()

	task.delay(inTime + holdTime, function()
		if mine ~= gradeGen then
			return
		end
		local outInfo = TweenInfo.new(outTime, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
		local twOut = TweenService:Create(cc, outInfo, {
			TintColor = WHITE,
			Brightness = 0,
			Saturation = 0,
			Contrast = 0,
		})
		gradeTween = twOut
		twOut:Play()
		task.delay(outTime + 0.05, function()
			if mine == gradeGen then
				resetGrade()
			end
		end)
	end)
end

-- T10 Null: drains all colour (Saturation -1) for a dramatic beat, then eases cleanly back to colour.
local function nullBlackAndWhite(dimAmount: number, seconds: number)
	local cc = ensureGrade()
	gradeGen += 1
	local mine = gradeGen
	gradeTween = cancelTween(gradeTween)
	local clamped = math.clamp(dimAmount, 0, 1)
	local inTime = 0.12
	local holdTime = math.max(NULL_BEAT_SECONDS + 0.45, seconds * 0.52)
	local outTime = math.max(0.45, seconds - inTime - holdTime)

	cc.Enabled = true
	cc.TintColor = WHITE
	cc.Brightness, cc.Saturation, cc.Contrast = 0, 0, 0
	local inInfo = TweenInfo.new(inTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local twIn = TweenService:Create(cc, inInfo, {
		Saturation = -1,
		Contrast = 0.28,
		Brightness = -0.15 * clamped,
	})
	gradeTween = twIn
	twIn:Play()

	task.delay(inTime + holdTime, function()
		if mine ~= gradeGen then
			return
		end
		local outInfo = TweenInfo.new(outTime, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
		local twOut = TweenService:Create(cc, outInfo, {
			TintColor = WHITE,
			Saturation = 0,
			Contrast = 0,
			Brightness = 0,
		})
		gradeTween = twOut
		twOut:Play()
		task.delay(outTime + 0.05, function()
			if mine == gradeGen then
				resetGrade()
			end
		end)
	end)
end

-- Rotating golden light rays centred on the drone's screen position (T4..T5).
local function lightRays(worldPos: Vector3, color: Color3, seconds: number)
	local g = ensureScreen()
	local cam = workspace.CurrentCamera
	local v = cam:WorldToViewportPoint(worldPos)
	local holder = Instance.new("Frame")
	holder.Name = "Rays"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromOffset(v.X, v.Y)
	holder.Size = UDim2.fromOffset(0, 0)
	holder.Parent = g
	local count = 12
	for i = 1, count do
		local ray = Instance.new("Frame")
		ray.BackgroundColor3 = color
		ray.BorderSizePixel = 0
		ray.AnchorPoint = Vector2.new(0.5, 1)
		ray.Size = UDim2.fromOffset(20, 1400)
		ray.Rotation = (i - 1) * (360 / count)
		ray.Position = UDim2.fromOffset(0, 0)
		ray.BackgroundTransparency = 0.7
		ray.Parent = holder
		local grad = Instance.new("UIGradient")
		grad.Rotation = 90
		grad.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0) })
		grad.Parent = ray
		-- rays are thin wedges: scale width up to feel like beams
		TweenService:Create(ray, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromOffset(60, 1400),
			BackgroundTransparency = 1,
		}):Play()
	end
	TweenService:Create(holder, TweenInfo.new(seconds, Enum.EasingStyle.Linear), { Rotation = 40 }):Play()
	Debris:AddItem(holder, seconds + 0.1)
end

----------------------------------------------------------------------------
-- World layer (short-lived parts, cleaned by Debris)
----------------------------------------------------------------------------
local function anchorPart(pos: Vector3, life: number): (Part, Attachment)
	local p = Instance.new("Part")
	p.Name = "CelebrationFx"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = Vector3.one
	p.Position = pos
	p.Parent = workspace
	local a = Instance.new("Attachment")
	a.Parent = p
	Debris:AddItem(p, life)
	return p, a
end

local function emitter(
	parent: Attachment,
	color: ColorSequence,
	speed: NumberRange,
	size: number,
	life: number,
	spread: number
): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Texture = SPARK_TEX
	e.Color = color
	e.Enabled = false
	e.Rate = 0
	e.Lifetime = NumberRange.new(life * 0.6, life)
	e.Speed = speed
	e.SpreadAngle = Vector2.new(spread, spread)
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, size), NumberSequenceKeypoint.new(1, 0) })
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.7, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.LightEmission = 1
	e.Drag = 2
	e.Parent = parent
	return e
end

local function burst(pos: Vector3, c1: Color3, c2: Color3, count: number, speed: number, size: number, life: number)
	local _, a = anchorPart(pos, life + 0.5)
	local e = emitter(a, ColorSequence.new(c1, c2), NumberRange.new(speed * 0.5, speed), size, life, 180)
	e:Emit(Quality.particleBurst(count))
end

-- Expanding hollow ring (stroke-only circle on a camera-facing BillboardGui): it frames the
-- drone instead of covering it. Sizes are in studs.
local function ring(pos: Vector3, color: Color3, startSize: number, endSize: number, seconds: number)
	local p = anchorPart(pos, seconds + 0.1)
	local bb = Instance.new("BillboardGui")
	bb.Name = "CelebrationRing"
	bb.Size = UDim2.fromScale(startSize, startSize) -- scale on a BillboardGui = studs
	bb.AlwaysOnTop = true
	bb.LightInfluence = 0
	bb.Adornee = p
	bb.Parent = p
	local f = Instance.new("Frame")
	f.Size = UDim2.fromScale(1, 1)
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Parent = bb
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = f
	local stroke = Instance.new("UIStroke")
	stroke.Color = color
	stroke.Thickness = 6
	stroke.Transparency = 0.15
	stroke.Parent = f
	local info = TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(bb, info, { Size = UDim2.fromScale(endSize, endSize) }):Play()
	TweenService:Create(stroke, info, { Transparency = 1, Thickness = 2 }):Play()
end

local function lightPulse(pos: Vector3, color: Color3, brightness: number, seconds: number)
	local _, a = anchorPart(pos, seconds + 0.2)
	local l = Instance.new("PointLight")
	l.Color = color
	l.Range = 30
	l.Brightness = brightness
	l.Parent = a
	TweenService:Create(l, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 })
		:Play()
end

-- Continuous storm of sparks around the drone for T5+.
local function particleStorm(pos: Vector3, c1: Color3, c2: Color3, seconds: number)
	local _, a = anchorPart(pos, seconds + 2)
	local e = emitter(a, ColorSequence.new(c1, c2), NumberRange.new(14, 40), 0.8, 1.6, 180)
	e.Rate = Quality.particleRate(70)
	e.Enabled = true
	e.Acceleration = Vector3.new(0, 6, 0)
	task.delay(seconds, function()
		if e.Parent then
			e.Enabled = false
		end
	end)
end

----------------------------------------------------------------------------
-- Celebration
----------------------------------------------------------------------------
local function lighten(c: Color3, t: number): Color3
	return c:Lerp(WHITE, t)
end

local function playTierSound(tier: Celebrations.Tier)
	if tier.pitch then
		AudioController.play(tier.sound, { pitch = tier.pitch })
	else
		AudioController.play(tier.sound)
	end
end

local function playWorld(tierN: number, pos: Vector3, c1: Color3, c2: Color3)
	if tierN == 0 then
		burst(pos, c1, c1, 8, 14, 0.45, 0.5)
	elseif tierN == 1 then
		burst(pos, c1, c2, 14, 18, 0.55, 0.7)
		burst(pos, WHITE, lighten(c1, 0.5), 10, 22, 0.35, 0.9)
	elseif tierN == 2 then
		burst(pos, c1, c2, 22, 24, 0.65, 0.8)
		ring(pos, c1, 1.5, 8, 0.55)
		lightPulse(pos, c1, 6, 0.4)
	elseif tierN == 3 then
		burst(pos, c1, c2, 36, 30, 0.75, 0.9)
		ring(pos, c1, 1.5, 10, 0.6)
		ring(pos, c2, 1, 12, 0.8)
		lightPulse(pos, c1, 8, 0.5)
	elseif tierN == 4 then
		burst(pos, GOLD, c2, 50, 34, 0.85, 1.1)
		ring(pos, c1, 1.5, 10, 0.7)
		ring(pos, GOLD, 1, 12, 1.0)
		lightPulse(pos, GOLD, 10, 0.8)
	elseif tierN == 5 then
		burst(pos, c1, c2, 70, 40, 1, 1.3)
		ring(pos, c1, 1.5, 12, 0.8)
		ring(pos, c2, 1.5, 15, 1.1)
		ring(pos, WHITE, 1, 18, 1.4)
		lightPulse(pos, c1, 12, 1.0)
		particleStorm(pos, c1, c2, 2.2)
	elseif tierN < 10 then
		local extra = tierN - 5
		burst(pos, c1, c2, 75 + extra * 10, 42 + extra * 3, 1.05, 1.35)
		ring(pos, c1, 1.5, 13 + extra, 0.85)
		ring(pos, c2, 1.5, 16 + extra * 1.5, 1.15)
		ring(pos, WHITE, 1.2, 20 + extra * 2, 1.45)
		lightPulse(pos, c2, 12 + extra, 1.1)
		particleStorm(pos, c1, c2, 1.6 + extra * 0.28)
	else
		-- T10 Null: stark monochrome burst + crisp white rings
		burst(pos, WHITE, Color3.fromRGB(160, 165, 180), 90, 48, 1.1, 1.5)
		ring(pos, WHITE, 1.5, 18, 0.9)
		ring(pos, WHITE, 1.2, 26, 1.5)
		lightPulse(pos, WHITE, 14, 1.2)
		particleStorm(pos, WHITE, Color3.fromRGB(180, 185, 200), 2.4)
	end
end

local function celebrate(info: CatchEvents.CatchInfo)
	local tier = Celebrations.forTier(info.rarity.tier)
	local tierN = math.clamp(math.floor(info.rarity.tier), 0, Celebrations.MAX_TIER)
	-- real catches play at the nozzle (the creature is already pulled in); tests at worldPos
	local pos = if info.isTest then info.worldPos else FlightController.nozzleWorld()
	local c1 = info.rarity.color
	local c2 = info.rarity.color2 or lighten(c1, 0.45)

	-- T10 holds its catch sound until after the silent black-and-white beat
	if tierN < 10 then
		playTierSound(tier)
	end

	-- toast text: "+ Name · Rarity [Modifier, Size]"
	local tags = {}
	local modColor: Color3? = nil
	for _, id in info.modifiers do
		local m = Modifiers.byId[id]
		if m then
			table.insert(tags, m.name)
			modColor = m.color
		end
	end
	if info.size ~= "Normal" then
		table.insert(tags, info.size)
	end
	if tier.toast then
		local text = string.format("+ %s  ·  %s", info.creature.name, info.rarity.name)
		if #tags > 0 then
			text ..= "  [" .. table.concat(tags, ", ") .. "]"
		end
		HUDController.toast(text, modColor or c1, tier.big or modColor ~= nil)
	end

	-- a modifier always feels at least like a T2 catch
	local shake = tier.shake
	if modColor then
		shake = math.max(shake, Celebrations.forTier(2).shake)
	end
	if shake > 0 then
		CameraController.shake(shake)
	end
	local slow = tier.slowmo
	if slow then
		TimeScale.pulse(slow.scale, slow.seconds)
	end

	-- in-world effect
	playWorld(tierN, pos, c1, c2)
	if modColor then
		burst(pos, modColor, lighten(modColor, 0.5), 12, 20, 0.9, 0.8)
	end

	-- screen effects (T0..T5 unchanged; T6..T10 drive the new config fields using reused frames)
	local cardDelay = 0
	if tierN == 2 then
		screenFlash(c1, tier.flash, 0.35)
	elseif tierN == 3 then
		screenFlash(c1, tier.flash, 0.4)
		edgeGlow(PURPLE, 0.75, 1.1)
		CameraController.shake(0.5) -- short camera punch
	elseif tierN == 4 then
		screenFlash(Color3.new(1, 0.95, 0.75), tier.flash, 0.6)
		lightRays(pos, GOLD, 1.6)
	elseif tierN == 5 then
		screenFlash(WHITE, tier.flash, 0.8)
		edgeGlow(c1, 0.5, 1.8)
		lightRays(pos, c2, 2.0)
		colorGrade(lighten(c1, 0.85), 2.2)
	elseif tierN >= 6 and tierN < 10 then
		local zoom = tier.zoom
		if zoom and zoom > 0 then
			zoomPunch(zoom, math.min(tier.length * 0.78, 2.2))
		end
		screenFlash(if tierN == 7 then c2 else WHITE, tier.flash, 0.7 + (tierN - 6) * 0.08)
		edgeGlow(c1, 0.55 + (tierN - 6) * 0.08, tier.length * 0.9)
		screenWarp(pos, c2, 0.85 + (tierN - 6) * 0.12)
		if tier.tint and tier.tint > 0 then
			screenTint(c1, TINT_ALPHA, tier.tint)
		end
		if tier.dim then
			dimWorld(tier.dim.amount, tier.dim.seconds)
		else
			colorGrade(lighten(c1, 0.85), tier.length * 0.9)
		end
		if tierN >= 9 then
			screenShockwave(pos, 1.15)
		end
		if tierN == 7 then
			cardDelay = 0.25
		elseif tierN == 8 then
			cardDelay = 0.4
		elseif tierN == 9 then
			cardDelay = 0.55
		end
	elseif tierN >= 10 then
		-- T10 Null: black-and-white beat + silence, then shockwave + deep sting + card
		local zoom = tier.zoom
		if zoom and zoom > 0 then
			zoomPunch(zoom, 2.6)
		end
		edgeGlow(BLACK, 0.65, 2.4)
		screenWarp(pos, WHITE, 1.0)
		local dim = tier.dim
		nullBlackAndWhite(if dim then dim.amount else 0.5, if dim then dim.seconds else 2.8)

		local myRun = runGen
		task.delay(NULL_BEAT_SECONDS, function()
			if myRun ~= runGen then
				return
			end
			if not info.isTest and not CameraController.isFlight() then
				return
			end
			playTierSound(tier)
			screenFlash(WHITE, tier.flash, 0.85)
			screenShockwave(pos, 1.2)
			if tier.card then
				CatchEvents.CardRequested:Fire(info)
			end
		end)
		return
	end

	if tier.card then
		if cardDelay > 0 then
			local myRun = runGen
			task.delay(cardDelay, function()
				if myRun ~= runGen then
					return
				end
				if not info.isTest and not CameraController.isFlight() then
					return
				end
				CatchEvents.CardRequested:Fire(info)
			end)
		else
			CatchEvents.CardRequested:Fire(info)
		end
	end
end

local function hookCamera()
	if camConn then
		camConn:Disconnect()
		camConn = nil
	end
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	camConn = cam:GetPropertyChangedSignal("CameraType"):Connect(function()
		if not CameraController.isFlight() then
			resetScreen()
		end
	end)
end

function CelebrationController.init()
	CatchEvents.Landed:Connect(celebrate)
	-- run end / leaving flight: never leave tinted lighting or zoomed FOV behind
	hookCamera()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(hookCamera)
end

return CelebrationController
