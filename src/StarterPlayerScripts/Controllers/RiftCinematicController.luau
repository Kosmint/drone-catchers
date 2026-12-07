--!strict
-- RiftCinematicController (Stage 11 #529): the scripted entrances of the four rarest rifts
-- (plan/00_GAME_DESIGN.md §9), played before the Drone Feed takes over. R1-R5 use the shorter
-- screen effects of RiftEntranceController.
--   * R6 Prism (4 s):   a white flash, the world shatters into rainbow shards flying outward,
--                       prism light bars sweep across, colours cycle through the rainbow.
--   * R7 Abyssal (5 s): darkness falls and pulses like a heartbeat, two giant eyes open, look
--                       around and close again; "SOMETHING IS WATCHING".
--   * R8 Hollow (5 s):  colour drains away, the world turns into outlines (stacked dark
--                       frames), gravity reads 0.00 g, whispers drift past.
--   * R9 Null (10 s):   full black ("did it crash?"), one heartbeat ring, the drone's light
--                       breaks into shards and comes back together, creatures crawl in from the
--                       edges, a colossal shape rises and opens its eyes, then slowly
--                       "YOU HAVE ENTERED THE NULL".
-- Built on Shared/Timeline (one RenderStepped advance while playing). Screen-space only: frames,
-- gradients, one ColorCorrectionEffect of its own; nothing is Active, so the HUD keeps working
-- underneath. Everything goes into a Trove and is removed when the cinematic ends or stop() is
-- called. No sounds yet (audio pass).
-- API: play(index 6..9, onDone?) (any other index calls onDone at once), stop(), isPlaying().
-- Studio only: ReplicatedStorage attribute `DebugRiftCinematic` = 6..9 plays that tier.

local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Timeline = require(Shared.Timeline)
local Trove = require(Shared.Util.Trove)
local UiLayers = require(script.Parent.UiLayers)

local RiftCinematicController = {}

local WHITE = Color3.new(1, 1, 1)
-- Hollow: mid grey wash so the frame never goes near-white (#627); text/outlines are INK
local GREY = Color3.fromRGB(120, 120, 130)
local BLACK = Color3.new(0, 0, 0)
local INK = Color3.fromRGB(6, 8, 16)

type Ctx = {
	gui: ScreenGui,
	cc: ColorCorrectionEffect,
	trove: any,
	rng: Random,
}

local session: { trove: any, done: (() -> ())?, tl: any? }? = nil

----------------------------------------------------------------------------
-- small builders (nothing Active, nothing clickable)
----------------------------------------------------------------------------
local function frame(parent: Instance, props: { [string]: any }): Frame
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	f.Active = false
	for k, v in props do
		(f :: any)[k] = v
	end
	f.Parent = parent
	return f
end

local function round(f: GuiObject, r: number?)
	local c = Instance.new("UICorner")
	c.CornerRadius = if r then UDim.new(0, r) else UDim.new(1, 0)
	c.Parent = f
end

local function label(parent: Instance, text: string, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.Active = false
	l.Font = Enum.Font.GothamBlack
	l.TextColor3 = WHITE
	l.TextScaled = true
	l.Text = text
	for k, v in props do
		if k ~= "MaxText" then -- ours, not a TextLabel property
			(l :: any)[k] = v
		end
	end
	l.Parent = parent
	local lim = Instance.new("UITextSizeConstraint")
	lim.MinTextSize = 14
	lim.MaxTextSize = (props.MaxText :: number?) or 56
	lim.Parent = l
	return l
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- 0 -> 1 -> 0 over alpha (for fade in / hold / fade out inside one step)
local function bump(alpha: number, edge: number): number
	if alpha < edge then
		return smooth(alpha / edge)
	elseif alpha > 1 - edge then
		return smooth((1 - alpha) / edge)
	end
	return 1
end

local function rainbow(t: number): Color3
	return Color3.fromHSV(t % 1, 0.55, 1)
end

----------------------------------------------------------------------------
-- R6 Prism
----------------------------------------------------------------------------
local function prism(ctx: Ctx): { any }
	local g, cc, rng = ctx.gui, ctx.cc, ctx.rng
	local flash = frame(g, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = WHITE, BackgroundTransparency = 1 })

	local shards = {}
	for i = 1, 18 do
		local col, row = (i - 1) % 6, math.floor((i - 1) / 6)
		local s = frame(g, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale((col + 0.5) / 6, (row + 0.5) / 3),
			Size = UDim2.fromScale(0.2, 0.36),
			BackgroundColor3 = WHITE,
			BackgroundTransparency = 1,
			Rotation = rng:NextNumber(-25, 25),
		})
		local grad = Instance.new("UIGradient")
		grad.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, rainbow(i / 18)),
			ColorSequenceKeypoint.new(1, rainbow(i / 18 + 0.35)),
		})
		grad.Rotation = rng:NextNumber(0, 360)
		grad.Parent = s
		local from = s.Position
		local dir = Vector2.new((col + 0.5) / 6 - 0.5, (row + 0.5) / 3 - 0.5)
		if dir.Magnitude < 0.05 then
			dir = Vector2.new(rng:NextNumber(-1, 1), rng:NextNumber(-1, 1))
		end
		table.insert(
			shards,
			{ f = s, from = from, dir = dir.Unit, spin = rng:NextNumber(-140, 140), rot0 = s.Rotation }
		)
	end

	local bars = {}
	for i = 1, 6 do
		local b = frame(g, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromScale(0.06, 2),
			Position = UDim2.fromScale(-0.2, 0.5),
			Rotation = 28,
			BackgroundColor3 = rainbow(i / 6),
			BackgroundTransparency = 1,
		})
		table.insert(bars, b)
	end

	return {
		{
			at = 0,
			untilT = 0.35,
			update = function(a: number)
				flash.BackgroundTransparency = lerp(0.45, 1, a)
			end,
		},
		{
			at = 0.15,
			untilT = 1.9,
			update = function(a: number)
				local e = smooth(a)
				-- fade in over ~0.1 s and never above 50 % opacity (photosensitivity: no sudden
				-- full-screen bright change), then fade out while flying away
				local fadeIn = smooth(math.clamp(a / 0.06, 0, 1))
				local fadeOut = math.clamp((a - 0.45) / 0.55, 0, 1)
				for _, s in shards do
					s.f.BackgroundTransparency = lerp(lerp(1, 0.5, fadeIn), 1, fadeOut)
					s.f.Position = s.from + UDim2.fromScale(s.dir.X * e * 0.9, s.dir.Y * e * 0.9)
					s.f.Rotation = s.rot0 + s.spin * e
				end
			end,
		},
		{
			at = 0.4,
			untilT = 3.6,
			update = function(a: number)
				local w = bump(a, 0.2)
				cc.TintColor = Color3.new(1, 1, 1):Lerp(rainbow(a * 1.5), 0.35 * w)
				cc.Saturation = 0.5 * w
			end,
		},
		{
			at = 1.0,
			untilT = 3.5,
			update = function(a: number)
				for i, b in bars do
					local t = math.clamp(a * 1.4 - (i - 1) * 0.07, 0, 1)
					b.Position = UDim2.fromScale(lerp(-0.2, 1.2, smooth(t)), 0.5)
					b.BackgroundTransparency = lerp(0.55, 1, math.abs(t - 0.5) * 2)
				end
			end,
		},
		{ at = 4.0 },
	}
