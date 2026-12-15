--!strict
-- FusionLabController (Stage 7 #263): the Fusion panel of the Evolution Lab.
-- Opened from the "FUSION" button in the Evolution Lab panel (EvolutionLabController.openFusion).
--   * Pick an input rarity and a count (3 / 5 / 10); locked creatures (aquarium, companion,
--     evolving, in cargo) are counted and the reason shown. The least precious free creatures are
--     picked automatically.
--   * Shows the odds before starting: output rarity, time, modifier and size chances.
--   * One job at a time: live countdown (server clock), Claim button, reveal of the rolled creature.
--   * Active job view (2026-12-01): "Rare x3 -> Epic", a card per creature being fused (slowly turning
--     ViewportFrame from VirtualGrid.clonePreviewModel; rarity "?" cards for jobs started before the
--     server stored `inputs`), a progress bar and the countdown. Built once per job id.
--   * The Evolution Lab's Chamber shows the job (orbs) and plays the claim reveal: EvolutionLabController
--     owns the Chamber and registers itself through FusionLabController.setClaimHandler (it already
--     requires this module, so this one can't require it back).
-- All rules come from Shared/FusionRules; the server (FusionService) re-validates everything.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Creatures = require(Shared.Config.Creatures)
local Fusion = require(Shared.Config.Fusion)
local FusionPick = require(Shared.FusionPick)
local FusionRules = require(Shared.FusionRules)
local Modifiers = require(Shared.Config.Modifiers)
local Net = require(Shared.Net)
local NumberFormat = require(Shared.Util.NumberFormat)
local PanelClose = require(Shared.Util.PanelClose)
local Rarities = require(Shared.Config.Rarities)
local RarityText = require(Shared.RarityText)
local Stats = require(Shared.Stats)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local AudioController = require(Controllers.AudioController)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local VirtualGrid = require(Controllers.VirtualGrid)
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local FusionLabController = {}

export type ClaimReply = { creatureId: string, modifiers: { string }?, size: string? }
local claimHandler: ((ClaimReply) -> ())? = nil

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	inset = Color3.fromRGB(16, 26, 46),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	violet = Color3.fromRGB(172, 128, 255),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
}
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local HINT = "Bigger fusions give rarer modifiers and bigger sizes"
local STATUS_HOLD = 4 -- seconds a start/claim message stays before the hint comes back
local CARD_FOV = 34
local MAX_COUNT = 1
for _, c in Fusion.counts do
	MAX_COUNT = math.max(MAX_COUNT, c)
end

local LOCK_TEXT: { [string]: string } = {
	companion = "companion",
	habitat = "aquarium",
	evolving = "evolving",
	cargo = "cargo",
}

type RarityChipWidget = {
	button: TextButton,
	rarityId: string,
}

type CountChipWidget = {
	button: TextButton,
	count: number,
}

local gui: ScreenGui? = nil
local trove: any = nil
local isOpen = false
local busy = false
local canStart = false
local selRarity: string? = nil
local selCount = 3
local rarityChipPool: { RarityChipWidget } = {}
local countChipPool: { CountChipWidget } = {}
local statusAt = -math.huge

-- active job view
type InputCard = { model: Model?, offset: CFrame }
local cardsKey: string? = nil
local cardTrove: any = nil
local cards: { InputCard } = {}
local spinConn: RBXScriptConnection? = nil

local panelScale: UIScale? = nil

-- logical TextSize that renders at >= 10.5 real px under the panel's UIScale
local function minLogical(base: number): number
	local sc = if panelScale then panelScale.Scale else 1
	return math.max(base, math.ceil(10.5 / sc))
end

local widgets: {
	panel: Frame?,
	oddsBox: Frame?,
	rarityRow: Frame?,
	countRow: Frame?,
	info: TextLabel?,
	odds: TextLabel?,
	oddsScroll: ScrollingFrame?,
	oddsMore: TextLabel?,
	status: TextLabel?,
	action: TextButton?,
	active: Frame?,
	preview: Frame?,
	previewCards: Frame?,
	previewLocked: TextLabel?,
	activeTitle: TextLabel?,
	activeCards: Frame?,
	activeTimer: TextLabel?,
	activePct: TextLabel?,
	activeFill: Frame?,
} =
	{}

local function make(className: string, props: { [string]: any }, children: { Instance }?): any
	local inst = Instance.new(className)
	VirtualGrid.countInstances(1)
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

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT_BODY
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextYAlignment = props.TextYAlignment or Enum.TextYAlignment.Top
	props.TextWrapped = true
	return make("TextLabel", props)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function friendlyReason(reason: string?): string
	local t: { [string]: string } = {
		not_on_plot = "Go back to your base to do this!",
		busy = "Return to base first",
		bad_count = "Pick 3, 5 or 10 creatures",
		job_running = "A fusion is already running",
		mixed_rarity = "All creatures must share a rarity",
		max_rarity = "This rarity can't be fused higher",
		too_valuable = "These creatures are worth too much to fuse. Try ones without big modifiers.",
		no_species = "No creature of the next rarity exists yet",
		not_owned = "A creature is no longer in storage",
		in_cargo = "A creature is still in cargo",
		companion_equipped = "Unequip the companion first",
		in_aquarium = "Take it out of the aquarium first",
		evolving = "A creature is in the Evolution Lab",
		not_ready = "Fusion is still running",
		no_job = "No fusion to claim",
	}
	return t[reason or ""] or "Could not fuse"
end

local function activeJob(data: any): any
	local lab = if typeof(data) == "table" then data.lab else nil
	local f = if typeof(lab) == "table" then lab.fusions else nil
	if typeof(f) == "table" and typeof(f[1]) == "table" then
		return f[1]
	end
	return nil
end

-- Free creatures of a rarity (least precious first) + the locked ones and why (Shared/FusionPick).
local function candidates(data: any, rarityId: string): ({ string }, { [string]: number }, { FusionPick.Locked })
	local pick = FusionPick.candidates(data, rarityId)
	return pick.free, pick.counts, pick.locked
end

local function setStatus(text: string, color: Color3)
	if widgets.status then
		widgets.status.TextSize = minLogical(14)
		widgets.status.Text = text
		widgets.status.TextColor3 = color
	end
	statusAt = if text == HINT then -math.huge else os.clock()
end

local function hex(c: Color3): string
	return string.format("#%02X%02X%02X", math.floor(c.R * 255), math.floor(c.G * 255), math.floor(c.B * 255))
end

local function pct(x: number): string
	if x >= 0.1 then
		return string.format("%d%%", math.floor(x * 100 + 0.5))
	end
	return string.format("%.1f%%", x * 100)
end

-- Size the odds label by hand (AutomaticSize stayed one line in a ScrollingFrame): measure the
-- wrapped text in logical px, then set the label height and the scroll canvas to match.
local oddsLineH = 0 -- last measured line height (logical px), used by the snap
local oddsVisibleH = 0
local oddsCanvasH = 0
local oddsScale = 1
local oddsSnapToken = 0

local function resetOddsScroll()
	oddsSnapToken += 1
	local scroll = widgets.oddsScroll
	if scroll then
		scroll.CanvasPosition = Vector2.zero
	end
end

-- When scrolling stops, rest on a whole line (top and bottom).
local function scheduleOddsSnap()
	oddsSnapToken += 1
	local token = oddsSnapToken
	task.delay(0.15, function()
		local scroll = widgets.oddsScroll
		if token ~= oddsSnapToken or not scroll or not scroll.Parent or oddsLineH <= 0 then
			return
		end
		local y = scroll.CanvasPosition.Y / oddsScale -- logical px
		local maxY = math.max(oddsCanvasH - oddsVisibleH, 0)
		local steps = math.clamp(math.round(y / oddsLineH), 0, math.floor(maxY / oddsLineH + 0.05))
		local target = steps * oddsLineH * oddsScale
		if math.abs(target - scroll.CanvasPosition.Y) < 0.5 then
			return
		end
		TweenService:Create(
			scroll,
			TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
			{ CanvasPosition = Vector2.new(0, target) }
		):Play()
	end)
end

local function layoutOdds()
	local odds, scroll = widgets.odds, widgets.oddsScroll
	if not odds or not scroll then
		return
	end
	-- one scale for every abs <-> logical conversion: the panel scale, else any UIScale on the ScreenGui
	local oddsGui = scroll:FindFirstAncestorWhichIsA("ScreenGui")
	local guiScale = if oddsGui then oddsGui:FindFirstChildWhichIsA("UIScale") else nil
	local sc = if panelScale then panelScale.Scale elseif guiScale then guiScale.Scale else 1
	local w = math.max(scroll.AbsoluteSize.X / sc - 8 - 6, 20)
	local plain = string.gsub(odds.Text, "<[^>]+>", "")
	local h = TextService:GetTextSize(plain, odds.TextSize, odds.Font, Vector2.new(w, 10000)).Y
	local _, newlines = string.gsub(plain, "\n", "")
	local lineCount = newlines + 1
	-- the real rendered line height, measured from the label (rich text can differ from GetTextSize)
	local lineH = TextService:GetTextSize("Ag", odds.TextSize, odds.Font, Vector2.new(1000, 10000)).Y
	if odds.TextBounds.Y > 0 and sc > 0 then
		lineH = odds.TextBounds.Y / sc / lineCount
		h = math.max(h, odds.TextBounds.Y / sc)
	end
	lineH = math.max(lineH, 1)
	odds.Size = UDim2.new(1, -8, 0, h)
	scroll.CanvasSize = UDim2.fromOffset(0, h)
	oddsLineH = lineH
	oddsCanvasH = h
	oddsScale = math.max(sc, 0.01)
	-- show whole lines only: snap the visible height down to a multiple of one line
	local box = widgets.oddsBox
	if box and box.AbsoluteSize.Y > 0 then
		local avail = box.AbsoluteSize.Y / sc - 12
		local visible = avail
		if h > avail then
			visible = math.max(math.floor(avail / lineH), 1) * lineH
		end
		scroll.Size = UDim2.new(1, -16, 0, visible)
		oddsVisibleH = visible
		local more = widgets.oddsMore
		if more then
			-- hide once the last text line is visible (the canvas can be taller than the text)
			local textH = if odds.TextBounds.Y > 0 then odds.TextBounds.Y / sc else h
			local bottom = scroll.CanvasPosition.Y / sc + visible
			more.Visible = textH > visible + 1 and bottom < textH - 1
		end
	end
end

-- Odds as rich text: a small heading per group, one line per entry.
local function oddsHeading(text: string): string
	return string.format('<font color="%s"><b>%s</b></font>', hex(C.fg), text)
end

local function oddsText(count: number, maxChapter: number): string
	local lines = { oddsHeading("Guaranteed modifier") }
	for _, e in FusionRules.modifierOdds(count, maxChapter) do
		if e.chance >= 0.01 then
			table.insert(lines, string.format("%s  %s", Modifiers.byId[e.id].name, pct(e.chance)))
		end
	end
	table.insert(lines, oddsHeading("Size"))
	for _, e in FusionRules.sizeOdds(count) do
		table.insert(lines, string.format("%s  %s", e.id, pct(e.chance)))
	end
	return table.concat(lines, "\n")
end

local function ownedRarities(data: any): { string }
	local have: { [string]: boolean } = {}
	for _, owned in if typeof(data) == "table" and typeof(data.creatures) == "table" then data.creatures else {} do
		local def = if typeof(owned) == "table" then Creatures.byId[owned.id] else nil
		if def and FusionRules.outputRarity(def.rarity) then
			have[def.rarity] = true
		end
	end
	local out: { string } = {}
	for _, r in Rarities.list do
		if have[r.id] then
			table.insert(out, r.id)
		end
	end
	return out
end

local refresh: () -> ()

local function createRarityChip(parent: Frame, idx: number): RarityChipWidget
	local b: TextButton = make("TextButton", {
		Name = "RarityChip_" .. tostring(idx),
		LayoutOrder = idx,
		Size = UDim2.fromOffset(96, 44),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = FONT,
		Text = "",
		TextSize = 15,
		TextColor3 = C.fg,
		Visible = false,
		Parent = parent,
	}, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) })
	local widget: RarityChipWidget = {
		button = b,
		rarityId = "",
	}
	if trove then
		trove:Connect(b.Activated, function()
			if widget.rarityId ~= "" and selRarity ~= widget.rarityId then
				selRarity = widget.rarityId
				refresh()
			end
		end)
	end
	return widget
