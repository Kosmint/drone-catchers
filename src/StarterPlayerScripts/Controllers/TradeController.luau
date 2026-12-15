--!strict
-- TradeController (Stage 7.5 #231, #671): the gift flow and the trade screen, drawn from
-- Shared/TradeView (#670). It only sends the existing remotes (TradeRequest, TradeRespond,
-- TradeSetOffer, TradeConfirm, TradeCancel, GiftOffer, GiftRespond) and listens to TradeState.
-- The server decides everything; this file draws `state` and asks.
--   * Hidden while Config/TradeUi.enabled == false or state.canTrade ~= true.
--   * Entry: SocialController's Players panel calls TradeController.openMenu(target) (TRADE / GIFT).
--   * Gift: picker (one creature) -> SEND GIFT. The receiver gets an Accept / Decline card with a
--     timer bar. "N gifts left today" is shown on the menu and the picker.
--   * Trade screen: your offer left, theirs right (max Trade.maxOfferItems tiles each), your free
--     storage under their side, both confirm states, the countdown on the confirm button.
--   * Picker: virtualized grid (VirtualGrid) of TradeView.pickerRows; locked creatures are greyed
--     with a reason label and are never sent. Creature previews reuse VirtualGrid's per
--     creature id + stage template cache; one ViewportFrame per pooled tile, not per creature.
--   * Close with X / B only (Esc once #726 lands) (PanelClose). On the trade screen and the request / gift cards,
--     closing means cancelling (or declining). No free text anywhere.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Creatures = require(Shared.Config.Creatures)
local EconomyRules = require(Shared.EconomyRules)
local Net = require(Shared.Net)
local PanelClose = require(Shared.Util.PanelClose)
local Rarities = require(Shared.Config.Rarities)
local Signal = require(Shared.Util.Signal)
local Trade = require(Shared.Config.Trade)
local TradeRules = require(Shared.TradeRules)
local TradeUi = require(Shared.Config.TradeUi)
local TradeView = require(Shared.TradeView)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local HUDController = require(Controllers.HUDController)
local PanelLayout = require(Controllers.PanelLayout)
local UiLayers = require(Controllers.UiLayers)
local VirtualGrid = require(Controllers.VirtualGrid)

local player = Players.LocalPlayer

local TradeController = {}
-- (available: boolean) fires when the entry points should show or hide
TradeController.AvailabilityChanged = Signal.new()

local STATION_ID = "Trade"
local TICK_SECONDS = 0.1
local TILE_H = 104
-- trade screen layout (px, inside the 720x520 panel; everything else hangs off these)
local GAP = 8
local SIDE_PAD = 24
local SIDE_TOP = 74
local BTN_H = 68
local BTN_BOTTOM = 12
local CANCEL_W = 170
local STATUS_H = 38 -- tick row 18 + 4 + free-space row 16
local BOX_BOTTOM = BTN_BOTTOM + BTN_H + GAP + STATUS_H + GAP -- from the panel's bottom edge up to the side boxes

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	amber = Color3.fromRGB(255, 184, 77),
	green = Color3.fromRGB(96, 224, 140),
	red = Color3.fromRGB(255, 107, 107),
	disabled = Color3.fromRGB(36, 49, 74),
}
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium
local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

local POSITIVE_NOTICES: { [string]: boolean } = { accepted = true, done = true }

----------------------------------------------------------------------------
-- types / state
----------------------------------------------------------------------------
type Tile = {
	root: TextButton,
	vp: ViewportFrame,
	cam: Camera,
	model: Model?,
	key: string?,
	nameLabel: TextLabel,
	subLabel: TextLabel,
	lockLabel: TextLabel,
	plus: TextLabel,
	check: TextLabel,
	stroke: UIStroke,
	click: ((Tile) -> ())?,
	row: TradeView.PickerRow?,
	uid: string?,
}

type CardUi = {
	frame: Frame,
	bar: Frame,
	timeLabel: TextLabel,
	accept: TextButton,
	decline: TextButton,
	cancel: TextButton,
	id: string,
	total: number,
}

type TradeUiRefs = {
	frame: Frame,
	id: string,
	mine: { Tile },
	theirs: { Tile },
	mineCount: TextLabel,
	theirCount: TextLabel,
	youTick: TextLabel,
	themTick: TextLabel,
	space: TextLabel,
	confirm: TextButton,
	cancel: TextButton,
	partner: TextLabel,
}

local state: TradeView.TradeState? = nil
local available = false
local cardGui: ScreenGui? = nil
local panelGui: ScreenGui? = nil
local lifecycleTrove = Trove.new()
local cardTrove: any = nil
local cardUi: CardUi? = nil
local cardTotals: { [string]: number } = {}
local tradeTrove: any = nil
local tradeRefs: TradeUiRefs? = nil
local menuTrove: any = nil
local pickerTrove: any = nil
local pickerClosedAt = -math.huge -- os.clock() of the last picker close (see panelCloseTrade)
local stationOpen = false
local busy = false

local renderState: () -> ()
local closeMenu: () -> ()
local closePicker: () -> ()

----------------------------------------------------------------------------
-- UI helpers
----------------------------------------------------------------------------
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

local function stroke(color: Color3, transp: number, thickness: number?): UIStroke
	return make("UIStroke", {
		Color = color,
		Transparency = transp,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function makeLabel(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

local function popOnPress(trove: any, btn: GuiButton)
	local s: UIScale = make("UIScale", { Scale = 1, Parent = btn })
	trove:Connect(btn.MouseButton1Down, function()
		s.Scale = 0.92
		TweenService:Create(s, POP, { Scale = 1 }):Play()
	end)
end

local function actionButton(props: { [string]: any }, accent: Color3): TextButton
	props.AutoButtonColor = false
	props.BackgroundColor3 = props.BackgroundColor3 or C.inset
	props.BorderSizePixel = 0
	props.Font = props.Font or FONT_HEAVY
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextSize = props.TextSize or 18
	return make("TextButton", props, { corner(12), stroke(accent, 0.3, 1.6) })
end

-- enabled = bright accent, disabled = flat grey
local function styleButton(btn: TextButton, enabled: boolean, accent: Color3, label: string)
	btn.Text = label
	btn.Active = enabled
	btn.BackgroundColor3 = if enabled then accent else C.disabled
	btn.TextColor3 = if enabled then C.cyanDark else C.muted
end

local function newScreenGui(name: string, order: number): ScreenGui
	local gui: ScreenGui = make("ScreenGui", {
		Name = name,
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = order,
	})
	lifecycleTrove:Add(gui)
	PanelLayout.bindScale(gui, lifecycleTrove)
	gui.Parent = player:WaitForChild("PlayerGui")
	return gui
end

local function nowServer(): number
	return workspace:GetServerTimeNow()
end

local function partnerName(userId: number?): string
	if userId then
		local p = Players:GetPlayerByUserId(userId)
		if p then
			return p.DisplayName
		end
	end
	return "Someone"
end

local function toastNotice(code: any, wait: any)
	local w = if typeof(wait) == "number" then wait else nil
	local text = TradeView.noticeText(code, w)
	local good = typeof(code) == "string" and POSITIVE_NOTICES[code] == true
	HUDController.toast(text, if good then C.green else C.amber)
end

-- one remote call; `res` is the server's { ok, reason?, wait? } (nil when rate-limited)
local function call(name: string, ...: any): boolean
	if busy then
		toastNotice("busy", nil)
		return false
	end
	busy = true
	local ok, res = pcall(Net.invoke, name, ...)
	busy = false
	if ok and typeof(res) == "table" and res.ok == true then
		return true
	end
	local reason = if ok and typeof(res) == "table" then res.reason else nil
	local wait = if ok and typeof(res) == "table" then res.wait else nil
	toastNotice(reason, wait)
	return false
end

local function ownedOf(uid: string): any
	local data = DataController.get()
	local creatures = if data then data.creatures else nil
	return if typeof(creatures) == "table" then creatures[uid] else nil
end

local function syncStation()
	local anyModal = menuTrove ~= nil or pickerTrove ~= nil or tradeTrove ~= nil
	if anyModal and not stationOpen then
		stationOpen = true
		BaseEvents.StationOpened:Fire(STATION_ID)
	elseif not anyModal and stationOpen then
		stationOpen = false
		BaseEvents.StationClosed:Fire(STATION_ID)
	end
end

----------------------------------------------------------------------------
-- creature tiles (ViewportFrame previews through VirtualGrid's template cache)
----------------------------------------------------------------------------
local function setPreview(t: Tile, id: string?, stage: number?)
	local s = stage or 1
	local key = (id or "") .. ":" .. tostring(s)
	if t.key == key then
		return
	end
	t.key = key
	if t.model then
		t.model:Destroy()
		t.model = nil
	end
	local def = if id then Creatures.byId[id] else nil
	if not def then
		return
	end
	local m, centre, size = VirtualGrid.clonePreviewModel(def, s)
	if not m then
		return
	end
	local tanHalf = math.tan(math.rad(t.cam.FieldOfView / 2))
	local halfY = math.max(size.Y / 2, 0.25)
	local halfXZ = math.max(math.sqrt(size.X * size.X + size.Z * size.Z) / 2, 0.25)
	local dist = math.max(halfY / (0.8 * tanHalf), halfXZ / (0.8 * tanHalf)) + halfXZ * 0.3
	m:PivotTo(CFrame.Angles(0.08, 0.55, 0) * CFrame.new(-centre))
	t.cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.12, dist), Vector3.zero)
	m.Parent = t.vp
	t.model = m
end

local function createTile(parent: Instance, trove: any?): Tile
	local root: TextButton = make("TextButton", {
		Name = "Tile",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(96, TILE_H),
		ZIndex = 24,
		Parent = parent,
	}, { corner(10) })
	VirtualGrid.countClone(root)
	local st = stroke(C.cyan, 0.6, 1.4)
	st.Parent = root
	local vp: ViewportFrame = make("ViewportFrame", {
		Name = "Preview",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(2, 2),
		Size = UDim2.new(1, -4, 1, -34),
		ImageColor3 = Color3.new(1, 1, 1),
		Ambient = Color3.fromRGB(205, 210, 225),
		LightColor = Color3.fromRGB(255, 255, 250),
		LightDirection = Vector3.new(-1, -1.4, -1),
		ZIndex = 25,
		Parent = root,
	})
	local cam: Camera = make("Camera", { FieldOfView = 34, Parent = vp })
	vp.CurrentCamera = cam
	local nameLabel = makeLabel({
		Name = "Name",
		Text = "",
		TextSize = 12,
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.new(1, -6, 0, 15),
		ZIndex = 26,
		Parent = root,
	})
	local subLabel = makeLabel({
		Name = "Sub",
		Text = "",
		Font = FONT_BODY,
		TextSize = 11,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -2),
		Size = UDim2.new(1, -6, 0, 13),
		ZIndex = 26,
		Parent = root,
	})
	local lockLabel = makeLabel({
		Name = "Lock",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 12,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		BackgroundTransparency = 0.25,
		BackgroundColor3 = Color3.new(0, 0, 0),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.4),
		Size = UDim2.new(1, -8, 0, 20),
		Visible = false,
		ZIndex = 28,
		Parent = root,
	})
	lockLabel.BackgroundTransparency = 0.25
	local plus = makeLabel({
		Name = "Plus",
		Text = "+",
		Font = FONT_HEAVY,
		TextSize = 44,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 27,
		Parent = root,
	})
	local check = makeLabel({
		Name = "Check",
		Text = "✔",
		Font = FONT_HEAVY,
		TextSize = 22,
		TextColor3 = C.green,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -6, 0, 2),
		Size = UDim2.fromOffset(28, 26),
		Visible = false,
		ZIndex = 29,
		Parent = root,
	})
	local tile: Tile = {
		root = root,
		vp = vp,
		cam = cam,
		model = nil,
		key = nil,
		nameLabel = nameLabel,
		subLabel = subLabel,
		lockLabel = lockLabel,
		plus = plus,
		check = check,
		stroke = st,
		click = nil,
		row = nil,
		uid = nil,
	}
	local function onClick()
		local f = tile.click
		if f then
			f(tile)
		end
	end
	if trove then
		trove:Connect(root.Activated, onClick)
	else
		root.Activated:Connect(onClick) -- dies with the tile's Instance
	end
	return tile
