--!strict
-- AquariumSlotsController (Stage 6 #222, new layout #906): the Galaxy Aquarium boost slots panel.
-- Walk up to the plot's Aquarium terminal (`PlotLocator.root().Aquarium.Prompt`) or tap the
-- in-dome "Slots" button to manage which creatures occupy the boost slots.
-- Built with PanelKit (plan/03_ART_AND_AUDIO.md section 4a), one layout for PC and phone:
--   * Left column: the slots in 2 columns (3D picture, name, boost, X to remove), then the total
--     boosts as one pill per stat (BoostRules.totalsWith: aquarium + equipped buddy, as the server
--     sums them), MAX on a capped stat.
--   * Right column: family tabs and the unplaced creatures, strongest boost first, one row each
--     (VirtualGrid, one CreaturePicture per pooled row) with a PLACE button ("SLOTS FULL" when full).
-- Built once and reused across opens; sizes follow the safe area (no per-frame work).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local BoostRules = require(Shared.BoostRules)
local Base = require(Shared.Config.Base)
local Boosts = require(Shared.Config.Boosts)
local ExpansionRules = require(Shared.ExpansionRules)
local Creatures = require(Shared.Config.Creatures)
local PanelRules = require(Shared.PanelRules)
local Rarities = require(Shared.Config.Rarities)
local RarityText = require(Shared.RarityText)
local Net = require(Shared.Net)
local Types = require(Shared.Types)
local Trove = require(Shared.Util.Trove)
local UiIcons = require(Shared.Config.UiIcons)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local CompanionController = require(Controllers.CompanionController)
local CreaturePicture = require(Controllers.CreaturePicture)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PanelKit = require(Controllers.PanelKit)
local PanelLayout = require(Controllers.PanelLayout)
local PlotLocator = require(Controllers.PlotLocator)
local UiLayers = require(Controllers.UiLayers)
local VirtualGrid = require(Controllers.VirtualGrid)

local player = Players.LocalPlayer

local AquariumSlotsController = {}

local STATION_ID = "Aquarium"
local STATION = Base.stationById[STATION_ID]
local DEFAULT_RADIUS = 14
-- The dome button sits left of HUD.Base.Launch (HUDController.luau, 264 wide, bottom offset 48).
local LAUNCH_WIDTH = 264
local LAUNCH_BOTTOM_OFFSET = 48
local LAUNCH_GAP = 12

local FAMILY_ORDER: { Boosts.Family } = { "Money", "Protection", "Speed", "Time", "Luck" }
local FAMILY_COLORS: { [string]: Color3 } = Boosts.familyColors :: any

local C = PanelKit.C
local R = PanelRules

-- layout (logical px; the spacing itself comes from PanelRules)
local LEFT_SHARE = 0.44 -- the slots column's share of the body width
local LEFT_MIN = 460
local LEFT_MAX = 540
local SLOT_COLS = 2
local SLOT_H_COMPACT = 94 -- a slot cell on a phone: 6 slots visible at once
local SLOT_H_MAX = 124 -- on taller screens the cells grow up to this to fill the column
local SLOT_PIC_MIN = 64
local SLOT_PIC_MAX = 72
local HEADING_H = 26
local TOTALS_ROOM = 2 * R.PILL_H + R.SMALL_GAP -- what the slot cells leave for the totals pills
local X_SIZE = 28 -- the remove X on a filled slot (look); its touch area is X_HIT
local X_HIT = 52
local X_TEXT = 16
local PLUS_SIZE = 26 -- the "+" of an empty slot
local EMPTY_ICON = 56 -- the icon over the empty list
local ROW_H = 88 -- one creature row: 3 rows + ~20 px of the next on a phone
local ROW_PIC = 64
local BOOST_ICON = 26
local PLACE_W = 116
local DIM = 0.5 -- text transparency of a boost that isn't live yet / an empty family tab
local DOUBLE_TAP = 0.05 -- s: one press reaches the X and its touch pad only once

local PLACE_POP = TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FLASH_OUT = TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type HabitatResult = {
	ok: boolean,
	placed: { string }?,
	reason: string?,
}

type CandidateEntry = {
	uid: string,
	owned: Types.OwnedCreature,
	def: Creatures.Creature,
	rarity: Rarities.Rarity,
	family: string,
	familyColor: Color3,
	edge: Color3, -- the rarity colour made readable on the card (stroke, picture edge, rarity text)
	boostAmount: number,
	boostText: string,
	boostLive: boolean,
	stage: number,
}

type SlotCell = {
	card: Frame,
	accent: UIStroke,
	scale: UIScale,
	filled: Frame,
	picture: CreaturePicture.Picture,
	textCol: Frame,
	nameLabel: TextLabel,
	boostLabel: TextLabel,
	removeBtn: TextButton,
	removeStroke: UIStroke,
	empty: Frame,
	uid: string?,
	creatureName: string?,
}

type TotalPill = {
	holder: Frame,
	pill: PanelKit.Pill,
}

type CandidateRow = {
	root: Frame,
	picture: CreaturePicture.Picture,
	nameLabel: TextLabel,
	rarityLabel: TextLabel,
	boostIcon: ImageLabel,
	boostLabel: TextLabel,
	place: PanelKit.Button,
	entry: CandidateEntry?,
}

type EmptyState = {
	root: Frame,
	icon: ImageLabel,
	title: TextLabel,
	note: TextLabel,
}

-- Panel state (built once and reused across opens; owned by panelTrove)
local isOpen = false
local panelTrove: any = nil
local win: PanelKit.Window? = nil
local countPill: PanelKit.Pill? = nil
local leftCol: Frame? = nil
local rightCol: Frame? = nil
local slotGrid: Frame? = nil
local slotGridLayout: UIGridLayout? = nil
local totalsWrap: Frame? = nil
local totalsEmpty: TextLabel? = nil
local tabs: PanelKit.Tabs? = nil
local emptyState: EmptyState? = nil

local slotCells: { SlotCell } = {}
local totalPills: { [string]: TotalPill } = {}
local candidateGrid: VirtualGrid.Handle<CandidateEntry>? = nil
local cachedCandidates: { CandidateEntry } = {}
local filteredCandidates: { CandidateEntry } = {}
local familyCounts: { [string]: number } = {}

-- Interaction state
local selectedFamily = "All"
local busy = false -- a Place / Remove request is on its way (kept over close + reopen until it returns)
local currentSlotsFull = false
local currentSlots = Boosts.slots.start
local lastPlacedUid: string? = nil

-- Layout state (logical px, set by applyLayout)
local layoutCompact = false
local layoutRightW = 0
local layoutKey = ""

-- Station prompt & in-dome "Slots" button state
local prompts: { ProximityPrompt } = {}
local domeBtnGui: ScreenGui? = nil
local domeBtnTrove: any = nil
local domeBtnText: TextLabel? = nil

----------------------------------------------------------------------------
-- Small helpers (the dome button; the panel itself is all PanelKit)
----------------------------------------------------------------------------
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

local function list(parent: Instance, dir: Enum.FillDirection, gap: number, props: { [string]: any }?): UIListLayout
	local p: { [string]: any } = {
		FillDirection = dir,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, gap),
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Parent = parent,
	}
	if props then
		for k, v in props do
			p[k] = v
		end
	end
	return make("UIListLayout", p)
