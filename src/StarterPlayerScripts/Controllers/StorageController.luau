--!strict
-- StorageController (Stage 5 #177): Storage Vault station UI + base capacity chip
-- (plan/00_GAME_DESIGN.md §5, plan/02_CONTENT.md §3 Storage).
-- Walk up to the player's Storage station -> ProximityPrompt -> Mission Control panel:
--   * Capacity bar (count / cap), amber at >= 80%, red when full
--   * Storage capacity upgrade row (Config/Upgrades.base.storage -> BuyUpgrade("base", "storage"))
--   * Read-only browse grid sorted by rarity then value, with rarity filter & "Sell at the Market" hint;
--     each card shows the creature (#363): a ViewportFrame per pooled VirtualGrid slot (visible rows
--     only, the model is kept while the creature/stage stays), a colour token on the low quality tier
--   * The panel grows with the screen (up to 1000x640 logical px); on a wide panel the capacity and
--     upgrade cards sit side by side and the grid adds columns (layoutPanel)
--   * Full-storage overflow notice (Config/Base.overflow)
-- Also maintains its own compact base chip ("Storage 47/50") when >= 80% full at the base.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local Boosts = require(Shared.Config.Boosts)
local Creatures = require(Shared.Config.Creatures)
local Modifiers = require(Shared.Config.Modifiers)
local Rarities = require(Shared.Config.Rarities)
local Upgrades = require(Shared.Config.Upgrades)
local CollectionRules = require(Shared.CollectionRules)
local EconomyRules = require(Shared.EconomyRules)
local Net = require(Shared.Net)
local CreatureLook = require(Shared.CreatureLook)
local Quality = require(Shared.Quality)
local Stats = require(Shared.Stats)
local NumberFormat = require(Shared.Util.NumberFormat)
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
local ModalState = require(script.Parent.ModalState)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local StorageController = {}

local STATION_ID = "Storage"
local STATION = Base.stationById[STATION_ID]
local WARN_RATIO = 0.8

-- panel size and layout (#363): logical px (before the ScreenGui UIScale 0.65..1.25)
local PANEL_MIN = Vector2.new(460, 340)
local PANEL_MAX = Vector2.new(1000, 680) -- 680: three whole card rows on a wide panel
local PANEL_PAD_X = 36 -- UIPadding left + right
local PANEL_PAD_Y = 28 -- UIPadding top + bottom
local GRID_PAD = 16 -- the grid container's UIPadding top + bottom
local ROW_GAP = 8 -- between card rows and columns (VirtualGrid)
local WIDE_PANEL = 820 -- inner width from which capacity + upgrade sit side by side
local COMPACT_PANEL = 740 -- a short panel (phone landscape) goes side by side from this inner width
local STACKED_TOP = 314 -- grid top when capacity and upgrade are stacked (146 + 74 + 2 + 68 + 24)
local PANEL_EDGE = 8 -- logical px kept free above and below a full-height panel (short screens)

-- creature cards: a 96 px creature thumbnail left; right of it three text lines (name, rarity +
-- tags, value) and under them the BUDDY row. The BUDDY hit area is that whole row and nothing else:
-- 68 logical px tall (44 px at the 0.65 phone scale), below the text, beside the thumbnail.
local CARD_H = 188 -- text lines are 16 logical px = 10.4 px at the 0.65 phone floor
local THUMB = 96
local TEXT_X = 116 -- left edge of the text column
local BUDDY_H = 68

-- thumbnails: the Collection Book's look (#319): flight pose, close framing, soft bright light
local THUMB_FOV = 34
local FILL_HEIGHT = 0.8
local FILL_WIDTH = 0.92
local FLIGHT_POSE = CFrame.Angles(math.rad(10), 0, 0) * CFrame.Angles(0, math.rad(-12), 0)
local VP_AMBIENT = Color3.fromRGB(228, 231, 240)
local VP_LIGHT = Color3.fromRGB(255, 248, 236)
local VP_LIGHT_DIR = Vector3.new(-0.6, -1.2, -1)

-- Mission Control palette (matches HUDController / LaunchConsoleController / HangarController)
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
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
	buddy = Color3.fromRGB(255, 120, 190), -- Luck pink, the companion accent
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local BAR_TWEEN = TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local FLASH_OUT = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

type BuyResult = {
	ok: boolean,
	level: number?,
	cost: number?,
	reason: string?,
}

type CreatureEntry = {
	uid: string,
	id: string,
	name: string,
	rarityId: string,
	rarityName: string,
	rarityRank: number,
	rarityColor: Color3,
	bodyColor: Color3,
	value: number,
	stage: number,
	size: string,
	modifiers: { string },
	inHabitat: boolean,
	companion: boolean, -- equipped as a companion (#229)
	boost: Creatures.Boost?,
}

type FilterPillWidget = {
	hitBtn: TextButton,
	pill: Frame,
	pillStroke: UIStroke,
	label: TextLabel,
	rarityId: string,
	count: number,
	accent: Color3,
}

type CreatureCardSlot = {
	root: Frame,
	cardStroke: UIStroke,
	strip: Frame,
	thumb: Frame,
	thumbStroke: UIStroke,
	vp: ViewportFrame,
	cam: Camera,
	model: Model?,
	modelKey: string?, -- creatureId:stage of `model`
	token: Frame, -- low quality tier: the creature's colour + initial instead of a viewport
	tokenLabel: TextLabel,
	nameLabel: TextLabel,
	rarityLabel: TextLabel, -- rich text: the rarity in its colour, then the tags
	boostLabel: TextLabel, -- "+6% income" in the boost family's colour (dimmed while not live)
	valueLabel: TextLabel,
	buddyBtn: TextButton, -- the (invisible) 68 px hit area
	buddyPill: TextLabel, -- what the player sees
	buddyStroke: UIStroke,
	entry: CreatureEntry?,
}

-- Panel state
local gui: ScreenGui? = nil
local guiTrove: any = nil
local guiScale: UIScale? = nil -- the ScreenGui's screen-fit scale
local cardScale: UIScale? = nil
local coinsLabel: TextLabel? = nil
local capCountLabel: TextLabel? = nil
local capNoteLabel: TextLabel? = nil
local capCardStroke: UIStroke? = nil
local capFill: Frame? = nil
local upgradeFrame: Frame? = nil
local upgradeStroke: UIStroke? = nil
local upgradeScale: UIScale? = nil
local upgradeLevelLabel: TextLabel? = nil
local upgradeStatLabel: TextLabel? = nil
local upgradeCostLabel: TextLabel? = nil
local upgradeButton: TextButton? = nil
local filterScroll: ScrollingFrame? = nil
local statusLabel: TextLabel? = nil
local hintLabel: TextLabel? = nil
local emptyLabel: TextLabel? = nil
local filterPool: { FilterPillWidget } = {}
local creatureGrid: VirtualGrid.Handle<CreatureEntry>? = nil
local cachedEntries: { CreatureEntry } = {}
local layoutPanel: (() -> ())? = nil -- set by buildGui
local filteredEntries: { CreatureEntry } = {}

-- Base chip state (separate ScreenGui)
local chipGui: ScreenGui? = nil
local chipTrove: any = nil
local chipFrame: Frame? = nil
local chipStroke: UIStroke? = nil
local chipDot: Frame? = nil
local chipText: TextLabel? = nil

-- Interaction state
local prompts: { ProximityPrompt } = {}
local isOpen = false
local isBuying = false
local selectedRarity = "All" -- "All" = no rarity filter
local selectedLoc = "All" -- All / Buddies / Aquarium / Storage
local LOCATIONS = { "All", "Buddies", "Aquarium", "Storage" }
local LOC_PREFIX = "loc:"
local invGui: ScreenGui? = nil
local statusGen = 0
local pendingBuddyUids: { [string]: boolean } = {}

----------------------------------------------------------------------------
-- Helpers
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

local function stroke(color: Color3, transp: number, thickness: number?): Instance
	return make("UIStroke", {
		Color = color,
		Transparency = transp,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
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

local function makeLabel(props: { [string]: any }, children: { Instance }?): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props, children)
end

local function bindUiScale(sg: ScreenGui, trove: any): UIScale
	return PanelLayout.bindScale(sg, trove)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function friendlyReason(reason: string?): string
	if reason == "coins" then
		return "Not enough coins"
	elseif reason == "max" then
		return "MAX"
	elseif reason == "busy" then
		return "Land first"
	elseif reason == "locked" then
		return "Station locked"
	end
	return "Unavailable"
end

local function storageCounts(data: any): (number, number)
	if not data then
		return 0, math.floor(Upgrades.base.storage.value(0))
	end
	local creatures = if typeof(data.creatures) == "table" then data.creatures else {}
	local count = EconomyRules.creatureCount(creatures)
	local cap = math.max(1, EconomyRules.storageCap(data))
	return count, cap
end

local function fillColor(count: number, cap: number): Color3
	if count >= cap then
		return C.danger
	elseif count / cap >= WARN_RATIO then
		return C.amber
	end
	return C.cyan
end

-- the status label's resting text: what a buddy is (#771); messages replace it for a few seconds
local DEFAULT_STATUS = "Buddies follow you and give their bonus (on the card). Tap + BUDDY."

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
				statusLabel.Text = DEFAULT_STATUS
				statusLabel.TextColor3 = C.cyan
			end
		end)
	end
end

local function flashUpgradeRow()
	local row = upgradeFrame
	local scale = upgradeScale
	if scale then
		scale.Scale = 0.96
		TweenService:Create(scale, POP, { Scale = 1 }):Play()
	end
	if row then
		row.BackgroundColor3 = Color3.fromRGB(28, 64, 92)
		TweenService:Create(row, FLASH_OUT, { BackgroundColor3 = C.inset }):Play()
	end
end

----------------------------------------------------------------------------
-- Base Storage Chip (own ScreenGui, visible at base when >= 80% full)
----------------------------------------------------------------------------
local function buildChipGui(): ScreenGui
	if chipTrove then
		chipTrove:Clean()
	end
	local trove = Trove.new()
	chipTrove = trove

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "StorageChipUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.HudChips,
		Enabled = false,
	})
	trove:Add(sg)
	bindUiScale(sg, trove)

	-- Positioned below HUDController's top-right Wallet (Wallet is at y=12, h=88 -> bottom 100)
	local chip: Frame = make("Frame", {
		Name = "StorageChip",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -16, 0, 108),
		Size = UDim2.fromOffset(204, 40),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = sg,
	}, {
		corner(8),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
	})
	local st: UIStroke = make("UIStroke", {
		Color = C.amber,
		Transparency = 0.25,
		Thickness = 1.6,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = chip,
	})
	local dot: Frame = make("Frame", {
		Name = "Dot",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 12, 0.5, 0),
		Size = UDim2.fromOffset(10, 10),
		BackgroundColor3 = C.amber,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = chip,
	}, {
		make("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	local txt = makeLabel({
		Name = "Label",
		Text = "Storage 0/50",
		Font = FONT_HEAVY,
		TextSize = 15,
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(30, 0),
		Size = UDim2.new(1, -38, 1, 0),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
		Parent = chip,
	})

	chipFrame = chip
	chipStroke = st
	chipDot = dot
	chipText = txt

	sg.Parent = pg
	return sg