end

local function describe(id: string?, stage: number?, size: string?): (string, string, Color3)
	local def = if id then Creatures.byId[id] else nil
	local name = if def then def.name elseif id then id else "?"
	local rar = if def then Rarities.byId[def.rarity] else nil
	local color = if rar then rar.color else C.cyan
	local sub = ("Stage %d"):format(stage or 1)
	if size and size ~= "Normal" then
		sub ..= " · " .. size
	end
	return name, sub, color
end

local function clearTile(t: Tile)
	t.row = nil
	t.uid = nil
	t.root.Visible = false
	setPreview(t, nil, nil)
end

local function bindCardTile(t: Tile, card: { [string]: any }?, plus: boolean, greyed: boolean?)
	t.root.Visible = true
	t.lockLabel.Visible = false
	t.check.Visible = false
	t.root.BackgroundTransparency = 0
	if card == nil then
		t.plus.Visible = plus
		t.vp.Visible = false
		t.nameLabel.Text = ""
		t.subLabel.Text = ""
		t.stroke.Color = C.cyan
		t.stroke.Transparency = if plus then 0.3 else 0.85
		t.uid = nil
		setPreview(t, nil, nil)
		return
	end
	t.plus.Visible = false
	t.vp.Visible = true
	local id = if typeof(card.id) == "string" then card.id else nil
	local stage = if typeof(card.stage) == "number" then card.stage else 1
	local size = if typeof(card.size) == "string" then card.size else nil
	local name, sub, color = describe(id, stage, size)
	t.nameLabel.Text = name
	t.subLabel.Text = sub
	t.stroke.Color = color
	t.stroke.Transparency = if greyed then 0.8 else 0.1
	t.uid = if typeof(card.uid) == "string" then card.uid else nil
	setPreview(t, id, stage)