end

local function blank(name: string, props: { [string]: any }): Frame
	props.Name = name
	props.BackgroundTransparency = 1
	props.BorderSizePixel = 0
	return make("Frame", props)
end

local function addTopSheen(parent: Instance, color: Color3, zIndex: number)
	local bar = make("Frame", {
		Name = "AccentLine",
		BackgroundColor3 = color,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 0),
		Size = UDim2.new(1, -16, 0, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("UIGradient", {
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.15, 0.15),
			NumberSequenceKeypoint.new(0.85, 0.15),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Parent = bar,
	})
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function displayName(name: string, stage: number): string
	return if stage > 1 then string.format("%s S%d", name, stage) else name
end

local function textWidth(text: string, role: PanelRules.Role): number
	local r = (R.TEXT :: any)[role] :: PanelRules.TextRole
	local font = if r.weight == "Black"
		then Enum.Font.GothamBlack
		elseif r.weight == "Bold" then Enum.Font.GothamBold
		else Enum.Font.GothamMedium
	return TextService:GetTextSize(text, r.size, font, Vector2.new(10000, 100)).X
end

----------------------------------------------------------------------------
-- Boost & data helpers
----------------------------------------------------------------------------
local function readHabitat(data: any): ({ [string]: Types.OwnedCreature }, { string }, number)
	local creatures: { [string]: Types.OwnedCreature } = if data and typeof(data.creatures) == "table"
		then data.creatures
		else {}
	local habitat = if data and typeof(data.habitat) == "table" then data.habitat else nil
	local slots = ExpansionRules.slotsFor(data) -- habitat.slots + base expansions (#270)
	local placed = BoostRules.validPlaced(creatures :: any, if habitat then habitat.placed else nil, slots)
	return creatures, placed, slots
end

local function describeSingleBoost(uid: string, owned: Types.OwnedCreature): string
	local single = { [uid] = owned }
	local t = BoostRules.totals(single :: any, { uid }, 1)
	local lines = BoostRules.describe(t)
	if #lines > 0 then
		return table.concat(lines, ", ")
	end
	local stat, amount = BoostRules.boostOf(owned :: any)
	if stat and amount > 0 then
		local def = Boosts.stats[stat]
		local label = if def then def.label else stat
		return string.format("+%d%% %s (10%% = +1)", math.floor(amount * 100 + 0.5), label)
	end
	return "No boost"
end

local function friendlyReason(reason: string?): string
	if reason == "full" then
		return "All boost slots are full"
	elseif reason == "already" then
		return "Creature is already in a slot"
	elseif reason == "not_owned" then
		return "Creature is no longer in storage"
	elseif reason == "not_placed" then
		return "Creature is not in a slot"
	elseif reason == "no_data" then
		return "Profile is still loading"
	end
	return "Could not update slot"
end

local function collectCandidates(creatures: { [string]: Types.OwnedCreature }, placed: { string }): { CandidateEntry }
	local inSlot: { [string]: boolean } = {}
	for _, uid in placed do
		inSlot[uid] = true
	end

	local out: { CandidateEntry } = {}
	for uid, owned in creatures do
		if
			typeof(uid) == "string"
			and not inSlot[uid]
			and typeof(owned) == "table"
			and typeof(owned.id) == "string"
		then
			local def = Creatures.byId[owned.id]
			if def then
				local rarity = Rarities.get(def.rarity)
				local stat, amount = BoostRules.boostOf(owned :: any)
				local statDef = if stat then Boosts.stats[stat] else nil
				local family = if statDef then statDef.family else def.boost.family
				local familyColor = FAMILY_COLORS[family] or C.cyan
				local stage = if typeof(owned.stage) == "number" then owned.stage else 1
				table.insert(out, {
					uid = uid,
					owned = owned,
					def = def,
					rarity = rarity,
					family = family,
					familyColor = familyColor,
					edge = RarityText.color(rarity, C.inset),
					boostAmount = amount,
					boostText = describeSingleBoost(uid, owned),
					boostLive = not (statDef and statDef.live == false),
					stage = stage,
				})
			end
		end
	end

	table.sort(out, function(a: CandidateEntry, b: CandidateEntry): boolean
		if math.abs(a.boostAmount - b.boostAmount) > 1e-9 then
			return a.boostAmount > b.boostAmount
		end
		if a.rarity.rank ~= b.rarity.rank then
			return a.rarity.rank > b.rarity.rank
		end
		if a.stage ~= b.stage then
			return a.stage > b.stage
		end
		if a.def.name ~= b.def.name then
			return a.def.name < b.def.name
		end
		return a.uid < b.uid
	end)

	return out
end

----------------------------------------------------------------------------
-- Remote actions (Place / Remove)
----------------------------------------------------------------------------
local refresh: () -> ()
local refreshBusyState: () -> ()

local function say(text: string, color: Color3)
	local w = win
	if w and isOpen then
		w.message(text, color)
	end
end

local function onPlaceClicked(uid: string, creatureName: string)
	if busy or not isOpen then
		return
	end
	busy = true
	refreshBusyState()

	task.spawn(function()
		local ok, res = pcall(Net.invoke, "PlaceInHabitat", uid)
		busy = false
		if not isOpen then
			return
		end
		local reply: HabitatResult? = if ok and typeof(res) == "table" then res else nil
		if reply and reply.ok then
			lastPlacedUid = uid
			say("Placed " .. creatureName .. " in a boost slot!", C.success)
		else
			local reason = if reply then reply.reason else nil
			say(friendlyReason(reason), if reason == "full" then C.amber else C.danger)
		end
		refresh()
	end)
end

local function onRemoveClicked(uid: string, creatureName: string)
	if busy or not isOpen then
		return
	end
	busy = true
	refreshBusyState()

	task.spawn(function()
		local ok, res = pcall(Net.invoke, "RemoveFromHabitat", uid)
		busy = false
		if not isOpen then
			return
		end
		local reply: HabitatResult? = if ok and typeof(res) == "table" then res else nil
		if reply and reply.ok then
			say("Removed " .. creatureName .. " from the aquarium", C.muted)
		else
			say(friendlyReason(if reply then reply.reason else nil), C.danger)
		end
		refresh()
	end)
end

----------------------------------------------------------------------------
-- Left column: slot cells
----------------------------------------------------------------------------
local function paintRemove(cell: SlotCell)
	local on = not busy
	cell.removeBtn.Active = on
	cell.removeBtn.BackgroundColor3 = if on then C.inset else C.disabled
	cell.removeBtn.TextColor3 = if on then C.danger else C.muted
	cell.removeStroke.Color = if on then C.danger else C.muted
end

local function createSlotCell(parent: Frame, idx: number): SlotCell
	local card = PanelKit.card(parent, { Name = "Slot_" .. tostring(idx), LayoutOrder = idx })
	local accent = card:FindFirstChild("Accent") :: UIStroke
	local scale: UIScale = make("UIScale", { Name = "Pop", Scale = 1, Parent = card })

	-- filled: picture left with the X on its top-left corner, name + boost next to it (the text
	-- gets the whole rest of the cell, so a long name doesn't break inside a word on a phone)
	local filled = blank("Filled", { Size = UDim2.fromScale(1, 1), Visible = false, Parent = card })
	local picture = CreaturePicture.new(filled, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Size = UDim2.fromOffset(SLOT_PIC_MIN, SLOT_PIC_MIN),
	})
	local textCol = blank("Info", {
		Position = UDim2.fromOffset(SLOT_PIC_MIN + R.CARD_GAP, 0),
		Size = UDim2.new(1, -(SLOT_PIC_MIN + R.CARD_GAP), 1, 0),
		ClipsDescendants = true,
		Parent = filled,
	})
	list(textCol, Enum.FillDirection.Vertical, 2, { VerticalAlignment = Enum.VerticalAlignment.Top })
	local nameLabel = PanelKit.text(textCol, "name", {
		Name = "Name",
		TextWrapped = true,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromScale(1, 0),
		LayoutOrder = 1,
	})
	local boostLabel = PanelKit.text(textCol, "body", {
		Name = "Boost",
		TextWrapped = true,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromScale(1, 0),
		LayoutOrder = 2,
	})
	local removeBtn: TextButton = make("TextButton", {
		Name = "Remove",
		-- on the picture's top-left corner (sizeSlotCell moves it with the picture)
		Position = UDim2.new(0, 0, 0.5, -SLOT_PIC_MIN / 2),
		Size = UDim2.fromOffset(X_SIZE, X_SIZE),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		AutoButtonColor = true,
		Font = Enum.Font.GothamBlack,
		Text = "X",
		TextSize = X_TEXT,
		TextColor3 = C.danger,
		ZIndex = 3,
		Parent = filled,
	})
	make("UICorner", { CornerRadius = UDim.new(0, R.BUTTON_CORNER - 2), Parent = removeBtn })
	local removeStroke: UIStroke = make("UIStroke", {
		Color = C.danger,
		Transparency = 0.45,
		Thickness = 1.3,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		BorderStrokePosition = Enum.BorderStrokePosition.Inner,
		Parent = removeBtn,
	})

	-- empty: a quiet inset with a big muted "+" ("put something here") and "Empty slot"
	local empty = blank("Empty", { Size = UDim2.fromScale(1, 1), Visible = false, Parent = card })
	list(empty, Enum.FillDirection.Vertical, 0, { HorizontalAlignment = Enum.HorizontalAlignment.Center })
	PanelKit.text(empty, "section", {
		Name = "Plus",
		Text = "+",
		Font = Enum.Font.GothamBlack,
		TextSize = PLUS_SIZE,
		Size = UDim2.new(1, 0, 0, PLUS_SIZE + 4),
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		LayoutOrder = 1,
	})
	PanelKit.text(empty, "note", {
		Name = "EmptyText",
		Text = "Empty slot",
		TextXAlignment = Enum.TextXAlignment.Center,
		LayoutOrder = 2,
	})

	local cell: SlotCell = {
		card = card,
		accent = accent,
		scale = scale,
		filled = filled,
		picture = picture,
		textCol = textCol,
		nameLabel = nameLabel,
		boostLabel = boostLabel,
		removeBtn = removeBtn,
		removeStroke = removeStroke,
		empty = empty,
		uid = nil,
		creatureName = nil,
	}

	-- the X and its touch pad may both see one tap: remove once
	local lastFire = -math.huge
	local function fire()
		local now = os.clock()
		if busy or now - lastFire < DOUBLE_TAP then
			return
		end
		lastFire = now
		if cell.uid and cell.creatureName then
			onRemoveClicked(cell.uid, cell.creatureName)
		end
	end
	panelTrove:Connect(removeBtn.Activated, fire)
	PanelLayout.padHit(removeBtn, fire, X_HIT)
	paintRemove(cell)
	return cell
end

-- the slot picture's size for a cell `cellH` high (64..72, never taller than the cell's content)
local function slotPicSize(cellH: number): number
	return math.clamp(cellH - 2 * R.CARD_PAD, SLOT_PIC_MIN, SLOT_PIC_MAX)
end

local function sizeSlotCell(cell: SlotCell, cellH: number)
	local pic = slotPicSize(cellH)
	cell.picture.root.Size = UDim2.fromOffset(pic, pic)
	cell.textCol.Position = UDim2.fromOffset(pic + R.CARD_GAP, 0)
	cell.textCol.Size = UDim2.new(1, -(pic + R.CARD_GAP), 1, 0)
	cell.removeBtn.Position = UDim2.new(0, 0, 0.5, -pic / 2)
end

local function refreshSlots(creatures: { [string]: Types.OwnedCreature }, placed: { string }, slots: number)
	local grid = slotGrid
	if not grid then
		return
	end
	local animateUid = lastPlacedUid
	lastPlacedUid = nil

	while #slotCells < slots do
		local cell = createSlotCell(grid, #slotCells + 1)
		local layout = slotGridLayout
		if layout then
			sizeSlotCell(cell, layout.CellSize.Y.Offset)
		end
		table.insert(slotCells, cell)
	end

	for i, cell in slotCells do
		if i > slots then
			cell.card.Visible = false
			cell.uid = nil
			cell.creatureName = nil
			cell.picture.clear()
			continue
		end
		cell.card.Visible = true
		local uid = placed[i]
		local owned = if uid then creatures[uid] else nil
		local def = if owned then Creatures.byId[owned.id] else nil
		if uid and owned and def then
			local rarity = Rarities.get(def.rarity)
			local edge = RarityText.color(rarity, C.inset) -- readable on the card (Null, Void: not black on navy)
			local stat = BoostRules.boostOf(owned :: any)
			local statDef = if stat then Boosts.stats[stat] else nil
			local family = if statDef then statDef.family else def.boost.family
			local stage = if typeof(owned.stage) == "number" then owned.stage else 1

			cell.uid = uid
			cell.creatureName = def.name
			cell.card.BackgroundTransparency = 0
			cell.accent.Color = edge
			cell.accent.Transparency = 0.2
			cell.filled.Visible = true
			cell.empty.Visible = false
			cell.picture.set(def.id, stage)
			cell.picture.setAccent(edge)
			cell.nameLabel.Text = displayName(def.name, stage)
			cell.boostLabel.Text = describeSingleBoost(uid, owned)
			cell.boostLabel.TextColor3 = FAMILY_COLORS[family] or C.cyan
			cell.boostLabel.TextTransparency = if statDef and statDef.live == false then DIM else 0
			paintRemove(cell)

			if animateUid and uid == animateUid then
				cell.scale.Scale = 0.86
				TweenService:Create(cell.scale, PLACE_POP, { Scale = 1 }):Play()
				cell.accent.Color = C.success
				TweenService:Create(cell.accent, FLASH_OUT, { Color = edge }):Play()
			end
		else
			cell.uid = nil
			cell.creatureName = nil
			cell.card.BackgroundTransparency = 0.45
			cell.accent.Color = C.muted
			cell.accent.Transparency = 0.6
			cell.filled.Visible = false
			cell.empty.Visible = true
			cell.picture.clear()
		end
	end
end

----------------------------------------------------------------------------
-- Left column: total boosts (one pill per stat, wrapping)
----------------------------------------------------------------------------
local function statOrder(): { string }
	local keys: { string } = {}
	for stat in Boosts.stats do
		table.insert(keys, stat)
	end
	local famRank: { [string]: number } = {}
	for i, fam in FAMILY_ORDER do
		famRank[fam] = i
	end
	table.sort(keys, function(a: string, b: string): boolean
		local fa, fb = famRank[Boosts.stats[a].family] or 99, famRank[Boosts.stats[b].family] or 99
		if fa ~= fb then
			return fa < fb
		end
		return a < b
	end)
	return keys
end

local function createTotalPills(parent: Frame)
	table.clear(totalPills)
	for i, stat in statOrder() do
		local def = Boosts.stats[stat]
		-- each pill sits in a holder SMALL_GAP taller, so wrapped lines keep a gap too
		local holder = blank("Total_" .. stat, {
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, R.PILL_H + R.SMALL_GAP),
			LayoutOrder = i,
			Visible = false,
			Parent = parent,
		})
		local pill = PanelKit.pill(holder, {
			icon = def.family,
			text = "",
			color = FAMILY_COLORS[def.family] or C.cyan,
		})
		totalPills[stat] = { holder = holder, pill = pill }
	end
end

local function refreshTotals(creatures: { [string]: Types.OwnedCreature }, placed: { string }, slots: number)
	-- same sum + caps the server applies: aquarium + equipped buddy (#229)
	local totals = BoostRules.totalsWith(
		creatures :: any,
		placed,
		slots,
		CompanionController.equipped(),
		CompanionController.slots()
	)
	local shown = 0
	for stat, tp in totalPills do
		local def = Boosts.stats[stat]
		local val = totals[stat] or 0
		local described = if val > 0 then BoostRules.describe({ [stat] = val }) else {}
		if #described > 0 then
			shown += 1
			local capped = val >= def.cap - 1e-9
			tp.pill.set(
				described[1] .. (if capped then " MAX" else ""),
				if capped then C.amber else FAMILY_COLORS[def.family] or C.cyan
			)
			tp.holder.Visible = true
		else
			tp.holder.Visible = false
		end
	end
	if totalsEmpty then
		totalsEmpty.Visible = shown == 0
	end
	if totalsWrap then
		totalsWrap.Visible = shown > 0
	end
end

----------------------------------------------------------------------------
-- Right column: family tabs and the creature list
----------------------------------------------------------------------------
local TAB_IDS: { string } = { "All", "Money", "Protection", "Speed", "Time", "Luck" }

local function tabLabel(id: string): TextLabel?
	local t = tabs
	if not t then
		return nil
	end
	local tab = t.root:FindFirstChild("Tab_" .. id, true)
	local content = tab and tab:FindFirstChild("Content")
	local label = content and content:FindFirstChild("Label")
	return if label and label:IsA("TextLabel") then label else nil
end

-- Counts on the tabs when they all fit the right column without scrolling (never on compact); a
-- family with no creatures is dimmed.
local function refreshTabs()
	local t = tabs
	if not t then
		return
	end
	local texts: { string } = {}
	local withCount = 0
	for i, id in TAB_IDS do
		local count = if id == "All" then #cachedCandidates else familyCounts[id] or 0
		texts[i] = string.format("%s %d", id, count)
		withCount += textWidth(texts[i], "button") + 2 * R.TEXT_PAD + (if i > 1 then R.SMALL_GAP else 0)
	end
	local counts = not layoutCompact and withCount <= layoutRightW
	for i, id in TAB_IDS do
		t.setText(id, if counts then texts[i] else id)
		local label = tabLabel(id)
		if label then
			local none = id ~= "All" and (familyCounts[id] or 0) == 0 and id ~= selectedFamily
			label.TextTransparency = if none then DIM else 0
		end
	end
end

local function paintPlace(row: CandidateRow)
	if currentSlotsFull then
		row.place.set("SLOTS FULL", false)
	elseif busy then
		row.place.set("...", false)
	else
		row.place.set("PLACE", true)
	end
end

local function createCandidateRow(parent: Frame): CandidateRow
	local card = PanelKit.card(parent, { Name = "Creature", Visible = false })
	list(card, Enum.FillDirection.Horizontal, R.CARD_GAP)

	local picture = CreaturePicture.new(card, { Size = UDim2.fromOffset(ROW_PIC, ROW_PIC), LayoutOrder = 1 })

	local nameCol = blank("NameCol", { Size = UDim2.fromScale(0, 1), ClipsDescendants = true, LayoutOrder = 2 })
	make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill, Parent = nameCol })
	nameCol.Parent = card
	list(nameCol, Enum.FillDirection.Vertical, 0)
	local nameLabel = PanelKit.text(nameCol, "name", {
		Name = "Name",
		TextWrapped = true,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromScale(1, 0),
		LayoutOrder = 1,
	})
	local rarityLabel = PanelKit.text(nameCol, "note", { Name = "Rarity", LayoutOrder = 2 })

	local boostCol = blank("BoostCol", { Size = UDim2.fromScale(0, 1), ClipsDescendants = true, LayoutOrder = 3 })
	make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill, Parent = boostCol })
	boostCol.Parent = card
	list(boostCol, Enum.FillDirection.Horizontal, R.SMALL_GAP)
	local boostIcon = PanelKit.icon(boostCol, "Money", BOOST_ICON, { LayoutOrder = 1 })
	local boostLabel = PanelKit.text(boostCol, "body", {
		Name = "Boost",
		TextWrapped = true,
		Size = UDim2.fromScale(0, 1),
		LayoutOrder = 2,
	})
	make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill, Parent = boostLabel })

	local row: CandidateRow
	local place = PanelKit.button(card, {
		text = "PLACE",
		style = "primary",
		onActivated = function()
			local e = row and row.entry
			if e and not currentSlotsFull and not busy then
				onPlaceClicked(e.uid, e.def.name)
			end
		end,
		props = { Name = "Place", Size = UDim2.fromOffset(PLACE_W, R.BUTTON_H), LayoutOrder = 4 },
	})
	place.root.TextWrapped = true -- safety net: "SLOTS FULL" fits one line in the 116 px button

	row = {
		root = card,
		picture = picture,
		nameLabel = nameLabel,
		rarityLabel = rarityLabel,
		boostIcon = boostIcon,
		boostLabel = boostLabel,
		place = place,
		entry = nil,
	}
	return row
