--!strict
-- SocialController (Stage 5 social, plan/00_GAME_DESIGN.md §5c, #216): visits + preset reactions.
--   * Own ScreenGui ("Social"): a "PLAYERS" button on the left edge under the Book button,
--     visible at base only.
--   * Players panel (Mission Control style): every other player with their plot number and
--     reaction totals, a VISIT button and the three preset reaction buttons. No text input.
--   * While visiting (player attribute "VisitingPlot"): a top bar "Visiting <name>'s base" with a
--     RETURN HOME button.
--   * Prompt lock: every ProximityPrompt on a plot that isn't yours is disabled locally, so your
--     station panels never open on someone else's base.
--   * Plot sign: plots without a "ReactionSign" get a local BillboardGui above their LaunchPad
--     with the owner's totals (plot attributes ReactHeart / ReactStar / ReactClap).
--   * Toast "<name> sent ❤️" when a reaction arrives (ReactionReceived).
-- SocialService (server) validates everything; this file only asks.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Net = require(Shared.Net)
local PlotRules = require(Shared.PlotRules)
local Social = require(Shared.Config.Social)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local ModalState = require(Controllers.ModalState)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)
local LaunchEvents = require(Controllers.LaunchEvents)
local TradeController = require(Controllers.TradeController)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local SocialController = {}

local STATION_ID = "Players"
local SIGN_NAME = "ReactionSign" -- a real sign the lead builds in Studio replaces the billboard
local BILLBOARD_NAME = "SocialReactionBillboard"
local POLL_SECONDS = 0.25

-- Mission Control palette (matches CollectionBookController / SettingsController)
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
	disabled = Color3.fromRGB(36, 49, 74),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

type Row = {
	target: Player,
	frame: Frame,
	plotLabel: TextLabel,
	counts: { [string]: TextLabel },
}

local lifecycleTrove = Trove.new()
local rootGui: ScreenGui? = nil
local playersBtn: TextButton? = nil
local visitBar: Frame? = nil
local visitLabel: TextLabel? = nil

local isOpen = false
local openTrove: any = nil
local rows: { [Player]: Row } = {}
local rowTrove: any = nil
local listFrame: ScrollingFrame? = nil
local emptyLabel: TextLabel? = nil
local busy = false
local panelTitle: TextLabel? = nil
local panelSubtitle: TextLabel? = nil
local inviteBtn: TextButton? = nil
local inviteBusy = false -- a prompt is open: no second one until GameInvitePromptClosed
local inviteAllowed = false -- CanSendGameInviteAsync said yes (asked once per panel open)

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

local function bindUiScale(sg: ScreenGui, trove: any)
	PanelLayout.bindScale(sg, trove)
end

local function popOnPress(trove: any, btn: GuiButton)
	local s: UIScale = make("UIScale", { Scale = 1, Parent = btn })
	trove:Connect(btn.MouseButton1Down, function()
		s.Scale = 0.92
		TweenService:Create(s, POP, { Scale = 1 }):Play()
	end)
end

-- chunky Mission Control button (>= 68 logical px tall: 44 px touch target at 0.65 scale)
local function actionButton(props: { [string]: any }, accent: Color3): TextButton
	props.AutoButtonColor = false
	props.BackgroundColor3 = props.BackgroundColor3 or C.inset
	props.BorderSizePixel = 0
	props.Font = props.Font or FONT_HEAVY
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextSize = props.TextSize or 18
	return make("TextButton", props, { corner(12), stroke(accent, 0.3, 1.6) })
end

----------------------------------------------------------------------------
-- state helpers
----------------------------------------------------------------------------
local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function plotIndexOf(p: Player): number?
	return PlotRules.index(p:GetAttribute("PlotIndex"))
end

local function plotModelOf(index: number?): Instance?
	if not index then
		return nil
	end
	local plots = workspace:FindFirstChild("Plots")
	return plots and plots:FindFirstChild(tostring(index))
end

local function countOf(plot: Instance?, attribute: string): number
	local v = plot and plot:GetAttribute(attribute)
	return if typeof(v) == "number" then v else 0
