--!strict
-- WelcomeBackController (Stage 5 #176): the "Welcome back" card for offline earnings, and a small
-- base toast for the server's "Notify" messages (e.g. "Storage full: 3 creatures sold for 450 coins").
--
-- The server has already paid the offline coins when "OfflineEarnings"(coins, seconds, capSeconds)
-- arrives; the card only tells the player. The cap is the server's (boosts, research, Sky Garden);
-- an owned Sky Garden adds a "Sky Garden +1 h" note to it (#430). COLLECT (or Close) shuts it with a
-- coin burst toward the coin counter.
-- Mission Control look (colours/fonts from HUDController). Touch targets are >= 68 logical px, so
-- they stay >= 44 px at the 0.65 phone UIScale.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Balance = require(Shared.Config.Balance)
local Expansions = require(Shared.Config.Expansions)
local ExpansionRules = require(Shared.ExpansionRules)
local NumberFormat = require(Shared.Util.NumberFormat)
local ToastQueue = require(Shared.ToastQueue)
local WelcomeBackRules = require(Shared.WelcomeBackRules)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local LaunchEvents = require(Controllers.LaunchEvents)
local ModalState = require(script.Parent.ModalState)
local UiLayers = require(script.Parent.UiLayers)

local WelcomeBackController = {}

-- Mission Control colours (same as HUDController)
local C = {
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	amber = Color3.fromRGB(255, 184, 77),
	amberDark = Color3.fromRGB(60, 38, 8),
	gold = Color3.fromRGB(255, 214, 92),
}
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local TOAST_SECONDS = 4
local BURST_COINS = 14

local gui: ScreenGui? = nil
local card: Frame? = nil
local amountLabel: TextLabel? = nil
local bodyLabel: TextLabel? = nil
local awayLabel: TextLabel? = nil
local collectBtn: TextButton? = nil
local toast: Frame? = nil
local toastLabel: TextLabel? = nil
local toastScaleRef: UIScale? = nil
local closing = false

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function corner(parent: Instance, r: number)
	make("UICorner", { CornerRadius = UDim.new(0, r) }, parent)
end

local function hoursText(seconds: number): string
	local h = seconds / 3600
	return if h == math.floor(h) then string.format("%d h", h) else NumberFormat.duration(seconds)
end

-- "3 h max · Sky Garden +1 h": the server's cap (the base one if it sent none), and every owned
-- expansion that adds to it
local function capText(capSeconds: number?): string
	local text = hoursText(capSeconds or Balance.economy.offlineCapSeconds) .. " max"
	local data = DataController.get()
	for _, id in ExpansionRules.ownedList(data) do
		local e = Expansions.byId[id]
		if e.offlineCap > 0 then
			text ..= string.format(" · %s +%s", e.name, hoursText(e.offlineCap))
		end
	end
	return text
end

----------------------------------------------------------------------------
-- coin burst (screen space, outside the UIScale so it can reach the HUD's coin counter)
----------------------------------------------------------------------------
local function coinBurst(sg: ScreenGui, from: Vector2)
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	-- the HUD wallet sits top-right (272 x 88 logical, 16 px from the edge, under the HUD's UIScale);
	-- aim at its coin line
	local s = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.65, 1.25)
	local target = Vector2.new(vp.X - (16 + 136) * s, (12 + 43) * s)
	local layer = make("Frame", {
		Name = "CoinBurst",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 20,
	}, sg)
	for i = 1, BURST_COINS do
		local coin = make("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(from.X, from.Y),
			Size = UDim2.fromOffset(22, 22),
			BackgroundColor3 = C.gold,
			BorderSizePixel = 0,
			ZIndex = 21,
		}, layer)
		corner(coin, 11)
		make("UIStroke", { Color = C.amber, Thickness = 2 }, coin)
		local angle = (i / BURST_COINS) * math.pi * 2 + math.random() * 0.4
		local dist = 50 + math.random() * 60
		local scatter = from + Vector2.new(math.cos(angle), math.sin(angle)) * dist
		local out = TweenService:Create(
			coin,
			TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ Position = UDim2.fromOffset(scatter.X, scatter.Y) }
		)
		local fly =
			TweenService:Create(coin, TweenInfo.new(0.45 + i * 0.025, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
				Position = UDim2.fromOffset(target.X, target.Y),
				Size = UDim2.fromOffset(12, 12),
				BackgroundTransparency = 0.3,
			})
		out.Completed:Once(function()
			fly:Play()
		end)
		out:Play()
	end
	task.delay(1.2, function()
		layer:Destroy()
	end)
end

----------------------------------------------------------------------------
-- build
----------------------------------------------------------------------------
local function close()
	local sg, c = gui, card
	if not sg or not c or not c.Visible or closing then
		return
	end
	closing = true
	AudioController.play("Click")
	local btn = collectBtn
	local from = if btn then btn.AbsolutePosition + btn.AbsoluteSize / 2 else c.AbsolutePosition + c.AbsoluteSize / 2
	coinBurst(sg, from)
	c.Visible = false
	ModalState.uncover("welcomeBack")
	closing = false
end

-- #885: keep the toast between the HUD buttons (left) and the wallet (right). Measured when a toast
-- is shown and when the viewport changes; hidden or missing pieces are ignored.
local function visibleGui(inst: Instance?): GuiObject?
	if inst and inst:IsA("GuiObject") and inst.Visible then
		return inst
	end
	return nil
end

local function fitToast()
	local t, sc = toast, toastScaleRef
	local cam = workspace.CurrentCamera
	if not t or not sc or not cam then
		return
	end
	local pg = Players.LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then
		return
	end
	local shopGui = pg:FindFirstChild("ShopButton")
	local shop = visibleGui(shopGui and shopGui:FindFirstChild("ShopButton"))
	local hud = pg:FindFirstChild("HUD")
	local base = visibleGui(hud and hud:FindFirstChild("Base"))
	local wallet = visibleGui(base and base:FindFirstChild("Wallet"))
	local buttonsRight = if shop then shop.AbsolutePosition.X + shop.AbsoluteSize.X else nil
	local walletLeft = if wallet then wallet.AbsolutePosition.X else nil
	local w = WelcomeBackRules.toastWidth(cam.ViewportSize.X, buttonsRight, walletLeft, sc.Scale)
	t.Size = UDim2.fromOffset(w, t.Size.Y.Offset)
end

local function build(): ScreenGui
	local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
	local sg = make("ScreenGui", {
		Name = "WelcomeBack",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = UiLayers.Panel,
	}, pg)

	-- everything that scales lives in Root; the coin burst sits beside it in screen pixels
	local root = make("Frame", {
		Name = "Root",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(1280, 720),
	}, sg)
	local uiScale = make("UIScale", { Scale = 1 }, root)

	local panel = make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(500, 360),
		BackgroundColor3 = C.panelTop,
		BorderSizePixel = 0,
		Active = true, -- taps on the card never reach HUD buttons underneath
		Visible = false,
	}, root)
	corner(panel, 16)
	make("UIStroke", { Color = C.amber, Thickness = 2, Transparency = 0.2 }, panel)
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }, panel)
	card = panel

	make("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 20),
		Size = UDim2.new(1, -116, 0, 34),
		Font = FONT_HEAVY,
		Text = "WELCOME BACK!",
		TextColor3 = C.cyan,
		TextSize = 30,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)

	local closeBtn = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 8),
		Size = UDim2.fromOffset(68, 68),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = FONT,
		Text = "X",
		TextColor3 = C.muted,
		TextSize = 26,
		AutoButtonColor = true,
	}, panel)
	corner(closeBtn, 12)
	closeBtn.Activated:Connect(close)

	-- the amount: a coin and the big number
	local coin = make("Frame", {
		Name = "Coin",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromOffset(24, 118),
		Size = UDim2.fromOffset(54, 54),
		BackgroundColor3 = C.gold,
		BorderSizePixel = 0,
	}, panel)
	corner(coin, 27)
	make("UIStroke", { Color = C.amber, Thickness = 3 }, coin)
	make("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = FONT_HEAVY,
		Text = "C",
		TextColor3 = C.amberDark,
		TextSize = 28,
	}, coin)
	amountLabel = make("TextLabel", {
		Name = "Amount",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromOffset(92, 118),
		Size = UDim2.new(1, -116, 0, 56),
		Font = FONT_HEAVY,
		Text = "+0",
		TextColor3 = C.amber,
		TextSize = 48,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)

	bodyLabel = make("TextLabel", {
		Name = "Body",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 156),
		Size = UDim2.new(1, -48, 0, 56),
		Font = FONT_BODY,
		Text = "",
		TextColor3 = C.fg,
		TextSize = 20,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, panel)
	awayLabel = make("TextLabel", {
		Name = "Away",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(24, 214),
		Size = UDim2.new(1, -48, 0, 22),
		Font = FONT_BODY,
		Text = "",
		TextColor3 = C.muted,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, panel)

	local btn = make("TextButton", {
		Name = "Collect",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -22),
		Size = UDim2.fromOffset(260, 72),
		BackgroundColor3 = C.amber,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "COLLECT",
		TextColor3 = C.amberDark,
		TextSize = 30,
		AutoButtonColor = true,
	}, panel)
	corner(btn, 14)
	btn.Activated:Connect(close)
	collectBtn = btn

	-- base toast (Notify): top centre, under the HUD's top row. Its own ScreenGui just under the
	-- HUD (the card's gui is a panel layer; the toast must never cover the results card)
	local toastGui = make("ScreenGui", {
		Name = "NotifyToast",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = UiLayers.HudToast,
	}, pg)
	local toastRoot = make("Frame", {
		Name = "Root",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(1280, 720),
	}, toastGui)
	local toastScale = make("UIScale", { Scale = 1 }, toastRoot)
	local t = make("Frame", {
		Name = "Toast",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 112),
		Size = UDim2.fromOffset(560, 56),
		BackgroundColor3 = C.panelTop,
		BorderSizePixel = 0,
		Visible = false,
	}, toastRoot)
	corner(t, 12)
	make("UIStroke", { Color = C.amber, Thickness = 2, Transparency = 0.2 }, t)
	toastLabel = make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 0),
		Size = UDim2.new(1, -32, 1, 0),
		Font = FONT,
		Text = "",
		TextColor3 = C.fg,
		TextSize = 20,
		TextWrapped = true,
	}, t)
	toast = t
	toastScaleRef = toastScale

	-- same scaling rule as the HUD / Settings panel; Root always covers the screen
	local function rescale()
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local vp = cam.ViewportSize
		local s = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.65, 1.25)
		uiScale.Scale = s
		root.Size = UDim2.fromOffset(vp.X / s, vp.Y / s)
		toastScale.Scale = s
		toastRoot.Size = root.Size
		task.defer(fitToast)
	end
	local camConn: RBXScriptConnection? = nil
	local function watchCamera()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		local cam = workspace.CurrentCamera
		if cam then
			camConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
		end
		rescale()
	end
	watchCamera()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	return sg