end

local function bindCandidateRow(row: CandidateRow, entry: CandidateEntry, _index: number)
	row.entry = entry
	PanelKit.setAccent(row.root, entry.edge)
	row.picture.set(entry.def.id, entry.stage)
	row.picture.setAccent(entry.edge)
	row.nameLabel.Text = displayName(entry.def.name, entry.stage)
	row.rarityLabel.Text = entry.rarity.name
	row.rarityLabel.TextColor3 = entry.edge
	row.boostIcon.Image = UiIcons[entry.family] or ""
	row.boostIcon.ImageTransparency = if entry.boostLive then 0 else DIM
	row.boostLabel.Text = entry.boostText
	row.boostLabel.TextColor3 = entry.familyColor
	row.boostLabel.TextTransparency = if entry.boostLive then 0 else DIM
	paintPlace(row)
end

local function unbindCandidateRow(row: CandidateRow)
	row.entry = nil
end

local function applyFilteredCandidates(resetScroll: boolean)
	table.clear(filteredCandidates)
	for _, entry in cachedCandidates do
		if selectedFamily == "All" or entry.family == selectedFamily then
			table.insert(filteredCandidates, entry)
		end
	end
	if candidateGrid then
		candidateGrid:setItems(filteredCandidates, resetScroll)
	end
	local es = emptyState
	if es then
		if #cachedCandidates == 0 then
			-- nothing to place at all (a new player sees this first)
			es.icon.Image = UiIcons.Beam or ""
			es.icon.ImageTransparency = 0
			es.title.Text = "No creatures to place yet"
			es.note.Text = "Catch some in flight, then put them here."
			es.note.Visible = true
			es.root.Visible = true
		elseif #filteredCandidates == 0 then
			-- an empty family tab: its icon, dimmed
			es.icon.Image = UiIcons[selectedFamily] or ""
			es.icon.ImageTransparency = DIM
			es.title.Text = string.format("No %s creatures yet", selectedFamily)
			es.note.Visible = false
			es.root.Visible = true
		else
			es.root.Visible = false
		end
	end
