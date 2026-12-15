--!strict
-- SkinBayController (Stage 12 #622): the Skin Bay panel (plan/01_ARCHITECTURE.md §4d).
-- Opens from the ProximityPrompt "SkinBayPrompt" on Workspace.Base.SkinBay.Prompt (a lead Studio
-- station; this only finds it, it builds no scenery; if it does not exist yet nothing happens).
--   * two tabs, Rockets and Drones; one card per skin (Shared/SkinBayView): owned / equipped,
--     buy with coins (BuySkin), equip (EquipSkin), or the source hint for achievement / event skins
--   * Robux skins show their price and a disabled COMING SOON while their Config/Monetization
--     product is off sale or id 0 (no fake buy buttons); on sale, R$ N BUY opens the Roblox checkout
--     on a tap only (#730) and MonetizationService grants the skin (the card redraws from "skins")
--   * the server decides; every reply reason is shown as a readable line (SkinBayView.reasonText)
--   * the cards redraw live from DataController ("skins", "coins")
-- Closes via X / Esc / B only (PanelClose). The effects themselves are SkinFx's.

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local PanelClose = require(Shared.Util.PanelClose)
local Trove = require(Shared.Util.Trove)
local NumberFormat = require(Shared.Util.NumberFormat)
local SkinBayView = require(Shared.SkinBayView)
local Skins = require(Shared.Config.Skins)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PanelLayout = require(Controllers.PanelLayout)
local UiLayers = require(Controllers.UiLayers)

local player = Players.LocalPlayer

local SkinBayController = {}

local STATION_ID = "SkinBay"
local PROMPT_NAME = "SkinBayPrompt"

local C = {
	panel = Color3.fromRGB(14, 20, 30),
	inset = Color3.fromRGB(22, 32, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 170, 190),
	green = Color3.fromRGB(94, 214, 120),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	cyan = Color3.fromRGB(79, 216, 255),
	disabled = Color3.fromRGB(36, 52, 70),
}

local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local isBusy = false
local pendingProduct: number? = nil -- the Robux skin product whose checkout is open (#730)
local tab = "rocket"
local hooked: { [ProximityPrompt]: boolean } = {}

local walletLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil
local listScroll: ScrollingFrame? = nil
local tabButtons: { [string]: TextButton } = {}
local panelScale: UIScale? = nil

-- phone (PanelLayout scale below 0.75, as in MarketController): bigger card text (#715)
local function isCompact(): boolean
	return panelScale ~= nil and panelScale.Scale < 0.75
end

local function make(class: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(class)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if children then
		for _, c in children do
			c.Parent = inst
		end
	end
	return inst
end

local function corner(r: number): Instance
	return make("UICorner", { CornerRadius = UDim.new(0, r) })
end

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function setStatus(text: string, color: Color3)
	if statusLabel then
		statusLabel.Text = text
		statusLabel.TextColor3 = color
	end
end

local function request(remote: string, message: string, ...: any)
	if isBusy then
		return
	end
	isBusy = true
	local args = { ... }
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke(remote, table.unpack(args))
		end)
		isBusy = false
		if ok and typeof(res) == "table" and res.ok then
			setStatus(message, C.green)
		else
			setStatus(SkinBayView.reasonText(if ok and typeof(res) == "table" then res.reason else nil), C.danger)
		end
		-- the redraw comes from the server's DataChanged "skins"; this keeps it right if that is late
		if isOpen then
			SkinBayController.refresh()
		end
	end)
end

-- Robux skin: open the Roblox checkout on a tap (never automatically); the grant comes from
-- MonetizationService's ProcessReceipt and the card redraws from DataController "skins"
local function promptRobux(skinId: string)
	local skin = Skins.byId[skinId]
	local productId = if skin then SkinBayView.productId(skin) else nil
	if not productId then
		return
	end
	pendingProduct = productId
	local ok, err = pcall(function()
		MarketplaceService:PromptProductPurchase(player, productId)
	end)
	if not ok then
		pendingProduct = nil
		warn("[SkinBayController] purchase prompt failed: " .. tostring(err))
		setStatus("Could not open Roblox checkout. Try again.", C.danger)
	end
end

local function buildChip(chip: SkinBayView.EffectChip, order: number, parent: Instance): Frame
	local compact = isCompact()
	local textSize = if compact then 14 else 12
	local labelH = if compact then 18 else 16
	local children: { Instance } = {
		corner(6),
		make("UIStroke", { Color = chip.color, Transparency = 0.45, Thickness = 1 }),
		make("UIPadding", { PaddingLeft = UDim.new(0, 5), PaddingRight = UDim.new(0, 6) }),
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	}
	if chip.slot == "sound" then
		table.insert(
			children,
			label({
				Name = "Icon",
				Text = "\u{266A}",
				TextSize = textSize,
				TextColor3 = chip.color,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, labelH),
				LayoutOrder = 1,
			})
		)
	else
		table.insert(
			children,
			make("Frame", {
				Name = "Dot",
				Size = if compact then UDim2.fromOffset(8, 8) else UDim2.fromOffset(7, 7),
				BackgroundColor3 = chip.color,
				BorderSizePixel = 0,
				LayoutOrder = 1,
			}, { corner(99) })
		)
	end
	table.insert(
		children,
		label({
			Name = "Label",
			Text = chip.label,
			TextSize = textSize,
			TextColor3 = C.fg,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, labelH),
			LayoutOrder = 2,
		})
	)
	return make("Frame", {
		Name = "Chip_" .. chip.slot,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, if compact then 20 else 17),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		LayoutOrder = order,
		Parent = parent,
	}, children)