end

local function buildInvButton(): ScreenGui
	local pg = player:WaitForChild("PlayerGui")
	local trove = Trove.new()
	local sg: ScreenGui = make("ScreenGui", {
		Name = "InventoryButtonUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.PanelLow,
		Enabled = false,
	})
	trove:Add(sg)
	bindUiScale(sg, trove)

	-- under the PLAYERS button (y = 176, h = 70 -> y = 258); 70x70 like BOOK and PLAYERS
	local btn: TextButton = make("TextButton", {
		Name = "InventoryButton",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(16, 258),
		Size = UDim2.fromOffset(70, 70),
		ZIndex = 2,
		Parent = sg,
	}, {
		corner(16),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
		stroke(C.cyan, 0.35, 1.8),
	})
	local btnScale: UIScale = make("UIScale", { Scale = 1, Parent = btn })

	-- backpack icon from frames (no image asset): wide top handle, rounded body,
	-- flap line across the top third, front pocket low on the body
	local holder: Frame = make("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.4),
		Size = UDim2.fromOffset(34, 32),
		ZIndex = 3,
		Parent = btn,
	})
	make("Frame", {
		Name = "Handle",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(7, 0),
		Size = UDim2.fromOffset(20, 12),
		ZIndex = 3,
		Parent = holder,
	}, { corner(6), stroke(C.fg, 0, 2.5) })
	make("Frame", {
		Name = "Body",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 7),
		Size = UDim2.fromOffset(34, 25),
		ZIndex = 4,
		Parent = holder,
	}, { corner(11) })
	make("Frame", {
		Name = "FlapLine",
		BackgroundColor3 = C.cyanDark,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(2, 16),
		Size = UDim2.fromOffset(30, 2),
		ZIndex = 5,
		Parent = holder,
	}, { corner(1) })
	make("Frame", {
		Name = "Pocket",
		BackgroundColor3 = C.cyanDark,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(8, 21),
		Size = UDim2.fromOffset(18, 8),
		ZIndex = 5,
		Parent = holder,
	}, { corner(3) })

	makeLabel({
		Name = "Label",
		Text = "INVENTORY",
		Font = FONT_HEAVY,
		TextSize = 10,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.new(1, -4, 0, 13),
		ZIndex = 4,
		Parent = btn,
	})

	trove:Connect(btn.MouseButton1Down, function()
		btnScale.Scale = 0.92
		TweenService:Create(btnScale, POP, { Scale = 1 }):Play()
	end)
	trove:Connect(btn.Activated, function()
		if isOpen then
			StorageController.close()
		else
			StorageController.open()
		end
	end)

	sg.Parent = pg
	return sg
end

local function refreshInvButton()
	local show = isAtBase() and DataController.get() ~= nil and not ModalState.isCovered()
	if not show then
		if invGui then
			invGui.Enabled = false
		end
		return
	end
	local existing = invGui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildInvButton()
	invGui = sg
	sg.Enabled = true
end