end

----------------------------------------------------------------------------
-- panel shell (backdrop + framed panel + title + X)
----------------------------------------------------------------------------
local function buildShell(
	gui: ScreenGui,
	trove: any,
	title: string,
	size: Vector2,
	onClose: () -> ()
): (Frame, TextLabel)
	local backdrop: TextButton = make("TextButton", {
		Name = "Backdrop",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 20,
		Parent = gui,
	})
	trove:Add(backdrop)
	PanelClose.bind(trove, onClose)
	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(size.X, size.Y),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		ZIndex = 21,
		Parent = gui,
	}, {
		corner(18),
		stroke(C.cyan, 0.35, 1.8),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
	})
	PanelLayout.fit(panel, Vector2.zero, size)
	trove:Add(panel)
	local scale: UIScale = make("UIScale", { Scale = 0.85, Parent = panel })
	TweenService:Create(scale, POP, { Scale = 1 }):Play()
	local titleLabel = makeLabel({
		Text = title,
		Font = FONT_HEAVY,
		TextSize = 26,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(24, 14),
		Size = UDim2.new(1, -120, 0, 30),
		ZIndex = 22,
		Parent = panel,
	})
	local closeBtn = actionButton({
		Name = "Close",
		Text = "X",
		TextSize = 24,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 8),
		Size = UDim2.fromOffset(68, 68),
		ZIndex = 22,
		Parent = panel,
	}, C.cyan)
	popOnPress(trove, closeBtn)
	trove:Connect(closeBtn.Activated, onClose)
	return panel, titleLabel
end

----------------------------------------------------------------------------
-- picker (gift: pick one; trade: pick up to maxOfferItems)
----------------------------------------------------------------------------
local function giftsLeftNow(): number
	local s = state
	return if s and typeof(s.giftsLeft) == "number" then s.giftsLeft else 0
end

closePicker = function()
	if pickerTrove then
		pickerTrove:Clean()
		pickerTrove = nil
		pickerClosedAt = os.clock()
	end
	syncStation()
end

