--!strict
-- SkyEventChip (Stage 8 #334): the "EVENT ACTIVE" HUD chip + "event started" toast.
-- No remotes: the timetable is pure (SkyEventSchedule over workspace:GetServerTimeNow()), polled
-- once per second (no per-frame work).
--   * chip: an event is on in the player's chapter -> icon + "Star Shower · Edge of Space · 3:12",
--     border in the event colour. At the base with nothing on -> "Next: Star Shower in 1:30" if it is
--     under 60 min away. In flight with nothing on -> hidden.
--   * tap / click the chip -> a small card (icon, name, zone, blurb, time). Closes via X / Esc / B.
--   * toast when a NEW occurrence starts in the player's chapter (not for one already running on join).
--   * Studio only: workspace attribute "SkyEventPreview" = "<EventId>" fakes that event (first zone,
--     minimum length, starting now); clear it to end it. #284 reuses the attribute for the visuals.
-- Chapter: in flight FlightController.state.chapter; at the base the chapter the LAUNCH button shows,
-- i.e. the last LaunchEvents.ChapterChosen (Chapter 1 until the player launches another).
-- Placement (phone test 2026-12-03, E5): in the free part of Roblox's top bar (GuiService.TopbarInset,
-- PanelLayout area "TopbarFree"), 5 px from the top, centred when it fits, never over the Roblox menu /
-- chat / mic buttons. Too narrow: the short text ("<event> · 3:12"); still too narrow: just under the
-- top bar (base: centre; flight: right, clear of the warnings + zone banner at top centre).
-- PC in flight (no touch controls, #429 B2): always the under-the-bar place on the right. The wide
-- top bar is free there, but a chip at top centre sits on the zone banner and the ISS / satellite
-- art; phones keep the top bar (their screen has no room under it).
-- The chip's own ScreenGui ignores the GUI inset (TopbarInset is in screen pixels); the info card
-- stays in a safe-area ScreenGui of its own. Both use the HUD's UIScale rule.
-- Pure logic: Shared/SkyEventWatch (spec: scripts/tests/SkyEventWatch.spec.luau).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local SkyEventArt = require(Shared.Config.SkyEventArt)
local SkyEventFormat = require(Shared.SkyEventFormat)
local SkyEventPreview = require(Shared.SkyEventPreview)
local SkyEventSchedule = require(Shared.SkyEventSchedule)
local SkyEventWatch = require(Shared.SkyEventWatch)
local TopbarFit = require(Shared.TopbarFit)
local SkyEvents = require(Shared.Config.SkyEvents)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)
local InputController = require(Controllers.InputController)
local LaunchEvents = require(Controllers.LaunchEvents)
local ModalState = require(Controllers.ModalState)
local PanelLayout = require(Controllers.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local SkyEventChip = {}

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
}