end

----------------------------------------------------------------------------
-- R7 Abyssal
----------------------------------------------------------------------------
local function eye(parent: Instance, x: number): (Frame, Frame)
	local white = frame(parent, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(x, 0.42),
		Size = UDim2.fromScale(0.2, 0),
		BackgroundColor3 = Color3.fromRGB(210, 235, 240),
		ClipsDescendants = true,
	})
	round(white)
	local pupil = frame(white, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.36, 1.2),
		BackgroundColor3 = INK,
	})
	round(pupil)
	local glint = frame(pupil, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.35, 0.3),
		Size = UDim2.fromScale(0.25, 0.12),
		BackgroundColor3 = Color3.fromRGB(60, 220, 255),
	})
	round(glint)
	return white, pupil
end

local function abyssal(ctx: Ctx): { any }
	local g, cc = ctx.gui, ctx.cc
	local dark = frame(g, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = INK, BackgroundTransparency = 1 })
	local eyes = {}
	for _, x in { 0.32, 0.68 } do
		local w, p = eye(g, x)
		table.insert(eyes, { w = w, p = p })
	end
	local text = label(g, "SOMETHING IS WATCHING", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.74),
		Size = UDim2.fromScale(0.7, 0.07),
		TextColor3 = Color3.fromRGB(120, 225, 245),
		TextTransparency = 1,
		MaxText = 34,
	})
	local function openness(o: number)
		for _, e in eyes do
			e.w.Size = UDim2.fromScale(0.2, 0.18 * o)
		end
	end
	return {
		{
			at = 0,
			untilT = 0.6,
			update = function(a: number)
				dark.BackgroundTransparency = lerp(1, 0.12, smooth(a))
				cc.Brightness = -0.15 * a
				cc.Saturation = -0.4 * a
			end,
		},
		{
			at = 0.6,
			untilT = 4.2,
			update = function(a: number)
				-- a slow heartbeat: one soft pulse a second, never a flash
				local t = a * 3.6
				local beat = math.max(0, math.sin(t * math.pi * 2)) ^ 6
				dark.BackgroundTransparency = 0.12 + 0.18 * beat
			end,
		},
		{
			at = 1.0,
			untilT = 1.8,
			update = function(a: number)
				openness(smooth(a))
			end,
		},
		{
			at = 1.8,
			untilT = 3.5,
			update = function(a: number)
				local look = math.sin(a * math.pi * 2)
				for _, e in eyes do
					e.p.Position = UDim2.fromScale(0.5 + 0.22 * look, 0.5)
				end
			end,
		},
		{
			at = 2.2,
			untilT = 4.0,
			update = function(a: number)
				text.TextTransparency = 1 - 0.85 * bump(a, 0.3)
			end,
		},
		{
			at = 3.5,
			untilT = 4.2,
			update = function(a: number)
				openness(1 - smooth(a))
			end,
		},
		{
			at = 4.2,
			untilT = 5.0,
			update = function(a: number)
				dark.BackgroundTransparency = lerp(0.12, 1, smooth(a))
				cc.Brightness = -0.15 * (1 - a)
				cc.Saturation = -0.4 * (1 - a)
			end,
		},
	}