end

local function buildMoreChip(extra: number, parent: Instance): Frame
	local compact = isCompact()
	return make("Frame", {
		Name = "Chip_more",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, if compact then 20 else 17),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		LayoutOrder = 99,
		Visible = false,
		Parent = parent,
	}, {
		corner(6),
		make("UIStroke", { Color = C.muted, Transparency = 0.5, Thickness = 1 }),
		make("UIPadding", { PaddingLeft = UDim.new(0, 5), PaddingRight = UDim.new(0, 6) }),
		label({
			Name = "Label",
			Text = "+" .. tostring(extra),
			TextSize = if compact then 14 else 12,
			TextColor3 = C.muted,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, if compact then 18 else 16),
		}),
	})
end

local function showBigPreview(card: SkinBayView.Card, image: string)
	local root = gui
	local panel = if root then root:FindFirstChild("Panel") else nil
	if not panel then
		return
	end
	local old = panel:FindFirstChild("BigPreview")
	if old then
		old:Destroy()
	end
	local overlay: TextButton = make("TextButton", {
		Name = "BigPreview",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 20,
		Parent = panel,
	}, { corner(12) })
	local sc = if panelScale and panelScale.Scale > 0 then panelScale.Scale else 1
	local size = math.min(240, math.max(120, (panel :: GuiObject).AbsoluteSize.Y / sc - 90))
	make("ImageLabel", {
		Name = "Picture",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, -10),
		Size = UDim2.fromOffset(size, size),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Image = image,
		ScaleType = Enum.ScaleType.Crop,
		ZIndex = 21,
		Parent = overlay,
	}, { corner(14), make("UIStroke", { Color = card.tint, Thickness = 2 }) })
	label({
		Text = card.name .. "  (tap to close)",
		TextSize = 14,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -10),
		Size = UDim2.new(1, -20, 0, 20),
		ZIndex = 21,
		Parent = overlay,
	})
	local xBtn: TextButton = make("TextButton", {
		Name = "BigClose",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 8),
		Size = UDim2.fromOffset(44, 44),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBlack,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 18,
		ZIndex = 22,
		Parent = overlay,
	}, { corner(10) })
	overlay.Activated:Connect(function()
		overlay:Destroy()
	end)
	xBtn.Activated:Connect(function()
		overlay:Destroy()
	end)
end