local CHIP_SIZE = Vector2.new(360, 44) -- logical: the widest chip, and its size under the top bar
local CHIP_TEXT = 16
local TOP_GAP = 5 -- screen px between the top of the screen (or the top bar) and the chip
local SIDE_GAP = 6 -- screen px kept free next to the Roblox buttons
local MAX_BAR_H = 44 -- screen px: the chip's height inside the top bar at most
local CHIP_BG_ALPHA = 0.14
local FADE_SECONDS = 0.3 -- rift suppress fade duration (#598)

local trove: any = nil
local cardTrove: any = nil
local gui: ScreenGui? = nil
local cardGui: ScreenGui? = nil
local chipScale: UIScale? = nil
local chip: TextButton? = nil
local fullText, shortText = "", ""
local chipStroke: UIStroke? = nil
local chipIcon: ImageLabel? = nil
local chipText: TextLabel? = nil
local card: Frame? = nil
local cardRefs: { [string]: any } = {}

local baseChapter = 1
local shown: SkyEventSchedule.Occurrence? = nil -- what the chip shows right now (nil = hidden)
local shownIsNext = false

-- toast baseline
local lastActive: SkyEventSchedule.Occurrence? = nil
local lastChapter = -1

-- rift suppression (#598)
local expeditionController: { isAtBase: () -> boolean }? = nil
local suppressed = false
local wasAtBase = false
local fadeTweens: { Tween } = {}
local fadeGen = 0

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
	props.Text = props.Text or ""
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

local function eventColor(id: string): Color3
	return SkyEventArt.colors[id] or C.cyan
end

----------------------------------------------------------------------------
-- context
----------------------------------------------------------------------------
local function inFlight(): boolean
	return FlightController.state.active
end

local function atBase(): boolean
	local ec = expeditionController
	if not ec then
		-- lazy require: ExpeditionController requires SkyEventChip for rift suppression (#598)
		ec = (require :: any)(Controllers.ExpeditionController)
		expeditionController = ec
	end
	return (ec :: { isAtBase: () -> boolean }).isAtBase() and not FlightController.state.active
end

local function currentChapter(): number
	if inFlight() then
		return FlightController.state.chapter
	end
	return baseChapter
end

----------------------------------------------------------------------------
-- UI
----------------------------------------------------------------------------
local function closeCard()
	if cardTrove then
		cardTrove:Clean()
		cardTrove = nil
	end
	if card then
		card.Visible = false
	end
	ModalState.uncover("skyEventCard")
end

local refreshCard: (now: number) -> ()

local function openCard()
	local o = shown
	if not o or not card then
		return
	end
	closeCard()
	cardTrove = Trove.new()
	card.Visible = true
	if atBase() then
		ModalState.cover("skyEventCard") -- a window like any other: LAUNCH and the CH tabs hide under it (K2)
	end
	PanelClose.bind(cardTrove, closeCard)
	cardTrove:Connect(cardRefs.close.Activated, closeCard)
	refreshCard(workspace:GetServerTimeNow())
end

function refreshCard(now: number)
	local c = card
	local o = shown
	if not c or not c.Visible or not o then
		return
	end
	local event = SkyEvents.byId[o.id]
	if not event then
		return
	end
	local color = eventColor(o.id)
	cardRefs.icon.Image = SkyEventArt.icons[o.id] or ""
	cardRefs.stroke.Color = color
	cardRefs.name.Text = event.name
	cardRefs.name.TextColor3 = color:Lerp(C.fg, 0.3)
	cardRefs.zone.Text = "Where: " .. SkyEventFormat.zoneName(o.chapter, o.zone)
	cardRefs.blurb.Text = event.blurb
	if now < o.startsAt then
		cardRefs.time.Text = "Starts in " .. SkyEventFormat.clock(o.startsAt - now)
	else
		cardRefs.time.Text = "Time left " .. SkyEventFormat.clock(o.endsAt - now)
	end
end

local function buildCard(parent: ScreenGui)
	local c = make("Frame", {
		Name = "SkyEventCard",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(380, 250),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.06,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
		Parent = parent,
	}, { corner(12) })
	cardRefs.stroke = make("UIStroke", {
		Color = C.cyan,
		Thickness = 2,
		Transparency = 0.2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = c,
	})
	cardRefs.icon = make("ImageLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(16, 16),
		Size = UDim2.fromOffset(84, 84),
		ZIndex = 6,
		Parent = c,
	})
	cardRefs.name = label({
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		Position = UDim2.fromOffset(112, 22),
		Size = UDim2.new(1, -170, 0, 30),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 6,
		Parent = c,
	})
	cardRefs.zone = label({
		TextSize = 16,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(112, 54),
		Size = UDim2.new(1, -128, 0, 20),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 6,
		Parent = c,
	})
	cardRefs.time = label({
		Font = Enum.Font.GothamBlack,
		TextSize = 18,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(112, 76),
		Size = UDim2.new(1, -128, 0, 24),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 6,
		Parent = c,
	})
	cardRefs.blurb = label({
		Font = Enum.Font.GothamMedium,
		TextSize = 17,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(16, 116),
		Size = UDim2.new(1, -32, 0, 70),
		ZIndex = 6,
		Parent = c,
	})
	label({
		Text = "Esc or B to close",
		Font = Enum.Font.GothamMedium,
		TextSize = 14,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(16, 214),
		Size = UDim2.new(1, -32, 0, 20),
		ZIndex = 6,
		Parent = c,
	})
	-- X button: the card scales like the HUD (UIScale), 44 logical px
	cardRefs.close = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 10),
		Size = UDim2.fromOffset(44, 44),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Text = "X",
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextColor3 = C.fg,
		ZIndex = 7,
		Parent = c,
	}, { corner(8) })
	PanelLayout.padHit(cardRefs.close, closeCard) -- a 44 px touch area on phones, look unchanged
	card = c