end

refreshBusyState = function()
	for _, cell in slotCells do
		if cell.card.Visible and cell.uid ~= nil then
			paintRemove(cell)
		end
	end
	if candidateGrid then
		candidateGrid:refreshVisible()
	end
end

----------------------------------------------------------------------------
-- Layout: the two columns follow the list panel's size (PanelRules.listSize of the safe area)
----------------------------------------------------------------------------
local function applyLayout()
	local w = win
	local left, right, grid, layout = leftCol, rightCol, slotGrid, slotGridLayout
	if not (w and left and right and grid and layout) then
		return
	end
	local safe = PanelLayout.logicalSize(w.gui)
	local panelW, panelH = R.listSizeXY(safe.X, safe.Y)
	local bodyW = panelW - 2 * R.PAD
	local bodyH = panelH - 2 * R.PAD - R.HEADER - R.SECTION
	local compact = R.isCompact(safe)
	local leftW = math.clamp(math.floor(LEFT_SHARE * bodyW), LEFT_MIN, LEFT_MAX)
	local innerW = leftW - R.SCROLL_GUTTER
	local rows = math.ceil(currentSlots / SLOT_COLS)
	local cellH = SLOT_H_COMPACT
	if not compact then
		local fixed = HEADING_H + R.TEXT.section.size + 6 + TOTALS_ROOM + 3 * R.SECTION
		local fit = math.floor((bodyH - fixed - (rows - 1) * R.CARD_GAP) / math.max(rows, 1))
		cellH = math.clamp(fit, SLOT_H_COMPACT, SLOT_H_MAX)
	end
	local cellW = math.floor((innerW - (SLOT_COLS - 1) * R.CARD_GAP) / SLOT_COLS)

	layoutCompact = compact
	layoutRightW = bodyW - leftW - R.SECTION
	local key = string.format("%d:%d:%d:%d", leftW, cellW, cellH, rows)
	if key == layoutKey then
		return
	end
	layoutKey = key

	left.Size = UDim2.new(0, leftW, 1, 0)
	right.Position = UDim2.fromOffset(leftW + R.SECTION, 0)
	right.Size = UDim2.new(1, -(leftW + R.SECTION), 1, 0)
	layout.CellSize = UDim2.fromOffset(cellW, cellH)
	grid.Size = UDim2.fromOffset(innerW, math.max(0, rows * cellH + (rows - 1) * R.CARD_GAP))
	if totalsWrap then
		totalsWrap.Size = UDim2.fromOffset(innerW, 0)
	end
	if totalsEmpty then
		totalsEmpty.Size = UDim2.fromOffset(innerW, 0)
	end
	for _, cell in slotCells do
		sizeSlotCell(cell, cellH)
	end