end

local function createCountChips(parent: Frame)
	table.clear(countChipPool)
	for idx, n in Fusion.counts do
		local b: TextButton = make("TextButton", {
			Name = "CountChip_" .. tostring(n),
			LayoutOrder = idx,
			Size = UDim2.fromOffset(96, 44),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Font = FONT,
			Text = NumberFormat.count(n, "creature"),
			TextSize = 15,
			TextColor3 = C.fg,
			Parent = parent,
		}, { make("UICorner", { CornerRadius = UDim.new(0, 8) }) })
		local countVal = n
		if trove then
			trove:Connect(b.Activated, function()
				if selCount ~= countVal then
					selCount = countVal
					refresh()
				end
			end)
		end
		table.insert(countChipPool, {
			button = b,
			count = countVal,
		})
	end
end

----------------------------------------------------------------------------
-- Active job view: input cards + progress
----------------------------------------------------------------------------
local function stopSpin()
	if spinConn then
		spinConn:Disconnect()
		spinConn = nil
	end
end

local function clearCards()
	stopSpin()
	if cardTrove then
		cardTrove:Clean()
		cardTrove = nil
	end
	table.clear(cards)
	cardsKey = nil
end

local function startSpin()
	if spinConn then
		return
	end
	local t0 = os.clock()
	spinConn = RunService.Heartbeat:Connect(function()
		local frame = if widgets.active and widgets.active.Visible then widgets.active else widgets.preview
		if not isOpen or not frame or not frame.Visible then
			stopSpin()
			return
		end
		local t = os.clock() - t0
		for i, card in cards do
			local m = card.model
			if m then
				m:PivotTo(CFrame.Angles(0.08, t * 0.6 + i * 0.9, 0) * card.offset)
			end
		end
	end)
