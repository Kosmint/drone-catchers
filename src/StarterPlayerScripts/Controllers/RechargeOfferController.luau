--!strict
-- RechargeOfferController (Stage 12 #650): small mid-flight choice shown when the drone battery
-- hits 0, offering the free Emergency Tow (default, 8 s countdown) next to Instant Recharge (25 R).
--
-- Rules (#609, #650):
--   * Offered only when MonetizationRules.rechargeOffer(entry, 0, rechargesThisRun) is true AND
--     MonetizationRules.visibleFor(entry, paidRandomRestricted) is true.
--   * Never opens PromptProductPurchase automatically: only when the player taps RECHARGE.
--   * Default is the free Emergency Tow: closes itself after 8 s and starts the tow; tapping
--     EMERGENCY TOW starts it at once.
--   * While the Roblox purchase window is open, the 8 s timer pauses; the card then holds up to
--     timeoutExtra - 5 s from the empty battery (the player may be paying), not the 20 s choice cap.
--   * If the purchase is cancelled or fails, the tow starts.
--   * After a successful purchase the player is never towed while the refill can still arrive:
--     the tow button goes and the card waits for BatteryRecharged up to timeoutExtra - 5 s from
--     the empty battery; only then it says the recharge didn't arrive (coins instead) and tows.
--   * Never changes client state on a prompt: ExpeditionController refills only when the server
--     fires BatteryRecharged { runId, battery }.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Balance = require(Shared.Config.Balance)
local Monetization = require(Shared.Config.Monetization)
local ShopCopy = require(Shared.ShopCopy)
local MonetizationRules = require(Shared.MonetizationRules)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local PanelLayout = require(Controllers.PanelLayout)
local UiLayers = require(Controllers.UiLayers)

local player = Players.LocalPlayer

-- Studio-only layout preview flag (never active in live games). Flip to true locally or set
-- workspace:SetAttribute("PreviewRechargeOffer", true) in Studio to lay out / test the choice
-- while Config/Monetization.byKey.InstantRecharge.onSale is false.
local STUDIO_PREVIEW = false

local CHOICE_SECONDS = 8
local PROMPT_MAX_SECONDS = 20
local GIVE_UP_READ_SECONDS = 2.5 -- the "Recharge didn't arrive" line stays readable before the tow

local C = {
	backdrop = Color3.fromRGB(4, 8, 16),
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(154, 176, 210),
	cyan = Color3.fromRGB(57, 213, 255),
	amber = Color3.fromRGB(255, 184, 77),
	amberDark = Color3.fromRGB(28, 18, 4),
	danger = Color3.fromRGB(255, 77, 106),
	towBg = Color3.fromRGB(24, 40, 68),
	disabled = Color3.fromRGB(36, 49, 74),
}

local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium
local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

local RechargeOfferController = {}

local cachedPrice: number? = nil
local activeTrove: any = nil
local activeGui: ScreenGui? = nil

local function getEntry(): Monetization.Entry?
	return Monetization.byKey.InstantRecharge
end

local function isStudioPreview(): boolean
	if not RunService:IsStudio() then
		return false
	end
	return STUDIO_PREVIEW or workspace:GetAttribute("PreviewRechargeOffer") == true
end

local function displayPrice(entry: Monetization.Entry): number
	if cachedPrice and cachedPrice > 0 then
		return cachedPrice
	end
	return entry.priceProposal
end

local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	for k, v in props do
		if k ~= "Parent" then
			(inst :: any)[k] = v
		end
	end
	if children then
		for _, c in children do
			c.Parent = inst
		end
	end
	if props.Parent then
		inst.Parent = props.Parent
	end
	return inst
end

local function corner(r: number): Instance
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function stroke(color: Color3, transp: number, thickness: number?): Instance
	return make("UIStroke", {
		Color = color,
		Transparency = transp,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function buildEmptyBatteryIcon(parent: Instance, pos: UDim2): Frame
	local holder = make("Frame", {
		Name = "BatteryIcon",
		BackgroundTransparency = 1,
		Position = pos,
		Size = UDim2.fromOffset(26, 16),
		Parent = parent,
	})
	make("Frame", {
		Name = "Body",
		BackgroundColor3 = C.danger,
		BackgroundTransparency = 0.85,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(22, 16),
		Parent = holder,
	}, {
		corner(3),
		stroke(C.danger, 0.1, 1.8),
	})
	make("Frame", {
		Name = "Nub",
		BackgroundColor3 = C.danger,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(23, 4),
		Size = UDim2.fromOffset(3, 8),
		Parent = holder,
	}, { corner(1) })
	return holder
end

function RechargeOfferController.init()
	local entry = getEntry()
	if not entry or entry.id <= 0 then
		return
	end
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfo(entry.id, Enum.InfoType.Product)
		end)
		if ok and typeof(info) == "table" then
			local price = (info :: any).PriceInRobux
			if typeof(price) == "number" and price == price and price > 0 then
				cachedPrice = math.floor(price)
			end
		end
	end)
end

function RechargeOfferController.canOffer(rechargesThisRun: number): boolean
	local entry = getEntry()
	if not entry then
		return false
	end
	if not MonetizationRules.rechargeOffer(entry, 0, rechargesThisRun) then
		return false
	end
	if isStudioPreview() then
		return true
	end
	local attr = player:GetAttribute(Monetization.ATTR.randomRestricted)
	local paidRandomRestricted: boolean? = if typeof(attr) == "boolean" then attr else nil
	return MonetizationRules.visibleFor(entry, paidRandomRestricted)
end

function RechargeOfferController.isOpen(): boolean
	return activeGui ~= nil
end

function RechargeOfferController.hide()
	if activeTrove then
		activeTrove:Clean()
		activeTrove = nil
	end
	activeGui = nil
end

function RechargeOfferController.show(onTow: () -> ())
	RechargeOfferController.hide()
	local entry = getEntry()
	if not entry then
		onTow()
		return
	end

	local trove = Trove.new()
	activeTrove = trove

	local settled = false
	trove:Add(function()
		settled = true
	end)
	local function triggerTow()
		if settled then
			return
		end
		settled = true
		RechargeOfferController.hide()
		onTow()
	end

	local sg: ScreenGui = make("ScreenGui", {
		Name = "RechargeOffer",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Card,
	})
	trove:Add(sg)
	activeGui = sg
	PanelLayout.bindScale(sg, trove)

	-- Full-screen backdrop prevents stray taps on flight controls behind the choice.
	make("Frame", {
		Name = "Backdrop",
		BackgroundColor3 = C.backdrop,
		BackgroundTransparency = 0.52,
		BorderSizePixel = 0,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		Active = true,
		ZIndex = 1,
		Parent = sg,
	})

	local card: Frame = make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(540, 224),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.06,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = sg,
	}, {
		corner(12),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.danger, 0.3, 1.8),
	})
	PanelLayout.fit(card, Vector2.new(360, 200), Vector2.new(540, 224), 12)

	-- Top sheen
	local sheen = make("Frame", {
		Name = "AccentLine",
		BackgroundColor3 = C.danger,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 0, 2),
		ZIndex = 3,
		Parent = card,
	})
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.15, 0.1),
			NumberSequenceKeypoint.new(0.85, 0.1),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = sheen,
	})

	-- Header
	buildEmptyBatteryIcon(card, UDim2.fromOffset(22, 24))
	make("TextLabel", {
		Name = "Title",
		BackgroundTransparency = 1,
		Font = FONT_HEAVY,
		Text = "BATTERY EMPTY",
		TextSize = 22,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(58, 18),
		Size = UDim2.new(1, -150, 0, 28),
		ZIndex = 3,
		Parent = card,
	})

	local timerPill: Frame = make("Frame", {
		Name = "TimerPill",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 18),
		Size = UDim2.fromOffset(78, 28),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = card,
	}, {
		corner(6),
		stroke(C.danger, 0.45, 1.2),
	})
	local timerLabel: TextLabel = make("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		Font = FONT_HEAVY,
		Text = string.format("TOW %ds", CHOICE_SECONDS),
		TextSize = 16,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = timerPill,
	})

	-- Subtitle
	local subtitle: TextLabel = make("TextLabel", {
		Name = "Subtitle",
		BackgroundTransparency = 1,
		Font = FONT_BODY,
		Text = "Emergency Tow starts automatically, or recharge once to keep flying.",
		TextSize = 16,
		TextColor3 = C.muted,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(22, 54),
		Size = UDim2.new(1, -44, 0, 40),
		ZIndex = 3,
		Parent = card,
	})

	-- Countdown bar
	local barTrack: Frame = make("Frame", {
		Name = "TimerTrack",
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(22, 104),
		Size = UDim2.new(1, -44, 0, 8),
		ClipsDescendants = true,
		ZIndex = 3,
		Parent = card,
	}, { corner(4) })
	local barFill: Frame = make("Frame", {
		Name = "Fill",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = barTrack,
	}, { corner(4) })

	-- Buttons row (each button 68 logical px tall >= 44 real px at 0.65 phone scale)
	local btnRow: Frame = make("Frame", {
		Name = "Buttons",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 20, 1, -20),
		Size = UDim2.new(1, -40, 0, 68),
		ZIndex = 3,
		Parent = card,
	})

	local towBtn: TextButton = make("TextButton", {
		Name = "EmergencyTow",
		BackgroundColor3 = C.towBg,
		AutoButtonColor = true,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "EMERGENCY TOW (FREE)",
		TextSize = 16,
		TextColor3 = C.fg,
		TextWrapped = true,
		Position = UDim2.fromScale(0, 0),
		Size = UDim2.new(0.5, -7, 1, 0),
		ZIndex = 4,
		Parent = btnRow,
	}, {
		corner(10),
		stroke(C.cyan, 0.25, 1.6),
	})

	local price = displayPrice(entry)
	local rechargeBtn: TextButton = make("TextButton", {
		Name = "InstantRecharge",
		BackgroundColor3 = C.amber,
		AutoButtonColor = true,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "RECHARGE · " .. ShopCopy.priceText(price),
		TextSize = 18,
		TextColor3 = C.amberDark,
		TextWrapped = true,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.5, -7, 1, 0),
		ZIndex = 4,
		Parent = btnRow,
	}, {
		corner(10),
		stroke(Color3.fromRGB(255, 232, 170), 0.2, 1.6),
	})

	-- Pop-in animation on the card
	local cardScale: UIScale = make("UIScale", { Scale = 0.86, Parent = card })
	local popTween = TweenService:Create(cardScale, POP, { Scale = 1 })
	trove:Add(function()
		popTween:Cancel()
	end)
	popTween:Play()

	sg.Parent = player:WaitForChild("PlayerGui")

	-- Timer and purchase state
	local choiceLeft = CHOICE_SECONDS
	local totalElapsed = 0
	local maxHold = math.min(PROMPT_MAX_SECONDS, math.max(CHOICE_SECONDS, Balance.expedition.timeoutExtra - 5))
	-- after a successful purchase: wait for the refill as long as the server can still apply it
	local paidWaitLimit = math.max(maxHold, Balance.expedition.timeoutExtra - 5)
	local prompting = false
	local purchasedWaitUntil: number? = nil
	local giveUpShown = false
	local lastShownSec = CHOICE_SECONDS

	trove:Connect(towBtn.Activated, function()
		triggerTow()
	end)

	trove:Connect(
		MarketplaceService.PromptProductPurchaseFinished,
		function(userId: number, productId: number, isPurchased: boolean)
			if settled or not prompting then
				return
			end
			if userId ~= player.UserId or productId ~= entry.id then
				return
			end
			if not isPurchased then
				-- Purchase cancelled: start the tow right away.
				triggerTow()
				return
			end
			-- Purchase succeeded: the player paid, so never tow them away while the refill can still
			-- arrive. Wait for the server's BatteryRecharged (ExpeditionController hides this card on
			-- it) up to the server's own limit, counted from the empty battery; the tow button goes.
			rechargeBtn.Text = "RECHARGING..."
			subtitle.Text = "Recharging your battery..."
			timerLabel.Text = "WAIT"
			towBtn.Visible = false
			rechargeBtn.AnchorPoint = Vector2.new(0.5, 0)
			rechargeBtn.Position = UDim2.fromScale(0.5, 0)
			purchasedWaitUntil = paidWaitLimit
		end
	)

	trove:Connect(rechargeBtn.Activated, function()
		if settled or prompting then
			return
		end
		if entry.id <= 0 then
			return -- never prompt id == 0
		end
		prompting = true
		rechargeBtn.AutoButtonColor = false
		rechargeBtn.BackgroundColor3 = C.disabled
		rechargeBtn.TextColor3 = C.muted
		rechargeBtn.Text = "WAITING..."
		timerLabel.Text = "PAUSED"
		barFill.BackgroundColor3 = C.amber

		local ok = pcall(function()
			MarketplaceService:PromptProductPurchase(player, entry.id)
		end)
		if not ok then
			triggerTow()
		end
	end)

	trove:Connect(RunService.RenderStepped, function(rawDt: number)
		if settled then
			return
		end
		local dt = math.min(rawDt, 0.25)
		totalElapsed += dt

		if purchasedWaitUntil then
			if totalElapsed >= purchasedWaitUntil and not giveUpShown then
				-- Paid, but no refill by the server's limit: the server's fallback grants coins.
				giveUpShown = true
				rechargeBtn.Text = "NO RECHARGE"
				subtitle.Text = "Recharge didn't arrive. You'll get coins instead."
				trove:Add(task.delay(GIVE_UP_READ_SECONDS, triggerTow))
			end
			return
		end
		-- While the Roblox purchase window is open the player may be paying: hold up to the same
		-- limit as after a purchase, never only the 20 s choice cap (a tow then would lose the run).
		if totalElapsed >= (if prompting then paidWaitLimit else maxHold) then
			triggerTow()
			return
		end

		if not prompting then
			choiceLeft = math.max(0, choiceLeft - dt)
			barFill.Size = UDim2.fromScale(math.clamp(choiceLeft / CHOICE_SECONDS, 0, 1), 1)
			local sec = math.ceil(choiceLeft)
			if sec ~= lastShownSec then
				lastShownSec = sec
				timerLabel.Text = string.format("TOW %ds", math.max(0, sec))
			end
			if choiceLeft <= 0 then
				triggerTow()
			end
		end
	end)
end

return RechargeOfferController