local function buildCard(card: SkinBayView.Card, order: number, parent: Instance)
	local accent = if card.equipped then C.green else card.tint
	-- rows: name / blurb / chips / hint; on a phone the text and chips are bigger, so rows move down
	local compact = isCompact()
	local blurbY = if compact then 23 else 22
	local chipsY = if compact then 41 else 37
	local hintY = if compact then 63 else 55
	local lineH = if compact then 16 else 14
	local smallText = if compact then 13 else 12
	local hasPreview = card.preview ~= nil
	local picSize = if compact then 70 else 64
	local rowH = if hasPreview then picSize + (if compact then 12 else 10) else (if compact then 82 else 72)
	local picSlot = if hasPreview then picSize else 48
	local textX = 10 + picSlot + 10
	local textW = -(textX + 156)
	local row: Frame = make("Frame", {
		Name = card.id,
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Size = UDim2.new(1, -6, 0, rowH),
		LayoutOrder = order,
		Parent = parent,
	}, {
		corner(8),
		make("UIStroke", { Color = accent, Transparency = if card.equipped then 0.1 else 0.6, Thickness = 1.4 }),
	})
	local firstChip = card.chips[1]
	local gradStart = if firstChip then firstChip.color else card.tint
	local gradEnd = if firstChip then firstChip.accent else card.tint
	if card.preview then
		local previewId: string = card.preview
		local pic: ImageButton = make("ImageButton", {
			Name = "Preview",
			Position = UDim2.fromOffset(10, (rowH - picSize) // 2),
			Size = UDim2.fromOffset(picSize, picSize),
			BackgroundColor3 = C.panel,
			BorderSizePixel = 0,
			AutoButtonColor = false,
			Image = previewId,
			ScaleType = Enum.ScaleType.Crop,
			Parent = row,
		}, {
			corner(10),
			make("UIStroke", { Color = card.tint, Thickness = 1.5, Transparency = 0.2 }),
		})
		pic.Activated:Connect(function()
			showBigPreview(card, previewId)
		end)
	else
		make("Frame", {
			Name = "Swatch",
			Position = UDim2.fromOffset(10, (rowH - 48) // 2),
			Size = UDim2.fromOffset(48, 48),
			BackgroundColor3 = Color3.new(1, 1, 1),
			BorderSizePixel = 0,
			BackgroundTransparency = if card.owned then 0 else 0.45,
			Parent = row,
		}, {
			corner(10),
			make("UIGradient", {
				Color = ColorSequence.new(gradStart, gradEnd),
				Rotation = 45,
			}),
		})
	end
	label({
		Text = card.name,
		TextSize = 15,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(textX, 4),
		Size = UDim2.new(1, textW, 0, 18),
		Parent = row,
	})
	label({
		Text = card.blurb,
		Font = Enum.Font.GothamMedium,
		TextSize = smallText,
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(textX, blurbY),
		Size = UDim2.new(1, textW, 0, lineH),
		Parent = row,
	})
	local chipsRow: Frame = make("Frame", {
		Name = "Chips",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		Position = UDim2.fromOffset(textX, chipsY),
		Size = UDim2.new(1, textW, 0, if compact then 20 else 17),
		Parent = row,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	local chipFrames: { Frame } = {}
	local shown = math.min(#card.chips, 4)
	for i = 1, shown do
		table.insert(chipFrames, buildChip(card.chips[i], i, chipsRow))
	end
	if #card.chips > 3 then
		local moreChip = buildMoreChip(#card.chips - 3, chipsRow)
		local fullWidth = 0
		local function fitChips()
			local avail = chipsRow.AbsoluteSize.X
			if avail <= 0 then
				return
			end
			if fullWidth == 0 then
				local total = 0
				for i = 1, shown do
					local w = chipFrames[i].AbsoluteSize.X
					if w <= 0 then
						return
					end
					total += w
				end
				fullWidth = total + (shown - 1) * 4
			end
			local fitsAll = fullWidth <= avail
			if chipFrames[4] then
				chipFrames[4].Visible = fitsAll
			end
			moreChip.Visible = not fitsAll
		end
		chipsRow:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitChips)
		if chipFrames[4] then
			chipFrames[4]:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitChips)
		end
		task.defer(fitChips)
	end
	label({
		Text = card.hint,
		Font = Enum.Font.GothamMedium,
		TextSize = smallText,
		TextColor3 = if card.state == "buy" and not card.enabled then C.amber else C.cyan,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(textX, hintY),
		Size = UDim2.new(1, textW, 0, lineH),
		Parent = row,
	})
	local active = card.enabled and card.action ~= "none"
	local btn: TextButton = make("TextButton", {
		Name = "Action",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -10, 0.5, 0),
		Size = UDim2.fromOffset(136, 44),
		BackgroundColor3 = if card.equipped
			then C.panel
			elseif active then (if card.action == "buy" or card.action == "robux" then C.amber else C.green)
			else C.disabled,
		BorderSizePixel = 0,
		AutoButtonColor = active,
		Font = Enum.Font.GothamBlack,
		Text = card.label,
		TextSize = 13,
		TextWrapped = true,
		TextColor3 = if card.equipped then C.green elseif active then C.panel else C.muted,
		Parent = row,
	}, { corner(8) })
	if active then
		btn.Activated:Connect(function()
			if card.action == "equip" then
				request("EquipSkin", card.name .. " equipped!", card.kind, card.id)
			elseif card.action == "buy" then
				request("BuySkin", card.name .. " is yours!", card.id)
			elseif card.action == "robux" then
				promptRobux(card.id)
			end
		end)
	end
end

function SkinBayController.refresh()
	local data = DataController.get() or {}
	if walletLabel then
		walletLabel.Text = NumberFormat.short(if typeof(data.coins) == "number" then data.coins else 0) .. " coins"
	end
	for kind, btn in tabButtons do
		local on = kind == tab
		btn.BackgroundColor3 = if on then C.cyan else C.inset
		btn.TextColor3 = if on then C.panel else C.muted
	end
	local scroll = listScroll
	if not scroll then
		return
	end
	for _, child in scroll:GetChildren() do
		if not child:IsA("UIListLayout") then
			child:Destroy()
		end
	end
	if not scroll:FindFirstChildOfClass("UIListLayout") then
		make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder, Parent = scroll })
	end
	for i, card in SkinBayView.cards(data, tab) do
		buildCard(card, i, scroll)
	end
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.fromOffset(0, 0)
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	if gui then
		gui.Enabled = false
	end
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	table.clear(tabButtons)
	local sg: ScreenGui = make("ScreenGui", {
		Name = "SkinBayUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)
	local scale = PanelLayout.bindScale(sg, trove)
	panelScale = scale
	local wasCompact = isCompact()
	trove:Connect(scale:GetPropertyChangedSignal("Scale"), function()
		-- rotation / window resize across the phone line: redraw the cards at the other size
		if isCompact() ~= wasCompact then
			wasCompact = isCompact()
			if isOpen then
				SkinBayController.refresh()
			end
		end
	end)
	make("Frame", {
		Name = "Dim",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		Parent = sg,
	})
	PanelClose.bind(trove, close)

	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.92),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		Active = true,
		Parent = sg,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(300, 240), MaxSize = Vector2.new(720, 540) }),
		corner(12),
		make("UIStroke", { Color = C.cyan, Transparency = 0.35, Thickness = 1.8 }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(300, 240), Vector2.new(720, 540))

	label({
		Text = "STATION // SKIN BAY",
		TextSize = 14,
		TextColor3 = C.cyan,
		Size = UDim2.new(0.6, 0, 0, 16),
		Parent = panel,
	})
	label({
		Text = "SKIN BAY",
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		Position = UDim2.fromOffset(0, 16),
		Size = UDim2.new(0.5, 0, 0, 32),
		Parent = panel,
	})
	walletLabel = label({
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 15,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -60, 0, 14),
		Size = UDim2.fromOffset(200, 30),
		Parent = panel,
	})
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(48, 48),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBlack,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 20,
		Parent = panel,
	}, { corner(10) })
	trove:Connect(closeBtn.Activated, close)
	PanelLayout.padHit(closeBtn, close)

	for i, def in { { "rocket", "ROCKETS" }, { "drone", "DRONES" } } do
		local kind = def[1]
		local btn: TextButton = make("TextButton", {
			Name = "Tab_" .. kind,
			Position = UDim2.fromOffset((i - 1) * 126, 54),
			Size = UDim2.fromOffset(120, 34),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBlack,
			Text = def[2],
			TextSize = 14,
			TextColor3 = C.muted,
			Parent = panel,
		}, { corner(8) })
		tabButtons[kind] = btn
		trove:Connect(btn.Activated, function()
			tab = kind
			SkinBayController.refresh()
		end)
	end
	statusLabel = label({
		Text = "",
		TextSize = 13,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(260, 54),
		Size = UDim2.new(1, -260, 0, 34),
		Parent = panel,
	})
	listScroll = make("ScrollingFrame", {
		Name = "Skins",
		Position = UDim2.fromOffset(0, 96),
		Size = UDim2.new(1, 0, 1, -96),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		Parent = panel,
	})
	sg.Parent = player:WaitForChild("PlayerGui")
	return sg