end

type CardOpts = { dim: boolean?, name: string? }

local function buildCard(
	parent: Frame,
	i: number,
	input: FusionRules.Input?,
	rarity: Rarities.Rarity,
	opts: CardOpts?
): InputCard
	local dim = opts ~= nil and opts.dim == true
	local def = if input then Creatures.byId[input.id] else nil
	local mod = if input and input.modifier then Modifiers.byId[input.modifier] else nil
	local card: Frame = cardTrove:Add(make("Frame", {
		Name = "InputCard_" .. tostring(i),
		LayoutOrder = i,
		BackgroundColor3 = C.inset,
		BackgroundTransparency = if dim then 0.6 else 0,
		BorderSizePixel = 0,
		Parent = parent,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0, 8) }),
		make("UIStroke", { Color = rarity.color, Transparency = if dim then 0.8 else 0.35, Thickness = 1.5 }),
	}))
	-- Placeholder cards (no creature, no explicit name) show no word: the rarity chip says it and the
	-- card border carries the rarity colour. Text never shrinks below 10 px (phone floor).
	local nameText: string? = if def
		then (if mod then (mod.name .. " " .. def.name) else def.name)
		else (if opts and opts.name then opts.name else nil)
	if nameText then
		local nameLbl = label({
			Name = "Name",
			Text = nameText,
			Font = FONT,
			TextSize = 14,
			TextScaled = false,
			TextWrapped = true,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextColor3 = if mod then mod.color else C.fg,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.new(0, 4, 1, -2),
			Size = UDim2.new(1, -6, 0, 26),
			Parent = card,
		})
		-- readable size in REAL px (TextSize is logical, the panel UIScale multiplies it); the label
		-- shows only when the whole name fits (a cut name is worse than none: the model shows the creature)
		local function fitName()
			nameLbl.Visible = true
			nameLbl.TextSize = math.ceil(10.5 / (if panelScale then panelScale.Scale else 1))
			nameLbl.Visible = nameLbl.TextFits
		end
		fitName()
		cardTrove:Add(card:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitName))
		if panelScale then
			cardTrove:Add(panelScale:GetPropertyChangedSignal("Scale"):Connect(fitName))
		end
	end
	local out: InputCard = { model = nil, offset = CFrame.identity }
	if not def then
		-- a job from before `inputs` was stored: a rarity placeholder
		local q = label({
			Name = "Unknown",
			Text = "?",
			Font = FONT_HEAVY,
			TextScaled = true,
			TextColor3 = RarityText.color(rarity),
			TextTransparency = if dim then 0.6 else 0,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextYAlignment = Enum.TextYAlignment.Center,
			Position = UDim2.fromScale(0.25, 0.1),
			Size = UDim2.fromScale(0.5, 0.6),
			Parent = card,
		})
		make("UITextSizeConstraint", { MaxTextSize = 56, Parent = q })
		return out
	end
	local vp: ViewportFrame = make("ViewportFrame", {
		Name = "Preview",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 1, -28),
		Ambient = Color3.fromRGB(205, 210, 225),
		LightColor = Color3.fromRGB(255, 255, 250),
		LightDirection = Vector3.new(-1, -1.4, -1),
		Parent = card,
	})
	local cam: Camera = make("Camera", { FieldOfView = CARD_FOV, Parent = vp })
	vp.CurrentCamera = cam
	local m, centre, size = VirtualGrid.clonePreviewModel(def, 1)
	if m then
		local tanHalf = math.tan(math.rad(CARD_FOV / 2))
		local halfY = math.max(size.Y / 2, 0.25)
		local halfXZ = math.max(math.sqrt(size.X * size.X + size.Z * size.Z) / 2, 0.25)
		local dist = math.max(halfY / (0.78 * tanHalf), halfXZ / (0.86 * tanHalf)) + halfXZ * 0.3
		m:PivotTo(CFrame.Angles(0.08, i * 0.9, 0) * CFrame.new(-centre))
		cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.12, dist), Vector3.zero)
		m.Parent = vp
		out.model = m
		out.offset = CFrame.new(-centre)
	end
	return out