end

local function ensureGui(): ScreenGui
	local existing = gui
	if existing then
		return existing
	end
	local sg = build()
	gui = sg
	return sg
end

----------------------------------------------------------------------------
-- events
----------------------------------------------------------------------------
local function showWelcome(coins: number, seconds: number, capSeconds: number?)
	ensureGui()
	if not card or not amountLabel or not bodyLabel or not awayLabel then
		return
	end
	local short = NumberFormat.short(coins)
	amountLabel.Text = "+" .. short
	bodyLabel.Text =
		string.format("Your creatures earned %s coins while you were away (%s).", short, capText(capSeconds))
	awayLabel.Text = string.format(
		"Away %s  ·  offline pays %d%%",
		NumberFormat.duration(seconds),
		math.floor(Balance.economy.offlineRate * 100 + 0.5)
	)
	card.Visible = true
	ModalState.cover("welcomeBack") -- LAUNCH and the CH tabs hide under the card (phone test E1)
	AudioController.play("Click")
end

-- #872: the toast layer sits under the panels, so a toast waits in the queue while any window covers
-- the base; one loop steps the queue and sets the label
local toastQueue = ToastQueue.new({ seconds = TOAST_SECONDS, seenAfter = 2, settle = 0.4, max = 4 })
local toastLoop = false