end

local function hostOf(index: number): Player?
	for _, p in Players:GetPlayers() do
		if p ~= player and plotIndexOf(p) == index then
			return p
		end
	end
	return nil
end

local function otherPlayers(): { Player }
	local list = {}
	for _, p in Players:GetPlayers() do
		if p ~= player then
			table.insert(list, p)
		end
	end
	table.sort(list, function(a, b)
		return (plotIndexOf(a) or math.huge) < (plotIndexOf(b) or math.huge)
	end)
	return list
end

local function shortWait(res: any): string
	local w = if typeof(res) == "table" then tonumber(res.wait) else nil
	if not w then
		return ""
	end
	if w >= 60 then
		return (" (%d min)"):format(math.ceil(w / 60))
	end
	return (" (%d s)"):format(math.ceil(w))
end

----------------------------------------------------------------------------
-- remotes
----------------------------------------------------------------------------
local close: () -> ()

local function visit(target: Player)
	if busy then
		return
	end
	busy = true
	local ok, res = pcall(Net.invoke, "VisitPlot", target.UserId)
	busy = false
	if ok and typeof(res) == "table" and res.ok then
		close()
		HUDController.toast(("Welcome to %s's base!"):format(target.DisplayName), C.cyan)
		return
	end
	local reason = if ok and typeof(res) == "table" then res.reason else nil
	if reason == "cooldown" or res == nil then
		HUDController.toast("Slow down!" .. shortWait(res), C.amber)
	elseif reason == "in_run" then
		HUDController.toast("Finish your flight first", C.amber)
	elseif reason == "offline" then
		HUDController.toast(("%s has left"):format(target.DisplayName), C.amber)
	else
		HUDController.toast("Can't visit right now", C.amber)
	end
end

local function returnHome()
	if busy then
		return
	end
	busy = true
	local ok, res = pcall(Net.invoke, "ReturnHome")
	busy = false
	if ok and typeof(res) == "table" and res.ok then
		HUDController.toast("Back home", C.cyan)
		return
	end
	local reason = if ok and typeof(res) == "table" then res.reason else nil
	if reason == "cooldown" or res == nil then
		HUDController.toast("Slow down!" .. shortWait(res), C.amber)
	else
		HUDController.toast("Can't go home right now", C.amber)
	end
end

local function react(target: Player, reaction: Social.Reaction)
	if busy then
		return
	end
	busy = true
	local ok, res = pcall(Net.invoke, "SendReaction", target.UserId, reaction.id)
	busy = false
	if ok and typeof(res) == "table" and res.ok then
		HUDController.toast(("You sent %s %s"):format(target.DisplayName, reaction.emoji), reaction.color)
		return
	end
	local reason = if ok and typeof(res) == "table" then res.reason else nil
	if reason == "cooldown" or res == nil then
		HUDController.toast("Slow down!", C.amber)
	elseif reason == "already" then
		HUDController.toast(
			("You already sent %s a %s. Try again later%s"):format(target.DisplayName, reaction.emoji, shortWait(res)),
			C.amber
		)
	elseif reason == "offline" then
		HUDController.toast(("%s has left"):format(target.DisplayName), C.amber)
	else
		HUDController.toast("Can't send that right now", C.amber)
	end
end

----------------------------------------------------------------------------
-- Players panel
----------------------------------------------------------------------------
local function refreshCounts()
	for p, row in rows do
		local index = plotIndexOf(p)
		row.plotLabel.Text = if index then ("PLOT %d"):format(index) else "NO PLOT"
		local plot = plotModelOf(index)
		for _, r in Social.reactions do
			local l = row.counts[r.id]
			local text = ("%s %d"):format(r.emoji, countOf(plot, r.attribute))
			if l.Text ~= text then
				l.Text = text
			end
		end
	end
end