end

----------------------------------------------------------------------------
-- R8 Hollow
----------------------------------------------------------------------------
local function hollow(ctx: Ctx): { any }
	local g, cc, rng = ctx.gui, ctx.cc, ctx.rng
	local wash = frame(g, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = GREY, BackgroundTransparency = 1 })
	local outlines = {}
	for i = 1, 5 do
		local f = frame(g, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
		})
		local s = Instance.new("UIStroke")
		s.Color = INK
		s.Thickness = 3
		s.Transparency = 1
		s.Parent = f
		round(f, 18)
		table.insert(outlines, { f = f, s = s, k = i })
	end
	local gravity = label(g, "GRAVITY 0.00 g", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.16),
		Size = UDim2.fromScale(0.4, 0.06),
		Font = Enum.Font.Code,
		TextColor3 = INK,
		TextTransparency = 1,
		MaxText = 26,
	})
	local whispers = {}
	for _, w in { "...hollow...", "...is anyone there...", "...stay...", "...light..." } do
		local l = label(g, w, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(rng:NextNumber(0.2, 0.8), rng:NextNumber(0.3, 0.8)),
			Size = UDim2.fromScale(0.3, 0.05),
			Font = Enum.Font.GothamMedium,
			TextColor3 = INK,
			TextTransparency = 1,
			MaxText = 22,
		})
		table.insert(whispers, { l = l, from = l.Position, delay = rng:NextNumber(0, 0.45) })
	end
	return {
		{
			at = 0,
			untilT = 0.8,
			update = function(a: number)
				local e = smooth(a)
				cc.Saturation = -1 * e
				cc.Contrast = 0.2 * e
				cc.Brightness = -0.1 * e
				wash.BackgroundTransparency = lerp(1, 0.85, e)
			end,
		},
		{
			at = 0.4,
			untilT = 4.4,
			update = function(a: number)
				for _, o in outlines do
					local t = (a * 1.6 + o.k * 0.18) % 1
					o.f.Size = UDim2.fromScale(lerp(1.05, 0.15, t), lerp(1.05, 0.15, t))
					o.s.Transparency = lerp(0.2, 1, t) + (1 - bump(a, 0.12)) * 0.8
				end
			end,
		},
		{
			at = 0.8,
			untilT = 4.4,
			update = function(a: number)
				gravity.TextTransparency = 1 - bump(a, 0.15)
			end,
		},
		{
			at = 1.2,
			untilT = 4.4,
			update = function(a: number)
				for _, w in whispers do
					local t = math.clamp((a - w.delay) / 0.55, 0, 1)
					w.l.TextTransparency = 1 - 0.95 * bump(t, 0.35)
					w.l.Position = w.from + UDim2.fromScale(0.04 * t, -0.05 * t)
				end
			end,
		},
		{
			at = 4.2,
			untilT = 5.0,
			update = function(a: number)
				local e = 1 - smooth(a)
				cc.Saturation = -1 * e
				cc.Contrast = 0.2 * e
				cc.Brightness = -0.1 * e
				wash.BackgroundTransparency = lerp(0.85, 1, smooth(a))
			end,
		},
	}