end

local function buildActive(job: any)
	local frame, cardsFrame = widgets.active, widgets.activeCards
	if not frame or not cardsFrame then
		return
	end
	local key = tostring(job.id) .. ":" .. tostring(job.count)
	if cardsKey == key then
		return
	end
	clearCards()
	cardTrove = Trove.new()
	cardsKey = key

	local inRarity = Rarities.byId[job.inputRarity]
	local outId = FusionRules.outputRarity(job.inputRarity)
	local outRarity = if outId then Rarities.byId[outId] else nil
	if widgets.activeTitle then
		widgets.activeTitle.Text = string.format(
			'<font color="%s">%s</font> x%d  ->  <font color="%s">%s</font>',
			hex(if inRarity then inRarity.color else C.fg),
			if inRarity then inRarity.name else tostring(job.inputRarity),
			job.count,
			hex(if outRarity then outRarity.color else C.fg),
			if outRarity then outRarity.name else "?"
		)
	end

	local n = math.clamp(math.floor(job.count), 1, MAX_COUNT)
	local cols = if n <= 5 then n else 5
	local rows = math.ceil(n / cols)
	local grid = cardsFrame:FindFirstChildOfClass("UIGridLayout")
	if grid then
		grid.CellSize = UDim2.new(1 / cols, -8, 1 / rows, -8)
	end
	local inputs = FusionRules.inputsOf(job)
	local rarity = inRarity or Rarities.list[1]
	for i = 1, n do
		table.insert(cards, buildCard(cardsFrame, i, inputs[i], rarity))
	end
end

local SETUP_TOP = 164 -- info text row; the slots row sits under it
local INFO_H = 40
local LOCKED_H = 40
local COMPACT_LOCKED_H = 22
local FOOTER_H = 52 -- START FUSION + status line
local MIN_SLOT = 64
local ODDS_MIN = 72 -- the odds box is never smaller (about 4 lines)

