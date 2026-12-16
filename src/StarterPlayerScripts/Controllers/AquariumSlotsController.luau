--!strict
-- AquariumSlotsController (Stage 6 #222): Galaxy Aquarium boost slots Mission Control panel.
-- Walk up to the plot's Aquarium terminal (`PlotLocator.root().Aquarium.Prompt`) or tap the
-- in-dome "Slots" button to manage which creatures occupy the boost slots:
--   * Top: `data.habitat.slots` cards with pooled 3D ViewportFrames (fallback `Placeholder`),
--     rarity accent, single-creature boost line (`BoostRules.describe`), and Remove button.
--   * Middle: Total boosts grouped by family from `BoostRules.totalsWith` (aquarium + equipped
--     buddy, as the server sums them), marking capped families.
--   * Bottom: Unplaced creatures sorted by boost strength, filtered by the 5 boost families,
--     with Place buttons (disabled as "Slots full" when full) and "earns x2 in a slot" hint.
-- Zero per-frame work; all panel instances, viewports, and connections live in `openTrove`.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local BoostRules = require(Shared.BoostRules)
local Base = require(Shared.Config.Base)
local Boosts = require(Shared.Config.Boosts)
local CollectionRules = require(Shared.CollectionRules)
local ExpansionRules = require(Shared.ExpansionRules)
local CreatureLook = require(Shared.CreatureLook)
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local RarityText = require(Shared.RarityText)
local Net = require(Shared.Net)
local Types = require(Shared.Types)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local CompanionController = require(Controllers.CompanionController)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)
local VirtualGrid = require(Controllers.VirtualGrid)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local AquariumSlotsController = {}

local STATION_ID = "Aquarium"
local STATION = Base.stationById[STATION_ID]
local DEFAULT_RADIUS = 14
-- The dome button sits left of HUD.Base.Launch (HUDController.luau, 264 wide, bottom offset 48).
local LAUNCH_WIDTH = 264
local LAUNCH_BOTTOM_OFFSET = 48
local LAUNCH_GAP = 12
local FILL_HEIGHT = 0.72
local FILL_WIDTH = 0.84

local FAMILY_ORDER: { Boosts.Family } = { "Money", "Protection", "Speed", "Time", "Luck" }
local FAMILY_COLORS: { [string]: Color3 } = Boosts.familyColors :: any

-- Mission Control palette (matches StorageController / CollectionBookController / HUDController)
local C = {
	panel = Color3.fromRGB(11, 18, 32),
	panelTop = Color3.fromRGB(18, 29, 50),
	panelBot = Color3.fromRGB(8, 13, 24),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 18, 30),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(230, 72, 96),
	dangerText = Color3.fromRGB(255, 242, 245),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
	dark = Color3.fromRGB(16, 20, 32),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local PLACE_POP = TweenInfo.new(0.28, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FLASH_OUT = TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type HabitatResult = {
	ok: boolean,
	placed: { string }?,
	reason: string?,
}

type PoolSlot = {
	vp: ViewportFrame,
	cam: Camera,
	model: Model?,
	creatureId: string?,
	stage: number?,
	inUse: boolean,
}

type CandidateEntry = {
	uid: string,
	owned: Types.OwnedCreature,
	def: Creatures.Creature,
	rarity: Rarities.Rarity,
	family: string,
	familyColor: Color3,
	boostAmount: number,
	boostText: string,
	boostLive: boolean,
	stage: number,
}

type SlotCardWidget = {
	card: Frame,
	cardStroke: UIStroke,
	cardScale: UIScale,
	filledGroup: Frame,
	rarityBar: Frame,
	vpHolder: Frame,
	vpStroke: UIStroke,
	vpGrad: UIGradient,
	nameLabel: TextLabel,
	rarityLabel: TextLabel,
	boostLabel: TextLabel,
	removeBtn: TextButton,
	emptyGroup: Frame,
	uid: string?,
	creatureName: string?,
	vpSlot: PoolSlot?,
}

type TotalPillWidget = {
	frame: Frame,
	stroke: UIStroke,
	label: TextLabel,
}

type FilterChipWidget = {
	key: string,
	accent: Color3,
	count: number,
	btn: TextButton,
	pill: Frame,
	pillStroke: UIStroke,
	label: TextLabel,
}

type CandidateCardSlot = {
	root: Frame,
	cardStroke: UIStroke,
	strip: Frame,
	swatch: Frame,
	swatchStroke: UIStroke,
	nameLabel: TextLabel,
	subLabel: TextLabel,
	boostLabel: TextLabel,
	placeBtn: TextButton,
	entry: CandidateEntry?,
}

-- Panel state (built once and reused across opens; owned by panelTrove)
local isOpen = false
local panelTrove: any = nil
local panelGui: ScreenGui? = nil
local panelScale: UIScale? = nil
local slotCountLabel: TextLabel? = nil
local slotCountStroke: UIStroke? = nil
local slotsScroll: ScrollingFrame? = nil
local totalsList: Frame? = nil
local totalsEmptyLabel: TextLabel? = nil
local filterScroll: ScrollingFrame? = nil
local statusLabel: TextLabel? = nil
local emptyLabel: TextLabel? = nil

local slotCardPool: { SlotCardWidget } = {}
local totalPillPool: { [string]: TotalPillWidget } = {}
local filterChipPool: { FilterChipWidget } = {}
local candidateGrid: VirtualGrid.Handle<CandidateEntry>? = nil
local cachedCandidates: { CandidateEntry } = {}
local filteredCandidates: { CandidateEntry } = {}
local vpPool: { PoolSlot } = {}

-- Layout mode (#441): short screens (phone landscape) get a compact panel with bigger text,
-- because the ScreenGui UIScale (0.65 floor) shrinks every label: 11 logical px is ~7 real px.
local COMPACT_HEIGHT = 500 -- viewport height (real px) below which the compact layout is used
local MIN_TEXT_PX = 10.5 -- smallest text height in real px in the compact layout
local compact = false
local minText = 0
local builtCompact = false

-- Interaction state
local selectedFamily = "All"
local busy = false
local currentSlotsFull = false
local statusGen = 0
local lastPlacedUid: string? = nil

-- Station prompt & in-dome "Slots" button state
local prompts: { ProximityPrompt } = {}
local domeBtnGui: ScreenGui? = nil
local domeBtnTrove: any = nil
local domeBtnText: TextLabel? = nil

----------------------------------------------------------------------------
-- UI primitives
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

local function makeLabel(props: { [string]: any }, children: { Instance }?): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props, children)
end

local function textOn(bg: Color3): Color3
	local lum = 0.299 * bg.R + 0.587 * bg.G + 0.114 * bg.B
	return if lum > 0.55 then C.dark else C.fg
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

local function addCornerTicks(parent: Instance, color: Color3, zIndex: number)
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(10, 2),
		ZIndex = zIndex,
		Parent = parent,
	})
	make("Frame", {
		BackgroundColor3 = color,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(2, 10),
		ZIndex = zIndex,
		Parent = parent,
	})