end

----------------------------------------------------------------------------
-- R9 Null
----------------------------------------------------------------------------
local function null(ctx: Ctx): { any }
	local g, cc, rng = ctx.gui, ctx.cc, ctx.rng
	local black = frame(g, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = BLACK, BackgroundTransparency = 0 })
	local ring = frame(g, {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0, 0),
		BackgroundTransparency = 1,
	})
	round(ring)
	local ringStroke = Instance.new("UIStroke")
	ringStroke.Color = WHITE
	ringStroke.Thickness = 3
	ringStroke.Transparency = 1
	ringStroke.Parent = ring
	local aspect = Instance.new("UIAspectRatioConstraint")
	aspect.Parent = ring

	-- the drone's light, in pieces
	local pieces = {}
	for i = 1, 10 do
		local p = frame(g, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Size = UDim2.fromScale(0.035, 0.06),
			BackgroundColor3 = WHITE,
			BackgroundTransparency = 1,
			Rotation = rng:NextNumber(0, 90),
		})
		local ang = (i / 10) * math.pi * 2 + rng:NextNumber(-0.2, 0.2)
		table.insert(
			pieces,
			{ f = p, dir = Vector2.new(math.cos(ang), math.sin(ang)), dist = rng:NextNumber(0.12, 0.3) }
		)
	end

	-- creatures crawling in from the edges: dark shapes with two pale eyes
	local crawlers = {}
	for i = 1, 8 do
		local side = (i - 1) % 4
		local along = rng:NextNumber(0.15, 0.85)
		local from = if side == 0
			then Vector2.new(-0.1, along)
			elseif side == 1 then Vector2.new(1.1, along)
			elseif side == 2 then Vector2.new(along, -0.12)
			else Vector2.new(along, 1.12)
		local to = from:Lerp(Vector2.new(0.5, 0.5), rng:NextNumber(0.22, 0.36))
		local c = frame(g, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(from.X, from.Y),
			Size = UDim2.fromScale(0.12, 0.18),
			BackgroundColor3 = Color3.fromRGB(16, 16, 22),
		})
		round(c)
		-- a pale rim, or the dark body vanishes against the dark screen and only the eyes show
		local rim = Instance.new("UIStroke")
		rim.Color = Color3.fromRGB(200, 205, 225)
		rim.Thickness = 2
		rim.Transparency = 0.45
		rim.Parent = c
		for _, ex in { 0.35, 0.65 } do
			local e = frame(c, {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(ex, 0.4),
				Size = UDim2.fromScale(0.16, 0.13),
				BackgroundColor3 = WHITE,
			})
			round(e)
		end
		table.insert(crawlers, { f = c, from = from, to = to, delay = rng:NextNumber(0, 0.35) })
	end

	-- the colossal one rising from below
	local giant = frame(g, {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 1.05),
		Size = UDim2.fromScale(1.3, 1.1),
		BackgroundColor3 = Color3.fromRGB(10, 10, 12),
	})
	round(giant)
	local giantStroke = Instance.new("UIStroke")
	giantStroke.Color = WHITE
	giantStroke.Thickness = 2
	giantStroke.Transparency = 0.6
	giantStroke.Parent = giant
	local giantEyes = {}
	for _, ex in { 0.38, 0.62 } do
		local e = frame(giant, {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(ex, 0.14),
			Size = UDim2.fromScale(0.05, 0),
			BackgroundColor3 = WHITE,
		})
		round(e)
		table.insert(giantEyes, e)
	end

	local title = label(g, "YOU HAVE ENTERED THE NULL", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.3),
		Size = UDim2.fromScale(0.86, 0.1),
		MaxVisibleGraphemes = 0,
		MaxText = 52,
	})
	local stroke = Instance.new("UIStroke")
	stroke.Color = BLACK
	stroke.Thickness = 2
	stroke.Parent = title

	local total = utf8.len(title.Text) or #title.Text
	return {
		-- 0-2.2: nothing at all
		{
			at = 0,
			run = function()
				cc.Saturation = -1
			end,
		},
		{
			at = 2.2,
			untilT = 3.0,
			update = function(a: number)
				ring.Size = UDim2.fromScale(lerp(0.02, 0.5, smooth(a)), lerp(0.02, 0.5, smooth(a)))
				ringStroke.Transparency = lerp(0.1, 1, a)
			end,
		},
		{
			at = 2.8,
			untilT = 4.6,
			update = function(a: number)
				for _, p in pieces do
					local e = smooth(a)
					p.f.BackgroundTransparency = lerp(0.05, 0.35, e)
					p.f.Position = UDim2.fromScale(0.5 + p.dir.X * p.dist * e, 0.5 + p.dir.Y * p.dist * e)
					p.f.Rotation += 2
				end
			end,
		},
		{
			at = 4.6,
			untilT = 5.6,
			update = function(a: number)
				for _, p in pieces do
					local e = 1 - smooth(a)
					p.f.Position = UDim2.fromScale(0.5 + p.dir.X * p.dist * e, 0.5 + p.dir.Y * p.dist * e)
					p.f.BackgroundTransparency = if a >= 1 then 1 else 0.35 * e
				end
			end,
		},
		{
			at = 5.0,
			untilT = 7.6,
			update = function(a: number)
				black.BackgroundTransparency = lerp(0, 0.35, smooth(a))
				for _, c in crawlers do
					local t = smooth(math.clamp((a - c.delay) / 0.65, 0, 1))
					local p = c.from:Lerp(c.to, t)
					c.f.Position = UDim2.fromScale(p.X, p.Y)
				end
			end,
		},
		{
			at = 6.4,
			untilT = 8.4,
			update = function(a: number)
				giant.Position = UDim2.fromScale(0.5, lerp(1.05, 0.55, smooth(a)))
			end,
		},
		{
			at = 7.9,
			untilT = 8.5,
			update = function(a: number)
				for _, e in giantEyes do
					e.Size = UDim2.fromScale(0.05, 0.05 * smooth(a))
				end
			end,
		},
		{
			at = 7.6,
			untilT = 9.3,
			update = function(a: number)
				title.MaxVisibleGraphemes = math.floor(total * smooth(a) + 0.5)
			end,
		},
		{
			at = 9.3,
			untilT = 10.0,
			update = function(a: number)
				local e = smooth(a)
				black.BackgroundTransparency = lerp(0.35, 1, e)
				giant.BackgroundTransparency = e
				giantStroke.Transparency = lerp(0.6, 1, e)
				title.TextTransparency = e
				stroke.Transparency = e
				for _, c in crawlers do
					c.f.BackgroundTransparency = e
					local rim = c.f:FindFirstChildOfClass("UIStroke")
					if rim then
						rim.Transparency = lerp(0.45, 1, e)
					end
				end
				for _, ge in giantEyes do
					ge.BackgroundTransparency = e
				end
				cc.Saturation = -1 * (1 - e)
			end,
		},
	}