-- Setup view layout in logical px: info text, one centred row of square slots (two rows only when a
-- single row would make them smaller than MIN_SLOT), the odds box, then fixed rows at the bottom
-- (Locked above the button row, status beside START FUSION). Nothing overlaps at any panel size.
local function layoutSetup()
	local panel, preview, cardsFrame, odds = widgets.panel, widgets.preview, widgets.previewCards, widgets.oddsBox
	local lockedLbl, info = widgets.previewLocked, widgets.info
	if not panel or not preview or not cardsFrame or not odds or not lockedLbl or not info then
		return
	end
	local sc = if panelScale then panelScale.Scale else 1
	local w = math.max(panel.AbsoluteSize.X / sc - 32, 100)
	local h = math.max(panel.AbsoluteSize.Y / sc - 24, 100)
	local gap = 8
	local cells = selCount + 2
	local slotsY = SETUP_TOP + INFO_H + 4
	local bottom = h - FOOTER_H - 6
	if lockedLbl.Visible then
		lockedLbl.Position = UDim2.fromOffset(0, bottom - LOCKED_H)
		lockedLbl.Size = UDim2.new(1, 0, 0, LOCKED_H)
		bottom -= LOCKED_H + 4
	end
	-- the odds box keeps ODDS_MIN px; the slots shrink first (one row, or two rows if that is bigger)
	local room = bottom - slotsY - 8 - ODDS_MIN
	local function fit(r: number): (number, number)
		local c = math.ceil(cells / r)
		local byW = math.floor((w - gap * (c - 1)) / c)
		local byH = math.floor((room - (r - 1) * gap) / r)
		return math.clamp(math.min(byW, byH), 32, 104), c
	end
	local slot1 = fit(1)
	local slot2 = fit(2)
	local rarityRow, countRow = widgets.rarityRow, widgets.countRow
	local countList = if countRow then countRow:FindFirstChildOfClass("UIListLayout") else nil
	if rarityRow then
		rarityRow.Position = UDim2.fromOffset(0, 60)
	end
	if countRow then
		countRow.Position = UDim2.fromOffset(0, 112)
	end
	if countList then
		countList.HorizontalAlignment = Enum.HorizontalAlignment.Left
	end
	if math.max(slot1, slot2) < MIN_SLOT then
		-- compact layout (short panels, phones): rarity chips left + count chips right in one row when
		-- they fit; one-line Locked row; slots on the left (~60%), the odds box on the right.
		local shown = 0
		for _, wdg in rarityChipPool do
			if wdg.button.Visible then
				shown += 1
			end
		end
		local top = SETUP_TOP
		if (shown + #countChipPool) * 104 + 16 <= w then
			if countRow then
				countRow.Position = UDim2.fromOffset(0, 60)
			end
			if countList then
				countList.HorizontalAlignment = Enum.HorizontalAlignment.Right
			end
			top = 60 + 46 + 4
		end
		info.Position = UDim2.fromOffset(0, top)
		info.Size = UDim2.new(1, 0, 0, INFO_H)
		local areaTop = top + INFO_H + 4
		local areaBottom = h - FOOTER_H - 6
		if lockedLbl.Visible then
			lockedLbl.Position = UDim2.fromOffset(0, areaBottom - COMPACT_LOCKED_H)
			lockedLbl.Size = UDim2.new(1, 0, 0, COMPACT_LOCKED_H)
			areaBottom -= COMPACT_LOCKED_H + 4
		end
		local areaH = math.max(areaBottom - areaTop, ODDS_MIN)
		local leftW = math.floor(w * 0.6) - gap // 2
		local bestSlot = 0
		for r = 1, 3 do
			local c = math.ceil(cells / r)
			local sl = math.clamp(
				math.min(math.floor((leftW - gap * (c - 1)) / c), math.floor((areaH - (r - 1) * gap) / r)),
				24,
				104
			)
			bestSlot = math.max(bestSlot, sl)
		end
		preview.Position = UDim2.fromOffset(0, areaTop)
		preview.Size = UDim2.fromOffset(leftW, areaH)
		local cg = cardsFrame:FindFirstChildOfClass("UIGridLayout")
		if cg then
			cg.CellPadding = UDim2.fromOffset(gap, gap)
			cg.CellSize = UDim2.fromOffset(bestSlot, bestSlot)
		end
		odds.Position = UDim2.fromOffset(leftW + gap, areaTop)
		odds.Size = UDim2.fromOffset(w - leftW - gap, areaH)
		odds.Visible = info.Visible
		layoutOdds()
		return
	end
	local rows, slot = 1, slot1
	if slot1 < MIN_SLOT and slot2 > slot1 then
		rows, slot = 2, slot2
	end
	local slotsH = rows * slot + (rows - 1) * gap
	info.Position = UDim2.fromOffset(0, SETUP_TOP)
	info.Size = UDim2.new(1, 0, 0, INFO_H)
	preview.Position = UDim2.fromOffset(0, slotsY)
	preview.Size = UDim2.new(1, 0, 0, slotsH)
	local grid = cardsFrame:FindFirstChildOfClass("UIGridLayout")
	if grid then
		grid.CellPadding = UDim2.fromOffset(gap, gap)
		grid.CellSize = UDim2.fromOffset(slot, slot)
	end
	local oddsY = slotsY + slotsH + 8
	local oddsH = bottom - oddsY
	odds.Position = UDim2.fromOffset(0, oddsY)
	odds.Size = UDim2.new(1, 0, 0, math.max(oddsH, ODDS_MIN))
	odds.Visible = info.Visible
	layoutOdds()
end

-- Setup view: the creatures that would be used, an arrow and a "?" card for the result (rarity colour).
-- Missing slots are dimmed "?" cards; the locked creatures are listed underneath (name: reason).
local function buildPreview(
	free: { string },
	locked: { FusionPick.Locked },
	data: any,
	inRarityId: string,
	outRarityId: string
)
	local frame, cardsFrame, lockedLbl = widgets.preview, widgets.previewCards, widgets.previewLocked
	if not frame or not cardsFrame or not lockedLbl then
		return
	end
	local n = selCount
	local used: { string } = {}
	for i = 1, math.min(n, #free) do
		used[i] = free[i]
	end
	local parts: { string } = {}
	for i, l in locked do
		if i > 2 then
			parts[3] = string.format("+%d more", #locked - 2)
			break
		end
		local def = Creatures.byId[l.id]
		table.insert(parts, string.format("%s: %s", if def then def.name else l.id, LOCK_TEXT[l.why] or l.why))
	end
	lockedLbl.TextSize = minLogical(14)
	lockedLbl.Text = if #parts > 0 then ("Locked: " .. table.concat(parts, " · ")) else ""
	lockedLbl.Visible = #parts > 0
	layoutSetup()

	local key = table.concat(used, ",") .. "|" .. n .. "|" .. inRarityId
	if cardsKey == key and #cards > 0 then
		return
	end
	clearCards()
	cardTrove = Trove.new()
	cardsKey = key
	local inRarity = Rarities.byId[inRarityId] or Rarities.list[1]
	local outRarity = Rarities.byId[outRarityId] or inRarity
	local ownedCreatures = if typeof(data) == "table" and typeof(data.creatures) == "table" then data.creatures else {}
	for i = 1, n do
		local uid = used[i]
		local owned = if uid then ownedCreatures[uid] else nil
		local input: FusionRules.Input? = nil
		if owned then
			input = FusionRules.snapshotInputs(ownedCreatures, { uid })[1]
		end
		table.insert(cards, buildCard(cardsFrame, i, input, inRarity, { dim = input == nil }))
	end
	local arrowCell: Frame = cardTrove:Add(make("Frame", {
		Name = "Arrow",
		LayoutOrder = n + 1,
		BackgroundTransparency = 1,
		Parent = cardsFrame,
	}))
	label({
		Text = "→",
		Font = FONT_HEAVY,
		TextScaled = true,
		TextColor3 = outRarity.color,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Parent = arrowCell,
	})
	make(
		"UITextSizeConstraint",
		{ MaxTextSize = 56, MinTextSize = 8, Parent = arrowCell:FindFirstChildOfClass("TextLabel") }
	)
	table.insert(cards, buildCard(cardsFrame, n + 2, nil, outRarity))
end

local function refreshJob(job: any)
	local now = workspace:GetServerTimeNow()
	local left = FusionRules.remaining(job, now)
	local ready = left <= 0
	buildActive(job)
	if os.clock() - statusAt > STATUS_HOLD then
		setStatus(HINT, C.muted)
	end
	local progress = FusionRules.progress(job, now)
	if widgets.activeTimer then
		widgets.activeTimer.Text = if ready
			then "Ready! Claim your new creature"
			else ("Ready in " .. NumberFormat.duration(left))
		widgets.activeTimer.TextColor3 = if ready then C.success else C.fg
	end
	if widgets.activePct then
		widgets.activePct.Text = string.format("%d%%", math.floor(progress * 100))
	end
	if widgets.activeFill then
		widgets.activeFill.Size = UDim2.fromScale(if ready then 1 else progress, 1)
		widgets.activeFill.BackgroundColor3 = if ready then C.success else C.violet
	end
	if widgets.action then
		widgets.action.Text = if ready then "CLAIM" else "FUSING..."
		widgets.action.BackgroundColor3 = if ready then C.success else C.disabled
		widgets.action.AutoButtonColor = ready
		widgets.action.Active = ready
	end
end

function refresh()
	if not isOpen or not gui then
		return
	end
	local data = DataController.get()
	if not data then
		return
	end
	local job = activeJob(data)
	local rarityRow, countRow = widgets.rarityRow, widgets.countRow
	if rarityRow then
		rarityRow.Visible = job == nil
	end
	if countRow then
		countRow.Visible = job == nil
	end
	if widgets.info then
		widgets.info.Visible = job == nil
	end
	if widgets.oddsBox then
		widgets.oddsBox.Visible = job == nil
	end
	if job and widgets.previewLocked then
		widgets.previewLocked.Visible = false
	end
	if widgets.active then
		widgets.active.Visible = job ~= nil
	end
	if job then
		refreshJob(job)
		startSpin()
		return
	end
	if widgets.preview then
		widgets.preview.Visible = false
	end
	if widgets.previewLocked then
		widgets.previewLocked.Visible = false
	end

	local rarities = ownedRarities(data)
	if not selRarity or not table.find(rarities, selRarity) then
		selRarity = rarities[1]
	end
	if rarityRow then
		for idx, id in rarities do
			local widget = rarityChipPool[idx]
			if not widget then
				widget = createRarityChip(rarityRow, idx)
				rarityChipPool[idx] = widget
			end
			local r = Rarities.byId[id]
			local isSel = id == selRarity
			widget.rarityId = id
			widget.button.LayoutOrder = idx
			widget.button.Text = if r then r.name else id
			widget.button.BackgroundColor3 = if isSel and r then r.color elseif isSel then C.violet else C.inset
			widget.button.TextColor3 = if isSel then Color3.fromRGB(8, 12, 22) else C.fg
			widget.button.Visible = true
		end
		for i = #rarities + 1, #rarityChipPool do
			rarityChipPool[i].rarityId = ""
			rarityChipPool[i].button.Visible = false
		end
	end
	for _, chipWidget in countChipPool do
		local isSel = chipWidget.count == selCount
		chipWidget.button.BackgroundColor3 = if isSel then C.cyan else C.inset
		chipWidget.button.TextColor3 = if isSel then Color3.fromRGB(8, 12, 22) else C.fg
	end

	local action = widgets.action
	local function setAction(text: string, enabled: boolean)
		if action then
			action.Text = text
			action.BackgroundColor3 = if enabled then C.violet else C.disabled
			action.AutoButtonColor = enabled
			action.Active = enabled
		end
	end
	if not selRarity then
		if widgets.info then
			widgets.info.Text = "No fusable creatures yet. Catch some and come back!"
		end
		if widgets.odds then
			widgets.odds.Text = ""
		end
		if widgets.oddsBox then
			widgets.oddsBox.Visible = false
		end
		canStart = false
		clearCards()
		setAction("START FUSION", false)
		return
	end

	local out = FusionRules.outputRarity(selRarity) :: string
	local free, locked, lockedList = candidates(data, selRarity)
	local lockedCount = 0
	for _, n in locked do
		lockedCount += n
	end
	local maxChapter = Stats.maxChapter(data)
	local dur = FusionRules.duration(selRarity) or 0
	local text = string.format(
		"%d %s -> 1 %s creature\nTime: %s · Free: %d%s",
		selCount,
		selRarity,
		out,
		NumberFormat.duration(dur),
		#free,
		if lockedCount > 0 then string.format(" · Locked: %d", lockedCount) else ""
	)
	if widgets.info then
		widgets.info.TextSize = minLogical(15)
		widgets.info.Text = text
	end
	if widgets.preview then
		widgets.preview.Visible = true
	end
	if widgets.oddsBox then
		widgets.oddsBox.Visible = true
	end
	buildPreview(free, lockedList, data, selRarity, out)
	startSpin()
	local reason: string? = nil
	local tooValuable = false
	local floor: number? = nil
	local essence: number? = nil
	if #free < selCount then
		reason = "Need " .. (selCount - #free) .. " more free " .. selRarity
	else
		local picked: { string } = {}
		for i = 1, selCount do
			picked[i] = free[i]
		end
		-- Same verdict the server computes at start.
		local verdict = FusionRules.preview(data, picked)
		if verdict.ok then
			floor = verdict.floor
			essence = verdict.essence
		else
			tooValuable = verdict.reason == "too_valuable"
			reason = friendlyReason(verdict.reason)
		end
	end
	canStart = reason == nil
	if widgets.odds then
		widgets.odds.TextSize = minLogical(16)
		resetOddsScroll()
		if tooValuable then
			widgets.odds.Text = reason or ""
		else
			widgets.odds.Text = oddsText(selCount, maxChapter)
				.. (if floor then ("\n" .. oddsHeading("Worth at least") .. "\n" .. NumberFormat.coins(floor)) else "")
				.. (
					if essence and essence > 0
						then ("\n" .. oddsHeading("Essence") .. "\n+" .. NumberFormat.short(essence))
						else ""
				)
		end
	end
	layoutSetup()
	setAction("START FUSION", reason == nil)
	if reason then
		setStatus(reason, C.amber)
	else
		if os.clock() - statusAt > STATUS_HOLD then
			setStatus(HINT, C.muted)
		end
	end
end

local function onAction()
	if busy or not isOpen then
		return
	end
	local data = DataController.get()
	if not data then
		return
	end
	if not isAtBase() then
		setStatus(friendlyReason("busy"), C.amber)
		return
	end
	busy = true
	AudioController.play("Click")
	local job = activeJob(data)
	task.spawn(function()
		if job then
			local finOk, finished = pcall(FusionRules.isFinished, job, workspace:GetServerTimeNow())
			if not finOk or not finished then
				busy = false
				return
			end
			local ok, res = pcall(Net.invoke, "ClaimFusion")
			busy = false
			if ok and typeof(res) == "table" and res.ok then
				AudioController.play("FusionClaim")
				if claimHandler and typeof(res.creatureId) == "string" then
					task.spawn(claimHandler, {
						creatureId = res.creatureId,
						modifiers = if typeof(res.modifiers) == "table" then res.modifiers else nil,
						size = if typeof(res.size) == "string" then res.size else nil,
					})
				end
				local def = Creatures.byId[res.creatureId]
				local m = if res.modifiers and res.modifiers[1] then Modifiers.byId[res.modifiers[1]] else nil
				setStatus(
					string.format(
						"New creature: %s %s (%s)!",
						if m then m.name else "",
						if def then def.name else res.creatureId,
						tostring(res.size)
					),
					if m then m.color else C.success
				)
			else
				setStatus(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.danger)
			end
		else
			local free = candidates(data, selRarity or "")
			if not canStart or not selRarity or #free < selCount then
				busy = false
				return
			end
			local picked: { string } = {}
			for i = 1, selCount do
				picked[i] = free[i]
			end
			local ok, res = pcall(Net.invoke, "StartFusion", picked)
			busy = false
			if ok and typeof(res) == "table" and res.ok then
				setStatus("Fusion started!", C.success)
			else
				setStatus(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.danger)
			end
		end
		refresh()
	end)
end

local closedHandler: (() -> ())? = nil

local function close()
	local wasOpen = isOpen
	isOpen = false
	stopSpin()
	if gui then
		gui.Enabled = false
	end
	ModalState.uncover("fusion")
	if wasOpen and closedHandler then
		closedHandler()
	end
end

local function build(): ScreenGui
	if trove then
		trove:Clean()
	end
	trove = Trove.new()
	clearCards()
	table.clear(rarityChipPool)
	table.clear(countChipPool)
	local sg: ScreenGui = make("ScreenGui", {
		Name = "FusionLabUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.PanelTop,
		Enabled = false,
		Parent = player:WaitForChild("PlayerGui"),
	})
	trove:Add(sg)
	panelScale = PanelLayout.bindScale(sg, trove) -- the panel scale rule + safe area (phone test K3)
	gui = sg
	PanelClose.bind(trove, close)

	-- Fusion opens over the Evolution Lab: a backdrop of its own, so the Evolution panel around it
	-- dims and can't be tapped while Fusion is open (one window at a time; UI overlap check)
	make("TextButton", { -- swallows taps, never closes
		Name = "Backdrop",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = Color3.fromRGB(6, 10, 20),
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 0,
		Parent = sg,
	})

	local panel: Frame = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.9, 0.9),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		Active = true,
		Parent = sg,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(460, 440), MaxSize = Vector2.new(760, 580) }),
		make("UICorner", { CornerRadius = UDim.new(0, 12) }),
		make("UIStroke", { Color = C.violet, Transparency = 0.3, Thickness = 1.8 }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(460, 440), Vector2.new(760, 580)) -- always inside the safe area (phone test K3)
	widgets.panel = panel
	trove:Connect(panel:GetPropertyChangedSignal("AbsoluteSize"), function()
		if isOpen then
			layoutSetup()
		end
	end)
	label({
		Text = "FUSION",
		Font = FONT_HEAVY,
		TextSize = 26,
		Size = UDim2.new(1, -80, 0, 34),
		Parent = panel,
	})
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(52, 52),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 22,
		Active = true,
		ZIndex = 10,
		Parent = panel,
	}, { make("UICorner", { CornerRadius = UDim.new(0, 10) }) })
	trove:Connect(closeBtn.Activated, close)
	PanelLayout.padHit(closeBtn, close) -- a 44 px touch area on phones, look unchanged
	trove:Connect(closeBtn.MouseButton1Click, close)

	local function row(y: number, name: string): Frame
		return make("Frame", {
			Name = name,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, 0, 0, 46),
			Parent = panel,
		}, {
			make("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				Padding = UDim.new(0, 8),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
	end
	widgets.rarityRow = row(60, "Rarities")
	local cRow = row(112, "Counts")
	widgets.countRow = cRow
	createCountChips(cRow)
	widgets.info = label({
		Position = UDim2.fromOffset(0, SETUP_TOP),
		Size = UDim2.new(1, 0, 0, INFO_H),
		TextTruncate = Enum.TextTruncate.AtEnd,
		TextSize = 15,
		TextColor3 = C.fg,
		Parent = panel,
	})
	-- odds: their own framed box under the slots; the list scrolls when it is taller than the box
	local oddsBox: Frame = make("Frame", {
		Name = "OddsBox",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Visible = false,
		Parent = panel,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0, 8) }),
		make("UIStroke", { Color = C.violet, Transparency = 0.6, Thickness = 1 }),
	})
	widgets.oddsBox = oddsBox
	local oddsScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "OddsScroll",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 6),
		Size = UDim2.new(1, -16, 1, -12),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.None,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 12,
		VerticalScrollBarInset = Enum.ScrollBarInset.Always,
		VerticalScrollBarPosition = Enum.VerticalScrollBarPosition.Right,
		ScrollBarImageColor3 = C.violet,
		ScrollBarImageTransparency = 0,
		Parent = oddsBox,
	})
	widgets.oddsScroll = oddsScroll
	widgets.oddsMore = make("TextLabel", {
		Name = "MoreHint",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -12, 1, -2),
		Size = UDim2.fromOffset(84, 16),
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0.1,
		BorderSizePixel = 0,
		Text = "more below",
		TextSize = 12,
		Font = Enum.Font.GothamBold,
		TextColor3 = C.fg,
		Visible = false,
		ZIndex = 5,
		Parent = oddsBox,
	})
	trove:Connect(oddsBox:GetPropertyChangedSignal("AbsoluteSize"), layoutOdds)
	trove:Connect(oddsScroll:GetPropertyChangedSignal("CanvasPosition"), function()
		layoutOdds()
		scheduleOddsSnap()
	end)
	trove:Connect(oddsScroll:GetPropertyChangedSignal("AbsoluteSize"), layoutOdds)
	if panelScale then
		trove:Connect(panelScale:GetPropertyChangedSignal("Scale"), layoutOdds)
	end
	widgets.odds = label({
		Name = "Odds",
		Size = UDim2.new(1, -8, 0, 0),
		TextSize = 16,
		RichText = true,
		TextColor3 = C.muted,
		Parent = oddsScroll,
	})
	trove:Connect((widgets.odds :: TextLabel):GetPropertyChangedSignal("TextBounds"), layoutOdds)
	-- setup preview: one centred row of square slots: inputs, arrow, result
	local preview: Frame = make("Frame", {
		Name = "Preview",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, SETUP_TOP + INFO_H + 4),
		Size = UDim2.new(1, 0, 0, 80),
		Visible = false,
		Parent = panel,
	})
	widgets.preview = preview
	widgets.previewCards = make("Frame", {
		Name = "Cards",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Parent = preview,
	}, {
		make("UIGridLayout", {
			CellPadding = UDim2.fromOffset(8, 8),
			CellSize = UDim2.fromOffset(MIN_SLOT, MIN_SLOT),
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
	})
	-- fixed row above the button row; never overlaps START FUSION or the status line
	widgets.previewLocked = label({
		Name = "Locked",
		TextSize = 14,
		TextColor3 = C.muted,
		AnchorPoint = Vector2.new(0, 0),
		Position = UDim2.fromOffset(0, 300),
		Size = UDim2.new(1, 0, 0, LOCKED_H),
		TextYAlignment = Enum.TextYAlignment.Bottom,
		Visible = false,
		Parent = panel,
	})
	-- active job view (same area as the chips + info + odds)
	local active: Frame = make("Frame", {
		Name = "ActiveJob",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 48),
		Size = UDim2.new(1, 0, 1, -48 - 62),
		Visible = false,
		Parent = panel,
	})
	widgets.active = active
	widgets.activeTitle = label({
		Name = "Title",
		RichText = true,
		Font = FONT_HEAVY,
		TextSize = 22,
		Size = UDim2.new(1, 0, 0, 28),
		TextYAlignment = Enum.TextYAlignment.Center,
		Parent = active,
	})
	widgets.activeCards = make("Frame", {
		Name = "Inputs",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 8, 1, -34 - 56),
		Parent = active,
	}, {
		make("UIGridLayout", {
			CellPadding = UDim2.fromOffset(8, 8),
			CellSize = UDim2.new(1 / 3, -8, 1, -8),
			SortOrder = Enum.SortOrder.LayoutOrder,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
		}),
	})
	widgets.activeTimer = label({
		Name = "Timer",
		Font = FONT,
		TextSize = 18,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -22),
		Size = UDim2.new(0.75, 0, 0, 24),
		TextYAlignment = Enum.TextYAlignment.Center,
		Parent = active,
	})
	widgets.activePct = label({
		Name = "Percent",
		Font = FONT,
		TextSize = 16,
		TextColor3 = C.muted,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 1, -22),
		Size = UDim2.new(0.25, 0, 0, 24),
		TextXAlignment = Enum.TextXAlignment.Right,
		TextYAlignment = Enum.TextYAlignment.Center,
		Parent = active,
	})
	local bar: Frame = make("Frame", {
		Name = "Bar",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 16),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Parent = active,
	}, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	widgets.activeFill = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = C.violet,
		BorderSizePixel = 0,
		Parent = bar,
	}, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })

	widgets.status = label({
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, -200, 0, FOOTER_H),
		TextSize = 14,
		TextColor3 = C.muted,
		TextYAlignment = Enum.TextYAlignment.Center,
		Parent = panel,
	})
	local action: TextButton = make("TextButton", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(190, 52),
		BackgroundColor3 = C.violet,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "START FUSION",
		TextColor3 = Color3.fromRGB(8, 12, 22),
		TextSize = 18,
		Parent = panel,
	}, { make("UICorner", { CornerRadius = UDim.new(0, 10) }) })
	widgets.action = action
	trove:Connect(action.Activated, onAction)
	return sg