-- mode "gift": `target` receives one creature. mode "trade": edits the open trade's offer.
local function openPicker(mode: "gift" | "trade", target: Player?)
	local gui = panelGui
	local data = DataController.get()
	if not gui or not data or not available or pickerTrove then
		return
	end
	local current = state
	local tradeId: string? = if mode == "trade" and current and current.kind == "trade" then current.id else nil
	if mode == "trade" and not tradeId then
		return
	end
	local targetId = if target then target.UserId else nil
	local trove = Trove.new()
	pickerTrove = trove
	BaseEvents.StationOpened:Fire(STATION_ID) -- closes other panels before this one draws
	stationOpen = true

	local title = if mode == "gift" then "GIFT A CREATURE" else "YOUR OFFER"
	local panel = buildShell(gui, trove, title, Vector2.new(720, 520), closePicker)

	local selected: { [string]: boolean } = {}
	local selectedCount = 0
	if mode == "trade" and current and current.mine then
		for _, uid in current.mine do
			selected[uid] = true
			selectedCount += 1
		end
	end
	local maxPick = if mode == "gift" then 1 else Trade.maxOfferItems

	local locked = TradeRules.lockedUids(data, nil)
	local rows = TradeView.pickerRows(data.creatures, locked, current and current.mine or nil)

	local info = makeLabel({
		Text = "",
		Font = FONT_BODY,
		TextSize = 15,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(24, 46),
		Size = UDim2.new(1, -120, 0, 18),
		ZIndex = 22,
		Parent = panel,
	})
	local scroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "Grid",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(16, 84),
		Size = UDim2.new(1, -32, 1, -176),
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 22,
		Parent = panel,
	})
	local empty = makeLabel({
		Text = "You don't have any creatures yet.",
		Font = FONT_BODY,
		TextSize = 18,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(16, 180),
		Size = UDim2.new(1, -32, 0, 40),
		Visible = #rows == 0,
		ZIndex = 22,
		Parent = panel,
	})
	empty.Name = "Empty"

	local status = makeLabel({
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.amber,
		Position = UDim2.new(0, 24, 1, -80),
		Size = UDim2.new(1, -300, 0, 68),
		TextWrapped = true,
		ZIndex = 22,
		Parent = panel,
	})
	local go = actionButton({
		Name = "Go",
		Text = "",
		TextSize = 20,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -12),
		Size = UDim2.fromOffset(250, 68),
		ZIndex = 22,
		Parent = panel,
	}, C.cyan)
	popOnPress(trove, go)

	local function refreshBar()
		if mode == "gift" then
			info.Text = "Pick one creature to send. " .. TradeView.giftsLeftText(giftsLeftNow())
			status.Text = TradeView.giftsLeftText(giftsLeftNow())
			styleButton(go, selectedCount == 1 and giftsLeftNow() > 0, C.cyan, "SEND GIFT")
		else
			info.Text = ("Tap creatures to add them (%d / %d)"):format(selectedCount, Trade.maxOfferItems)
			status.Text = ""
			styleButton(go, true, C.cyan, ("DONE (%d / %d)"):format(selectedCount, Trade.maxOfferItems))
		end
	end

	local function styleSlot(t: Tile)
		local row = t.row
		if not row then
			return
		end
		local name, sub, color = describe(row.id, row.stage, row.size)
		t.root.Visible = true
		t.plus.Visible = false
		t.vp.Visible = true
		t.nameLabel.Text = name
		t.subLabel.Text = sub
		t.uid = row.uid
		local isSel = selected[row.uid] == true
		t.check.Visible = isSel
		t.lockLabel.Visible = row.greyed
		t.lockLabel.Text = row.lockLabel or ""
		t.root.BackgroundTransparency = if row.greyed then 0.55 else 0
		t.vp.ImageTransparency = if row.greyed then 0.6 else 0
		t.stroke.Color = if isSel then C.green else color
		t.stroke.Transparency = if row.greyed then 0.85 elseif isSel then 0 else 0.3
		t.nameLabel.TextColor3 = if row.greyed then C.muted else C.fg
		setPreview(t, row.id, row.stage)
	end

	local handle
	local function onTileClick(t: Tile)
		local row = t.row
		if not row or not row.offerable then
			return -- a greyed tile is never sent
		end
		if selected[row.uid] then
			selected[row.uid] = nil
			selectedCount -= 1
		elseif selectedCount >= maxPick then
			if mode == "gift" then
				selected = {}
				selectedCount = 0
				selected[row.uid] = true
				selectedCount = 1
			else
				toastNotice("too_many", nil)
			end
		else
			selected[row.uid] = true
			selectedCount += 1
		end
		refreshBar()
		handle:refreshVisible()
	end

	handle = VirtualGrid.new({
		scroll = scroll,
		trove = trove,
		rowHeight = TILE_H,
		rowGap = 8,
		colGap = 8,
		minCellWidth = 100,
		minCols = 3,
		maxCols = 6,
		defaultCols = 5,
		createSlot = function(parent: Frame): Tile
			local t = createTile(parent, nil)
			t.root.Size = UDim2.fromScale(1, 1)
			t.click = onTileClick
			return t
		end,
		getRoot = function(t: Tile): GuiObject
			return t.root
		end,
		bindSlot = function(t: Tile, row: TradeView.PickerRow, _i: number)
			t.row = row
			styleSlot(t)
		end,
		unbindSlot = function(t: Tile)
			clearTile(t)
		end,
	})
	handle:setItems(rows, true)
	refreshBar()

	trove:Connect(go.Activated, function()
		if mode == "gift" then
			local pick: string? = nil
			for uid in selected do
				pick = uid
			end
			if not pick or not targetId or giftsLeftNow() <= 0 then
				return
			end
			task.spawn(function()
				if call("GiftOffer", targetId, pick) then
					closePicker()
				end
			end)
		else
			local list: { string } = {}
			for _, row in rows do
				if selected[row.uid] and row.offerable then
					table.insert(list, row.uid)
				end
			end
			task.spawn(function()
				local s = state
				if not (s and s.kind == "trade" and s.id == tradeId) then
					closePicker()
					return
				end
				local mine: { string } = s.mine or {}
				local same = #list == #mine
				if same then
					local mineSet: { [string]: boolean } = {}
					for _, uid in mine do
						mineSet[uid] = true
					end
					for _, uid in list do
						if not mineSet[uid] then
							same = false
							break
						end
					end
				end
				if same or call("TradeSetOffer", tradeId, list) then
					closePicker()
				end
			end)
		end
	end)
	-- a trade that ends under the picker closes it (see renderState)
end

----------------------------------------------------------------------------
-- menu (TRADE / GIFT)
----------------------------------------------------------------------------
closeMenu = function()
	if menuTrove then
		menuTrove:Clean()
		menuTrove = nil
	end
	syncStation()
end