end

local BUILDERS: { [number]: (Ctx) -> { any } } = {
	[6] = prism,
	[7] = abyssal,
	[8] = hollow,
	[9] = null,
}

----------------------------------------------------------------------------
-- playback
----------------------------------------------------------------------------
local function finish(s: { trove: any, done: (() -> ())?, tl: any? })
	if session == s then
		session = nil
	end
	-- Timeline pcalls every step: report what failed instead of a silently frozen step
	local tl = s.tl
	if tl then
		for _, e in tl:errors() do
			warn("[RiftCinematic] step failed: " .. tostring(e))
		end
		s.tl = nil
	end
	s.trove:Clean()
	local done = s.done
	s.done = nil
	if done then
		task.spawn(done)
	end
end

function RiftCinematicController.play(index: number, onDone: (() -> ())?)
	local build = if type(index) == "number" then BUILDERS[index] else nil
	if not build then
		if onDone then
			task.spawn(onDone)
		end
		return
	end
	RiftCinematicController.stop()
	local trove = Trove.new()
	local gui = Instance.new("ScreenGui")
	gui.Name = "RiftCinematic"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = UiLayers.Cinematic
	trove:Add(gui)
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Name = "RiftCinematicCC"
	trove:Add(cc)
	cc.Parent = Lighting
	local ctx: Ctx = { gui = gui, cc = cc, trove = trove, rng = Random.new() }
	local ok, steps = pcall(build, ctx)
	local s: { trove: any, done: (() -> ())?, tl: any? } = { trove = trove, done = onDone, tl = nil }
	session = s
	if not ok then
		warn("[RiftCinematic] build failed: " .. tostring(steps))
		finish(s)
		return
	end
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local tl = Timeline.new(steps)
	s.tl = tl
	tl:onDone(function()
		task.defer(finish, s)
	end)
	trove:Connect(RunService.RenderStepped, function(dt: number)
		if session == s then
			tl:advance(dt)
		end
	end)
end

-- ends a running cinematic at once (its onDone still runs, as for a finished one)
function RiftCinematicController.stop()
	local s = session
	if s then
		finish(s)
	end
end

function RiftCinematicController.isPlaying(): boolean
	return session ~= nil
end

function RiftCinematicController.start()
	if not RunService:IsStudio() then
		return
	end
	ReplicatedStorage:GetAttributeChangedSignal("DebugRiftCinematic"):Connect(function()
		local v = ReplicatedStorage:GetAttribute("DebugRiftCinematic")
		-- Studio only; never cut a real rift's cinematic short
		if type(v) == "number" and BUILDERS[v] and not session then
			RiftCinematicController.play(v)
		end
	end)
end

return RiftCinematicController