local function buildRow(target: Player, order: number, parent: Instance, trove: any): Row
	local frame: Frame = make("Frame", {
		Name = "Row_" .. target.UserId,
		LayoutOrder = order,
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, -8, 0, 92),
		Parent = parent,
	}, { corner(12), stroke(C.cyan, 0.75, 1) })

	makeLabel({
		Name = "Name",
		Text = target.DisplayName,
		Font = FONT_HEAVY,
		TextSize = 20,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(16, 12),
		Size = UDim2.new(1, -420, 0, 24),
		Parent = frame,
	})
	local plotLabel = makeLabel({
		Name = "Plot",
		Text = "",
		TextSize = 13,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(16, 38),
		Size = UDim2.new(1, -420, 0, 16),
		Parent = frame,
	})
	local counts: { [string]: TextLabel } = {}
	for i, r in Social.reactions do
		counts[r.id] = makeLabel({
			Name = "Count" .. r.id,
			Text = "",
			Font = FONT_BODY,
			TextSize = 15,
			TextColor3 = C.muted,
			Position = UDim2.fromOffset(16 + (i - 1) * 62, 60),
			Size = UDim2.fromOffset(60, 18),
			Parent = frame,
		})
	end

	local visitBtn = actionButton({
		Name = "Visit",
		Text = "VISIT",
		BackgroundColor3 = C.cyan,
		TextColor3 = C.cyanDark,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -244, 0.5, 0),
		Size = UDim2.fromOffset(150, 70),
		Parent = frame,
	}, C.cyan)
	popOnPress(trove, visitBtn)
	trove:Connect(visitBtn.Activated, function()
		task.spawn(visit, target)
	end)

	-- Trade / Gift (#671): only while TradeController says the feature is on for this player
	local tradeBtn = actionButton({
		Name = "TradeGift",
		Text = "TRADE / GIFT",
		TextSize = 14,
		BackgroundColor3 = C.amber,
		TextColor3 = C.cyanDark,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -244 - 150 - 8, 0.5, 0),
		Size = UDim2.fromOffset(110, 70),
		Parent = frame,
	}, C.amber)
	popOnPress(trove, tradeBtn)
	local nameLabel = frame:FindFirstChild("Name") :: TextLabel?
	local function applyTradeAvailability(on: boolean)
		tradeBtn.Visible = on
		if nameLabel then
			nameLabel.Size = UDim2.new(1, if on then -540 else -420, 0, 24)
		end
	end
	applyTradeAvailability(TradeController.isAvailable())
	trove:Connect(TradeController.AvailabilityChanged, applyTradeAvailability)
	trove:Connect(tradeBtn.Activated, function()
		if TradeController.isAvailable() then
			TradeController.openMenu(target)
		end
	end)

	for i, r in Social.reactions do
		local b = actionButton({
			Name = "React" .. r.id,
			Text = r.emoji,
			TextSize = 30,
			Font = FONT,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12 - (3 - i) * 76, 0.5, 0),
			Size = UDim2.fromOffset(70, 70),
			Parent = frame,
		}, r.color)
		popOnPress(trove, b)
		trove:Connect(b.Activated, function()
			task.spawn(react, target, r)
		end)
	end

	return { target = target, frame = frame, plotLabel = plotLabel, counts = counts }
end

-- INVITE FRIENDS sits under the empty-state text, or in the header left of the close button when
-- other players are listed. Hidden unless Roblox says this player can send invites.
local function layoutInvite(others: number)
	local btn = inviteBtn
	if btn then
		btn.Visible = inviteAllowed
		if others == 0 then
			btn.AnchorPoint = Vector2.new(0.5, 0)
			btn.Position = UDim2.new(0.5, 0, 0, 250)
		else
			btn.AnchorPoint = Vector2.new(1, 0)
			btn.Position = UDim2.new(1, -14 - 68 - 10, 0, 18)
		end
	end
	local widthCut = if inviteAllowed and others > 0 then -330 else -120
	if panelTitle then
		panelTitle.Size = UDim2.new(1, widthCut, 0, 30)
	end
	if panelSubtitle then
		panelSubtitle.Size = UDim2.new(1, widthCut, 0, 18)
	end
	if emptyLabel then
		emptyLabel.Text = if inviteAllowed
			then "Nobody else is here yet.\nInvite a friend to visit their base!"
			else "Nobody else is here yet."
	end