function TradeController.openMenu(target: Player)
	local gui = panelGui
	if not gui or not available or menuTrove or pickerTrove then
		return
	end
	local s = state
	if s and s.kind ~= nil and s.kind ~= "none" then
		toastNotice("busy", nil)
		return
	end
	local trove = Trove.new()
	menuTrove = trove
	BaseEvents.StationOpened:Fire(STATION_ID)
	stationOpen = true
	local panel = buildShell(gui, trove, "TRADE OR GIFT", Vector2.new(520, 330), closeMenu)
	makeLabel({
		Text = target.DisplayName,
		Font = FONT_HEAVY,
		TextSize = 20,
		TextColor3 = C.cyan,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(24, 50),
		Size = UDim2.new(1, -120, 0, 24),
		ZIndex = 22,
		Parent = panel,
	})
	local tradeBtn = actionButton({
		Name = "Trade",
		Text = "TRADE",
		TextSize = 26,
		BackgroundColor3 = C.cyan,
		TextColor3 = C.cyanDark,
		Position = UDim2.fromOffset(24, 100),
		Size = UDim2.new(0.5, -32, 0, 100),
		ZIndex = 22,
		Parent = panel,
	}, C.cyan)
	makeLabel({
		Text = "Swap creatures\nwith each other",
		Font = FONT_BODY,
		TextSize = 14,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(24, 206),
		Size = UDim2.new(0.5, -32, 0, 40),
		ZIndex = 22,
		Parent = panel,
	})
	local giftBtn = actionButton({
		Name = "Gift",
		Text = "GIFT",
		TextSize = 26,
		BackgroundColor3 = C.amber,
		TextColor3 = C.cyanDark,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 100),
		Size = UDim2.new(0.5, -32, 0, 100),
		ZIndex = 22,
		Parent = panel,
	}, C.amber)
	makeLabel({
		Text = "Send one creature\nas a present",
		Font = FONT_BODY,
		TextSize = 14,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -24, 0, 206),
		Size = UDim2.new(0.5, -32, 0, 40),
		ZIndex = 22,
		Parent = panel,
	})
	local giftsText = makeLabel({
		Text = TradeView.giftsLeftText(giftsLeftNow()),
		Font = FONT_BODY,
		TextSize = 15,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -16),
		Size = UDim2.new(1, -48, 0, 20),
		ZIndex = 22,
		Parent = panel,
	})
	giftsText.Name = "GiftsLeft"
	popOnPress(trove, tradeBtn)
	popOnPress(trove, giftBtn)
	if giftsLeftNow() <= 0 then
		styleButton(giftBtn, false, C.amber, "GIFT")
	end
	trove:Connect(tradeBtn.Activated, function()
		task.spawn(function()
			if call("TradeRequest", target.UserId) then
				closeMenu()
			end
		end)
	end)
	trove:Connect(giftBtn.Activated, function()
		if giftsLeftNow() <= 0 then
			toastNotice("gift_limit", nil)
			return
		end
		closeMenu()
		openPicker("gift", target)
	end)
end

----------------------------------------------------------------------------
-- request / gift card (top centre, not a modal)
----------------------------------------------------------------------------
local function destroyCard()
	if cardTrove then
		cardTrove:Clean()
		cardTrove = nil
	end
	cardUi = nil
end

