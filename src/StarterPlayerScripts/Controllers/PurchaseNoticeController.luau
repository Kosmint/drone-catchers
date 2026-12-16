--!strict
-- PurchaseNoticeController (#769): tells the buyer what a purchase did (a toast, works with the
-- Shop closed or open). The text comes from Shared/PurchaseNotice; the server fires
-- PurchaseGranted only after the receipt is recorded.
-- The toast has its own ScreenGui at UiLayers.Popup: above every panel (Shop, Daily Rewards,
-- Welcome Back), under the cinematics. The coin and skin notices reuse PurchaseNoticeController.show.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local PurchaseNotice = require(Shared.PurchaseNotice)
local PurchaseFxController = require(script.Parent.PurchaseFxController)
local CatchCardController = require(script.Parent.CatchCardController)
local UiLayers = require(script.Parent.UiLayers)
local PanelLayout = require(script.Parent.PanelLayout)
local Trove = require(ReplicatedStorage.Shared.Util.Trove)

local PANEL = Color3.fromRGB(11, 18, 32)
local FG = Color3.fromRGB(237, 244, 255)
local CYAN = Color3.fromRGB(57, 213, 255)
local POP = TweenInfo.new(0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FADE_OUT = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local SHOW_SECONDS = 4.5
local MAX_STACK = 3
local CARD_MIN_WAIT = 0.6 -- seconds: lets the catch card request arrive first
local CARD_POLL = 0.4
local CARD_MAX_WAIT = 20 -- never hold a toast longer than this

local PurchaseNoticeController = {}

local holder: Frame? = nil
-- toasts on screen by frame: the text, a restart counter and whether the fade-out has begun
local live: { [Frame]: { text: string, gen: number, fading: boolean } } = {}
local noticeGui: ScreenGui? = nil
local scaleTrove = Trove.new()
local FALLBACK_BOTTOM = 90 -- logical px above the bottom when LAUNCH isn't on screen (flight)
local LAUNCH_GAP = 12 -- logical px between the toast stack and the LAUNCH block
local LAUNCH_BLOCK = { "Launch", "LaunchSub", "ChapterPicker" } -- HUD.Base children the stack stays above

-- logical px from the bottom of the notice gui to keep free: the top of the highest visible
-- LAUNCH-block part (read from the HUD when a toast shows) plus the gap
local function bottomOffset(): number
	local gui = noticeGui
	local playerGui = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local scale = gui and gui:FindFirstChildOfClass("UIScale")
	local hud = playerGui and playerGui:FindFirstChild("HUD")
	local base = hud and hud:FindFirstChild("Base")
	if not (gui and scale and base) or scale.Scale <= 0 then
		return FALLBACK_BOTTOM
	end
	local top: number? = nil
	for _, name in LAUNCH_BLOCK do
		local o = base:FindFirstChild(name)
		if o and o:IsA("GuiObject") and o.Visible and o.AbsoluteSize.Y > 0 then
			local y = o.AbsolutePosition.Y
			if top == nil or y < top then
				top = y
			end
		end
	end
	if top == nil then
		return FALLBACK_BOTTOM
	end
	local fromBottom = (gui.AbsolutePosition.Y + gui.AbsoluteSize.Y - top) / scale.Scale
	return math.max(fromBottom + LAUNCH_GAP, LAUNCH_GAP)
end

local function getHolder(): Frame
	if holder ~= nil and holder.Parent ~= nil then
		return holder
	end
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local gui = Instance.new("ScreenGui")
	gui.Name = "PurchaseNotice"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = UiLayers.Popup
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = playerGui
	PanelLayout.bindScale(gui, scaleTrove)
	noticeGui = gui
	local frame = Instance.new("Frame")
	frame.Name = "Toasts"
	frame.AnchorPoint = Vector2.new(0.5, 1)
	frame.Position = UDim2.new(0.5, 0, 1, -90)
	frame.Size = UDim2.fromScale(0.9, 0)
	frame.AutomaticSize = Enum.AutomaticSize.Y
	frame.BackgroundTransparency = 1
	frame.Parent = gui
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Bottom
	list.Padding = UDim.new(0, 6)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = frame
	local limit = Instance.new("UISizeConstraint")
	limit.MaxSize = Vector2.new(560, math.huge)
	limit.Parent = frame
	holder = frame
	return frame
end

function PurchaseNoticeController.show(text: string, color: Color3?)
	local accent = color or CYAN
	local parent = getHolder()
	parent.Position = UDim2.new(0.5, 0, 1, -bottomOffset())
	-- same text already on screen (not fading yet): restart its time instead of stacking a copy
	for frame, st in live do
		if st.text == text and not st.fading and frame.Parent == parent then
			st.gen += 1
			local gen = st.gen
			local sc = frame:FindFirstChildOfClass("UIScale")
			if sc then
				sc.Scale = 0.85
				TweenService:Create(sc, POP, { Scale = 1 }):Play()
			end
			task.delay(SHOW_SECONDS, function()
				if frame.Parent and st.gen == gen and not st.fading then
					st.fading = true
					if sc then
						TweenService:Create(sc, FADE_OUT, { Scale = 0 }):Play()
					end
					task.wait(0.45)
					frame:Destroy()
				end
			end)
			return
		end
	end
	local t = Instance.new("Frame")
	t.BackgroundColor3 = PANEL
	t.BackgroundTransparency = 0.08
	t.BorderSizePixel = 0
	t.Size = UDim2.fromScale(1, 0)
	t.AutomaticSize = Enum.AutomaticSize.Y
	t.Parent = parent
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = t
	local stroke = Instance.new("UIStroke")
	stroke.Color = accent
	stroke.Transparency = 0.35
	stroke.Thickness = 1.5
	stroke.Parent = t
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.PaddingTop = UDim.new(0, 9)
	pad.PaddingBottom = UDim.new(0, 9)
	pad.Parent = t
	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.Size = UDim2.fromScale(1, 0)
	lbl.AutomaticSize = Enum.AutomaticSize.Y
	lbl.Font = Enum.Font.GothamBold
	lbl.TextSize = 18
	lbl.TextWrapped = true
	lbl.Text = text
	lbl.TextColor3 = accent:Lerp(FG, 0.3)
	lbl.Parent = t
	local scale = Instance.new("UIScale")
	scale.Scale = 0.65
	scale.Parent = t
	TweenService:Create(scale, POP, { Scale = 1 }):Play()
	local st = { text = text, gen = 0, fading = false }
	live[t] = st
	t.Destroying:Once(function()
		live[t] = nil
	end)
	task.delay(SHOW_SECONDS, function()
		if t.Parent and st.gen == 0 and not st.fading then
			st.fading = true
			TweenService:Create(scale, FADE_OUT, { Scale = 0 }):Play()
			task.wait(0.45)
			t:Destroy()
		end
	end)
	local frames: { Instance } = {}
	for _, c in parent:GetChildren() do
		if c:IsA("Frame") then
			table.insert(frames, c)
		end
	end
	if #frames > MAX_STACK then
		frames[1]:Destroy()
	end
end

function PurchaseNoticeController.start()
	Net.on("PurchaseGranted", function(payload: unknown)
		if type(payload) ~= "table" then
			return
		end
		local info = payload :: { key: unknown, equipped: unknown, coins: unknown, late: unknown }
		local text = PurchaseNotice.message(info.key, info.equipped, info.coins)
		if text ~= nil then
			if info.late == true then
				-- catch cards queue: wait until none is open or queued (with a timeout)
				task.spawn(function()
					task.wait(CARD_MIN_WAIT)
					local waited = CARD_MIN_WAIT
					while CatchCardController.isBusy() and waited < CARD_MAX_WAIT do
						task.wait(CARD_POLL)
						waited += CARD_POLL
					end
					PurchaseNoticeController.show(text)
				end)
			else
				PurchaseNoticeController.show(text)
			end
		end
		local coins = PurchaseNotice.coinAmount(info.coins)
		if coins ~= nil then
			PurchaseFxController.coinBurst(coins)
		end
	end)
end

return PurchaseNoticeController