end

-- The chip's gui ignores the insets (it lives in the top bar), so it can't use PanelLayout.bindScale
-- (that one puts its gui in the safe area). Same scale rule, same camera handling.
local function bindChipScale(sg: ScreenGui): UIScale
	local scale = make("UIScale", { Parent = sg })
	local camConn: RBXScriptConnection? = nil
	local function rescale()
		local cam = workspace.CurrentCamera
		if cam then
			scale.Scale = PanelLayout.scaleFor(cam.ViewportSize)
		end
	end
	local function bindCamera()
		if camConn then
			camConn:Disconnect()
		end
		local cam = workspace.CurrentCamera
		camConn = if cam then cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescale) else nil
		rescale()
	end
	trove:Add(function()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
	end)
	trove:Connect(workspace:GetPropertyChangedSignal("CurrentCamera"), bindCamera)
	bindCamera()
	return scale
end

-- Digits are measured as "0", so the chip keeps its width while the clock ticks (GothamBold digits
-- are not all equally wide) and never flips between the full and the short text once a second.
local function textWidth(text: string): number
	local stable = string.gsub(text, "%d", "0")
	local ok, size = pcall(function()
		return TextService:GetTextSize(stable, CHIP_TEXT, Enum.Font.GothamBold, Vector2.new(4000, 100))
	end)
	return if ok then size.X else #text * CHIP_TEXT * 0.6
end

-- Put the chip in the free part of the top bar, or just under it (see the header).
local function placeChip()
	local b, sg, sc, icon, txt = chip, gui, chipScale, chipIcon, chipText
	if not (b and sg and sc and icon and txt) then
		return
	end
	local s = math.max(sc.Scale, 0.01)
	local screenW = sg.AbsoluteSize.X
	local free = PanelLayout.topbarFree(SIDE_GAP, TOP_GAP)
	-- logical, rounded: UDim offsets are whole numbers, and 44 / 0.8 = 54.999... would drop to 54
	local barH = math.floor(math.min(free.Height, MAX_BAR_H) / s + 0.5)
	local function widthFor(t: string, h: number): number
		return math.min(CHIP_SIZE.X, h + textWidth(t) + 14)
	end
	local function setLayout(h: number)
		icon.Position = UDim2.fromOffset(4, 4)
		icon.Size = UDim2.fromOffset(h - 8, h - 8)
		txt.Position = UDim2.fromOffset(h + 2, 0)
		txt.Size = UDim2.new(1, -(h + 8), 1, 0)
	end

	-- 1) in the top bar: the full text, else the short one (never truncated up here: a text wider
	-- than the design chip's text area counts as not fitting)
	local pcFlight = inFlight() and not InputController.hasTouchControls()
	if barH * s >= 24 and not pcFlight then
		local options = { fullText, shortText }
		local widths = {}
		for i, t in options do
			local tw = textWidth(t)
			widths[i] = if t ~= "" and tw <= CHIP_SIZE.X - CHIP_SIZE.Y - 14 then barH + tw + 14 else math.huge
		end
		local pick, cx = TopbarFit.choose(free.Min.X / s, free.Max.X / s, screenW / 2 / s, widths)
		if pick and cx then
			b.AnchorPoint = Vector2.new(0.5, 0)
			b.Position = UDim2.fromOffset(cx, free.Min.Y / s)
			b.Size = UDim2.fromOffset(widths[pick], barH)
			txt.Text = options[pick]
			setLayout(barH)
			b:SetAttribute("Place", if pick == 1 then "topbar" else "topbar-short")
			return
		end
	end

	-- 2) just under the top bar at the design size (the text truncates if it must)
	local y = (GuiService.TopbarInset.Max.Y + TOP_GAP) / s
	b.Size = UDim2.fromOffset(widthFor(fullText, CHIP_SIZE.Y), CHIP_SIZE.Y)
	txt.Text = fullText
	setLayout(CHIP_SIZE.Y)
	if inFlight() then
		-- right-aligned to the safe area (TopbarInset ends there), not the physical edge: this gui
		-- ignores the insets, so a notch would cut the countdown off
		local tb = GuiService.TopbarInset
		local right = if tb.Width > 0 then tb.Max.X else screenW
		b.AnchorPoint = Vector2.new(1, 0)
		b.Position = UDim2.fromOffset(right / s - 16, y)
	else
		b.AnchorPoint = Vector2.new(0.5, 0)
		b.Position = UDim2.new(0.5, 0, 0, y)
	end
	b:SetAttribute("Place", "below")