local function buildCard(s: TradeView.TradeState, model: TradeView.ScreenModel)
	local gui = cardGui
	if not gui or not s.id then
		return
	end
	local id = s.id
	local trove = Trove.new()
	cardTrove = trove
	local isGift = s.kind == "gift"
	-- rows: [tile + text] then [buttons]; the buttons sit GAP below whichever of the two ends lower
	local contentBottom = if isGift then 14 + TILE_H else 74 + 14
	local btnY = contentBottom + GAP
	local tall = btnY + 68 + 12
	local frame: Frame = make("Frame", {
		Name = "TradeCard",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 96),
		Size = UDim2.fromOffset(460, tall),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = gui,
	}, {
		corner(16),
		stroke(C.amber, 0.25, 2),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
	})
	PanelLayout.fit(frame, Vector2.zero, Vector2.new(460, tall))
	trove:Add(frame)
	local scale: UIScale = make("UIScale", { Scale = 0.85, Parent = frame })
	TweenService:Create(scale, POP, { Scale = 1 }):Play()

	local textX = 18
	if isGift and s.creature then
		local holder: Frame = make("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(14, 14),
			Size = UDim2.fromOffset(96, TILE_H),
			ZIndex = 6,
			Parent = frame,
		})
		local tile = createTile(holder, trove)
		tile.root.Active = false
		bindCardTile(tile, s.creature :: any, false, false)
		trove:Add(function()
			if tile.model then
				tile.model:Destroy()
				tile.model = nil
			end
		end)
		textX = 120
	end

	makeLabel({
		Text = model.title:upper(),
		Font = FONT_HEAVY,
		TextSize = 12,
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(textX, 14),
		Size = UDim2.new(1, -textX - 14, 0, 14),
		ZIndex = 6,
		Parent = frame,
	})
	local who = partnerName(s.partnerUserId)
	local line = if s.kind == "request"
		then (if s.incoming == true then who .. " wants to trade" else "Waiting for " .. who)
		elseif s.incoming == true then who .. " sent you a gift"
		else "Gift for " .. who
	makeLabel({
		Text = line,
		Font = FONT_HEAVY,
		TextSize = 18,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(textX, 32),
		Size = UDim2.new(1, -textX - 14, 0, 24),
		ZIndex = 6,
		Parent = frame,
	})
	if isGift and s.creature then
		local cdef = if typeof(s.creature.id) == "string" then Creatures.byId[s.creature.id] else nil
		makeLabel({
			Text = if cdef then cdef.name else "A creature",
			Font = FONT_BODY,
			TextSize = 15,
			TextColor3 = C.muted,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(textX, 58),
			Size = UDim2.new(1, -textX - 14, 0, 18),
			ZIndex = 6,
			Parent = frame,
		})
	end

	local barBack: Frame = make("Frame", {
		Name = "TimerBack",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(textX, if isGift then 86 else 62),
		Size = UDim2.new(1, -textX - 14, 0, 10),
		ZIndex = 6,
		Parent = frame,
	}, { corner(5) })
	local bar: Frame = make("Frame", {
		Name = "Timer",
		BackgroundColor3 = C.amber,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 7,
		Parent = barBack,
	}, { corner(5) })
	local timeLabel = makeLabel({
		Text = "",
		Font = FONT_BODY,
		TextSize = 12,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.fromOffset(textX, if isGift then 98 else 74),
		Size = UDim2.new(1, -textX - 14, 0, 14),
		ZIndex = 6,
		Parent = frame,
	})

	local accept = actionButton({
		Name = "Accept",
		Text = "ACCEPT",
		TextSize = 18,
		BackgroundColor3 = C.green,
		TextColor3 = C.cyanDark,
		Position = UDim2.fromOffset(14, btnY),
		Size = UDim2.new(0.5, -20, 0, 68),
		ZIndex = 6,
		Parent = frame,
	}, C.green)
	local decline = actionButton({
		Name = "Decline",
		Text = "DECLINE",
		TextSize = 18,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, btnY),
		Size = UDim2.new(0.5, -20, 0, 68),
		ZIndex = 6,
		Parent = frame,
	}, C.red)
	local cancel = actionButton({
		Name = "Cancel",
		Text = "CANCEL",
		TextSize = 18,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, btnY),
		Size = UDim2.new(1, -28, 0, 68),
		ZIndex = 6,
		Parent = frame,
	}, C.red)
	popOnPress(trove, accept)
	popOnPress(trove, decline)
	popOnPress(trove, cancel)

	local respondName = if isGift then "GiftRespond" else "TradeRespond"
	trove:Connect(accept.Activated, function()
		task.spawn(call, respondName, id, true)
	end)
	trove:Connect(decline.Activated, function()
		task.spawn(call, respondName, id, false)
	end)
	trove:Connect(cancel.Activated, function()
		task.spawn(call, "TradeCancel", id)
	end)

	local total = cardTotals[id]
	if not total then
		local left = math.max(model.secondsLeft, 1)
		total = if isGift then math.max(Trade.giftPromptSeconds, left) else left
		cardTotals[id] = total
	end
	cardUi = {
		frame = frame,
		bar = bar,
		timeLabel = timeLabel,
		accept = accept,
		decline = decline,
		cancel = cancel,
		id = id,
		total = total,
	}
end

local function updateCard(model: TradeView.ScreenModel)
	local ui = cardUi
	if not ui then
		return
	end
	local b = model.buttons
	ui.accept.Visible = b.accept.visible
	ui.decline.Visible = b.decline.visible
	ui.cancel.Visible = b.cancel.visible
	styleButton(ui.accept, b.accept.enabled, C.green, b.accept.label)
	styleButton(ui.decline, b.decline.enabled, C.inset, b.decline.label)
	styleButton(ui.cancel, b.cancel.enabled, C.inset, b.cancel.label)
	ui.decline.TextColor3 = if b.decline.enabled then C.fg else C.muted
	ui.cancel.TextColor3 = if b.cancel.enabled then C.fg else C.muted
	local frac = math.clamp(model.secondsLeft / math.max(ui.total, 1), 0, 1)
	ui.bar.Size = UDim2.fromScale(frac, 1)
	ui.timeLabel.Text = if model.committing then "Almost done…" else ("%d s"):format(model.secondsLeft)
end

----------------------------------------------------------------------------
-- trade screen
----------------------------------------------------------------------------
local function destroyTrade()
	if tradeRefs and pickerTrove then
		closePicker() -- the trade picker belongs to the trade; a gift picker stays
	end
	if tradeTrove then
		tradeTrove:Clean()
		tradeTrove = nil
	end
	tradeRefs = nil
	syncStation()
end

local function cancelTrade()
	if pickerTrove then
		return -- the picker is on top: it takes this close, the trade stays
	end
	local s = state
	if s and s.kind == "trade" and s.id then
		task.spawn(call, "TradeCancel", s.id)
	end
end

-- Close (B / Esc) handler of the trade shell. One press reaches the picker's and the trade shell's
-- PanelClose handlers in the same dispatch, in no guaranteed order. If the picker's ran first it is
-- already gone here, so also ignore a close right after a picker close: otherwise one press would
-- close the picker and cancel the trade.
local function panelCloseTrade()
	if os.clock() - pickerClosedAt < 0.2 then
		return
	end
	cancelTrade()
end

local function removeFromOffer(uid: string)
	local s = state
	if not (s and s.kind == "trade" and s.id and s.mine) then
		return
	end
	local list: { string } = {}
	for _, u in s.mine do
		if u ~= uid then
			table.insert(list, u)
		end
	end
	task.spawn(call, "TradeSetOffer", s.id, list)
end

