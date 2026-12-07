--!strict
-- PotionsController (Stage 7): active potion timers under the base HUD's top-left buttons and the
-- "Potions" panel (owned potions + Use). Mission Control look (colours/fonts from HUDController).
--
-- * Row: one chip per running potion (colour dot, name, time left or runs left); a chip leaves
--   when its time runs out. Hidden during flights (like the settings gear).
-- * Panel: opened by the flask button; closes only with X, Esc or gamepad B (never the backdrop).
-- * The client never edits data: Use asks the server (UsePotion), the DataChanged "potions" update
--   redraws everything. Times use the server clock (workspace:GetServerTimeNow, same basis as the
--   server's os.time()) so the display matches what the server enforces.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Potions = require(Shared.Config.Potions)
local PotionRules = require(Shared.PotionRules)
local NumberFormat = require(Shared.Util.NumberFormat)
local PanelClose = require(Shared.Util.PanelClose)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local DataController = require(Controllers.DataController)
local FlightController = require(Controllers.FlightController)
local AudioController = require(Controllers.AudioController)
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local PotionsController = {}

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	disabled = Color3.fromRGB(36, 49, 74),
	warn = Color3.fromRGB(255, 184, 77),
}
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local CHIP_W, CHIP_H = 150, 34
local BUTTON_X = 98 -- logical: the second column, 12 px right of the gear / Book / Players column (16 + 70)
local MAX_CHIPS = 5 -- more running potions collapse into one "+N more" chip (the row must not reach the HUD)
local ROW_H = 76
-- card height = list top (84) + list + footer room (56); the list scrolls above CARD_MAX_H
local CARD_TOP, CARD_FOOT, CARD_MAX_H = 84, 56, 460
local EMPTY_LIST_H = 60
local MIN_BADGE_SCREEN_TEXT = 11
local BADGE_BASE_TEXT = 14
local BADGE_BASE_W, BADGE_BASE_H = 28, 22

local trove: any = nil
local button: TextButton? = nil
local badge: TextLabel? = nil
local chipRow: Frame? = nil
local overlay: Frame? = nil
local listFrame: ScrollingFrame? = nil
local noteLabel: TextLabel? = nil
local cardFrame: Frame? = nil
local chips: { [string]: { frame: Frame, label: TextLabel } } = {}
local panelOpen = false
local busy = false
local lastChipsKey = ""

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

local function potionsData(): PotionRules.PotionData
	local d = DataController.get()
	return PotionRules.normalize(d and d.potions)
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

----------------------------------------------------------------------------
-- active chips (top-left row)
----------------------------------------------------------------------------
local function chipText(entry: PotionRules.Entry): string
	if entry.secondsLeft then
		return NumberFormat.duration(entry.secondsLeft)
	end
	local n = entry.runsLeft or 0
	return if n == 1 then "1 run" else (tostring(n) .. " runs")
end

local function refreshChips()
	local row = chipRow
	if not row then
		return
	end
	local all = PotionRules.entries(potionsData(), math.floor(serverNow()))
	local entries = {}
	for i = 1, math.min(#all, MAX_CHIPS) do
		entries[i] = all[i]
	end
	local extra = #all - #entries
	local key = {}
	for _, e in entries do
		table.insert(key, e.id)
	end
	table.insert(key, tostring(extra))
	local joined = table.concat(key, ",")
	if joined ~= lastChipsKey then
		lastChipsKey = joined
		for id, c in chips do
			c.frame:Destroy()
			chips[id] = nil
		end
		for i, e in entries do
			local def = Potions.byId[e.id]
			local frame = make("Frame", {
				Name = e.id,
				BackgroundColor3 = C.panel,
				BackgroundTransparency = 0.14,
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(CHIP_W, CHIP_H),
				LayoutOrder = i,
			}, row)
			corner(frame, 9)
			make("UIStroke", { Color = def.color, Thickness = 1.5, Transparency = 0.2 }, frame)
			local dot = make("Frame", {
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, 7, 0.5, 0),
				Size = UDim2.fromOffset(18, 18),
				BackgroundColor3 = def.color,
				BorderSizePixel = 0,
			}, frame)
			corner(dot, 9)
			make("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(31, 2),
				Size = UDim2.new(1, -35, 0, 15),
				Font = FONT,
				Text = def.blurb,
				TextColor3 = C.fg,
				TextSize = 12,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
			}, frame)
			local timeLabel = make("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(31, 17),
				Size = UDim2.new(1, -35, 0, 15),
				Font = FONT_HEAVY,
				Text = "",
				TextColor3 = def.color,
				TextSize = 13,
				TextXAlignment = Enum.TextXAlignment.Left,
				TextTruncate = Enum.TextTruncate.AtEnd,
			}, frame)
			chips[e.id] = { frame = frame, label = timeLabel }
		end
		if extra > 0 then
			local frame = make("Frame", {
				Name = "More",
				BackgroundColor3 = C.panel,
				BackgroundTransparency = 0.14,
				BorderSizePixel = 0,
				Size = UDim2.fromOffset(CHIP_W, 26),
				LayoutOrder = MAX_CHIPS + 1,
			}, row)
			corner(frame, 9)
			make("TextLabel", {
				BackgroundTransparency = 1,
				Size = UDim2.fromScale(1, 1),
				Font = FONT,
				Text = ("+%d more"):format(extra),
				TextColor3 = C.muted,
				TextSize = 13,
			}, frame)
			chips.More = { frame = frame, label = frame :: any }
		end
	end
	-- a weaker potion of a stat another running potion beats still ticks, but gives nothing now
	for _, e in entries do
		local c = chips[e.id]
		if c then
			local def = Potions.byId[e.id]
			local beaten = false
			for _, o in all do
				local od = Potions.byId[o.id]
				if od.stat == def.stat and od.mult > def.mult then
					beaten = true
				end
			end
			c.label.Text = chipText(e) .. (if beaten then " (backup)" else "")
		end
	end