local function startToastLoop()
	if toastLoop then
		return
	end
	toastLoop = true
	task.spawn(function()
		while true do
			local dt = task.wait(0.1)
			local text = toastQueue:step(dt, ModalState.isCovered())
			local t, label = toast, toastLabel
			if t and label then
				if text then
					if not t.Visible or label.Text ~= text then
						fitToast()
					end
					label.Text = text
					t.Visible = true
				else
					t.Visible = false
				end
			end
		end
	end)
end

local function showToast(text: string)
	ensureGui()
	toastQueue:push(text)
	startToastLoop()
end

-- a hint that waits in the base toast queue until no window covers the base (#948)
function WelcomeBackController.queueToast(text: string)
	showToast(text)
end

function WelcomeBackController.init()
	-- one window at a time: a station opening or a launch collects the card
	BaseEvents.StationOpened:Connect(close)
	LaunchEvents.ChapterChosen:Connect(close)
	Net.on("OfflineEarnings", function(coins: unknown, seconds: unknown, cap: unknown)
		-- server data, but still check the shape before showing it
		if type(coins) ~= "number" or coins ~= coins or coins <= 0 or coins == math.huge then
			return
		end
		local away = if type(seconds) == "number" and seconds == seconds then math.max(0, seconds) else 0
		-- give the HUD a moment to appear so the card isn't the first thing drawn on a blank screen
		local capSeconds = if type(cap) == "number" and cap == cap and cap > 0 and cap < math.huge then cap else nil
		if WelcomeBackRules.shouldShowCard(away) then
			task.delay(1.5, showWelcome, coins, away, capSeconds)
		else
			-- short absence (reconnect, server hop): a small toast, never the modal over LAUNCH
			local n = WelcomeBackRules.toastCoins(coins)
			if n then
				task.delay(1.5, showToast, "+" .. NumberFormat.coins(n) .. " while you were away")
			end
		end
	end)
	Net.on("Notify", function(text: unknown)
		if type(text) == "string" and #text > 0 then
			showToast(string.sub(text, 1, 160))
		end
	end)
end

return WelcomeBackController