end

-- true when Fusion opened (the Evolution Lab hides itself behind it only then)
function FusionLabController.open(): boolean
	if not isAtBase() then
		return false
	end
	if not gui or not gui.Parent then
		gui = build()
	end
	isOpen = true
	(gui :: ScreenGui).Enabled = true
	ModalState.cover("fusion")
	refresh()
	return true
end

function FusionLabController.close()
	close()
end

-- The Evolution Lab plays the Chamber reveal for a claimed fusion (one handler; the last one wins).
function FusionLabController.setClaimHandler(handler: (ClaimReply) -> ())
	claimHandler = handler
end

-- The Evolution Lab brings its panel back when Fusion closes (X, Esc/B, claim, another station).
function FusionLabController.setClosedHandler(handler: () -> ())
	closedHandler = handler
end

function FusionLabController.isOpen(): boolean
	return isOpen
end

function FusionLabController.start()
	LaunchEvents.ChapterChosen:Connect(close)
	-- another station opening closes Fusion too (the Evolution Lab under it closes on its own)
	BaseEvents.StationOpened:Connect(function(id: string)
		if id ~= "EvolutionLab" then
			close()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if isOpen and (key == "lab" or key == "creatures" or key == "habitat" or key == "companions") then
			refresh()
		end
	end)
	task.spawn(function()
		while true do
			task.wait(0.5)
			if isOpen then
				local job = activeJob(DataController.get())
				if job then
					refreshJob(job)
				end
			end
		end
	end)
end

return FusionLabController