end

refresh = function()
	if not isOpen or not win then
		return
	end
	local data = DataController.get()
	local creatures, placed, slots = readHabitat(data)
	currentSlots = slots
	currentSlotsFull = #placed >= slots

	local pill = countPill
	if pill then
		pill.set(string.format("%d / %d SLOTS", #placed, slots), if currentSlotsFull then C.amber else C.cyan)
	end

	applyLayout()
	refreshSlots(creatures, placed, slots)
	refreshTotals(creatures, placed, slots)

	cachedCandidates = collectCandidates(creatures, placed)
	table.clear(familyCounts)
	for _, entry in cachedCandidates do
		familyCounts[entry.family] = (familyCounts[entry.family] or 0) + 1
	end
	refreshTabs()
	applyFilteredCandidates(false)
end

----------------------------------------------------------------------------
-- Open / Close & Panel Construction
----------------------------------------------------------------------------
local function close()
	if win then
		win.hide()
	end
	if not isOpen then
		return
	end
	isOpen = false
	lastPlacedUid = nil
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function buildPanel(): PanelKit.Window
	if panelTrove then
		panelTrove:Destroy()
	end
	local trove = Trove.new()
	panelTrove = trove
	table.clear(slotCells)
	selectedFamily = "All" -- new tabs start on All
	table.clear(totalPills)
	candidateGrid = nil
	layoutKey = ""

	local w = PanelKit.window({
		name = "AquariumSlotsUI",
		trove = trove,
		kind = "list",
		eyebrow = "STATION // GALAXY AQUARIUM",
		title = "BOOST SLOTS",
		onClose = close,
	})
	win = w
	countPill = PanelKit.pill(w.headerRight, {
		text = string.format("0 / %d SLOTS", Boosts.slots.start),
		color = C.cyan,
		props = { Name = "SlotCount" },
	})

	-- left column: your slots, then the total boosts
	local left = blank("Slots", { Size = UDim2.new(0, LEFT_MIN, 1, 0), Parent = w.body })
	leftCol = left
	local scroll = PanelKit.scroll(left, "Y")
	list(scroll, Enum.FillDirection.Vertical, R.SECTION, { VerticalAlignment = Enum.VerticalAlignment.Top })

	local heading = blank("Heading", { Size = UDim2.new(1, 0, 0, HEADING_H), LayoutOrder = 1, Parent = scroll })
	PanelKit.text(heading, "section", { Name = "Title", Text = "YOUR SLOTS", Size = UDim2.fromScale(1, 1) })
	PanelKit.text(heading, "note", {
		Name = "Hint",
		Text = "Placed creatures earn x2",
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		Size = UDim2.fromScale(1, 1),
	})

	local grid = blank("SlotGrid", { Size = UDim2.fromOffset(LEFT_MIN, 0), LayoutOrder = 2, Parent = scroll })
	slotGrid = grid
	slotGridLayout = make("UIGridLayout", {
		CellPadding = UDim2.fromOffset(R.CARD_GAP, R.CARD_GAP),
		CellSize = UDim2.fromOffset(200, SLOT_H_COMPACT),
		FillDirectionMaxCells = SLOT_COLS,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = grid,
	})

	PanelKit.text(scroll, "section", { Name = "TotalsTitle", Text = "TOTAL BOOSTS", LayoutOrder = 3 })
	local wrap = blank("Totals", {
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromOffset(LEFT_MIN, 0),
		LayoutOrder = 4,
		Parent = scroll,
	})
	totalsWrap = wrap
	list(wrap, Enum.FillDirection.Horizontal, R.SMALL_GAP, {
		Wraps = true,
		VerticalAlignment = Enum.VerticalAlignment.Top,
	})
	createTotalPills(wrap)
	totalsEmpty = PanelKit.text(scroll, "note", {
		Name = "TotalsEmpty",
		Text = "No active boosts yet. Place a creature in a slot!",
		TextWrapped = true,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromOffset(LEFT_MIN, 0),
		LayoutOrder = 5,
		Visible = false,
	})

	-- right column: family tabs over the creature list
	local right = blank("Creatures", { Parent = w.body })
	rightCol = right
	list(right, Enum.FillDirection.Vertical, R.SECTION, { VerticalAlignment = Enum.VerticalAlignment.Top })
	local items: { PanelKit.TabItem } = {}
	for _, id in TAB_IDS do
		table.insert(items, { id = id, text = id })
	end
	tabs = PanelKit.tabs(right, {
		items = items,
		onPick = function(id: string)
			selectedFamily = id
			refreshTabs()
			applyFilteredCandidates(true)
		end,
		props = { LayoutOrder = 1 },
	})
	local listArea = blank("ListArea", { Size = UDim2.fromScale(1, 0), LayoutOrder = 2, Parent = right })
	make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill, Parent = listArea })
	local listScroll = PanelKit.scroll(listArea, "Y")
	candidateGrid = VirtualGrid.new({
		scroll = listScroll,
		trove = trove,
		rowHeight = ROW_H,
		rowGap = R.CARD_GAP,
		colGap = R.CARD_GAP,
		minCols = 1,
		maxCols = 1,
		defaultCols = 1,
		scrollBarPad = 0, -- the kit scroll already keeps its gutter free
		slackRows = 1,
		createSlot = createCandidateRow,
		getRoot = function(row: CandidateRow): GuiObject
			return row.root
		end,
		bindSlot = bindCandidateRow,
		unbindSlot = unbindCandidateRow,
	})
	-- empty list: an icon, a heading and a hint, centred
	local esRoot = blank("EmptyState", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, -2 * R.PAD, 0, 0),
		Visible = false,
		Parent = listArea,
	})
	list(esRoot, Enum.FillDirection.Vertical, R.SMALL_GAP, {
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
	})
	emptyState = {
		root = esRoot,
		icon = PanelKit.icon(esRoot, "Beam", EMPTY_ICON, { Name = "Icon", LayoutOrder = 1 }),
		title = PanelKit.text(esRoot, "section", {
			Name = "Title",
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.fromScale(1, 0),
			LayoutOrder = 2,
		}),
		note = PanelKit.text(esRoot, "note", {
			Name = "Note",
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Center,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.fromScale(1, 0),
			LayoutOrder = 3,
		}),
	}

	-- the columns follow the safe area (rotation, window resize): no per-frame work
	local guiScale = PanelLayout.bindScale(w.gui, trove)
	trove:Connect(w.gui:GetPropertyChangedSignal("AbsoluteSize"), function()
		applyLayout()
		refreshTabs()
	end)
	trove:Connect(guiScale:GetPropertyChangedSignal("Scale"), function()
		applyLayout()
		refreshTabs()
	end)
	applyLayout()
	return w