local function buildTradeScreen(s: TradeView.TradeState)
	local gui = panelGui
	if not gui or not s.id then
		return
	end
	local id = s.id
	if pickerTrove or menuTrove then
		-- a trade opened under another panel of ours: that panel is stale now
		closeMenu()
		closePicker()
	end
	local trove = Trove.new()
	tradeTrove = trove
	BaseEvents.StationOpened:Fire(STATION_ID)
	stationOpen = true
	local panel = buildShell(gui, trove, "TRADE", Vector2.new(720, 520), panelCloseTrade)

	local partner = makeLabel({
		Text = "",
		Font = FONT_BODY,
		TextSize = 15,
		TextColor3 = C.cyan,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(24, 44),
		Size = UDim2.new(1, -120, 0, 18),
		ZIndex = 22,
		Parent = panel,
	})

	local function side(x: number, anchorRight: boolean, header: string): (Frame, TextLabel)
		local box: Frame = make("Frame", {
			BackgroundColor3 = C.inset,
			BackgroundTransparency = 0.2,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(if anchorRight then 1 else 0, 0),
			Position = UDim2.new(if anchorRight then 1 else 0, x, 0, SIDE_TOP),
			Size = UDim2.new(0.5, -(SIDE_PAD + GAP / 2), 1, -(SIDE_TOP + BOX_BOTTOM)),
			ZIndex = 22,
			Parent = panel,
		}, { corner(12), stroke(C.cyan, 0.75, 1) })
		makeLabel({
			Text = header,
			Font = FONT_HEAVY,
			TextSize = 14,
			TextColor3 = C.muted,
			Position = UDim2.fromOffset(12, 6),
			Size = UDim2.new(0.6, 0, 0, 18),
			ZIndex = 23,
			Parent = box,
		})
		local count = makeLabel({
			Text = "",
			Font = FONT_HEAVY,
			TextSize = 14,
			TextColor3 = C.cyan,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, 6),
			Size = UDim2.new(0.4, 0, 0, 18),
			ZIndex = 23,
			Parent = box,
		})
		local grid: Frame = make("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(8, 30),
			Size = UDim2.new(1, -16, 1, -36),
			ZIndex = 23,
			Parent = box,
		}, {
			make("UIGridLayout", {
				-- cells are a third of the grid each way, so three rows always fit the box
				CellSize = UDim2.new(0.333, -6, 0.333, -6),
				CellPadding = UDim2.fromOffset(6, 6),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		return grid, count
	end
	local mineGrid, mineCount = side(SIDE_PAD, false, "YOU OFFER")
	local theirGrid, theirCount = side(-SIDE_PAD, true, "THEY OFFER")

	local mineTiles: { Tile } = {}
	local theirTiles: { Tile } = {}
	for i = 1, Trade.maxOfferItems do
		local holderA: Frame = make("Frame", { BackgroundTransparency = 1, LayoutOrder = i, Parent = mineGrid })
		local ta = createTile(holderA, trove)
		ta.root.Size = UDim2.fromScale(1, 1)
		ta.root.Visible = false
		table.insert(mineTiles, ta)
		local holderB: Frame = make("Frame", { BackgroundTransparency = 1, LayoutOrder = i, Parent = theirGrid })
		local tb = createTile(holderB, trove)
		tb.root.Size = UDim2.fromScale(1, 1)
		tb.root.Visible = false
		tb.root.Active = false
		table.insert(theirTiles, tb)
	end
	trove:Add(function()
		for _, t in mineTiles do
			setPreview(t, nil, nil)
		end
		for _, t in theirTiles do
			setPreview(t, nil, nil)
		end
	end)
	for _, t in mineTiles do
		t.click = function(tile: Tile)
			local cur = state
			if not (cur and cur.kind == "trade" and cur.id == id) or busy then
				return
			end
			local m = TradeView.screen(cur, nowServer())
			if not m.canEditOffer then
				return
			end
			if tile.uid then
				removeFromOffer(tile.uid)
			else
				openPicker("trade", nil)
			end
		end
	end

	-- bottom: [status rows] over [CANCEL | CONFIRM], all hung off the panel's bottom edge with 8 px gaps
	local status: Frame = make("Frame", {
		Name = "Status",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -(BTN_BOTTOM + BTN_H + GAP)),
		Size = UDim2.new(1, -2 * SIDE_PAD, 0, STATUS_H),
		ZIndex = 22,
		Parent = panel,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 4),
		}),
	})
	local tickRow: Frame = make("Frame", {
		Name = "TickRow",
		BackgroundTransparency = 1,
		LayoutOrder = 1,
		Size = UDim2.new(1, 0, 0, 18),
		ZIndex = 22,
		Parent = status,
	})
	local youTick = makeLabel({
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 14,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(0.5, -4, 1, 0),
		ZIndex = 22,
		Parent = tickRow,
	})
	local themTick = makeLabel({
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 14,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.5, -4, 1, 0),
		ZIndex = 22,
		Parent = tickRow,
	})
	local space = makeLabel({
		Text = "",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
		LayoutOrder = 2,
		Size = UDim2.new(1, 0, 0, 16),
		ZIndex = 22,
		Parent = status,
	})
	local cancel = actionButton({
		Name = "Cancel",
		Text = "CANCEL",
		TextSize = 18,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, SIDE_PAD, 1, -BTN_BOTTOM),
		Size = UDim2.fromOffset(CANCEL_W, BTN_H),
		ZIndex = 22,
		Parent = panel,
	}, C.red)
	local confirm = actionButton({
		Name = "Confirm",
		Text = "CONFIRM",
		TextSize = 20,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -SIDE_PAD, 1, -BTN_BOTTOM),
		Size = UDim2.new(1, -(2 * SIDE_PAD + CANCEL_W + GAP), 0, BTN_H),
		ZIndex = 22,
		Parent = panel,
	}, C.green)
	popOnPress(trove, cancel)
	popOnPress(trove, confirm)
	trove:Connect(cancel.Activated, cancelTrade)
	trove:Connect(confirm.Activated, function()
		local cur = state
		if cur and cur.kind == "trade" and cur.id == id then
			local m = TradeView.screen(cur, nowServer())
			if m.buttons.confirm.enabled then
				task.spawn(call, "TradeConfirm", id)
			end
		end
	end)

	tradeRefs = {
		frame = panel,
		id = id,
		mine = mineTiles,
		theirs = theirTiles,
		mineCount = mineCount,
		theirCount = theirCount,
		youTick = youTick,
		themTick = themTick,
		space = space,
		confirm = confirm,
		cancel = cancel,
		partner = partner,
	}