local function refreshChip()
	refreshInvButton()
	local data = DataController.get()
	local count, cap = storageCounts(data)
	local ratio = count / cap
	local show = isAtBase() and data ~= nil and ratio >= WARN_RATIO and not ModalState.isCovered()

	if not show then
		if chipGui then
			chipGui.Enabled = false
		end
		return
	end

	local existing = chipGui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildChipGui()
	chipGui = sg

	local col = fillColor(count, cap)
	if chipText then
		chipText.Text = string.format("Storage %d/%d", count, cap)
		chipText.TextColor3 = col
	end
	if chipStroke then
		chipStroke.Color = col
	end
	if chipDot then
		chipDot.BackgroundColor3 = col
	end
	if chipFrame then
		chipFrame.Visible = true
	end
	sg.Enabled = true
end

----------------------------------------------------------------------------
-- Creature list & browse grid
----------------------------------------------------------------------------
local function collectCreatures(data: any): { CreatureEntry }
	local out: { CreatureEntry } = {}
	if not data or typeof(data.creatures) ~= "table" then
		return out
	end

	local inHabitat: { [string]: boolean } = {}
	if typeof(data.habitat) == "table" and typeof(data.habitat.placed) == "table" then
		for _, uid in data.habitat.placed do
			if typeof(uid) == "string" then
				inHabitat[uid] = true
			end
		end
	end

	local buddies: { [string]: boolean } = {}
	for _, uid in CompanionController.equipped() do
		buddies[uid] = true
	end

	for uid, owned in data.creatures do
		if typeof(uid) == "string" and typeof(owned) == "table" and typeof(owned.id) == "string" then
			local def = Creatures.byId[owned.id]
			local rarId = if def then def.rarity else "Common"
			local rar = Rarities.byId[rarId]
			local mods: { string } = if typeof(owned.modifiers) == "table" then owned.modifiers else {}
			local sizeStr = if typeof(owned.size) == "string" then owned.size else "Normal"
			local stageNum = if typeof(owned.stage) == "number" then owned.stage else 1
			local value = Stats.creatureValue(owned.id, mods, sizeStr, stageNum)

			table.insert(out, {
				uid = uid,
				id = owned.id,
				name = if def then def.name else owned.id,
				rarityId = rarId,
				rarityName = if rar then rar.name else rarId,
				rarityRank = if rar then rar.rank else 0,
				rarityColor = if rar then rar.color else C.muted,
				bodyColor = if def then def.color else C.fg,
				value = value,
				stage = stageNum,
				size = sizeStr,
				modifiers = mods,
				inHabitat = inHabitat[uid] == true,
				companion = buddies[uid] == true,
				boost = if def then def.boost else nil,
			})
		end
	end

	-- Sort by rarity (highest rank first), then value (highest first), then name, then uid
	table.sort(out, function(a: CreatureEntry, b: CreatureEntry): boolean
		if a.rarityRank ~= b.rarityRank then
			return a.rarityRank > b.rarityRank
		end
		if a.value ~= b.value then
			return a.value > b.value
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.uid < b.uid
	end)

	return out
end

local refreshCreatures: () -> ()
local applyFilteredGrid: (resetScroll: boolean) -> ()

local function locationOf(entry: CreatureEntry): string
	return if entry.companion then "Buddies" elseif entry.inHabitat then "Aquarium" else "Storage"
end