end

local function bindUiScale(sg: ScreenGui, trove: any)
	PanelLayout.bindScale(sg, trove)
end

local function viewportSize(): Vector2
	local cam = workspace.CurrentCamera
	return if cam then cam.ViewportSize else PanelLayout.DESIGN
end

local function wantsCompact(): boolean
	return viewportSize().Y < COMPACT_HEIGHT
end

local function setLayoutMode()
	compact = wantsCompact()
	builtCompact = compact
	minText = if compact then math.ceil(MIN_TEXT_PX / PanelLayout.scaleFor(viewportSize())) else 0
end

-- text size: the design size, raised to the readable minimum in the compact layout
local function fs(size: number): number
	return math.max(size, minText)
end

-- pick the regular or the compact value
local function pick(regular: number, compactValue: number): number
	return if compact then compactValue else regular
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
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

local function setStatus(text: string, color: Color3, resetAfter: number?)
	local lbl = statusLabel
	if not lbl then
		return
	end
	statusGen += 1
	local gen = statusGen
	lbl.Text = text
	lbl.TextColor3 = color
	if resetAfter and resetAfter > 0 then
		task.delay(resetAfter, function()
			if statusGen == gen and statusLabel then
				statusLabel.Text = "Sorted by boost strength"
				statusLabel.TextColor3 = C.muted
			end
		end)
	end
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
-- Pooled 3D ViewportFrames for filled slot cards (cached per creatureId + stage)
----------------------------------------------------------------------------
local function frameModelInViewport(slot: PoolSlot, creature: Creatures.Creature, stage: number)
	if slot.creatureId == creature.id and slot.stage == stage and slot.model then
		return
	end
	if slot.model then
		slot.model:Destroy()
		slot.model = nil
	end
	slot.creatureId = creature.id
	slot.stage = stage

	local vp = slot.vp
	vp.ImageColor3 = Color3.new(1, 1, 1)
	vp.Ambient = Color3.fromRGB(205, 210, 225)
	vp.LightColor = Color3.fromRGB(255, 255, 250)
	vp.LightDirection = Vector3.new(-1, -1.4, -1)

	local m, centre, size = VirtualGrid.clonePreviewModel(creature, stage)
	if not m then
		return
	end
	local tanHalf = math.tan(math.rad(slot.cam.FieldOfView / 2))
	local halfY = math.max(size.Y / 2, 0.25)
	local halfXZ = math.max(math.sqrt(size.X * size.X + size.Z * size.Z) / 2, 0.25)
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfXZ / (FILL_WIDTH * tanHalf)) + halfXZ * 0.3

	m:PivotTo(CFrame.Angles(0.08, 0.55, 0) * CFrame.new(-centre))
	slot.cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.12, dist), Vector3.zero)
	m.Parent = vp
	slot.model = m
end

local function createViewportPool(trove: any)
	table.clear(vpPool)
	for i = 1, Boosts.slots.max do
		local vp: ViewportFrame = make("ViewportFrame", {
			Name = "SlotViewport_" .. tostring(i),
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ZIndex = 7,
		})
		local cam: Camera = make("Camera", {
			FieldOfView = 34,
			Parent = vp,
		})
		vp.CurrentCamera = cam
		local slot: PoolSlot = {
			vp = vp,
			cam = cam,
			model = nil,
			creatureId = nil,
			stage = nil,
			inUse = false,
		}
		trove:Add(function()
			if slot.model then
				slot.model:Destroy()
				slot.model = nil
			end
			vp:Destroy()
		end)
		table.insert(vpPool, slot)
	end
end

local function releaseViewportSlot(slot: PoolSlot)
	slot.inUse = false
	slot.vp.Parent = nil
end

local function acquireViewport(creature: Creatures.Creature, stage: number): PoolSlot?
	local fallback: PoolSlot? = nil
	for _, slot in vpPool do
		if not slot.inUse then
			if slot.creatureId == creature.id and slot.stage == stage then
				slot.inUse = true
				frameModelInViewport(slot, creature, stage)
				return slot
			end
			if not fallback then
				fallback = slot
			end
		end
	end
	if fallback then
		fallback.inUse = true
		frameModelInViewport(fallback, creature, stage)
	end
	return fallback
end

