--!strict
-- RiftClientController (Stage 11 #505): the stand-in rift look while the drone is inside a rift.
-- A soft full-screen tint in the rift rarity's colours, a "RIFT: <name>" title and a seconds
-- counter. ExpeditionController calls show() on RiftOpened and hide() on RiftClosed / run end.
-- PLACEHOLDER: RiftEntranceController (#500) and DroneFeedController (#501) replace show() / hide().

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local UiLayers = require(script.Parent.UiLayers)

local RiftClientController = {}

local TINT_TRANSPARENCY = 0.82 -- the sky and creatures stay readable through it
local FADE = TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local gui: ScreenGui? = nil
local tint: Frame? = nil
local gradient: UIGradient? = nil
local title: TextLabel? = nil
local timer: TextLabel? = nil
local endsAt = 0
local counting: thread? = nil

local function build(): ScreenGui
	local g = Instance.new("ScreenGui")
	g.Name = "RiftOverlay"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.DisplayOrder = UiLayers.ScreenFx
	g.Enabled = false

	local f = Instance.new("Frame")
	f.Name = "Tint"
	f.Size = UDim2.fromScale(1, 1)
	f.BackgroundColor3 = Color3.new(1, 1, 1)
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Parent = g
	local gr = Instance.new("UIGradient")
	gr.Rotation = 90
	gr.Parent = f

	local t = Instance.new("TextLabel")
	t.Name = "Title"
	t.AnchorPoint = Vector2.new(0.5, 0)
	t.Position = UDim2.new(0.5, 0, 0, 64)
	t.Size = UDim2.new(0.6, 0, 0, 44)
	t.BackgroundTransparency = 1
	t.Font = Enum.Font.FredokaOne
	t.TextScaled = true
	t.TextColor3 = Color3.new(1, 1, 1)
	t.TextTransparency = 1
	t.Text = ""
	t.Parent = g
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 2
	stroke.Color = Color3.fromRGB(30, 20, 40)
	stroke.Parent = t
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = 40
	limit.Parent = t

	local c = Instance.new("TextLabel")
	c.Name = "Timer"
	c.AnchorPoint = Vector2.new(0.5, 0)
	c.Position = UDim2.new(0.5, 0, 0, 110)
	c.Size = UDim2.new(0.3, 0, 0, 26)
	c.BackgroundTransparency = 1
	c.Font = Enum.Font.GothamBold
	c.TextScaled = true
	c.TextColor3 = Color3.new(1, 1, 1)
	c.TextTransparency = 1
	c.Text = ""
	c.Parent = g
	local cs = stroke:Clone()
	cs.Thickness = 1.5
	cs.Parent = c

	g.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	gui, tint, gradient, title, timer = g, f, gr, t, c
	return g
end

-- Shows the overlay for a rift named `name` lasting `duration` s; color1 / color2 = its rarity's.
function RiftClientController.show(name: string, duration: number, color1: Color3, color2: Color3?)
	local g = gui or build()
	local f, gr, t, c = tint :: Frame, gradient :: UIGradient, title :: TextLabel, timer :: TextLabel
	gr.Color = ColorSequence.new(color1, color2 or color1)
	f.BackgroundTransparency = 1
	t.Text = "RIFT: " .. name
	t.TextColor3 = color1:Lerp(Color3.new(1, 1, 1), 0.55)
	t.TextTransparency = 1
	c.TextTransparency = 1
	g.Enabled = true
	TweenService:Create(f, FADE, { BackgroundTransparency = TINT_TRANSPARENCY }):Play()
	TweenService:Create(t, FADE, { TextTransparency = 0 }):Play()
	TweenService:Create(c, FADE, { TextTransparency = 0.15 }):Play()
	endsAt = os.clock() + duration
	if not counting then
		counting = task.spawn(function()
			while gui and gui.Enabled do
				c.Text = string.format("%ds", math.max(0, math.ceil(endsAt - os.clock())))
				task.wait(0.25)
			end
			counting = nil
		end)
	end
end

function RiftClientController.hide()
	local g = gui
	if not g or not g.Enabled then
		return
	end
	g.Enabled = false
	if tint then
		tint.BackgroundTransparency = 1
	end
end

return RiftClientController