end

function AquariumSlotsController.open()
	if not isAtBase() then
		return
	end
	local w = win
	if not (w and w.gui.Parent) then
		w = buildPanel()
	end
	local panel = w :: PanelKit.Window
	if isOpen then
		refresh()
		return
	end
	isOpen = true
	refresh()
	panel.show()
	if domeBtnGui then
		domeBtnGui.Enabled = false
	end
	BaseEvents.StationOpened:Fire(STATION_ID)
end

function AquariumSlotsController.close()
	close()
end

function AquariumSlotsController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- In-dome fallback "Slots" button (visible only while standing inside dome)
----------------------------------------------------------------------------
local function buildDomeButton(): ScreenGui
	if domeBtnTrove then
		domeBtnTrove:Clean()
	end
	local trove = Trove.new()
	domeBtnTrove = trove

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "AquariumSlotsButton",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.HudButtons,
		Enabled = false,
	})
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove)

	-- 176x68 logical px -> >= 44px physical touch target at 0.65 UIScale
	local btn: TextButton = make("TextButton", {
		Name = "SlotsButton",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(0.5, -(LAUNCH_WIDTH / 2 + LAUNCH_GAP), 1, -LAUNCH_BOTTOM_OFFSET),
		Size = UDim2.fromOffset(176, 68),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = true,
		ZIndex = 2,
		Parent = sg,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0, 12) }),
		make("UIStroke", {
			Color = C.cyan,
			Transparency = 0.2,
			Thickness = 1.8,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
	})
	addTopSheen(btn, C.cyan, 3)

	domeBtnText = make("TextLabel", {
		Name = "Label",
		BackgroundTransparency = 1,
		Text = "BOOST SLOTS",
		Font = Enum.Font.GothamBlack,
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = btn,
	})

	trove:Connect(btn.Activated, AquariumSlotsController.open)
	sg.Parent = pg
	return sg