----------------------------------------------------------------------------
-- Remote actions (Place / Remove)
----------------------------------------------------------------------------
local refresh: () -> ()
local refreshBusyState: () -> ()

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
			setStatus("Placed " .. creatureName .. " in a boost slot!", C.success, 3)
		else
			local reason = if reply then reply.reason else nil
			setStatus(friendlyReason(reason), if reason == "full" then C.amber else C.danger, 3)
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
			setStatus("Removed " .. creatureName .. " from aquarium", C.muted, 3)
		else
			setStatus(friendlyReason(if reply then reply.reason else nil), C.danger, 3)
		end
		refresh()
	end)
end

----------------------------------------------------------------------------
-- Section builders (pooled widgets + virtualized candidate grid)
----------------------------------------------------------------------------
local function createSlotCard(parent: ScrollingFrame, idx: number): SlotCardWidget
	local card: Frame = make("Frame", {
		Name = "Slot_" .. tostring(idx),
		LayoutOrder = idx,
		Size = if compact then UDim2.fromOffset(300, 96) else UDim2.fromOffset(228, 128),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
		Parent = parent,
	}, {
		corner(10),
	})
	local cardStroke = stroke(C.disabled, 0.22, 1.6)
	cardStroke.Parent = card
	local cardScale: UIScale = make("UIScale", { Scale = 1, Parent = card })

	-- Filled slot content
	local filledGroup: Frame = make("Frame", {
		Name = "Filled",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 5,
		Parent = card,
	}, {
		make("UIPadding", {
			PaddingTop = UDim.new(0, pick(8, 6)),
			PaddingBottom = UDim.new(0, pick(6, 4)),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
		}),
	})

	local rarityBar: Frame = make("Frame", {
		Name = "RarityBar",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, pick(-8, -6)),
		Size = UDim2.new(1, 0, 0, 3),
		ZIndex = 6,
		Parent = filledGroup,
	}, { corner(2) })

	local vpHolder: Frame = make("Frame", {
		Name = "ViewportHolder",
		Position = UDim2.fromOffset(0, 2),
		Size = if compact then UDim2.fromOffset(44, 44) else UDim2.fromOffset(66, 66),
		BackgroundColor3 = C.panelBot,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 6,
		Parent = filledGroup,
	}, {
		corner(8),
	})
	local vpStroke = stroke(C.cyan, 0.45, 1.1)
	vpStroke.Parent = vpHolder
	local vpGrad: UIGradient = make("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new(C.panel, C.panelBot),
		Parent = vpHolder,
	})

	local nameLabel = makeLabel({
		Name = "Name",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = fs(14),
		TextColor3 = C.fg,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(pick(74, 52), 2),
		Size = UDim2.new(1, -pick(74, 52), 0, pick(18, 22)),
		ZIndex = 6,
		Parent = filledGroup,
	})

	local rarityLabel = makeLabel({
		Name = "Rarity",
		Text = "",
		Font = FONT,
		TextSize = 11,
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Visible = not compact, -- the rarity colour already shows on the card border
		Position = UDim2.fromOffset(74, 20),
		Size = UDim2.new(1, -74, 0, 14),
		ZIndex = 6,
		Parent = filledGroup,
	})

	local boostLabel = makeLabel({
		Name = "Boost",
		Text = "",
		Font = FONT,
		TextSize = fs(12),
		TextColor3 = C.cyan,
		TextWrapped = not compact,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(pick(74, 52), pick(36, 24)),
		Size = UDim2.new(1, -pick(74, 52), 0, pick(32, 20)),
		ZIndex = 6,
		Parent = filledGroup,
	})

	local removeBtn: TextButton = make("TextButton", {
		Name = "RemoveButton",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, pick(38, 34)),
		BackgroundColor3 = C.danger,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "REMOVE",
		TextSize = fs(13),
		TextColor3 = C.dangerText,
		AutoButtonColor = true,
		Active = true,
		ZIndex = 7,
		Parent = filledGroup,
	}, { corner(8) })

	-- Empty slot content
	local emptyGroup: Frame = make("Frame", {
		Name = "Empty",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 5,
		Parent = card,
	})
	makeLabel({
		Name = "Plus",
		Text = "+ Empty slot",
		Font = FONT_HEAVY,
		TextSize = fs(16),
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(8, pick(36, 12)),
		Size = UDim2.new(1, -16, 0, 24),
		ZIndex = 6,
		Parent = emptyGroup,
	})
	makeLabel({
		Name = "Sub",
		Text = "Pick a creature below · earns x2",
		Font = FONT_BODY,
		TextSize = fs(11),
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = compact,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(8, pick(64, 40)),
		Size = UDim2.new(1, -16, 0, pick(18, 44)),
		ZIndex = 6,
		Parent = emptyGroup,
	})

	local widget: SlotCardWidget = {
		card = card,
		cardStroke = cardStroke,
		cardScale = cardScale,
		filledGroup = filledGroup,
		rarityBar = rarityBar,
		vpHolder = vpHolder,
		vpStroke = vpStroke,
		vpGrad = vpGrad,
		nameLabel = nameLabel,
		rarityLabel = rarityLabel,
		boostLabel = boostLabel,
		removeBtn = removeBtn,
		emptyGroup = emptyGroup,
		uid = nil,
		creatureName = nil,
		vpSlot = nil,
	}

	if panelTrove then
		panelTrove:Connect(removeBtn.Activated, function()
			if widget.uid and widget.creatureName then
				onRemoveClicked(widget.uid, widget.creatureName)
			end
		end)
	end

	return widget
end

local function updateSlotRemoveButton(widget: SlotCardWidget)
	local btn = widget.removeBtn
	btn.BackgroundColor3 = if busy then C.disabled else C.danger
	btn.Text = if busy then "..." else "REMOVE"
	btn.TextColor3 = if busy then C.muted else C.dangerText
	btn.AutoButtonColor = not busy
	btn.Active = not busy