local function applyFilterPillStyle(widget: FilterPillWidget)
	local key = widget.rarityId
	local isLoc = string.sub(key, 1, #LOC_PREFIX) == LOC_PREFIX
	local active = if isLoc then selectedLoc == string.sub(key, #LOC_PREFIX + 1) else selectedRarity == key
	local accent = widget.accent
	local count = widget.count

	if isLoc then
		-- location pills: filled style (no outline when idle), clearly unlike the outlined rarity pills
		widget.pill.BackgroundColor3 = if active then accent else C.track
		widget.pill.BackgroundTransparency = 0
		widget.pillStroke.Color = accent
		widget.pillStroke.Transparency = if active then 0.05 else 1
		widget.pillStroke.Thickness = 1.1
	else
		widget.pill.BackgroundColor3 = if active then accent else C.inset
		widget.pill.BackgroundTransparency = if active then 0.12 else 0
		widget.pillStroke.Color = accent
		widget.pillStroke.Transparency = if active then 0.05 else 0.55
		widget.pillStroke.Thickness = if active then 1.8 else 1.1
	end
	widget.label.Font = if active then FONT_HEAVY else FONT
	widget.label.TextColor3 = if active then C.cyanDark elseif count > 0 or isLoc then C.fg else C.muted
end

local function createFilterPill(parent: ScrollingFrame, idx: number): FilterPillWidget
	-- 68 logical px tall hit target (>= 44px physical at 0.65 UIScale) with centered sleek pill
	local hitBtn: TextButton = make("TextButton", {
		Name = "Filter_" .. tostring(idx),
		LayoutOrder = idx,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 68),
		ZIndex = 5,
		Parent = parent,
	})
	if idx == #LOCATIONS + 1 then
		-- first rarity pill: extra space and a thin vertical divider after the location group
		make("UIPadding", { PaddingLeft = UDim.new(0, 26), Parent = hitBtn })
		make("Frame", {
			Name = "GroupDivider",
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.new(0, -14, 0.5, 0),
			Size = UDim2.fromOffset(2, 30),
			BackgroundColor3 = C.muted,
			BackgroundTransparency = 0.4,
			BorderSizePixel = 0,
			ZIndex = 5,
			Parent = hitBtn,
		})
	end

	local pill: Frame = make("Frame", {
		Name = "Pill",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 38),
		BackgroundColor3 = C.inset,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = hitBtn,
	}, {
		corner(8),
		make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
	})
	local pillStroke: UIStroke = make("UIStroke", {
		Color = C.cyan,
		Transparency = 0.55,
		Thickness = 1.1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = pill,
	})

	local lbl = makeLabel({
		Name = "Text",
		Text = "",
		Font = FONT,
		TextSize = 14,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		ZIndex = 6,
		Parent = pill,
	})

	local widget: FilterPillWidget = {
		hitBtn = hitBtn,
		pill = pill,
		pillStroke = pillStroke,
		label = lbl,
		rarityId = "All",
		count = 0,
		accent = C.cyan,
	}

	if guiTrove then
		guiTrove:Connect(hitBtn.Activated, function()
			local key = widget.rarityId
			if string.sub(key, 1, #LOC_PREFIX) == LOC_PREFIX then
				selectedLoc = string.sub(key, #LOC_PREFIX + 1)
			elseif selectedRarity == key then
				selectedRarity = "All" -- tapping the active rarity clears it
			else
				selectedRarity = key
			end
			-- counts and the pill list depend on the location, so rebuild them
			refreshCreatures()
		end)
	end

	return widget
end

local function refreshFilters(entries: { CreatureEntry })
	local scroll = filterScroll
	if not scroll then
		return
	end

	local locCounts: { [string]: number } = { All = #entries, Buddies = 0, Aquarium = 0, Storage = 0 }
	for _, e in entries do
		local loc = locationOf(e)
		locCounts[loc] += 1
	end

	-- rarity counts follow the chosen location, so the two filters work together
	local countsByRarity: { [string]: number } = {}
	for _, e in entries do
		if selectedLoc == "All" or locationOf(e) == selectedLoc then
			countsByRarity[e.rarityId] = (countsByRarity[e.rarityId] or 0) + 1
		end
	end

	-- the four location pills, then standard Chapter 1 rarities + any higher owned rarities
	local order: { string } = {}
	for _, loc in LOCATIONS do
		table.insert(order, LOC_PREFIX .. loc)
	end
	-- rarity group starts with a counted "All" pill (selected when no rarity filter is on)
	table.insert(order, "All")
	local seen: { [string]: boolean } = { All = true }
	for _, r in Rarities.list do
		if (r.chapter == 1 and not r.rift and r.rank <= 5) or (countsByRarity[r.id] or 0) > 0 then
			if not seen[r.id] then
				seen[r.id] = true
				table.insert(order, r.id)
			end
		end
	end

	if not seen[selectedRarity] then
		selectedRarity = "All"
	end

	for idx, key in order do
		local widget = filterPool[idx]
		if not widget then
			widget = createFilterPill(scroll, idx)
			filterPool[idx] = widget
		end

		local isLoc = string.sub(key, 1, #LOC_PREFIX) == LOC_PREFIX
		local rar = if not isLoc then Rarities.byId[key] else nil
		local count: number
		local text: string
		local accent = if rar then rar.color else C.cyan
		if isLoc then
			local loc = string.sub(key, #LOC_PREFIX + 1)
			count = locCounts[loc]
			text = string.format("%s %d", loc, count)
		elseif key == "All" then
			count = 0
			for _, n in countsByRarity do
				count += n
			end
			text = string.format("All (%d)", count)
		else
			count = countsByRarity[key] or 0
			text = string.format("%s (%d)", if rar then rar.name else key, count)
		end

		widget.rarityId = key
		widget.count = count
		widget.accent = accent
		widget.hitBtn.Name = "Filter_" .. key
		widget.hitBtn.LayoutOrder = idx
		widget.hitBtn.Visible = true
		widget.label.Text = text
		applyFilterPillStyle(widget)
	end

	for i = #order + 1, #filterPool do
		filterPool[i].hitBtn.Visible = false
	end
end

local function formatTags(entry: CreatureEntry): string
	local parts: { string } = {}
	for _, modId in entry.modifiers do
		local m = Modifiers.byId[modId]
		table.insert(parts, if m then m.name else modId)
	end
	if entry.size ~= "" and entry.size ~= "Normal" then
		table.insert(parts, entry.size)
	end
	if entry.stage > 1 then
		table.insert(parts, "Stage " .. tostring(entry.stage))
	end
	if entry.inHabitat then
		table.insert(parts, "Habitat")
	end
	-- no "Buddy" tag: the BUDDY pill under the text already says it, and the line must not run out
	return table.concat(parts, " · ")
end

local function createCreatureSlot(parent: Frame): CreatureCardSlot
	local card: Frame = make("Frame", {
		Name = "CreatureSlot",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
		Parent = parent,
	}, {
		corner(10),
	})
	local cardStroke: UIStroke = make("UIStroke", {
		Color = C.muted,
		Transparency = 0.35,
		Thickness = 1.3,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = card,
	})

	-- Left rarity accent strip
	local strip: Frame = make("Frame", {
		Name = "Strip",
		BackgroundColor3 = C.muted,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(0, 4, 1, -12),
		ZIndex = 6,
		Parent = card,
	}, { corner(2) })

	-- The creature: a ViewportFrame in a dark rounded frame with a rarity-coloured edge
	local thumb: Frame = make("Frame", {
		Name = "Thumb",
		BackgroundColor3 = C.panelBot,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Size = UDim2.fromOffset(THUMB, THUMB),
		ClipsDescendants = true,
		ZIndex = 6,
		Parent = card,
	}, {
		corner(10),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.inset, C.panelBot),
		}),
	})
	local thumbStroke: UIStroke = make("UIStroke", {
		Color = C.muted,
		Transparency = 0.35,
		Thickness = 1.2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = thumb,
	})
	local vp: ViewportFrame = make("ViewportFrame", {
		Name = "Creature",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Ambient = VP_AMBIENT,
		LightColor = VP_LIGHT,
		LightDirection = VP_LIGHT_DIR,
		ZIndex = 7,
		Parent = thumb,
	})
	local cam: Camera = make("Camera", { FieldOfView = THUMB_FOV, Parent = vp })
	vp.CurrentCamera = cam
	-- low quality tier: a plain token (no 3D render at all)
	local token: Frame = make("Frame", {
		Name = "Token",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.62, 0.62),
		BackgroundColor3 = C.fg,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 7,
		Parent = thumb,
	}, {
		make("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
	local tokenLabel = makeLabel({
		Name = "Initial",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 28,
		TextColor3 = C.cyanDark,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 8,
		Parent = token,
	})

	-- Creature name
	local nameLbl = makeLabel({
		Name = "Name",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 17,
		TextColor3 = C.fg,
		TextScaled = true, -- shrinks instead of an ellipsis
		Position = UDim2.fromOffset(TEXT_X, 6),
		Size = UDim2.new(1, -(TEXT_X + 8), 0, 24),
		ZIndex = 6,
		Parent = card,
	}, { make("UITextSizeConstraint", { MaxTextSize = 17, MinTextSize = 12 }) })

	-- Rarity (in its colour) + modifiers / size / stage / habitat / buddy tags, one line
	local rarityLbl = makeLabel({
		Name = "Rarity",
		Text = "",
		Font = FONT,
		TextSize = 16,
		TextColor3 = C.muted,
		RichText = true,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(TEXT_X, 31),
		Size = UDim2.new(1, -(TEXT_X + 8), 0, 36),
		ZIndex = 6,
		Parent = card,
	})

	-- Boost line: what the creature does, in its family's colour and icon
	local boostLbl = makeLabel({
		Name = "Boost",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.muted,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(TEXT_X, 68),
		Size = UDim2.new(1, -(TEXT_X + 8), 0, 36),
		ZIndex = 6,
		Parent = card,
	})

	-- Value
	local valueLbl = makeLabel({
		Name = "Value",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 14,
		TextColor3 = C.amber,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(TEXT_X, 106),
		Size = UDim2.new(1, -(TEXT_X + 8), 0, 15),
		ZIndex = 6,
		Parent = card,
	})

	-- Companion button (#229): equip / unequip this creature as your buddy. The hit area is the whole
	-- BUDDY row under the text (68 logical px = 44 px at the 0.65 phone scale); the pill fills it.
	local buddyBtn: TextButton = make("TextButton", {
		Name = "Buddy",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, TEXT_X - 4, 1, 0),
		Size = UDim2.new(1, -(TEXT_X - 4), 0, BUDDY_H),
		BackgroundTransparency = 1,
		AutoButtonColor = false,
		Text = "",
		ZIndex = 7,
		Parent = card,
	})
	local buddyPill: TextLabel = make("TextLabel", {
		Name = "Pill",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -8),
		Size = UDim2.new(1, -8, 0, 32),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		TextSize = 14,
		TextColor3 = C.fg,
		Text = "+ BUDDY",
		ZIndex = 8,
		Parent = buddyBtn,
	}, {
		corner(8),
	})
	local buddyStroke: UIStroke = make("UIStroke", {
		Color = C.buddy,
		Transparency = 0.45,
		Thickness = 1.2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = buddyPill,
	})

	local slot: CreatureCardSlot = {
		root = card,
		cardStroke = cardStroke,
		strip = strip,
		thumb = thumb,
		thumbStroke = thumbStroke,
		vp = vp,
		cam = cam,
		model = nil,
		modelKey = nil,
		token = token,
		tokenLabel = tokenLabel,
		nameLabel = nameLbl,
		rarityLabel = rarityLbl,
		boostLabel = boostLbl,
		valueLabel = valueLbl,
		buddyBtn = buddyBtn,
		buddyPill = buddyPill,
		buddyStroke = buddyStroke,
		entry = nil,
	}

	if guiTrove then
		-- press feedback (the hit area itself is invisible)
		guiTrove:Connect(buddyBtn.MouseButton1Down, function()
			buddyPill.BackgroundTransparency = 0.3
		end)
		local function release()
			buddyPill.BackgroundTransparency = 0
		end
		guiTrove:Connect(buddyBtn.MouseButton1Up, release)
		guiTrove:Connect(buddyBtn.MouseLeave, release)
		guiTrove:Connect(buddyBtn.Activated, function()
			local e = slot.entry
			if not e or pendingBuddyUids[e.uid] then
				return
			end
			local uid = e.uid
			local wasOn = e.companion
			local bonus = CompanionController.bonusText(uid)
			pendingBuddyUids[uid] = true
			if creatureGrid then
				pcall(creatureGrid.refreshVisible, creatureGrid)
			end
			local callOk, ok, msg = pcall(CompanionController.toggle, uid)
			pendingBuddyUids[uid] = nil
			if callOk and ok then
				local msgText = tostring(msg)
				local text = if bonus ~= "" and not wasOn then (msgText .. " " .. bonus) else msgText
				setStatus(text, C.buddy, 3)
			else
				setStatus(if callOk then tostring(msg) else "Could not update buddy", C.danger, 3)
			end
			refreshCreatures()
		end)
	end

	return slot
end

-- The creature on a card. A pooled slot keeps its model while the creature and stage stay the same,
-- so scrolling only builds models for cards that come into view with a different creature.
local function showToken(slot: CreatureCardSlot, entry: CreatureEntry)
	slot.vp.Visible = false
	slot.token.Visible = true
	local col = entry.bodyColor
	slot.token.BackgroundColor3 = col
	-- dark letter on a light creature colour, light on a dark one
	local luma = 0.299 * col.R + 0.587 * col.G + 0.114 * col.B
	slot.tokenLabel.TextColor3 = if luma > 0.55 then C.cyanDark else C.fg
	slot.tokenLabel.Text = string.upper(string.sub(entry.name, 1, 1))
end

local function showThumb(slot: CreatureCardSlot, entry: CreatureEntry)
	slot.thumbStroke.Color = entry.rarityColor
	if Quality.isLow() then
		-- the cheap look: no 3D render (a parked model stays in the slot for a later tier change)
		showToken(slot, entry)
		return
	end
	local stage = CreatureLook.clampStage(entry.stage)
	local key = entry.id .. ":" .. tostring(stage)
	if slot.modelKey == key and slot.model then
		slot.vp.Visible = true
		slot.token.Visible = false
		return
	end
	local old = slot.model
	if old then
		old:Destroy()
		slot.model = nil
	end
	slot.modelKey = key
	local creature = Creatures.byId[entry.id]
	local m = if creature then VirtualGrid.clonePreviewModel(creature, stage) else nil
	if not m then
		-- unknown creature or no model assets: the token, never an empty dark square
		slot.modelKey = nil
		showToken(slot, entry)
		return
	end
	slot.vp.Visible = true
	slot.token.Visible = false
	-- the flight angle; then frame what the camera (looking down -Z) actually sees (as the book does)
	m:PivotTo(FLIGHT_POSE)
	local box, size = m:GetBoundingBox()
	local minV, maxV = box.Position, box.Position
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local c = box:PointToWorldSpace(Vector3.new(sx, sy, sz) * size / 2)
				minV = minV:Min(c)
				maxV = maxV:Max(c)
			end
		end
	end
	local seen = maxV - minV
	local tanHalf = math.tan(math.rad(THUMB_FOV / 2))
	local halfY = math.max(seen.Y / 2, 0.25)
	local halfX = math.max(seen.X / 2, 0.25)
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfX / (FILL_WIDTH * tanHalf)) + seen.Z / 2
	m:PivotTo(CFrame.new(-((minV + maxV) / 2)) * FLIGHT_POSE)
	slot.cam.CFrame = CFrame.lookAt(Vector3.new(0, 0, dist), Vector3.zero)
	m.Parent = slot.vp
	slot.model = m
end

local function bindCreatureSlot(slot: CreatureCardSlot, entry: CreatureEntry, _index: number)
	slot.entry = entry
	slot.cardStroke.Color = entry.rarityColor
	slot.strip.BackgroundColor3 = entry.rarityColor
	showThumb(slot, entry)
	slot.nameLabel.Text = entry.name
	local tags = formatTags(entry)
	local rarity = string.format('<font color="#%s">%s</font>', entry.rarityColor:ToHex(), entry.rarityName)
	slot.rarityLabel.Text = if tags ~= "" then rarity .. " · " .. tags else rarity
	slot.valueLabel.Text = NumberFormat.coins(entry.value)
	local boostText, boostFamily, boostLive = CollectionRules.boostLine(entry.boost)
	local familyColors: { [string]: Color3 } = Boosts.familyColors :: any
	slot.boostLabel.Text = if boostText ~= "" then CollectionRules.familyIcon(boostFamily) .. " " .. boostText else ""
	slot.boostLabel.TextColor3 = familyColors[boostFamily] or C.muted
	slot.boostLabel.TextTransparency = if boostLive then 0 else 0.5

	local on = entry.companion
	local isPending = pendingBuddyUids[entry.uid] == true
	slot.buddyPill.BackgroundColor3 = if on then C.buddy else C.track
	slot.buddyPill.TextColor3 = if on then C.cyanDark else C.fg
	slot.buddyPill.Text = if isPending then "..." elseif on then "★ BUDDY" else "+ BUDDY"
	slot.buddyStroke.Transparency = if on then 0.2 else 0.45
end

local function unbindCreatureSlot(slot: CreatureCardSlot)
	slot.entry = nil
end

applyFilteredGrid = function(resetScroll: boolean)
	table.clear(filteredEntries)
	for _, entry in cachedEntries do
		if
			(selectedLoc == "All" or locationOf(entry) == selectedLoc)
			and (selectedRarity == "All" or entry.rarityId == selectedRarity)
		then
			table.insert(filteredEntries, entry)
		end
	end

	local shown = #filteredEntries
	if creatureGrid then
		creatureGrid:setItems(filteredEntries, resetScroll)
	end

	if emptyLabel then
		if #cachedEntries == 0 then
			emptyLabel.Text = "Vault is empty. Catch creatures in flight to store them here!"
			emptyLabel.Visible = true
		elseif shown == 0 then
			local rar = Rarities.byId[selectedRarity]
			local what = if rar then rar.name .. " creatures" else "creatures"
			local where = if selectedLoc == "All" then "here" else "in " .. selectedLoc
			emptyLabel.Text = string.format("No %s %s.", what, where)
			emptyLabel.Visible = true
		else
			emptyLabel.Visible = false
		end
	end

	if hintLabel then
		hintLabel.Text = string.format("Showing %d of %d · Sell at the Market", shown, #cachedEntries)
	end
end

----------------------------------------------------------------------------
-- Refresh UI from DataController
----------------------------------------------------------------------------
local function refreshCapacity()
	if not gui then
		return
	end
	local data = DataController.get()
	local count, cap = storageCounts(data)
	local ratio = math.clamp(count / cap, 0, 1)
	local pct = math.floor(ratio * 100 + 0.5)
	local col = fillColor(count, cap)

	if capCountLabel then
		capCountLabel.Text = string.format("%d / %d (%d%%)", count, cap, pct)
		capCountLabel.TextColor3 = col
	end
	if capCardStroke then
		capCardStroke.Color = col
	end
	if capFill then
		capFill.BackgroundColor3 = col
		TweenService:Create(capFill, BAR_TWEEN, { Size = UDim2.fromScale(ratio, 1) }):Play()
	end
	if capNoteLabel then
		if count >= cap then
			if Base.overflow == "autoSell" then
				capNoteLabel.Text = "Full: extra catches are sold automatically at full price"
			else
				capNoteLabel.Text = "Storage is full. Upgrade capacity or sell at the Market."
			end
			capNoteLabel.TextColor3 = C.danger
		elseif ratio >= WARN_RATIO then
			capNoteLabel.Text = "Almost full! Upgrade capacity or sell extras at the Market."
			capNoteLabel.TextColor3 = C.amber
		else
			capNoteLabel.Text = "Stored creatures earn coins automatically · Sell at the Market"
			capNoteLabel.TextColor3 = C.muted
		end
	end
end

local function refreshCoinsAndUpgrade()
	if not gui then
		return
	end
	local data = DataController.get()
	local coins = if data and typeof(data.coins) == "number" then data.coins else 0
	if coinsLabel then
		coinsLabel.Text = NumberFormat.coins(coins)
	end

	-- Upgrade row (Config/Upgrades.base.storage)
	local u = Upgrades.base.storage
	local forSale = Base.forSale.base and Base.forSale.base.storage == true
	local q: EconomyRules.Quote = if data
		then EconomyRules.quote(data, "base", "storage")
		else { ok = false, reason = "no_data", level = 0, maxLevel = u.maxLevel, cost = u.baseCost }
	local curCap = math.floor(u.value(q.level))
	local isMax = q.level >= q.maxLevel

	if upgradeLevelLabel then
		upgradeLevelLabel.Text = string.format("Lv %d / %d", q.level, q.maxLevel)
	end
	if upgradeStatLabel then
		if isMax then
			upgradeStatLabel.Text = string.format("%d slots (MAX)", curCap)
			upgradeStatLabel.TextColor3 = C.success
		else
			local nextCap = math.floor(u.value(q.level + 1))
			upgradeStatLabel.Text = string.format("%d -> %d slots", curCap, nextCap)
			upgradeStatLabel.TextColor3 = C.fg
		end
	end

	local btn = upgradeButton
	local costLbl = upgradeCostLabel
	local rowStroke = upgradeStroke
	if isMax then
		if costLbl then
			costLbl.Text = "MAX"
			costLbl.TextColor3 = C.success
		end
		if btn then
			btn.Text = "MAX"
			btn.BackgroundColor3 = C.disabled
			btn.TextColor3 = C.muted
			btn.AutoButtonColor = false
		end
		if rowStroke then
			rowStroke.Color = C.success
		end
	elseif not forSale then
		if costLbl then
			costLbl.Text = "--"
			costLbl.TextColor3 = C.muted
		end
		if btn then
			btn.Text = "UNAVAILABLE"
			btn.BackgroundColor3 = C.disabled
			btn.TextColor3 = C.muted
			btn.AutoButtonColor = false
		end
		if rowStroke then
			rowStroke.Color = C.disabled
		end
	else
		if costLbl then
			costLbl.Text = NumberFormat.coins(q.cost)
			costLbl.TextColor3 = if q.ok then C.amber else C.muted
		end
		if btn then
			if isBuying then
				btn.Text = "..."
				btn.BackgroundColor3 = C.disabled
				btn.TextColor3 = C.muted
				btn.AutoButtonColor = false
			elseif q.ok then
				btn.Text = "UPGRADE"
				btn.BackgroundColor3 = C.cyan
				btn.TextColor3 = C.cyanDark
				btn.AutoButtonColor = true
			else
				btn.Text = friendlyReason(q.reason)
				btn.BackgroundColor3 = C.disabled
				btn.TextColor3 = C.muted
				btn.AutoButtonColor = false
			end
		end
		if rowStroke then
			rowStroke.Color = if q.ok then C.cyan else C.disabled
		end
	end
end

refreshCreatures = function()
	if not gui then
		return
	end
	local data = DataController.get()
	cachedEntries = collectCreatures(data)
	refreshFilters(cachedEntries)
	applyFilteredGrid(false)
end

local function refresh()
	refreshChip()
	if not gui then
		return
	end
	refreshCapacity()
	refreshCoinsAndUpgrade()
	refreshCreatures()
end

----------------------------------------------------------------------------
-- Upgrade purchase (server-authoritative)
----------------------------------------------------------------------------
local function onUpgradeClicked()
	if isBuying or not isOpen then
		return
	end
	if not (Base.forSale.base and Base.forSale.base.storage) then
		setStatus("Unavailable", C.amber, 3)
		return
	end

	local data = DataController.get()
	if not data then
		return
	end
	local q = EconomyRules.quote(data, "base", "storage")
	if not q.ok then
		setStatus(friendlyReason(q.reason), if q.reason == "coins" then C.danger else C.amber, 2.5)
		return
	end

	isBuying = true
	refreshCoinsAndUpgrade()

	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke("BuyUpgrade", "base", "storage")
		end)
		isBuying = false
		if ok and typeof(res) == "table" then
			local r = res :: BuyResult
			if r.ok then
				local newLevel = if typeof(r.level) == "number" then r.level else q.level + 1
				local newCap = math.floor(Upgrades.base.storage.value(newLevel))
				flashUpgradeRow()
				setStatus(string.format("Storage upgraded to Lv %d (%d slots)!", newLevel, newCap), C.success, 3)
				BaseEvents.UpgradeBought:Fire("base", "storage", newLevel)
			else
				local msg = friendlyReason(r.reason)
				setStatus(msg, if r.reason == "coins" or r.reason == "busy" then C.danger else C.amber, 3)
			end
		else
			setStatus("Upgrade failed. Try again.", C.danger, 3)
		end
		refreshChip()
		refreshCapacity()
		refreshCoinsAndUpgrade()
	end)
end

----------------------------------------------------------------------------
-- Open / Close & Panel Construction
----------------------------------------------------------------------------
local function close()
	if gui then
		gui.Enabled = false
	end
	if not isOpen then
		return
	end
	isOpen = false
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	table.clear(filterPool)
	creatureGrid = nil

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "StorageUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)
	gui = sg
	guiScale = bindUiScale(sg, trove)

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

	local sizeLimit: UISizeConstraint =
		make("UISizeConstraint", { Name = "SizeLimit", MinSize = PANEL_MIN, MaxSize = PANEL_MAX })
	-- Main Mission Control panel: 92 % of the screen up to 1000x640 logical px (a 750x381 phone at
	-- the 0.65 scale gets 1000x539 logical, i.e. 650x350 px)
	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.92, 0.92),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 2,
		Parent = sg,
	}, {
		sizeLimit :: Instance,
		corner(12),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.35, 1.8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 14),
			PaddingBottom = UDim.new(0, 14),
			PaddingLeft = UDim.new(0, 18),
			PaddingRight = UDim.new(0, 18),
		}),
	})
	addTopSheen(panel, C.cyan, 3)
	addCornerTicks(panel, C.cyan, 3)
	cardScale = make("UIScale", { Scale = 1, Parent = panel })

	-- Header (height 68 so Close button is 68x68 >= 44px at 0.65 UIScale)
	local header: Frame = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 68),
		ZIndex = 3,
		Parent = panel,
	})
	makeLabel({
		Name = "Subtitle",
		Text = "STATION // CREATURE STORAGE",
		Font = FONT,
		TextSize = 12,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(0.52, 0, 0, 16),
		ZIndex = 4,
		Parent = header,
	})
	makeLabel({
		Name = "Title",
		Text = string.upper(if STATION then STATION.name else "STORAGE VAULT"),
		Font = FONT_HEAVY,
		TextSize = 26,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(0.52, 0, 0, 32),
		ZIndex = 4,
		Parent = header,
	})

	-- Credits pill
	local coinsPill: Frame = make("Frame", {
		Name = "CoinsPill",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -80, 0.5, 0),
		Size = UDim2.fromOffset(176, 40),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = header,
	}, {
		corner(8),
		stroke(C.amber, 0.5, 1.2),
		make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
	})
	coinsLabel = makeLabel({
		Name = "Coins",
		Text = "0 coins",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = coinsPill,
	})

	-- Close button: 68x68 logical px -> 44.2x44.2 physical px at 0.65 UIScale
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(68, 68),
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

	-- Capacity Bar Card (placed by layoutPanel)
	local capCard: Frame = make("Frame", {
		Name = "CapacityCard",
		Position = UDim2.fromOffset(0, 72),
		Size = UDim2.new(1, 0, 0, 68),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
		}),
	})
	capCardStroke = make("UIStroke", {
		Color = C.cyan,
		Transparency = 0.35,
		Thickness = 1.4,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = capCard,
	})
	makeLabel({
		Name = "CapTitle",
		Text = "STORAGE CAPACITY",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(0.5, 0, 0, 18),
		ZIndex = 4,
		Parent = capCard,
	})
	capCountLabel = makeLabel({
		Name = "CapCount",
		Text = "0 / 50 (0%)",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Right,
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.new(0.5, 0, 0, 18),
		ZIndex = 4,
		Parent = capCard,
	})
	local barTrack: Frame = make("Frame", {
		Name = "Track",
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, 0, 0, 12),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 4,
		Parent = capCard,
	}, { corner(6) })
	capFill = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = barTrack,
	}, { corner(6) })
	capNoteLabel = makeLabel({
		Name = "Note",
		Text = "",
		Font = FONT_BODY,
		TextSize = 12,
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(0, 38),
		Size = UDim2.new(1, 0, 0, 16),
		ZIndex = 4,
		Parent = capCard,
	})

	-- Upgrade Row (placed by layoutPanel; height 74, button is 168x68 >= 44px at 0.65 UIScale)
	local upgRow: Frame = make("Frame", {
		Name = "UpgradeRow",
		Position = UDim2.fromOffset(0, 146),
		Size = UDim2.new(1, 0, 0, 74),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 3),
			PaddingBottom = UDim.new(0, 3),
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 6),
		}),
	})
	upgradeFrame = upgRow
	upgradeStroke = make("UIStroke", {
		Color = C.cyan,
		Transparency = 0.3,
		Thickness = 1.3,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = upgRow,
	})
	upgradeScale = make("UIScale", { Scale = 1, Parent = upgRow })

	makeLabel({
		Name = "Name",
		Text = "Expand Vault",
		Font = FONT_HEAVY,
		TextSize = 17,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 4),
		Size = UDim2.new(0.45, 0, 0, 22),
		ZIndex = 4,
		Parent = upgRow,
	})
	upgradeLevelLabel = makeLabel({
		Name = "Level",
		Text = "Lv 0 / 30",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(0.45, 0, 0, 18),
		ZIndex = 4,
		Parent = upgRow,
	})
	upgradeStatLabel = makeLabel({
		Name = "Stat",
		Text = "50 -> 65 slots",
		Font = FONT_BODY,
		TextSize = 14,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 45),
		Size = UDim2.new(0.48, 0, 0, 18),
		ZIndex = 4,
		Parent = upgRow,
	})
	upgradeCostLabel = makeLabel({
		Name = "Cost",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -180, 0.5, 0),
		Size = UDim2.fromOffset(156, 30),
		ZIndex = 4,
		Parent = upgRow,
	})
	local buyBtn: TextButton = make("TextButton", {
		Name = "UpgradeButton",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(168, 68),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "UPGRADE",
		TextColor3 = C.cyanDark,
		TextSize = 16,
		TextWrapped = true,
		ZIndex = 4,
		Parent = upgRow,
	}, {
		corner(10),
		make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
	})
	upgradeButton = buyBtn
	trove:Connect(buyBtn.Activated, onUpgradeClicked)

	-- Rarity Filter Bar (placed by layoutPanel; height 68 so filter pills have 68px touch targets)
	local fScroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "FilterBar",
		Position = UDim2.fromOffset(0, 222),
		Size = UDim2.new(1, 0, 0, 68),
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

	-- Status & Hint Row (placed by layoutPanel; height 20)
	local metaRow: Frame = make("Frame", {
		Name = "MetaRow",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 290),
		Size = UDim2.new(1, 0, 0, 20),
		ZIndex = 4,
		Parent = panel,
	})
	statusLabel = makeLabel({
		Name = "Status",
		Text = DEFAULT_STATUS,
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.cyan,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.fromScale(0.55, 1),
		ZIndex = 4,
		Parent = metaRow,
	})
	hintLabel = makeLabel({
		Name = "Hint",
		Text = "Sell at the Market",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromScale(0.55, 0),
		Size = UDim2.fromScale(0.45, 1),
		ZIndex = 4,
		Parent = metaRow,
	})

	-- Read-only Creature Browse Grid (placed by layoutPanel: from below the meta row to the bottom)
	local gridWrap: Frame = make("Frame", {
		Name = "GridContainer",
		Position = UDim2.fromOffset(0, 314),
		Size = UDim2.new(1, 0, 1, -314),
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.disabled, 0.35, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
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
	creatureGrid = VirtualGrid.new({
		scroll = gScroll,
		trove = trove,
		rowHeight = CARD_H,
		rowGap = ROW_GAP,
		colGap = ROW_GAP,
		minCellWidth = 224, -- 4 columns at the 1000 px max (936 + slack), 102 px of text column
		minCols = 2,
		maxCols = 4,
		defaultCols = 3,
		scrollBarPad = 10,
		slackRows = 1,
		createSlot = createCreatureSlot,
		getRoot = function(slot: CreatureCardSlot): GuiObject
			return slot.root
		end,
		bindSlot = bindCreatureSlot,
		unbindSlot = unbindCreatureSlot,
	})

	emptyLabel = makeLabel({
		Name = "EmptyState",
		Text = "",
		Font = FONT_BODY,
		TextSize = 15,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(0.85, 0, 0, 48),
		Visible = false,
		ZIndex = 5,
		Parent = gridWrap,
	})

	-- Section layout for the screen (#363), from the ScreenGui's size (not the panel's, which this
	-- sets). Narrow: everything stacked (the old layout). Wide: capacity and upgrade side by side,
	-- so the grid gets one card row more. The panel's height is then trimmed to whole card rows, so
	-- no row sits cut off at the bottom while the grid is at rest.
	local function doLayout()
		local scale = if guiScale then guiScale.Scale else 1
		local screen = sg.AbsoluteSize
		if screen.X <= 0 or screen.Y <= 0 or scale <= 0 then
			return
		end
		local panelW = math.clamp(screen.X / scale * 0.92, PANEL_MIN.X, PANEL_MAX.X)
		local panelH = math.clamp(screen.Y / scale * 0.92, PANEL_MIN.Y, PANEL_MAX.Y)
		local innerW = panelW - PANEL_PAD_X
		-- stacked, the grid viewport would be shorter than one card (the BUDDY row cut off on a
		-- phone): put capacity and upgrade side by side instead, which frees 72 px
		local stackedGridH = panelH - PANEL_PAD_Y - STACKED_TOP - GRID_PAD
		local wide = innerW >= WIDE_PANEL or (innerW >= COMPACT_PANEL and stackedGridH < CARD_H)
		local y: number
		if wide then
			capCard.Position = UDim2.fromOffset(0, 72)
			capCard.Size = UDim2.new(0.5, -5, 0, 74)
			upgRow.Position = UDim2.new(0.5, 5, 0, 72)
			upgRow.Size = UDim2.new(0.5, -5, 0, 74)
			y = 72 + 74 + 4
		else
			capCard.Position = UDim2.fromOffset(0, 72)
			capCard.Size = UDim2.new(1, 0, 0, 68)
			upgRow.Position = UDim2.fromOffset(0, 146)
			upgRow.Size = UDim2.new(1, 0, 0, 74)
			y = 146 + 74 + 2
		end
		fScroll.Position = UDim2.fromOffset(0, y)
		y += 68
		metaRow.Position = UDim2.fromOffset(0, y)
		y += 24
		gridWrap.Position = UDim2.fromOffset(0, y)
		gridWrap.Size = UDim2.new(1, 0, 1, -y)
		-- still no whole card row at 92 % height (a phone: 375 px minus the 58 px top bar): let the
		-- panel use the full height but a small margin, so the BUDDY row is never cut off at rest
		local oneRowH = PANEL_PAD_Y + y + GRID_PAD + CARD_H
		if panelH < oneRowH then
			panel.Size = UDim2.new(0.92, 0, 1, -PANEL_EDGE)
			panelH = math.min(screen.Y / scale - PANEL_EDGE, PANEL_MAX.Y)
		else
			panel.Size = UDim2.fromScale(0.92, 0.92)
		end
		-- whole rows: panel padding + sections (y) + grid padding + rows of CARD_H with gaps between
		local stride = CARD_H + ROW_GAP
		local rows = math.max(1, math.floor((panelH - PANEL_PAD_Y - y - GRID_PAD + ROW_GAP) / stride))
		local fitH = math.max(PANEL_MIN.Y, PANEL_PAD_Y + y + GRID_PAD + rows * stride - ROW_GAP)
		sizeLimit.MaxSize = Vector2.new(PANEL_MAX.X, math.min(PANEL_MAX.Y, fitH))
	end
	layoutPanel = doLayout
	trove:Connect(sg:GetPropertyChangedSignal("AbsoluteSize"), doLayout)
	if guiScale then
		trove:Connect(guiScale:GetPropertyChangedSignal("Scale"), doLayout)
	end

	-- a tier change swaps viewports and tokens on the cards in view
	trove:Connect(Quality.Changed, function()
		if creatureGrid then
			creatureGrid:refreshVisible()
		end
	end)

	sg.Parent = pg
	doLayout() -- now that the ScreenGui has a size
	return sg
end

function StorageController.open()
	if not isAtBase() then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		local lay = layoutPanel
		if lay then
			lay()
		end
		refresh()
		if cardScale then
			cardScale.Scale = 0.92
			TweenService:Create(cardScale, POP, { Scale = 1 }):Play()
		end
		BaseEvents.StationOpened:Fire(STATION_ID)
	else
		sg.Enabled = true
		refresh()
	end
end

function StorageController.close()
	close()
end

function StorageController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- Station discovery & ProximityPrompt
----------------------------------------------------------------------------
-- the player's own plot (PlotLocator); other plots' Storage stations never open this UI
local function stationContainer(): Instance?
	return PlotLocator.root()
end

local function isStoragePromptPart(inst: Instance): boolean
	if not (inst:IsA("BasePart") and inst.Name == "Prompt") then
		return false
	end
	local model = inst.Parent
	if not (model and model:IsA("Model") and model.Name == STATION_ID) then
		return false
	end
	local container = stationContainer()
	return container ~= nil and inst:IsDescendantOf(container)
end

local function hookPrompt(part: BasePart)
	local existing = part:FindFirstChild("StoragePrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "StoragePrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Open Vault"
	prompt.ObjectText = if STATION then STATION.name else "Storage Vault"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = isAtBase()
	prompt.Parent = part
	prompt.Triggered:Connect(StorageController.open)
	table.insert(prompts, prompt)
end

local function scanPrompts()
	local container = stationContainer()
	if not container then
		return
	end
	for _, d in container:GetDescendants() do
		if isStoragePromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end
end

function StorageController.start()
	scanPrompts()
	refreshChip()
	ModalState.Changed:Connect(refreshChip) -- hidden under any open window (phone test K2)

	workspace.DescendantAdded:Connect(function(d: Instance)
		if isStoragePromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end)

	PlotLocator.Changed:Connect(scanPrompts)

	-- Keep prompts enabled only at the base (and on the player's own plot); sync chip & close on launch
	task.spawn(function()
		while true do
			task.wait(0.25)
			local atBase = isAtBase()
			local container = stationContainer()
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
			refreshChip()
		end
	end)

	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
	DataController.Loaded:Connect(function()
		refreshChip()
		if isOpen then
			refresh()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "coins" then
			if isOpen then
				refreshCoinsAndUpgrade()
			end
		elseif key == "upgrades" or key == "base" then
			refreshChip()
			if isOpen then
				refreshCapacity()
				refreshCoinsAndUpgrade()
			end
		elseif key == "creatures" or key == "habitat" or key == "companions" then
			refreshChip()
			if isOpen then
				if key == "creatures" then
					refreshCapacity()
				end
				refreshCreatures()
			end
		end
	end)
end

return StorageController