end

local function isStandingInDome(): boolean
	local root = PlotLocator.root()
	if not root then
		return false
	end
	local aquarium = root:FindFirstChild(STATION_ID)
	if not aquarium then
		return false
	end
	local center: Instance? = if aquarium:IsA("Model") and aquarium.PrimaryPart
		then aquarium.PrimaryPart
		else aquarium:FindFirstChild("Center")
	if not (center and center:IsA("BasePart")) then
		return false
	end
	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not (hrp and hrp:IsA("BasePart")) then
		return false
	end
	local rAttr = center:GetAttribute("Radius")
	local radius = if typeof(rAttr) == "number" and rAttr == rAttr and rAttr > 1 then rAttr else DEFAULT_RADIUS
	return (hrp.Position - center.Position).Magnitude <= radius
end

local function updateDomeButton(atBase: boolean)
	local show = atBase and not isOpen and isStandingInDome()
	if not show then
		if domeBtnGui then
			domeBtnGui.Enabled = false
		end
		return
	end
	local existing = domeBtnGui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildDomeButton()
	domeBtnGui = sg

	local data = DataController.get()
	if domeBtnText and data then
		local _, placed, slots = readHabitat(data)
		domeBtnText.Text = string.format("SLOTS (%d/%d)", #placed, slots)
	end
	sg.Enabled = true
end

----------------------------------------------------------------------------
-- Station discovery & ProximityPrompt
----------------------------------------------------------------------------
local function isAquariumPromptPart(inst: Instance): boolean
	if not (inst:IsA("BasePart") and inst.Name == "Prompt") then
		return false
	end
	local model = inst.Parent
	if not (model and (model:IsA("Model") or model:IsA("Folder")) and model.Name == STATION_ID) then
		return false
	end
	local container = PlotLocator.root()
	return container ~= nil and inst:IsDescendantOf(container)
end

local function hookPrompt(part: BasePart)
	local existing = part:FindFirstChild("AquariumSlotsPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "AquariumSlotsPrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Boost Slots"
	prompt.ObjectText = if STATION then STATION.name else "Galaxy Aquarium"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = isAtBase()
	prompt.Parent = part
	prompt.Triggered:Connect(AquariumSlotsController.open)
	table.insert(prompts, prompt)
end

local function scanPrompts()
	local container = PlotLocator.root()
	if not container then
		return
	end
	for _, d in container:GetDescendants() do
		if isAquariumPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end
end

function AquariumSlotsController.start()
	scanPrompts()

	workspace.DescendantAdded:Connect(function(d: Instance)
		if isAquariumPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end)

	PlotLocator.Changed:Connect(scanPrompts)

	-- Poll every 0.25s (zero per-frame work): keep prompts & in-dome button synced, close on launch
	task.spawn(function()
		while true do
			task.wait(0.25)
			local atBase = isAtBase()
			local container = PlotLocator.root()
			for i = #prompts, 1, -1 do
				local p = prompts[i]
				local parent = p.Parent
				if not parent then
					table.remove(prompts, i)
				else
					local valid = atBase and container ~= nil and parent:IsDescendantOf(container)
					if p.Enabled ~= valid then
						p.Enabled = valid
					end
				end
			end
			if not atBase and isOpen then
				close()
			end
			updateDomeButton(atBase)
		end
	end)

	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
	DataController.Loaded:Connect(function()
		if isOpen then
			refresh()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "habitat" or key == "creatures" or key == "base" or key == "companions" then
			if isOpen then
				refresh()
			end
		end
	end)
end

return AquariumSlotsController