end

local function refreshSlots(creatures: { [string]: Types.OwnedCreature }, placed: { string }, slots: number)
	local scroll = slotsScroll
	if not scroll then
		return
	end

	local animateUid = lastPlacedUid
	lastPlacedUid = nil

	-- Ensure pooled slot cards exist up to `slots`
	while #slotCardPool < slots do
		local idx = #slotCardPool + 1
		slotCardPool[idx] = createSlotCard(scroll, idx)
	end

	-- Pass 1: release viewports from hidden/empty cards or cards whose creature/stage changed
	for i = 1, #slotCardPool do
		local widget = slotCardPool[i]
		local wantId: string? = nil
		local wantStage: number? = nil
		if i <= slots then
			local uid = placed[i]
			local owned = if uid then creatures[uid] else nil
			local def = if owned then Creatures.byId[owned.id] else nil
			if uid and owned and def then
				wantId = def.id
				wantStage = CreatureLook.clampStage(if typeof(owned.stage) == "number" then owned.stage else 1)
			end
		end
		local existingVp = widget.vpSlot
		if existingVp and (existingVp.creatureId ~= wantId or existingVp.stage ~= wantStage) then
			releaseViewportSlot(existingVp)
			widget.vpSlot = nil
		end
	end

	-- Pass 2: update slot cards in-place and acquire viewports only when needed
	for i = 1, slots do
		local widget = slotCardPool[i]
		widget.card.Visible = true

		local uid = placed[i]
		local owned = if uid then creatures[uid] else nil
		local def = if owned then Creatures.byId[owned.id] else nil

		if uid and owned and def then
			local rarity = Rarities.get(def.rarity)
			local boostText = describeSingleBoost(uid, owned)
			local stat = BoostRules.boostOf(owned :: any)
			local statDef = if stat then Boosts.stats[stat] else nil
			local family = if statDef then statDef.family else def.boost.family
			local familyColor = FAMILY_COLORS[family] or C.cyan
			local stage = if typeof(owned.stage) == "number" then owned.stage else 1
			local clampedStage = CreatureLook.clampStage(stage)

			widget.uid = uid
			widget.creatureName = def.name
			widget.card.Name = "Slot_" .. tostring(i)
			widget.card.BackgroundColor3 = C.inset
			widget.card.BackgroundTransparency = 0
			widget.cardStroke.Color = rarity.color
			widget.cardStroke.Transparency = 0.22
			widget.cardStroke.Thickness = 1.6
			widget.filledGroup.Visible = true
			widget.emptyGroup.Visible = false

			widget.rarityBar.BackgroundColor3 = rarity.color
			widget.vpStroke.Color = rarity.color
			widget.vpGrad.Color = ColorSequence.new(rarity.color:Lerp(C.panel, 0.65), rarity.color:Lerp(C.panel, 0.88))

			if not widget.vpSlot then
				local vpSlot = acquireViewport(def, clampedStage)
				if vpSlot then
					vpSlot.vp.Parent = widget.vpHolder
					widget.vpSlot = vpSlot
				end
			elseif widget.vpSlot.vp.Parent ~= widget.vpHolder then
				widget.vpSlot.vp.Parent = widget.vpHolder
			end

			local displayName = if stage > 1 then string.format("%s (S%d)", def.name, stage) else def.name
			widget.nameLabel.Text = displayName
			widget.rarityLabel.Text = string.upper(rarity.name)
			widget.rarityLabel.TextColor3 = RarityText.color(rarity)
			widget.boostLabel.Text = boostText
			widget.boostLabel.TextColor3 = familyColor
			updateSlotRemoveButton(widget)

			if animateUid and uid == animateUid then
				widget.cardScale.Scale = 0.86
				TweenService:Create(widget.cardScale, PLACE_POP, { Scale = 1 }):Play()
				widget.card.BackgroundColor3 = Color3.fromRGB(28, 72, 86)
				TweenService:Create(widget.card, FLASH_OUT, { BackgroundColor3 = C.inset }):Play()
				widget.cardStroke.Color = C.success
				TweenService:Create(widget.cardStroke, FLASH_OUT, { Color = rarity.color }):Play()
			end
		else
			widget.uid = nil
			widget.creatureName = nil
			widget.card.Name = "EmptySlot_" .. tostring(i)
			widget.card.BackgroundColor3 = C.panelBot
			widget.card.BackgroundTransparency = 0.15
			widget.cardStroke.Color = C.disabled
			widget.cardStroke.Transparency = 0.15
			widget.cardStroke.Thickness = 1.5
			widget.filledGroup.Visible = false
			widget.emptyGroup.Visible = true
		end
	end

	for i = slots + 1, #slotCardPool do
		local widget = slotCardPool[i]
		widget.uid = nil
		widget.creatureName = nil
		widget.card.Visible = false
	end
end

local function createTotalPills(container: Frame)
	table.clear(totalPillPool)
	for idx, family in FAMILY_ORDER do
		local pill: Frame = make("Frame", {
			Name = "Total_" .. family,
			LayoutOrder = idx,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, pick(24, 26)),
			BackgroundColor3 = C.panelBot,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 5,
			Parent = container,
		}, {
			corner(6),
			make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
		})
		local pillStroke = stroke(FAMILY_COLORS[family] or C.cyan, 0.4, 1.2)
		pillStroke.Parent = pill

		local lbl = makeLabel({
			Name = "Text",
			Text = "",
			Font = FONT,
			TextSize = fs(12),
			TextColor3 = FAMILY_COLORS[family] or C.cyan,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			ZIndex = 6,
			Parent = pill,
		})

		totalPillPool[family] = {
			frame = pill,
			stroke = pillStroke,
			label = lbl,
		}
	end