end

function SkinBayController.open()
	if not isAtBase() then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
	setStatus("", C.muted)
	SkinBayController.refresh()
end

function SkinBayController.close()
	close()
end

function SkinBayController.isOpen(): boolean
	return isOpen
end

-- the prompt is lead Studio work: hook it whenever it shows up (never created here)
local function hookPrompt(inst: Instance)
	if not (inst:IsA("ProximityPrompt") and inst.Name == PROMPT_NAME) or hooked[inst] then
		return
	end
	hooked[inst] = true
	inst.Triggered:Connect(function()
		SkinBayController.open()
	end)
	inst.Destroying:Connect(function()
		hooked[inst] = nil
	end)
end

function SkinBayController.start()
	MarketplaceService.PromptProductPurchaseFinished:Connect(
		function(userId: number, productId: number, _isPurchased: boolean)
			if userId ~= player.UserId or productId ~= pendingProduct then
				return
			end
			pendingProduct = nil
			-- the "skin is yours" notice comes from PurchaseGranted, after the server's grant (#772)
			setStatus("", C.muted)
		end
	)

	for _, d in workspace:GetDescendants() do
		hookPrompt(d)
	end
	workspace.DescendantAdded:Connect(hookPrompt)

	task.spawn(function()
		while true do
			task.wait(0.25)
			local atBase = isAtBase()
			for prompt in hooked do
				if prompt.Enabled ~= atBase then
					prompt.Enabled = atBase
				end
			end
			if not atBase and isOpen then
				close()
			end
		end
	end)

	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if isOpen and (key == "skins" or key == "coins") then
			SkinBayController.refresh()
		end
	end)
end

return SkinBayController