end

local function buildInviteButton(panel: Frame, trove: any)
	local btn = actionButton({
		Name = "InviteFriends",
		Text = "INVITE FRIENDS",
		TextSize = 18,
		BackgroundColor3 = C.cyan,
		TextColor3 = C.cyanDark,
		Size = UDim2.fromOffset(220, 56),
		Visible = false,
		ZIndex = 22,
		Parent = panel,
	}, C.cyan)
	popOnPress(trove, btn)
	inviteBtn = btn
	local function onInvite()
		if inviteBusy then
			return
		end
		inviteBusy = true
		btn.Active = false
		btn.BackgroundColor3 = C.disabled
		local ok = pcall(function()
			SocialService:PromptGameInvite(player)
		end)
		if not ok then
			inviteBusy = false
			btn.Active = true
			btn.BackgroundColor3 = C.cyan
		end
	end
	PanelLayout.padHit(btn, onInvite)
	trove:Connect(btn.Activated, onInvite)
	trove:Connect(SocialService.GameInvitePromptClosed, function(who: Player)
		if who ~= player then
			return
		end
		inviteBusy = false
		btn.Active = true
		btn.BackgroundColor3 = C.cyan
	end)
end

local function rebuildRows()
	local list = listFrame
	if not (isOpen and list and openTrove) then
		return
	end
	if rowTrove then
		rowTrove:Clean()
	end
	table.clear(rows)
	local trove = openTrove:Extend()
	rowTrove = trove
	local others = otherPlayers()
	for i, p in others do
		local row = buildRow(p, i, list, trove)
		trove:Add(row.frame)
		rows[p] = row
	end
	if emptyLabel then
		emptyLabel.Visible = #others == 0
	end
	layoutInvite(#others)
	refreshCounts()
end

local function buildPanel(gui: ScreenGui, trove: any)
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
	PanelClose.bind(trove, close)

	local panel: Frame = make("Frame", {
		Name = "PlayersPanel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(720, 520),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		ZIndex = 21,
		Parent = gui,
	}, {
		corner(18),
		stroke(C.cyan, 0.35, 1.8),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
		make("UISizeConstraint", { MaxSize = Vector2.new(720, 520) }),
	})
	PanelLayout.fit(panel, Vector2.zero, Vector2.new(720, 520)) -- always inside the safe area (phone test K3)
	trove:Add(panel)
	local scale: UIScale = make("UIScale", { Scale = 0.85, Parent = panel })
	TweenService:Create(scale, POP, { Scale = 1 }):Play()

	panelTitle = makeLabel({
		Text = "PLAYERS",
		Font = FONT_HEAVY,
		TextSize = 26,
		Position = UDim2.fromOffset(24, 18),
		Size = UDim2.new(1, -120, 0, 30),
		ZIndex = 22,
		Parent = panel,
	})
	panelSubtitle = makeLabel({
		Text = "Visit a base or send a reaction",
		Font = FONT_BODY,
		TextSize = 15,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(24, 50),
		Size = UDim2.new(1, -120, 0, 18),
		ZIndex = 22,
		Parent = panel,
	})
	local closeBtn = actionButton({
		Name = "Close",
		Text = "X",
		TextSize = 24,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 12),
		Size = UDim2.fromOffset(68, 68),
		ZIndex = 22,
		Parent = panel,
	}, C.cyan)
	popOnPress(trove, closeBtn)
	trove:Connect(closeBtn.Activated, function()
		close()
	end)

	local list: ScrollingFrame = make("ScrollingFrame", {
		Name = "List",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(16, 92),
		Size = UDim2.new(1, -32, 1, -108),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 22,
		Parent = panel,
	}, {
		make("UIListLayout", {
			Padding = UDim.new(0, 10),
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
		}),
		make("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }),
	})
	listFrame = list
	emptyLabel = makeLabel({
		Name = "Empty",
		Text = "Nobody else is here yet.",
		Font = FONT_BODY,
		TextSize = 18,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(16, 180),
		Size = UDim2.new(1, -32, 0, 60),
		Visible = false,
		ZIndex = 22,
		Parent = panel,
	})
	buildInviteButton(panel, trove)
end

local function open()
	local gui = rootGui
	if isOpen or not gui or not isAtBase() then
		return
	end
	isOpen = true
	openTrove = lifecycleTrove:Extend()
	buildPanel(gui, openTrove)
	BaseEvents.StationOpened:Fire(STATION_ID) -- after the panel exists: never cover with no panel
	openTrove:Connect(Players.PlayerAdded, rebuildRows)
	openTrove:Connect(Players.PlayerRemoving, function()
		task.defer(rebuildRows)
	end)
	rebuildRows()
	-- ask Roblox once per open (it yields); a closed panel or an error means no button
	local asked = openTrove
	task.spawn(function()
		local ok, can = pcall(function()
			return SocialService:CanSendGameInviteAsync(player)
		end)
		if isOpen and openTrove == asked and ok and can == true then
			inviteAllowed = true
			layoutInvite(#otherPlayers())
		end
	end)
end

close = function()
	if not isOpen then
		return
	end
	isOpen = false
	table.clear(rows)
	rowTrove = nil
	listFrame = nil
	emptyLabel = nil
	panelTitle = nil
	panelSubtitle = nil
	inviteBtn = nil
	inviteAllowed = false
	inviteBusy = false
	if openTrove then
		openTrove:Clean()
		openTrove = nil
	end
	BaseEvents.StationClosed:Fire(STATION_ID)
end

----------------------------------------------------------------------------
-- base button + visiting bar
----------------------------------------------------------------------------
-- two little heads: "players" icon without an image asset
local function buildPlayersIcon(parent: Instance)
	local holder: Frame = make("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.42),
		Size = UDim2.fromOffset(40, 28),
		ZIndex = 3,
		Parent = parent,
	})
	for i, x in { 4, 20 } do
		local color = if i == 1 then C.cyan else C.fg
		make("Frame", {
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(x + 3, 0),
			Size = UDim2.fromOffset(10, 10),
			ZIndex = 3,
			Parent = holder,
		}, { make("UICorner", { CornerRadius = UDim.new(0.5, 0) }) })
		make("Frame", {
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(x, 13),
			Size = UDim2.fromOffset(16, 13),
			ZIndex = 3,
			Parent = holder,
		}, { corner(6) })
	end
end

local function buildRootGui()
	local trove = lifecycleTrove
	local gui: ScreenGui = make("ScreenGui", {
		Name = "Social",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.PanelLow,
	})
	trove:Add(gui)
	bindUiScale(gui, trove)

	-- under CollectionBookController's Book button (y = 94, h = 70 -> y = 176)
	local btn: TextButton = make("TextButton", {
		Name = "PlayersButton",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(16, 176),
		Size = UDim2.fromOffset(70, 70),
		ZIndex = 2,
		Parent = gui,
	}, {
		corner(16),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
		stroke(C.cyan, 0.35, 1.8),
	})
	buildPlayersIcon(btn)
	makeLabel({
		Text = "PLAYERS",
		Font = FONT_HEAVY,
		TextSize = 11,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.new(1, -6, 0, 13),
		ZIndex = 4,
		Parent = btn,
	})
	popOnPress(trove, btn)
	trove:Connect(btn.Activated, function()
		if isOpen then
			close()
		else
			open()
		end
	end)

	-- visiting bar (top centre)
	local bar: Frame = make("Frame", {
		Name = "VisitingBar",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.fromOffset(460, 84),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 2,
		Parent = gui,
	}, {
		corner(16),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
		stroke(C.amber, 0.3, 1.8),
	})
	makeLabel({
		Text = "VISITING",
		Font = FONT_HEAVY,
		TextSize = 12,
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(18, 16),
		Size = UDim2.new(1, -220, 0, 14),
		ZIndex = 3,
		Parent = bar,
	})
	local label = makeLabel({
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 18,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(18, 34),
		Size = UDim2.new(1, -220, 0, 24),
		ZIndex = 3,
		Parent = bar,
	})
	local homeBtn = actionButton({
		Name = "ReturnHome",
		Text = "RETURN HOME",
		TextSize = 16,
		BackgroundColor3 = C.amber,
		TextColor3 = C.cyanDark,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(190, 68),
		ZIndex = 3,
		Parent = bar,
	}, C.amber)
	popOnPress(trove, homeBtn)
	trove:Connect(homeBtn.Activated, function()
		task.spawn(returnHome)
	end)

	playersBtn = btn
	visitBar = bar
	visitLabel = label
	rootGui = gui
	gui.Parent = player:WaitForChild("PlayerGui")
	btn.Visible = isAtBase()
end

local function refreshVisitBar(atBase: boolean)
	local bar, label = visitBar, visitLabel
	if not (bar and label) then
		return
	end
	local index = PlotRules.index(player:GetAttribute("VisitingPlot"))
	local show = atBase and index ~= nil
	if show and index then
		local host = hostOf(index)
		local text = if host then ("%s's base"):format(host.DisplayName) else ("Plot %d"):format(index)
		if label.Text ~= text then
			label.Text = text
		end
	end
	if bar.Visible ~= show then
		bar.Visible = show
	end
end

----------------------------------------------------------------------------
-- other plots: prompt lock + reaction billboard
----------------------------------------------------------------------------
local plotTroves: { [Instance]: any } = {}

local function isOtherPlot(plot: Instance): boolean
	local owner = plot:GetAttribute("OwnerUserId")
	return typeof(owner) == "number" and owner ~= player.UserId
end

-- one Enabled watcher per prompt (keyed by prompt): a prompt that streams in again is not hooked
-- twice, and a destroyed prompt drops its entry, so streaming never piles up connections
local function lockPrompt(locked: { [ProximityPrompt]: RBXScriptConnection }, prompt: ProximityPrompt)
	prompt.Enabled = false
	if locked[prompt] then
		return
	end
	locked[prompt] = prompt:GetPropertyChangedSignal("Enabled"):Connect(function()
		if prompt.Enabled then
			prompt.Enabled = false
		end
	end)
	prompt.Destroying:Once(function()
		local c = locked[prompt]
		locked[prompt] = nil
		if c then
			c:Disconnect()
		end
	end)
end

local function padPart(plot: Instance): BasePart?
	local pad = plot:FindFirstChild("LaunchPad")
	if pad and pad:IsA("BasePart") then
		return pad
	elseif pad and pad:IsA("Model") then
		return pad.PrimaryPart or pad:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function buildBillboard(trove: any, plot: Instance)
	if plot:FindFirstChild(SIGN_NAME, true) then
		return -- the real sign from Studio shows the counts
	end
	local adornee = padPart(plot)
	if not adornee then
		return
	end
	local bb: BillboardGui = make("BillboardGui", {
		Name = BILLBOARD_NAME,
		Adornee = adornee,
		AlwaysOnTop = false,
		LightInfluence = 0,
		MaxDistance = 260,
		Size = UDim2.fromOffset(260, 92),
		StudsOffsetWorldSpace = Vector3.new(0, adornee.Size.Y / 2 + 34, 0),
		ResetOnSpawn = false,
	})
	local card: Frame = make("Frame", {
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Parent = bb,
	}, {
		corner(14),
		stroke(C.cyan, 0.35, 2),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
	})
	local nameLabel = makeLabel({
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 20,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(8, 8),
		Size = UDim2.new(1, -16, 0, 26),
		Parent = card,
	})
	local countsLabel = makeLabel({
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 24,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(8, 42),
		Size = UDim2.new(1, -16, 0, 40),
		Parent = card,
	})
	local function refresh()
		local owner = plot:GetAttribute("OwnerUserId")
		local p = if typeof(owner) == "number" then Players:GetPlayerByUserId(owner) else nil
		nameLabel.Text = if p then ("%s's base"):format(p.DisplayName) else "Base"
		local parts = {}
		for _, r in Social.reactions do
			table.insert(parts, ("%s %d"):format(r.emoji, countOf(plot, r.attribute)))
		end
		countsLabel.Text = table.concat(parts, "   ")
	end
	for _, r in Social.reactions do
		trove:Connect(plot:GetAttributeChangedSignal(r.attribute), refresh)
	end
	refresh()
	-- under PlayerGui so it is local and never replicates; destroyed with the plot's trove
	bb.Parent = player:WaitForChild("PlayerGui")
	trove:Add(bb)
end

local function unwatchPlot(plot: Instance)
	local t = plotTroves[plot]
	plotTroves[plot] = nil
	if t then
		t:Clean()
	end
end

local function watchPlot(plot: Instance)
	unwatchPlot(plot)
	if not isOtherPlot(plot) then
		return
	end
	local trove = lifecycleTrove:Extend()
	plotTroves[plot] = trove
	local locked: { [ProximityPrompt]: RBXScriptConnection } = {}
	trove:Add(function()
		for _, c in locked do
			c:Disconnect()
		end
		table.clear(locked)
	end)
	for _, d in plot:GetDescendants() do
		if d:IsA("ProximityPrompt") then
			lockPrompt(locked, d)
		end
	end
	trove:Connect(plot.DescendantAdded, function(d: Instance)
		if d:IsA("ProximityPrompt") then
			lockPrompt(locked, d)
		end
	end)
	-- the pad may stream in after the plot: retry the billboard once it appears
	local built = false
	local function tryBillboard()
		if built or not padPart(plot) then
			return
		end
		built = true
		buildBillboard(trove, plot)
	end
	trove:Connect(plot.ChildAdded, tryBillboard)
	tryBillboard()
end

local plotsConns = Trove.new()
local function watchPlotsFolder(folder: Instance?)
	plotsConns:Clean()
	for plot in plotTroves do
		unwatchPlot(plot)
	end
	if not folder then
		return
	end
	for _, plot in folder:GetChildren() do
		watchPlot(plot)
		plotsConns:Connect(plot:GetAttributeChangedSignal("OwnerUserId"), function()
			watchPlot(plot)
		end)
	end
	plotsConns:Connect(folder.ChildAdded, function(plot: Instance)
		watchPlot(plot)
		plotsConns:Connect(plot:GetAttributeChangedSignal("OwnerUserId"), function()
			watchPlot(plot)
		end)
	end)
	plotsConns:Connect(folder.ChildRemoved, unwatchPlot)
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
function SocialController.open()
	open()
end

function SocialController.close()
	close()
end

function SocialController.isOpen(): boolean
	return isOpen
end

function SocialController.init()
	buildRootGui()

	Net.on("ReactionReceived", function(fromName: unknown, reactionId: unknown)
		if typeof(fromName) ~= "string" or typeof(reactionId) ~= "string" then
			return
		end
		local r = Social.reactionById[reactionId]
		if not r then
			return
		end
		HUDController.toast(("%s sent %s"):format(fromName, r.emoji), r.color, true)
	end)

	lifecycleTrove:Connect(LaunchEvents.ChapterChosen, close)
	lifecycleTrove:Connect(BaseEvents.StationOpened, function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)

	lifecycleTrove:Connect(workspace.ChildAdded, function(child: Instance)
		if child.Name == "Plots" then
			watchPlotsFolder(child)
		end
	end)
	watchPlotsFolder(workspace:FindFirstChild("Plots"))
end

function SocialController.start()
	-- low-frequency base visibility + counts (no per-frame work)
	-- the button hides under any open window, the Players panel included (see
	-- SettingsController.updateVisibility)
	local function refreshButton()
		local btn = playersBtn
		local show = isAtBase() and not ModalState.isCovered()
		if btn and btn.Visible ~= show then
			btn.Visible = show
		end
	end
	ModalState.Changed:Connect(refreshButton)
	refreshButton() -- a window may already be open (Welcome Back at join)
	task.spawn(function()
		while true do
			task.wait(POLL_SECONDS)
			local atBase = isAtBase()
			refreshButton()
			if not atBase and isOpen then
				close()
			end
			refreshVisitBar(atBase)
			if isOpen then
				refreshCounts()
			end
		end
	end)
end

return SocialController