end

local function buildChip(): ScreenGui
	PanelLayout.claimArea("TopbarFree", "SkyEventChip")
	-- the chip: screen pixels, the same space as GuiService.TopbarInset
	local sg = make("ScreenGui", {
		Name = "SkyEventChipUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ScreenInsets = Enum.ScreenInsets.None,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.SkyEventChip,
		Enabled = true,
	})
	chipScale = bindChipScale(sg)

	local b = make("TextButton", {
		Name = "SkyEventChip",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(0, TOP_GAP),
		Size = UDim2.fromOffset(CHIP_SIZE.X, CHIP_SIZE.Y),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = CHIP_BG_ALPHA,
		BorderSizePixel = 0,
		AutoButtonColor = true,
		Text = "",
		Visible = false,
		Parent = sg,
	}, { corner(10) })
	chipStroke = make("UIStroke", {
		Color = C.cyan,
		Thickness = 2,
		Transparency = 0.15,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = b,
	})
	chipIcon = make("ImageLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.fromOffset(36, 36),
		Parent = b,
	})
	chipText = label({
		TextSize = CHIP_TEXT,
		Position = UDim2.fromOffset(46, 0),
		Size = UDim2.new(1, -52, 1, 0),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = b,
	})
	chip = b

	-- the info card: a safe-area ScreenGui of its own (centred under the top bar)
	local cg = make("ScreenGui", {
		Name = "SkyEventCardUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel, -- a window: the panel layer (K1)
		Enabled = true,
	})
	PanelLayout.bindScale(cg, trove)
	buildCard(cg)
	cardGui = cg

	trove:Connect(b.Activated, function()
		if suppressed then
			return
		end
		if card and card.Visible then
			closeCard()
		elseif not ModalState.isCovered() then
			-- one window at a time: the chip stays clickable in the top bar while a station panel,
			-- Welcome Back or the Launch Console is open, but the card doesn't open over them
			openCard()
		end
	end)
	-- the free top bar changes with the Roblox buttons, the screen and the scale
	trove:Connect(GuiService:GetPropertyChangedSignal("TopbarInset"), placeChip)
	trove:Connect(sg:GetPropertyChangedSignal("AbsoluteSize"), placeChip)
	trove:Connect((chipScale :: UIScale):GetPropertyChangedSignal("Scale"), placeChip)
	local pg = player:WaitForChild("PlayerGui")
	sg.Parent = pg
	cg.Parent = pg
	return sg
end