end

----------------------------------------------------------------------------
-- panel
----------------------------------------------------------------------------
-- shown when there is no error: the stacking ceiling (#288)
local HINT = string.format(
	"Max %s of one potion, max %d runs.",
	if Potions.maxStackSeconds % 3600 == 0
		then string.format("%d h", Potions.maxStackSeconds // 3600)
		else string.format("%d min", Potions.maxStackSeconds // 60),
	Potions.maxRuns
)

local function setNote(text: string)
	local n = noteLabel
	if n then
		n.Text = if text == "" then HINT else text
	end
end

local REASONS: { [string]: string } = {
	none = "You don't have that potion.",
	unavailable = "This potion can't be used yet.",
	max = "That potion is already at its maximum. Wait a bit and use it later!",
	unknown = "Unknown potion.",
	bad = "Something went wrong.",
	no_data = "Still loading...",
}

local function usePotion(id: string)
	if busy then
		return
	end
	busy = true
	AudioController.play("Click")
	local ok, reply = pcall(Net.invoke, "UsePotion", id)
	busy = false
	if not ok or type(reply) ~= "table" then
		setNote("Could not use it. Try again.")
		return
	end
	if reply.ok then
		setNote("")
	else
		setNote(REASONS[reply.reason or ""] or "Could not use it.")
	end
end

local function refreshPanel()
	local lf = listFrame
	local b = badge
	local owned = PotionRules.ownedList(potionsData())
	local total = 0
	for _, o in owned do
		total += o.count
	end
	if b then
		b.Visible = total > 0
		b.Text = if total > 99 then "99+" else tostring(total)
	end
	if not lf then
		return
	end
	for _, child in lf:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	if #owned == 0 then
		make("TextLabel", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, 0, 0, 60),
			Font = FONT_BODY,
			Text = "No potions yet. Brew them at the Brewery, coming soon!",
			TextColor3 = C.muted,
			TextSize = 16,
			TextWrapped = true,
		}, lf)
		lf.CanvasSize = UDim2.fromOffset(0, 0)
		if cardFrame then
			cardFrame.Size = UDim2.fromOffset(500, CARD_TOP + EMPTY_LIST_H + CARD_FOOT)
		end
		return
	end
	for i, o in owned do
		local def = Potions.byId[o.id]
		local row = make("Frame", {
			Name = o.id,
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Size = UDim2.new(1, 0, 0, ROW_H - 8),
			LayoutOrder = i,
		}, lf)
		corner(row, 10)
		local dot = make("Frame", {
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, 12, 0.5, 0),
			Size = UDim2.fromOffset(36, 36),
			BackgroundColor3 = def.color,
			BorderSizePixel = 0,
		}, row)
		corner(dot, 18)
		make("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(60, 8),
			Size = UDim2.new(1, -170, 0, 22),
			Font = FONT,
			Text = ("%s  x%d"):format(def.name, o.count),
			TextColor3 = C.fg,
			TextSize = 17,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, row)
		local dur = if def.seconds
			then NumberFormat.duration(def.seconds)
			elseif def.runs then (def.runs .. " runs")
			else "one use"
		make("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(60, 31),
			Size = UDim2.new(1, -170, 0, 20),
			Font = FONT_BODY,
			Text = def.blurb .. " - " .. dur,
			TextColor3 = C.muted,
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextTruncate = Enum.TextTruncate.AtEnd,
		}, row)
		local useBtn = make("TextButton", {
			Name = "Use",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(92, 52),
			BackgroundColor3 = if def.available then C.cyan else C.disabled,
			BorderSizePixel = 0,
			Font = FONT_HEAVY,
			Text = "USE",
			TextColor3 = if def.available then C.cyanDark else C.muted,
			TextSize = 20,
			AutoButtonColor = def.available,
			Active = def.available,
		}, row)
		corner(useBtn, 10)
		useBtn.Activated:Connect(function()
			if not def.available then
				return
			end
			usePotion(o.id)
		end)
	end
	lf.CanvasSize = UDim2.fromOffset(0, #owned * ROW_H)
	if cardFrame then
		local h = math.clamp(CARD_TOP + #owned * ROW_H + CARD_FOOT, CARD_TOP + EMPTY_LIST_H + CARD_FOOT, CARD_MAX_H)
		cardFrame.Size = UDim2.fromOffset(500, h)
	end
end

local function setPanelOpen(open: boolean)
	if open and FlightController.state.active then
		open = false
	end
	panelOpen = open
	local o = overlay
	if o then
		o.Visible = open
	end
	if open and o then
		ModalState.cover("potions")
	else
		ModalState.uncover("potions")
	end
	if open then
		setNote("")
		refreshPanel()
	end
end

----------------------------------------------------------------------------
-- build
----------------------------------------------------------------------------
local function build()
	local pg = Players.LocalPlayer:WaitForChild("PlayerGui")
	local sg = make("ScreenGui", {
		Name = "Potions",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.HudMenus,
	})
	local uiScale = PanelLayout.bindScale(sg, trove) -- the panel scale rule + safe area (phone test K3)

	-- flask button right of the settings gear (70 px logical: >= 44 px at the 0.65 phone scale).
	-- Not under it: the left column is gear, Book (CollectionBook) and Players (Social), and a fourth
	-- button there runs into Roblox's thumbstick on a 375 px phone (phone test 2026-12-03).
	local btn = make("TextButton", {
		Name = "PotionsButton",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(BUTTON_X, 12),
		Size = UDim2.fromOffset(70, 70),
		ZIndex = 2,
	}, sg)
	corner(btn, 35)
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }, btn)
	make("UIStroke", { Color = C.cyan, Transparency = 0.35, Thickness = 1.8 }, btn)
	button = btn
	-- a little flask from frames: neck + round body with green liquid
	local neck = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(35, 14),
		Size = UDim2.fromOffset(12, 14),
		BackgroundColor3 = C.fg,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, btn)
	corner(neck, 3)
	local body = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(35, 24),
		Size = UDim2.fromOffset(34, 32),
		BackgroundColor3 = C.fg,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, btn)
	corner(body, 14)
	local liquid = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -3),
		Size = UDim2.new(1, -6, 0, 17),
		BackgroundColor3 = Color3.fromRGB(94, 214, 120),
		BorderSizePixel = 0,
		ZIndex = 4,
	}, body)
	corner(liquid, 10)
	local badgeLabel: TextLabel = make("TextLabel", {
		Name = "Badge",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 2, 0, -2),
		Size = UDim2.fromOffset(BADGE_BASE_W, BADGE_BASE_H),
		BackgroundColor3 = C.warn,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "0",
		TextColor3 = C.cyanDark,
		TextSize = BADGE_BASE_TEXT,
		Visible = false,
		ZIndex = 5,
	}, btn)
	badge = badgeLabel
	local badgeCorner: UICorner = make("UICorner", { CornerRadius = UDim.new(0, 11) }, badgeLabel)
	local function applyBadgeScale()
		local sc = uiScale.Scale
		local textSize = if sc < 1
			then math.max(BADGE_BASE_TEXT, math.ceil(MIN_BADGE_SCREEN_TEXT / math.max(sc, 0.25)))
			else BADGE_BASE_TEXT
		badgeLabel.TextSize = textSize
		if textSize > BADGE_BASE_TEXT then
			local grow = textSize - BADGE_BASE_TEXT
			local h = BADGE_BASE_H + math.ceil(grow * 4 / 3)
			local w = BADGE_BASE_W + math.ceil(grow * 8 / 3)
			local extraH = h - BADGE_BASE_H
			local extraW = w - BADGE_BASE_W
			badgeLabel.Size = UDim2.fromOffset(w, h)
			badgeLabel.Position = UDim2.new(1, 2 + math.min(6, extraW), 0, -2 - extraH)
			badgeCorner.CornerRadius = UDim.new(0, math.ceil(h / 2))
		else
			badgeLabel.Size = UDim2.fromOffset(BADGE_BASE_W, BADGE_BASE_H)
			badgeLabel.Position = UDim2.new(1, 2, 0, -2)
			badgeCorner.CornerRadius = UDim.new(0, 11)
		end
	end
	applyBadgeScale()
	trove:Connect(uiScale:GetPropertyChangedSignal("Scale"), applyBadgeScale)
	trove:Connect(btn.Activated, function()
		AudioController.play("Click")
		setPanelOpen(not panelOpen)
	end)

	-- active row under the button, beside the Book / Players column
	chipRow = make("Frame", {
		Name = "ActiveRow",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(BUTTON_X, 94),
		Size = UDim2.fromOffset(CHIP_W, 5 * (CHIP_H + 6) + 26),
		ClipsDescendants = true,
	}, sg)
	make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, chipRow)

	-- modal panel
	local ov = make("Frame", {
		Name = "Overlay",
		BackgroundColor3 = Color3.fromRGB(6, 10, 20),
		BackgroundTransparency = 0.42,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 10,
	}, sg)
	overlay = ov
	make("TextButton", { -- swallows taps, never closes
		Name = "Backdrop",
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 10,
	}, ov)
	local card = make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(500, 460),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 11,
	}, ov)
	cardFrame = card
	corner(card, 14)
	make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }, card)
	make("UIStroke", { Color = C.cyan, Transparency = 0.45, Thickness = 1.5 }, card)
	make("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(22, 14),
		Size = UDim2.new(1, -110, 0, 40),
		Font = FONT_HEAVY,
		Text = "POTIONS",
		TextColor3 = C.cyan,
		TextSize = 28,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 12,
	}, card)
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
		ZIndex = 12,
	}, card)
	corner(closeBtn, 12)
	trove:Connect(closeBtn.Activated, function()
		AudioController.play("Click")
		setPanelOpen(false)
	end)
	listFrame = make("ScrollingFrame", {
		Name = "List",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(18, 84),
		Size = UDim2.new(1, -36, 1, -140),
		ScrollBarThickness = 5,
		AutomaticCanvasSize = Enum.AutomaticSize.None,
		CanvasSize = UDim2.fromOffset(0, 0),
		ZIndex = 12,
	}, card)
	make("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, listFrame)
	noteLabel = make("TextLabel", {
		Name = "Note",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 22, 1, -12),
		Size = UDim2.new(1, -44, 0, 36),
		Font = FONT_BODY,
		Text = HINT,
		TextColor3 = C.warn,
		TextSize = 16,
		TextXAlignment = Enum.TextXAlignment.Left,
		ZIndex = 12,
	}, card)

	PanelClose.bind(trove, function()
		if panelOpen then
			setPanelOpen(false)
		end
	end)
	sg.Parent = pg
end

local function updateVisibility()
	local inFlight = FlightController.state.active
	local b, row = button, chipRow
	-- hidden under any open window, its own included (see SettingsController.updateVisibility)
	local show = not inFlight and not ModalState.isCovered()
	if b then
		b.Visible = show
	end
	if row then
		row.Visible = show
	end
	if inFlight and panelOpen then
		setPanelOpen(false)
	end
end

function PotionsController.init()
	if trove then
		trove:Clean()
	end
	trove = Trove.new()
	build()
	trove:Connect(DataController.Loaded, function()
		refreshPanel()
		refreshChips()
	end)
	trove:Connect(DataController.Changed, function(key: string)
		if key == "potions" then
			refreshChips()
			refreshPanel() -- also keeps the badge count current
		end
	end)
	refreshPanel()
	refreshChips()
	updateVisibility()
end

function PotionsController.start()
	local acc = 0
	trove:Connect(RunService.Heartbeat, function(dt: number)
		updateVisibility()
		acc += dt
		if acc >= 0.5 then
			acc = 0
			refreshChips()
		end
	end)
end

return PotionsController