end

local function refreshTotals(creatures: { [string]: Types.OwnedCreature }, placed: { string }, slots: number)
	if not totalsList then
		return
	end

	-- same sum + caps the server applies: aquarium + equipped buddy (#229)
	local totals = BoostRules.totalsWith(
		creatures :: any,
		placed,
		slots,
		CompanionController.equipped(),
		CompanionController.slots()
	)
	local statsByFamily: { [string]: { string } } = {}
	for stat, v in totals do
		if v > 0 and Boosts.stats[stat] then
			local fam = Boosts.stats[stat].family
			local list = statsByFamily[fam]
			if not list then
				list = {}
				statsByFamily[fam] = list
			end
			table.insert(list, stat)
		end
	end

	local order = 0
	for _, family in FAMILY_ORDER do
		local pill = totalPillPool[family]
		if pill then
			local statList = statsByFamily[family]
			if statList and #statList > 0 then
				table.sort(statList)
				local parts: { string } = {}
				local familyCapped = false
				for _, stat in statList do
					local def = Boosts.stats[stat]
					local val = totals[stat]
					local capped = val >= def.cap - 1e-9
					if capped then
						familyCapped = true
					end
					local described = BoostRules.describe({ [stat] = val })
					local text = if #described > 0
						then described[1]
						else string.format("+%d%% %s", math.floor(val * 100 + 0.5), def.label)
					table.insert(parts, text)
				end

				order += 1
				local famColor = FAMILY_COLORS[family] or C.cyan
				local capTag = if familyCapped then " [CAP]" else ""
				local lineText = string.format("%s %s%s", family, table.concat(parts, " · "), capTag)

				pill.frame.LayoutOrder = order
				pill.frame.BackgroundColor3 = if familyCapped then Color3.fromRGB(44, 34, 18) else C.panelBot
				pill.frame.Visible = true
				pill.stroke.Color = if familyCapped then C.amber else famColor
				pill.stroke.Transparency = if familyCapped then 0.1 else 0.4
				pill.label.Text = lineText
				pill.label.Font = if familyCapped then FONT_HEAVY else FONT
				pill.label.TextColor3 = if familyCapped then C.amber else famColor
			else
				pill.frame.Visible = false
			end
		end
	end

	if totalsEmptyLabel then
		totalsEmptyLabel.Visible = order == 0
	end
end

local applyFilteredCandidates: (resetScroll: boolean) -> ()

local function applyFilterChipStyle(chip: FilterChipWidget)
	local isAll = chip.key == "All"
	local active = selectedFamily == chip.key
	local accent = chip.accent
	chip.pill.BackgroundColor3 = if active then accent else C.inset
	chip.pill.BackgroundTransparency = if active then 0.08 else 0
	chip.pillStroke.Color = accent
	chip.pillStroke.Transparency = if active then 0.05 else 0.5
	chip.pillStroke.Thickness = if active then 1.6 else 1.1
	chip.label.Font = if active then FONT_HEAVY else FONT
	chip.label.TextColor3 = if active then textOn(accent) elseif chip.count > 0 or isAll then C.fg else C.muted
end

local function refreshFilterStyles()
	for _, chip in filterChipPool do
		applyFilterChipStyle(chip)
	end
end

local function createFilterChips(scroll: ScrollingFrame)
	table.clear(filterChipPool)
	local options: { string } = { "All" }
	for _, fam in FAMILY_ORDER do
		table.insert(options, fam)
	end

	for idx, key in options do
		local isAll = key == "All"
		local accent = if isAll then C.cyan else FAMILY_COLORS[key] or C.cyan

		local btn: TextButton = make("TextButton", {
			Name = "Filter_" .. key,
			LayoutOrder = idx,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Text = "",
			AutoButtonColor = false,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, pick(44, 36)),
			ZIndex = 5,
			Parent = scroll,
		})

		local pill: Frame = make("Frame", {
			Name = "Pill",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, pick(34, 32)),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			ZIndex = 5,
			Parent = btn,
		}, {
			corner(8),
			make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
		})
		local pillStroke = stroke(accent, 0.5, 1.1)
		pillStroke.Parent = pill

		local lbl = makeLabel({
			Name = "Text",
			Text = key .. " (0)",
			Font = FONT,
			TextSize = fs(13),
			TextColor3 = C.fg,
			TextXAlignment = Enum.TextXAlignment.Center,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			ZIndex = 6,
			Parent = pill,
		})

		local chip: FilterChipWidget = {
			key = key,
			accent = accent,
			count = 0,
			btn = btn,
			pill = pill,
			pillStroke = pillStroke,
			label = lbl,
		}

		if panelTrove then
			panelTrove:Connect(btn.Activated, function()
				if selectedFamily ~= chip.key then
					selectedFamily = chip.key
					refreshFilterStyles()
					applyFilteredCandidates(true)
				end
			end)
		end

		table.insert(filterChipPool, chip)
	end
end

local function refreshFilters(candidates: { CandidateEntry })
	if not filterScroll then
		return
	end
	local counts: { [string]: number } = {}
	for _, entry in candidates do
		counts[entry.family] = (counts[entry.family] or 0) + 1
	end

	for _, chip in filterChipPool do
		local isAll = chip.key == "All"
		local count = if isAll then #candidates else counts[chip.key] or 0
		chip.count = count
		chip.label.Text = string.format("%s (%d)", chip.key, count)
		applyFilterChipStyle(chip)
	end
end