end

-- cheap, called on every state and every tick
local function updateTradeTimers(s: TradeView.TradeState)
	local r = tradeRefs
	if not r then
		return
	end
	local model = TradeView.screen(s, nowServer())
	local b = model.buttons
	styleButton(r.confirm, b.confirm.enabled, C.green, b.confirm.label)
	if model.countingDown then
		r.confirm.BackgroundColor3 = C.amber
		r.confirm.TextColor3 = C.cyanDark
	end
	styleButton(r.cancel, b.cancel.enabled, C.inset, b.cancel.label)
	r.cancel.TextColor3 = if b.cancel.enabled then C.fg else C.muted
end

local function updateTradeScreen(s: TradeView.TradeState)
	local r = tradeRefs
	if not r then
		return
	end
	local mine: { string } = s.mine or {}
	local theirs = s.theirs or {}
	local model = TradeView.screen(s, nowServer())
	r.partner.Text = "with " .. partnerName(s.partnerUserId)
	r.mineCount.Text = ("%d / %d"):format(#mine, Trade.maxOfferItems)
	r.theirCount.Text = ("%d / %d"):format(#theirs, Trade.maxOfferItems)

	for i, t in r.mine do
		local uid = mine[i]
		if uid then
			local owned = ownedOf(uid)
			bindCardTile(t, {
				uid = uid,
				id = if owned then owned.id else nil,
				stage = if owned then owned.stage else nil,
				size = if owned then owned.size else nil,
			}, false, false)
		elseif i == #mine + 1 and model.canEditOffer and #mine < Trade.maxOfferItems then
			bindCardTile(t, nil, true, false)
		else
			clearTile(t)
		end
	end
	for i, t in r.theirs do
		local card = theirs[i]
		if card then
			bindCardTile(t, card :: any, false, false)
		else
			clearTile(t)
		end
	end

	r.youTick.Text = if s.myConfirmed == true then "✔ YOU CONFIRMED" else "YOU: NOT CONFIRMED"
	r.youTick.TextColor3 = if s.myConfirmed == true then C.green else C.muted
	r.themTick.Text = if s.theirConfirmed == true then "THEY CONFIRMED ✔" else "THEY: NOT CONFIRMED"
	r.themTick.TextColor3 = if s.theirConfirmed == true then C.green else C.muted

	local data = DataController.get()
	if data and typeof(data.creatures) == "table" then
		local free = EconomyRules.storageCap(data) - EconomyRules.creatureCount(data.creatures)
		free = math.max(0, free)
		r.space.Text = ("Your free space: %d"):format(free)
		r.space.TextColor3 = if free < #theirs - #mine then C.red else C.muted
	else
		r.space.Text = ""
	end
	updateTradeTimers(s)
end

----------------------------------------------------------------------------
-- state -> screens
----------------------------------------------------------------------------
local function setAvailable(on: boolean)
	if on ~= available then
		available = on
		TradeController.AvailabilityChanged:Fire(on)
	end
end

local function teardownAll()
	destroyCard()
	destroyTrade()
	closePicker()
	closeMenu()
end

renderState = function()
	local s = state
	setAvailable(TradeUi.enabled == true and s ~= nil and s.canTrade == true)
	if not available or not s then
		teardownAll()
		return
	end
	local model = TradeView.screen(s, nowServer())

	-- request / gift card
	if model.kind == "none" or model.kind == "trade" then
		destroyCard()
	else
		if cardUi and cardUi.id ~= s.id then
			destroyCard()
		end
		if not cardUi then
			buildCard(s, model)
		end
		updateCard(model)
	end

	-- trade screen
	if model.kind == "trade" then
		if tradeRefs and tradeRefs.id ~= s.id then
			destroyTrade()
		end
		if not tradeRefs then
			buildTradeScreen(s)
		end
		updateTradeScreen(s)
	else
		destroyTrade()
	end

	if model.kind ~= "none" then
		-- busy with something: the entry menu and a gift picker are stale
		if menuTrove then
			closeMenu()
		end
		if pickerTrove and model.kind ~= "trade" then
			closePicker()
		end
	end
	syncStation()
end

local function onTradeState(payload: unknown)
	if typeof(payload) ~= "table" then
		return
	end
	local p = payload :: any
	local prevId = if state then state.id else nil
	state = p :: TradeView.TradeState
	if prevId and prevId ~= p.id then
		cardTotals[prevId] = nil
	end
	if p.notice ~= nil and available then
		toastNotice(p.notice, nil)
	end
	renderState()
end

----------------------------------------------------------------------------
-- public + lifecycle
----------------------------------------------------------------------------
-- true while the Trade / Gift entry points should be shown (flag on and the server says canTrade)
function TradeController.isAvailable(): boolean
	return available
end

function TradeController.close()
	closeMenu()
	closePicker()
end

function TradeController.init()
	cardGui = newScreenGui("TradeCards", UiLayers.Popup)
	panelGui = newScreenGui("Trade", UiLayers.Panel)
	Net.on("TradeState", onTradeState)
	lifecycleTrove:Connect(BaseEvents.StationOpened, function(stationId: string)
		if stationId ~= STATION_ID then
			closeMenu()
			closePicker()
		end
	end)
end

function TradeController.start()
	-- timers: 10 Hz, only while something is on screen
	task.spawn(function()
		while true do
			task.wait(TICK_SECONDS)
			local s = state
			if s and available and s.kind ~= nil and s.kind ~= "none" then
				if s.kind == "trade" then
					updateTradeTimers(s)
				else
					local m = TradeView.screen(s, nowServer())
					updateCard(m)
				end
			end
		end
	end)
end

return TradeController