----------------------------------------------------------------------------
-- rift suppression (#598)
----------------------------------------------------------------------------
local function cancelFade()
	fadeGen += 1
	for _, tw in fadeTweens do
		tw:Cancel()
	end
	table.clear(fadeTweens)
end

local function restoreChipAlpha()
	if chip then
		chip.BackgroundTransparency = CHIP_BG_ALPHA
	end
	if chipIcon then
		chipIcon.ImageTransparency = 0
	end
	if chipText then
		chipText.TextTransparency = 0
	end
	if chipStroke then
		chipStroke.Transparency = if shownIsNext then 0.55 else 0.15
	end
end

function SkyEventChip.suppress(on: boolean)
	if suppressed == on then
		return
	end
	suppressed = on
	cancelFade()
	if not on then
		return
	end
	shown = nil
	closeCard()
	local b = chip
	if not b or not b.Visible then
		return
	end
	local myGen = fadeGen
	local info = TweenInfo.new(FADE_SECONDS, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local main = TweenService:Create(b, info, { BackgroundTransparency = 1 })
	table.insert(fadeTweens, main)
	if chipStroke then
		table.insert(fadeTweens, TweenService:Create(chipStroke, info, { Transparency = 1 }))
	end
	if chipIcon then
		table.insert(fadeTweens, TweenService:Create(chipIcon, info, { ImageTransparency = 1 }))
	end
	if chipText then
		table.insert(fadeTweens, TweenService:Create(chipText, info, { TextTransparency = 1 }))
	end
	main.Completed:Once(function()
		if fadeGen ~= myGen then
			return
		end
		table.clear(fadeTweens)
		if suppressed and chip then
			chip.Visible = false
		end
	end)
	for _, tw in fadeTweens do
		tw:Play()
	end
end

----------------------------------------------------------------------------
-- poll (once per second)
----------------------------------------------------------------------------
local function poll()
	local b = chip
	if not b or not chipText or not chipIcon or not chipStroke then
		return
	end
	local now = workspace:GetServerTimeNow()
	local chapter = currentChapter()
	local active = SkyEventPreview.occurrence(now) or SkyEventSchedule.active(chapter, now)

	local isBase = atBase()
	if isBase and not wasAtBase and suppressed then
		-- safety net: returning to the base always clears suppression even if leaveRift wasn't reached
		suppressed = false
		cancelFade()
	end
	wasAtBase = isBase

	-- toast: a NEW occurrence in this chapter (the first poll / a chapter change only sets the baseline)
	local firstPoll = chapter ~= lastChapter
	if not suppressed and SkyEventWatch.newStart(lastActive, active, firstPoll) then
		local text = SkyEventWatch.toastText(active)
		if text and active then
			HUDController.toast(text, eventColor(active.id))
		end
	end
	lastChapter = chapter
	lastActive = active

	if suppressed then
		shown = nil
		closeCard()
		if #fadeTweens == 0 then
			b.Visible = false
		end
		return
	end

	local visibleContext = isBase or inFlight()
	local nextO: SkyEventSchedule.Occurrence? = nil
	if visibleContext and not active and isBase then
		nextO = SkyEventSchedule.upcoming(chapter, now, 1)[1]
	end
	local mode = if visibleContext then SkyEventWatch.chipMode(active, nextO, now, isBase) else "hidden"

	if mode == "active" and active then
		shown = active
		shownIsNext = false
		fullText = SkyEventFormat.activeText(active, now) or ""
		shortText = SkyEventFormat.shortActiveText(active, now) or ""
	elseif mode == "next" and nextO then
		shown = nextO
		shownIsNext = true
		fullText = SkyEventFormat.nextText(nextO, now) or ""
		shortText = SkyEventFormat.shortNextText(nextO, now) or ""
	else
		shown = nil
		closeCard()
	end

	if shown then
		local o = shown :: SkyEventSchedule.Occurrence
		chipIcon.Image = SkyEventArt.icons[o.id] or ""
		chipStroke.Color = eventColor(o.id)
		restoreChipAlpha()
		placeChip()
	end
	b.Visible = shown ~= nil
	refreshCard(now)
end

function SkyEventChip.start()
	trove = Trove.new()
	gui = buildChip()
	trove:Add(gui)
	trove:Add(cardGui)
	trove:Add(cancelFade)
	trove:Connect(BaseEvents.StationOpened, closeCard) -- one window at a time
	-- the first zone of a run fires at launch: move the PC chip off the zone banner at once instead
	-- of on the next 1 s poll
	trove:Connect(FlightController.ZoneChanged, function()
		placeChip()
	end)
	trove:Connect(LaunchEvents.ChapterChosen, function(chapterId: unknown)
		closeCard() -- a launch is on its way
		if typeof(chapterId) == "number" then
			baseChapter = chapterId
		end
	end)
	local alive = true
	trove:Add(function()
		alive = false
	end)
	while alive do
		xpcall(poll, function(err: unknown)
			warn("[SkyEventChip] poll failed: " .. tostring(err))
		end)
		task.wait(1)
	end
end

return SkyEventChip