local function createCandidateSlot(parent: Frame): CandidateCardSlot
	local card: Frame = make("Frame", {
		Name = "CandidateSlot",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
		Parent = parent,
	}, {
		corner(10),
	})
	local cardStroke = stroke(C.muted, 0.35, 1.3)
	cardStroke.Parent = card

	local strip: Frame = make("Frame", {
		Name = "Strip",
		BackgroundColor3 = C.muted,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(0, 4, 1, -12),
		ZIndex = 6,
		Parent = card,
	}, { corner(2) })

	local swatch: Frame = make("Frame", {
		Name = "Swatch",
		BackgroundColor3 = C.fg,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(12, 10),
		Size = UDim2.fromOffset(20, 20),
		ZIndex = 6,
		Parent = card,
	}, {
		make("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	local swatchStroke = stroke(C.muted, 0.25, 1.1)
	swatchStroke.Parent = swatch

	local nameLabel = makeLabel({
		Name = "Name",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = fs(16),
		TextColor3 = C.fg,
		TextScaled = not compact, -- shrinks instead of an ellipsis; compact: fixed readable size
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(38, 6),
		Size = UDim2.new(1, -104, 0, 22),
		ZIndex = 6,
		Parent = card,
	}, if compact then nil else { make("UITextSizeConstraint", { MaxTextSize = 16, MinTextSize = 11 }) })

	local subLabel = makeLabel({
		Name = "Sub",
		Text = "",
		Font = FONT_BODY,
		TextSize = fs(15),
		TextColor3 = C.muted,
		TextScaled = not compact,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(38, 28),
		Size = UDim2.new(1, -104, 0, 20),
		ZIndex = 6,
		Parent = card,
	}, if compact then nil else { make("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 11 }) })

	local boostLabel = makeLabel({
		Name = "Boost",
		Text = "",
		Font = FONT,
		TextSize = fs(16),
		TextColor3 = C.cyan,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(12, pick(50, 48)),
		Size = UDim2.new(1, -104, 0, pick(38, 40)),
		ZIndex = 6,
		Parent = card,
	})

	makeLabel({
		Name = "IncomeHint",
		Text = "Earns x2 in a slot",
		Font = FONT_BODY,
		TextSize = fs(11),
		TextColor3 = C.amber,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(12, pick(90, 89)),
		Size = UDim2.new(1, -104, 0, pick(14, 21)),
		ZIndex = 6,
		Parent = card,
	})

	local placeBtn: TextButton = make("TextButton", {
		Name = "PlaceButton",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(82, 48),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "PLACE",
		TextSize = fs(13),
		TextColor3 = C.cyanDark,
		TextWrapped = true,
		AutoButtonColor = true,
		Active = true,
		ZIndex = 7,
		Parent = card,
	}, {
		corner(8),
		make("UIPadding", { PaddingLeft = UDim.new(0, 4), PaddingRight = UDim.new(0, 4) }),
	})

	local slot: CandidateCardSlot = {
		root = card,
		cardStroke = cardStroke,
		strip = strip,
		swatch = swatch,
		swatchStroke = swatchStroke,
		nameLabel = nameLabel,
		subLabel = subLabel,
		boostLabel = boostLabel,
		placeBtn = placeBtn,
		entry = nil,
	}

	if panelTrove then
		panelTrove:Connect(placeBtn.Activated, function()
			local e = slot.entry
			if e and not currentSlotsFull and not busy then
				onPlaceClicked(e.uid, e.def.name)
			end
		end)
	end

	return slot
end

local function bindCandidateSlot(slot: CandidateCardSlot, entry: CandidateEntry, _index: number)
	slot.entry = entry
	slot.cardStroke.Color = entry.rarity.color
	slot.strip.BackgroundColor3 = entry.rarity.color
	slot.swatch.BackgroundColor3 = entry.def.color
	slot.swatchStroke.Color = entry.rarity.color

	local displayName = if entry.stage > 1
		then string.format("%s (S%d)", entry.def.name, entry.stage)
		else entry.def.name
	slot.nameLabel.Text = displayName
	slot.subLabel.Text = string.format("%s · %s", entry.rarity.name, entry.family)
	slot.subLabel.TextColor3 = RarityText.color(entry.rarity)
	slot.boostLabel.Text = CollectionRules.familyIcon(entry.family) .. " " .. entry.boostText
	slot.boostLabel.TextColor3 = entry.familyColor
	slot.boostLabel.TextTransparency = if entry.boostLive then 0 else 0.5

	local canPlace = not currentSlotsFull and not busy
	slot.placeBtn.BackgroundColor3 = if canPlace then C.cyan else C.disabled
	slot.placeBtn.Text = if currentSlotsFull then "SLOTS FULL" elseif busy then "..." else "PLACE"
	slot.placeBtn.TextSize = fs(if currentSlotsFull then 11 else 13)
	slot.placeBtn.TextColor3 = if canPlace then C.cyanDark else C.muted
	slot.placeBtn.AutoButtonColor = canPlace
	slot.placeBtn.Active = canPlace
end

local function unbindCandidateSlot(slot: CandidateCardSlot)
	slot.entry = nil
end

applyFilteredCandidates = function(resetScroll: boolean)
	table.clear(filteredCandidates)
	for _, entry in cachedCandidates do
		if selectedFamily == "All" or entry.family == selectedFamily then
			table.insert(filteredCandidates, entry)
		end
	end

	local shown = #filteredCandidates
	if candidateGrid then
		candidateGrid:setItems(filteredCandidates, resetScroll)
	end

	if emptyLabel then
		if #cachedCandidates == 0 then
			emptyLabel.Text = "No spare creatures in storage. Catch more creatures in flight!"
			emptyLabel.Visible = true
		elseif shown == 0 then
			emptyLabel.Text = string.format("No unplaced %s creatures available.", selectedFamily)
			emptyLabel.Visible = true
		else
			emptyLabel.Visible = false
		end
	end
end

refreshBusyState = function()
	for _, widget in slotCardPool do
		if widget.card.Visible and widget.uid ~= nil then
			updateSlotRemoveButton(widget)
		end
	end
	if candidateGrid then
		candidateGrid:refreshVisible()
	end
end

refresh = function()
	if not isOpen or not panelGui then
		return
	end
	local data = DataController.get()
	local creatures, placed, slots = readHabitat(data)
	currentSlotsFull = #placed >= slots

	if slotCountLabel then
		slotCountLabel.Text = string.format("%d / %d SLOTS", #placed, slots)
		slotCountLabel.TextColor3 = if currentSlotsFull then C.amber else C.cyan
	end
	if slotCountStroke then
		slotCountStroke.Color = if currentSlotsFull then C.amber else C.cyan
	end

	refreshSlots(creatures, placed, slots)
	refreshTotals(creatures, placed, slots)

	cachedCandidates = collectCandidates(creatures, placed)
	refreshFilters(cachedCandidates)
	applyFilteredCandidates(false)
end

----------------------------------------------------------------------------
-- Open / Close & Panel Construction
----------------------------------------------------------------------------
local function close()
	if panelGui then
		panelGui.Enabled = false
	end
	if not isOpen then
		return
	end
	isOpen = false
	busy = false
	lastPlacedUid = nil
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function buildPanel(): ScreenGui
	if panelTrove then
		panelTrove:Destroy()
	end
	setLayoutMode()
	local trove = Trove.new()
	panelTrove = trove
	table.clear(slotCardPool)
	table.clear(totalPillPool)
	table.clear(filterChipPool)
	candidateGrid = nil

	createViewportPool(trove)

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "AquariumSlotsUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)
	panelGui = sg
	bindUiScale(sg, trove)

	-- Dimmed backdrop (tap outside to close)
	make("TextButton", {
		Name = "Backdrop",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = PanelLayout.COVER_ANCHOR,
		Position = PanelLayout.COVER_POSITION,
		Size = PanelLayout.COVER_SIZE,
		ZIndex = 1,
		Parent = sg,
	})
	PanelClose.bind(trove, close)

	-- Main Mission Control panel (780x540 max -> fits 750x381 phone at 0.65 UIScale)
	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.94, 0.92),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 2,
		Parent = sg,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(460, 340), MaxSize = Vector2.new(780, 540) }),
		corner(12),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.35, 1.8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, pick(12, 6)),
			PaddingBottom = UDim.new(0, pick(12, 6)),
			PaddingLeft = UDim.new(0, pick(16, 12)),
			PaddingRight = UDim.new(0, pick(16, 12)),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(460, 340), Vector2.new(780, 540)) -- always inside the safe area (phone test K3)
	addTopSheen(panel, C.cyan, 3)
	addCornerTicks(panel, C.cyan, 3)
	panelScale = make("UIScale", { Scale = 1, Parent = panel })

	-- Vertical layout (logical px). Regular: header 68, slots 136, totals 56, filters 44, status 18.
	-- Compact (phone): everything tighter so the candidate grid keeps at least one 112 px row.
	local headerH = pick(68, 52)
	local slotsY = headerH + pick(4, 2)
	local slotsH = pick(136, 104)
	local totalsY = slotsY + slotsH + pick(4, 2)
	local totalsH = pick(56, 34)
	local filterY = totalsY + totalsH + pick(4, 2)
	local filterH = pick(44, 36)
	local statusY = filterY + filterH
	local statusH = pick(18, 20)
	local gridY = statusY + statusH + 2

	-- Header (height 64; Close button is 64x64 -> 41.6px at 0.65, let's use 68x64 or 68x68)
	local header: Frame = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, headerH),
		ZIndex = 3,
		Parent = panel,
	})
	makeLabel({
		Name = "Subtitle",
		Text = "STATION // GALAXY AQUARIUM",
		Visible = not compact, -- decorative; hidden on phone (no room at a readable size)
		Font = FONT,
		TextSize = 12,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 4),
		Size = UDim2.new(0.52, 0, 0, 16),
		ZIndex = 4,
		Parent = header,
	})
	makeLabel({
		Name = "Title",
		Text = "BOOST SLOTS",
		Font = FONT_HEAVY,
		TextSize = pick(26, 24),
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, pick(22, 10)),
		Size = UDim2.new(0.52, 0, 0, 32),
		ZIndex = 4,
		Parent = header,
	})

	-- Slot count pill
	local countPill: Frame = make("Frame", {
		Name = "SlotCountPill",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -pick(80, 60), 0.5, 0),
		Size = UDim2.fromOffset(pick(146, 150), pick(38, 36)),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = header,
	}, {
		corner(8),
		make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
	})
	slotCountStroke = stroke(C.cyan, 0.4, 1.3)
	if slotCountStroke then
		slotCountStroke.Parent = countPill
	end
	slotCountLabel = makeLabel({
		Name = "SlotCount",
		Text = ("0 / %d SLOTS"):format(Boosts.slots.start),
		Font = FONT_HEAVY,
		TextSize = fs(15),
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = countPill,
	})

	-- Close button (68x68 logical px -> >= 44px physical at 0.65 UIScale)
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(headerH, headerH),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 22,
		Active = true,
		ZIndex = 10,
		Parent = header,
	}, {
		corner(10),
		stroke(C.cyan, 0.45, 1.4),
	})
	trove:Connect(closeBtn.Activated, close)
	trove:Connect(closeBtn.MouseButton1Click, close)
	PanelLayout.padHit(closeBtn, close) -- a 44 px touch area on phones (compact headerH is 52), look unchanged

	-- Top section: Active Boost Slots (horizontal scroll, y = 72, height = 136)
	local sScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "SlotsStrip",
		Position = UDim2.fromOffset(0, slotsY),
		Size = UDim2.new(1, 0, 0, slotsH),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 4,
		Parent = panel,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 10),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = sScroll,
	})
	slotsScroll = sScroll

	-- Middle section: Total Boosts summary bar (y = 212, height = 56)
	local totalsCard: Frame = make("Frame", {
		Name = "TotalsCard",
		Position = UDim2.fromOffset(0, totalsY),
		Size = UDim2.new(1, 0, 0, totalsH),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.cyan, 0.45, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, pick(5, 3)),
			PaddingBottom = UDim.new(0, pick(5, 3)),
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
		}),
	})
	makeLabel({
		Name = "TotalsHeader",
		Text = "TOTAL BOOSTS",
		Font = FONT,
		TextSize = fs(11),
		TextColor3 = C.muted,
		TextYAlignment = if compact then Enum.TextYAlignment.Center else Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(0, 0),
		Size = if compact then UDim2.new(0, 140, 1, 0) else UDim2.new(0.5, 0, 0, 14),
		ZIndex = 4,
		Parent = totalsCard,
	})
	makeLabel({
		Name = "DoubleIncomeBadge",
		Text = "Placed creatures earn x2 income",
		Visible = not compact, -- the empty slot card already says "earns x2"
		Font = FONT,
		TextSize = 11,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0.5, 0, 0, 14),
		ZIndex = 4,
		Parent = totalsCard,
	})

	local tScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "TotalsScroll",
		Position = if compact then UDim2.fromOffset(144, 0) else UDim2.fromOffset(0, 18),
		Size = if compact then UDim2.new(1, -144, 1, 0) else UDim2.new(1, 0, 0, 28),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		ZIndex = 4,
		Parent = totalsCard,
	})
	local tList: Frame = make("Frame", {
		Name = "TotalsList",
		BackgroundTransparency = 1,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		ZIndex = 4,
		Parent = tScroll,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = tList,
	})
	totalsList = tList
	createTotalPills(tList)

	totalsEmptyLabel = makeLabel({
		Name = "TotalsEmpty",
		Text = "No active boosts yet. Place a creature in a slot above!",
		Font = FONT_BODY,
		TextSize = fs(12),
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = if compact then UDim2.fromOffset(144, 0) else UDim2.fromOffset(0, 18),
		Size = if compact then UDim2.new(1, -144, 1, 0) else UDim2.new(1, 0, 0, 26),
		Visible = false,
		ZIndex = 5,
		Parent = totalsCard,
	})

	-- Family Filter Chips (y = 272, height = 44)
	local fScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "FilterBar",
		Position = UDim2.fromOffset(0, filterY),
		Size = UDim2.new(1, 0, 0, filterH),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 0,
		ZIndex = 4,
		Parent = panel,
	})
	make("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Padding = UDim.new(0, 8),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = fScroll,
	})
	filterScroll = fScroll
	createFilterChips(fScroll)

	-- Status / Toast Row (y = 318, height = 18)
	statusLabel = makeLabel({
		Name = "Status",
		Text = "Sorted by boost strength",
		Font = FONT_BODY,
		TextSize = fs(12),
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(0, statusY),
		Size = UDim2.new(1, 0, 0, statusH),
		ZIndex = 4,
		Parent = panel,
	})

	-- Bottom section: Available Creatures Grid (y = 338 to bottom)
	local gridWrap: Frame = make("Frame", {
		Name = "GridContainer",
		Position = UDim2.fromOffset(0, gridY),
		Size = UDim2.new(1, 0, 1, -gridY),
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.disabled, 0.35, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, pick(8, 4)),
			PaddingBottom = UDim.new(0, pick(8, 4)),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 8),
		}),
	})

	local gScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "CreatureGrid",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.None,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 4,
		Parent = gridWrap,
	})
	candidateGrid = VirtualGrid.new({
		scroll = gScroll,
		trove = trove,
		rowHeight = 112,
		rowGap = 8,
		colGap = 8,
		minCellWidth = pick(280, 260), -- wide enough that "Celestial · Protection" reads uncut; 2 columns on PC
		minCols = 2,
		maxCols = 3,
		defaultCols = 3,
		scrollBarPad = 10,
		slackRows = 1,
		createSlot = createCandidateSlot,
		getRoot = function(slot: CandidateCardSlot): GuiObject
			return slot.root
		end,
		bindSlot = bindCandidateSlot,
		unbindSlot = unbindCandidateSlot,
	})

	emptyLabel = makeLabel({
		Name = "EmptyState",
		Text = "",
		Font = FONT_BODY,
		TextSize = fs(14),
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(0.85, 0, 0, 44),
		Visible = false,
		ZIndex = 5,
		Parent = gridWrap,
	})

	sg.Parent = pg
	return sg
end

function AquariumSlotsController.open()
	if not isAtBase() then
		return
	end
	local existing = panelGui
	-- phone rotated / window resized since the build: the compact layout differs, so rebuild
	local sg: ScreenGui = if existing
			and existing.Parent
			and builtCompact == wantsCompact()
		then existing
		else buildPanel()
	panelGui = sg
	if isOpen then
		sg.Enabled = true
		refresh()
		return
	end
	isOpen = true
	busy = false
	sg.Enabled = true
	refresh()
	if panelScale then
		panelScale.Scale = 0.92
		TweenService:Create(panelScale, POP, { Scale = 1 }):Play()
	end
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
	bindUiScale(sg, trove)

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
		corner(12),
		stroke(C.cyan, 0.2, 1.8),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
	})
	addTopSheen(btn, C.cyan, 3)

	domeBtnText = makeLabel({
		Name = "Label",
		Text = "BOOST SLOTS",
		Font = FONT_HEAVY,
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
