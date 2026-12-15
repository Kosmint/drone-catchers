--!strict
-- MarketController (Stage 5 #175): Market / Sell Terminal with the High Demand board
-- (plan/00_GAME_DESIGN.md §5).
-- Walk up to the player's Market station -> ProximityPrompt -> Mission Control panel:
--   * High Demand board at the top: EconomyRules.demandBoard(slot) with live countdown to
--     slotEndsAt (rebuilds automatically when the rotation slot rolls over).
--   * Virtualized creature grid (pooled rows inside ScrollingFrame, smooth with 300+ creatures):
--     name, rarity colour, modifiers, EconomyRules.sellPrice, HIGH DEMAND badge, HABITAT tag,
--     BUDDY tag (equipped companions, #229: never selected or sold).
--   * Quick filters ("Common / Uncommon", "Select All", "Clear") and tap-to-select cards.
--   * SELL (n) for X coins: confirms Epic+ (Market.confirmFromRank).
--     creatures, invokes SellCreatures in chunks of Market.maxPerSale (respecting rate limit),
--     fires BaseEvents.CreaturesSold, plays coin burst + toast.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local BoostRules = require(Shared.BoostRules)
local Boosts = require(Shared.Config.Boosts)
local CollectionRules = require(Shared.CollectionRules)
local ExpansionRules = require(Shared.ExpansionRules)
local SellPick = require(Shared.SellPick)
local Creatures = require(Shared.Config.Creatures)
local Market = require(Shared.Config.Market)
local Modifiers = require(Shared.Config.Modifiers)
local Rarities = require(Shared.Config.Rarities)
local EconomyRules = require(Shared.EconomyRules)
local MonetizationRules = require(Shared.MonetizationRules)
local Net = require(Shared.Net)
local NumberFormat = require(Shared.Util.NumberFormat)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local CompanionController = require(Controllers.CompanionController)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local HUDController = require(Controllers.HUDController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local MarketController = {}

local STATION_ID = "Market"
local STATION = Base.stationById[STATION_ID]

local COLS = 3
local ROW_HEIGHT = 108
local ROW_GAP = 8
local ROW_STRIDE = ROW_HEIGHT + ROW_GAP
local CHUNK_DELAY_SEC = 0.55 -- Net.SellCreatures rate = 2/s (1 token per 0.5s)
local COIN_BURST_COUNT = 14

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
	cyanSelect = Color3.fromRGB(16, 44, 68),
	amber = Color3.fromRGB(255, 184, 77),
	amberBg = Color3.fromRGB(48, 34, 14),
	gold = Color3.fromRGB(255, 214, 92),
	danger = Color3.fromRGB(255, 77, 106),
	dangerBg = Color3.fromRGB(54, 16, 28),
	success = Color3.fromRGB(102, 212, 156),
	disabled = Color3.fromRGB(36, 49, 74),
	buddy = Color3.fromRGB(255, 120, 190), -- companion accent (CompanionController)
	buddyBg = Color3.fromRGB(52, 18, 40),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

type SellResult = {
	ok: boolean,
	coins: number?,
	sold: number?,
	reason: string?,
}

type CreatureItem = {
	uid: string,
	id: string,
	name: string,
	rarityId: string,
	rarityName: string,
	rarityRank: number,
	rarityColor: Color3,
	stage: number,
	size: string,
	modifiers: { string },
	modSummary: string,
	boostText: string, -- family icon + boost line, "" when the creature has no boost
	boostFamily: string,
	boostLive: boolean,
	price: number,
	demandBonus: number,
	inHabitat: boolean,
	buddy: boolean, -- equipped companion: never selected or sold (#229)
	evolving: boolean?, -- never set here (evolving creatures are not listed); SellPick.Item field
}

type DemandCardWidgets = {
	frame: Frame,
	accent: Frame,
	stroke: UIStroke,
	kindLabel: TextLabel,
	nameLabel: TextLabel,
	bonusLabel: TextLabel,
}

type CardSlotWidgets = {
	uid: string?,
	button: TextButton,
	stroke: UIStroke,
	rarityBar: Frame,
	checkBox: Frame,
	checkMark: TextLabel,
	nameLabel: TextLabel,
	metaLabel: TextLabel,
	boostLabel: TextLabel,
	demandTag: Frame,
	demandText: TextLabel,
	habitatTag: Frame,
	buddyTag: Frame,
	priceLabel: TextLabel,
}

type PooledRow = {
	frame: Frame,
	cards: { CardSlotWidgets },
}

-- Panel & widgets
local gui: ScreenGui? = nil
local guiTrove: any = nil
local cardScale: UIScale? = nil
local coinsLabel: TextLabel? = nil
local coinsPillScale: UIScale? = nil
local countdownLabel: TextLabel? = nil
local compactBoard = false -- phone: the High Demand board is one line (#535)
local demandCards: { DemandCardWidgets } = {}
local countLabel: TextLabel? = nil
local gridScroll: ScrollingFrame? = nil
local emptyLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil
local sellButton: TextButton? = nil
local sellButtonStroke: UIStroke? = nil
local fxLayer: Frame? = nil
local confirmOverlay: Frame? = nil
local confirmBodyLabel: TextLabel? = nil
local rowPool: { PooledRow } = {}

-- State
local prompts: { ProximityPrompt } = {}
local isOpen = false
local isSelling = false
local currentSlot = -1
local currentBoard: { EconomyRules.DemandEntry } = {}
local entries: { CreatureItem } = {}
local entryByUid: { [string]: CreatureItem } = {}
local selected: { [string]: boolean } = {}
local statusGen = 0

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

local function makeLabel(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

local function bindUiScale(sg: ScreenGui, trove: any): UIScale
	return PanelLayout.bindScale(sg, trove)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function formatCountdown(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	local h = math.floor(s / 3600)
	local m = math.floor((s % 3600) / 60)
	local sec = s % 60
	if h > 0 then
		return string.format("%dh %02dm %02ds", h, m, sec)
	end
	return string.format("%02dm %02ds", m, sec)
end

local function friendlyReason(reason: string?): string
	if reason == "not_on_plot" then
		return "Go back to your base to do this!"
	elseif reason == "busy" then
		return "Land first"
	elseif reason == "coins" then
		return "Not enough coins"
	elseif reason == "max" then
		return "Already at max"
	elseif reason == "locked" then
		return "Station locked"
	elseif reason == "too_many" then
		return "Too many creatures in one sale"
	elseif reason == "not_owned" then
		return "Some creatures were already sold"
	elseif reason == "no_data" then
		return "Profile still loading. Try again."
	elseif reason == "evolving" then
		return "A creature is evolving in the Lab"
	elseif reason == "equipped" then
		return "Unequip your companion first"
	elseif reason == "in_habitat" then
		return "Take it out of the Aquarium first"
	end
	return "Couldn't complete sale. Try again."
end

local function resolveDemandDisplay(entry: EconomyRules.DemandEntry): (string, string, Color3)
	if entry.kind == "creature" then
		local c = Creatures.byId[entry.key]
		if c then
			local r = Rarities.byId[c.rarity]
			local col = if c.color then c.color elseif r then r.color else C.cyan
			return "CREATURE", c.name, col
		end
		return "CREATURE", entry.key, C.cyan
	elseif entry.kind == "rarity" then
		local r = Rarities.byId[entry.key]
		if r then
			return "RARITY", r.name, r.color
		end
		return "RARITY", entry.key, C.amber
	else
		local m = Modifiers.byId[entry.key]
		if m then
			return "MODIFIER", m.name, m.color
		end
		return "MODIFIER", entry.key, C.cyan
	end
end

local function setStatus(text: string, color: Color3, duration: number?)
	local lbl = statusLabel
	if not lbl then
		return
	end
	statusGen += 1
	local gen = statusGen
	lbl.Text = text
	lbl.TextColor3 = color
	if duration and duration > 0 then
		task.delay(duration, function()
			if statusGen == gen and statusLabel then
				-- Restore passive hint (habitat note or default) on next summary refresh
				statusLabel.Text = ""
			end
		end)
	end
end

----------------------------------------------------------------------------
-- Data & selection logic
----------------------------------------------------------------------------
local function buildEntries(board: { EconomyRules.DemandEntry })
	table.clear(entries)
	table.clear(entryByUid)

	local data = DataController.get()
	if not data or type(data.creatures) ~= "table" then
		return
	end

	local inHabitat: { [string]: boolean } = {}
	-- Trimmed to the slot count, like the server (EconomyService.placedOf)
	local habitat = if type(data.habitat) == "table" then data.habitat else nil
	for _, uid in
		BoostRules.validPlaced(data.creatures, if habitat then habitat.placed else nil, ExpansionRules.slotsFor(data))
	do
		inHabitat[uid] = true
	end

	-- Creatures evolving in the Lab can't be sold (server rejects them), so don't list them.
	local evolving: { [string]: boolean } = {}
	local jobs = type(data.lab) == "table" and data.lab.evolutions
	if type(jobs) == "table" then
		for _, job in jobs do
			if type(job) == "table" and type(job.uid) == "string" then
				evolving[job.uid] = true
			end
		end
	end

	local buddies: { [string]: boolean } = {}
	for _, uid in CompanionController.equipped() do
		buddies[uid] = true
	end

	-- what the server pays: aquarium x research x Coin potion, capped, then paid coin pass on top.
	-- A creature that sits in the aquarium doesn't boost its own sale, so each placed one gets its
	-- own multiplier (#291, #654).
	local now = math.floor(workspace:GetServerTimeNow())
	local baseMult = EconomyRules.sellMultFor(data, nil, now)
	local passMult = MonetizationRules.coinMult(data)

	for uid, owned in data.creatures do
		if type(uid) == "string" and type(owned) == "table" and not evolving[uid] and owned.origin ~= "robux" then -- Robux pets are never sold (#668)
			local def = Creatures.byId[owned.id]
			if def then
				local rarity = Rarities.byId[def.rarity]
				local rRank = if rarity then rarity.rank else 1
				local rName = if rarity then rarity.name else def.rarity
				local rColor = if rarity then rarity.color else C.fg

				local mods: { string } = if type(owned.modifiers) == "table" then owned.modifiers else {}
				local sizeStr = if type(owned.size) == "string" then owned.size else "Normal"
				local stageNum = if type(owned.stage) == "number" then owned.stage else 1

				local tags: { string } = { rName }
				for _, modId in mods do
					local mDef = Modifiers.byId[modId]
					table.insert(tags, if mDef then mDef.name else modId)
				end
				if sizeStr ~= "Normal" and sizeStr ~= "" then
					table.insert(tags, sizeStr)
				end

				local bonus = EconomyRules.demandBonus(owned, board)
				local mult = if inHabitat[uid] then EconomyRules.sellMultFor(data, { [uid] = true }, now) else baseMult
				local price = EconomyRules.sellPrice(owned, board, mult, passMult)

				local boostText, boostFamily, boostLive = CollectionRules.boostLine(def.boost)
				if boostText ~= "" then
					boostText = CollectionRules.familyIcon(boostFamily) .. " " .. boostText
				end

				local item: CreatureItem = {
					uid = uid,
					id = owned.id,
					name = def.name,
					rarityId = def.rarity,
					rarityName = rName,
					rarityRank = rRank,
					rarityColor = rColor,
					stage = stageNum,
					size = sizeStr,
					modifiers = mods,
					modSummary = table.concat(tags, " · "),
					boostText = boostText,
					boostFamily = boostFamily,
					boostLive = boostLive,
					price = price,
					demandBonus = bonus,
					inHabitat = inHabitat[uid] == true,
					buddy = buddies[uid] == true,
				}
				table.insert(entries, item)
				entryByUid[uid] = item
			end
		end
	end

	-- Sort: High Demand creatures first, then highest price, then rarity rank, then uid
	table.sort(entries, function(a: CreatureItem, b: CreatureItem): boolean
		local aDem = a.demandBonus > 0
		local bDem = b.demandBonus > 0
		if aDem ~= bDem then
			return aDem
		end
		if a.price ~= b.price then
			return a.price > b.price
		end
		if a.rarityRank ~= b.rarityRank then
			return a.rarityRank > b.rarityRank
		end
		return a.uid < b.uid
	end)

	-- Drop any stale selections for creatures no longer owned (or now a buddy / in the aquarium)
	for uid in selected do
		local item = entryByUid[uid]
		if not item or item.buddy or item.inHabitat then
			selected[uid] = nil
		end
	end
end

local function selectionSummary(): (number, number, number, { string })
	local count = 0
	local totalCoins = 0
	local epicCount = 0
	local epicNames: { string } = {}
	-- the sale excludes every selected creature from the aquarium bonus, exactly like the server
	local data = DataController.get()
	local creatures = if data and type(data.creatures) == "table" then data.creatures else nil
	local sellMult = 1
	local passMult = MonetizationRules.coinMult(data)
	if creatures and next(selected) then
		sellMult = EconomyRules.sellMultFor(data, selected, math.floor(workspace:GetServerTimeNow()))
	end
	for uid in selected do
		local item = entryByUid[uid]
		if item then
			count += 1
			local owned = if creatures then creatures[uid] else nil
			totalCoins += if owned then EconomyRules.sellPrice(owned, currentBoard, sellMult, passMult) else item.price
			if item.rarityRank >= Market.confirmFromRank then
				epicCount += 1
				if #epicNames < 3 then
					table.insert(epicNames, item.name)
				end
			end
		end
	end
	return count, totalCoins, epicCount, epicNames
end

----------------------------------------------------------------------------
-- Pooled virtualized grid rendering
----------------------------------------------------------------------------
local function applyCardWidget(card: CardSlotWidgets, item: CreatureItem?)
	if not item then
		card.uid = nil
		card.button.Visible = false
		return
	end
	card.uid = item.uid
	card.button.Visible = true

	local isSel = selected[item.uid] == true
	card.button.BackgroundColor3 = if isSel then C.cyanSelect else C.inset
	card.stroke.Color = if isSel then C.cyan elseif item.demandBonus > 0 then C.amber else C.disabled
	card.stroke.Thickness = if isSel then 2.4 elseif item.demandBonus > 0 then 1.5 else 1
	card.stroke.Transparency = if isSel then 0.05 elseif item.demandBonus > 0 then 0.25 else 0.35

	card.rarityBar.BackgroundColor3 = item.rarityColor

	card.checkBox.BackgroundColor3 = if isSel then C.cyan else C.panelBot
	card.checkMark.Visible = isSel

	card.nameLabel.Text = if item.stage > 1 then string.format("%s S%d", item.name, item.stage) else item.name
	card.metaLabel.Text = item.modSummary
	card.metaLabel.TextColor3 = item.rarityColor
	local familyColors: { [string]: Color3 } = Boosts.familyColors :: any
	card.boostLabel.Text = item.boostText
	card.boostLabel.TextColor3 = familyColors[item.boostFamily] or C.muted

	if item.demandBonus > 0 then
		card.demandTag.Visible = true
		card.demandText.Text = string.format("HIGH DEMAND +%d%%", math.floor(item.demandBonus * 100 + 0.5))
	else
		card.demandTag.Visible = false
	end

	card.habitatTag.Visible = item.inHabitat
	card.buddyTag.Visible = item.buddy
	-- BUDDY sits left of HABITAT when both show
	card.buddyTag.Position = UDim2.new(1, if item.inHabitat then -98 else -36, 0, 8)
	local tagWidth = (if item.inHabitat then 62 else 0) + (if item.buddy then 58 else 0)
	card.nameLabel.Size = UDim2.new(1, -46 - tagWidth, 0, 22)
	-- buddies and aquarium creatures can't be sold: dimmed card, lock on the checkbox
	local locked = item.buddy or item.inHabitat
	card.checkBox.BackgroundColor3 = if locked then C.buddyBg else card.checkBox.BackgroundColor3
	card.checkMark.Text = if locked then "🔒" else "X"
	card.checkMark.Visible = locked or isSel
	card.checkMark.TextSize = if locked then 12 else 14
	card.nameLabel.TextTransparency = if locked then 0.45 else 0
	card.metaLabel.TextTransparency = if locked then 0.45 else 0
	card.boostLabel.TextTransparency = if not item.boostLive then 0.5 elseif locked then 0.45 else 0
	card.rarityBar.BackgroundTransparency = if locked then 0.6 else 0

	card.priceLabel.Text = NumberFormat.coins(item.price)
	card.priceLabel.TextColor3 = if item.demandBonus > 0 then C.gold else C.amber
end

local refreshSelectionUI: () -> ()

local function createCardSlot(parent: Frame, colIndex: number): CardSlotWidgets
	local colScale = 1 / COLS
	local gap = 8
	local leftPad = if colIndex == 1 then 0 else gap * 0.5
	local rightPad = if colIndex == COLS then 0 else gap * 0.5

	local btn: TextButton = make("TextButton", {
		Name = "Card" .. colIndex,
		Position = UDim2.new((colIndex - 1) * colScale, leftPad, 0, 0),
		Size = UDim2.new(colScale, -(leftPad + rightPad), 1, 0),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		AutoButtonColor = false,
		Text = "",
		ClipsDescendants = true,
		ZIndex = 5,
		Parent = parent,
	}, {
		corner(10),
	})
	local cardStroke: UIStroke = make("UIStroke", {
		Color = C.disabled,
		Transparency = 0.35,
		Thickness = 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = btn,
	})
	local rarityBar: Frame = make("Frame", {
		Name = "RarityBar",
		BackgroundColor3 = C.fg,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(0, 4, 1, -12),
		ZIndex = 6,
		Parent = btn,
	}, { corner(2) })

	local checkBox: Frame = make("Frame", {
		Name = "CheckBox",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 8),
		Size = UDim2.fromOffset(22, 22),
		BackgroundColor3 = C.panelBot,
		BorderSizePixel = 0,
		ZIndex = 6,
		Parent = btn,
	}, {
		corner(6),
		stroke(C.cyan, 0.45, 1.2),
	})
	local checkMark = makeLabel({
		Name = "Check",
		Text = "X",
		Font = FONT_HEAVY,
		TextSize = 14,
		TextColor3 = C.cyanDark,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Visible = false,
		ZIndex = 7,
		Parent = checkBox,
	})

	local nameLbl = makeLabel({
		Name = "Name",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.fg,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(12, 8),
		Size = UDim2.new(1, -46, 0, 22),
		ZIndex = 6,
		Parent = btn,
	})
	local metaLbl = makeLabel({
		Name = "Meta",
		Text = "",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(12, 32),
		Size = UDim2.new(1, -22, 0, 18),
		ZIndex = 6,
		Parent = btn,
	})
	-- scaled between 10 and 14 px so "+12% income (soon)" is never cut off in a narrow card
	local boostLbl = makeLabel({
		Name = "Boost",
		Text = "",
		TextSize = 14,
		TextScaled = true,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(12, 52),
		Size = UDim2.new(1, -22, 0, 18),
		ZIndex = 6,
		Parent = btn,
	})
	make("UITextSizeConstraint", { MinTextSize = 10, MaxTextSize = 14, Parent = boostLbl })

	local demandTag: Frame = make("Frame", {
		Name = "DemandTag",
		Position = UDim2.new(0, 10, 1, -24),
		Size = UDim2.fromOffset(114, 18),
		BackgroundColor3 = C.amberBg,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 6,
		Parent = btn,
	}, {
		corner(5),
		stroke(C.amber, 0.25, 1),
	})
	local demandText = makeLabel({
		Name = "Text",
		Text = "HIGH DEMAND",
		Font = FONT_HEAVY,
		TextSize = 10,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 7,
		Parent = demandTag,
	})

	local habitatTag: Frame = make("Frame", {
		Name = "HabitatTag",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -36, 0, 8),
		Size = UDim2.fromOffset(58, 22),
		BackgroundColor3 = C.cyanDark,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 6,
		Parent = btn,
	}, {
		corner(5),
		stroke(C.cyan, 0.25, 1),
	})
	makeLabel({
		Name = "Text",
		Text = "HABITAT",
		Font = FONT_HEAVY,
		TextSize = 10,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 7,
		Parent = habitatTag,
	})

	local buddyTag: Frame = make("Frame", {
		Name = "BuddyTag",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -36, 0, 8),
		Size = UDim2.fromOffset(54, 22),
		BackgroundColor3 = C.buddyBg,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 6,
		Parent = btn,
	}, {
		corner(5),
		stroke(C.buddy, 0.25, 1),
	})
	makeLabel({
		Name = "Text",
		Text = "★ BUDDY",
		Font = FONT_HEAVY,
		TextSize = 10,
		TextColor3 = C.buddy,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 7,
		Parent = buddyTag,
	})

	local priceLbl = makeLabel({
		Name = "Price",
		Text = "0 coins",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -6),
		Size = UDim2.fromOffset(96, 22),
		ZIndex = 6,
		Parent = btn,
	})

	local card: CardSlotWidgets = {
		uid = nil,
		button = btn,
		stroke = cardStroke,
		rarityBar = rarityBar,
		checkBox = checkBox,
		checkMark = checkMark,
		nameLabel = nameLbl,
		metaLabel = metaLbl,
		boostLabel = boostLbl,
		demandTag = demandTag,
		demandText = demandText,
		habitatTag = habitatTag,
		buddyTag = buddyTag,
		priceLabel = priceLbl,
	}

	if guiTrove then
		guiTrove:Connect(btn.Activated, function()
			if isSelling or not card.uid then
				return
			end
			local uid = card.uid
			local tapped = entryByUid[uid]
			if tapped and not SellPick.canSelect(tapped) then
				AudioController.play("Warning")
				setStatus(friendlyReason(if tapped.buddy then "equipped" else "in_habitat"), C.buddy, 3)
				return
			end
			if selected[uid] then
				selected[uid] = nil
			else
				selected[uid] = true
			end
			AudioController.play("Click")
			applyCardWidget(card, entryByUid[uid])
			refreshSelectionUI()
		end)
	end

	return card
end

local function ensureRowPool(needed: number)
	local scroll = gridScroll
	if not scroll then
		return
	end
	while #rowPool < needed do
		local idx = #rowPool + 1
		local rowFrame: Frame = make("Frame", {
			Name = "Row" .. idx,
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 0),
			Size = UDim2.new(1, -10, 0, ROW_HEIGHT),
			Visible = false,
			ZIndex = 4,
			Parent = scroll,
		})
		local cards: { CardSlotWidgets } = {}
		for col = 1, COLS do
			table.insert(cards, createCardSlot(rowFrame, col))
		end
		table.insert(rowPool, { frame = rowFrame, cards = cards })
	end
end

local function renderVisibleRows()
	local scroll = gridScroll
	if not scroll then
		return
	end
	local totalItems = #entries
	local totalRows = math.ceil(totalItems / COLS)
	scroll.CanvasSize = UDim2.fromOffset(0, math.max(0, totalRows * ROW_STRIDE))

	if emptyLabel then
		emptyLabel.Visible = totalItems == 0
	end

	local viewH = math.max(scroll.AbsoluteSize.Y, ROW_STRIDE * 2)
	local scrollY = math.max(0, scroll.CanvasPosition.Y)
	local firstRow = math.max(1, math.floor(scrollY / ROW_STRIDE))
	local visibleCount = math.ceil(viewH / ROW_STRIDE) + 2

	ensureRowPool(visibleCount)

	for i = 1, #rowPool do
		local row = rowPool[i]
		local rowIdx = firstRow + i - 1
		if rowIdx <= totalRows then
			row.frame.Visible = true
			row.frame.Position = UDim2.fromOffset(0, (rowIdx - 1) * ROW_STRIDE)
			for col = 1, COLS do
				local entryIdx = (rowIdx - 1) * COLS + col
				applyCardWidget(row.cards[col], entries[entryIdx])
			end
		else
			row.frame.Visible = false
		end
	end
end

----------------------------------------------------------------------------
-- Board, header, selection UI refresh
----------------------------------------------------------------------------
local function refreshCoins()
	local data = DataController.get()
	local coins = if data and type(data.coins) == "number" then data.coins else 0
	if coinsLabel then
		coinsLabel.Text = NumberFormat.coins(coins, true)
	end
end

local function refreshBoardWidgets()
	for i, widget in demandCards do
		local entry = currentBoard[i]
		if entry then
			local kindText, nameText, col = resolveDemandDisplay(entry)
			widget.frame.Visible = true
			widget.accent.BackgroundColor3 = col
			widget.stroke.Color = col
			widget.kindLabel.Text = kindText
			widget.kindLabel.TextColor3 = col
			widget.nameLabel.Text = nameText
			widget.bonusLabel.Text = string.format("+%d%%", math.floor(entry.bonus * 100 + 0.5))
		else
			widget.frame.Visible = false
		end
	end
end

local function countdownText(remaining: number): string
	return (if compactBoard then "" else "REFRESHES IN ") .. formatCountdown(remaining)
end

local function refreshCountdown()
	local now = workspace:GetServerTimeNow()
	local slot = EconomyRules.slotAt(now)
	if slot ~= currentSlot then
		currentSlot = slot
		currentBoard = EconomyRules.demandBoard(slot)
		refreshBoardWidgets()
		buildEntries(currentBoard)
		renderVisibleRows()
		refreshSelectionUI()
	end
	if countdownLabel then
		local remaining = EconomyRules.slotEndsAt(currentSlot) - now
		countdownLabel.Text = countdownText(remaining)
	end
end

refreshSelectionUI = function()
	local count, totalCoins = selectionSummary()

	if countLabel then
		countLabel.Text = string.format("%d / %d SELECTED", count, #entries)
	end

	local btn = sellButton
	if btn then
		if isSelling then
			btn.Text = "SELLING..."
			btn.AutoButtonColor = false
			btn.BackgroundColor3 = C.disabled
			btn.TextColor3 = C.muted
		elseif count > 0 then
			btn.Text = string.format("SELL (%d) FOR %s", count, NumberFormat.coins(totalCoins, true))
			btn.AutoButtonColor = true
			btn.BackgroundColor3 = C.amber
			btn.TextColor3 = C.cyanDark
		else
			btn.Text = "TAP CREATURES TO SELL"
			btn.AutoButtonColor = false
			btn.BackgroundColor3 = C.disabled
			btn.TextColor3 = C.muted
		end
	end
	if sellButtonStroke then
		sellButtonStroke.Color = if count > 0 and not isSelling then C.gold else C.disabled
		sellButtonStroke.Transparency = if count > 0 and not isSelling then 0.2 else 0.65
	end

	if not isSelling and statusLabel then
		statusLabel.Text = "Tap creatures to select. High Demand bonuses apply automatically."
		statusLabel.TextColor3 = C.muted
	end
end

local function refreshAll()
	refreshCoins()
	local now = workspace:GetServerTimeNow()
	currentSlot = EconomyRules.slotAt(now)
	currentBoard = EconomyRules.demandBoard(currentSlot)
	refreshBoardWidgets()
	if countdownLabel then
		countdownLabel.Text = countdownText(EconomyRules.slotEndsAt(currentSlot) - now)
	end
	buildEntries(currentBoard)
	renderVisibleRows()
	refreshSelectionUI()
end

----------------------------------------------------------------------------
-- Coin burst FX
----------------------------------------------------------------------------
local function playCoinBurst(coinsEarned: number)
	local layer = fxLayer
	if not layer or not layer.Parent then
		return
	end

	if coinsPillScale then
		coinsPillScale.Scale = 1.14
		TweenService:Create(coinsPillScale, POP, { Scale = 1 }):Play()
	end

	local rng = Random.new()
	for i = 1, COIN_BURST_COUNT do
		local size = rng:NextInteger(10, 16)
		local coin: Frame = make("Frame", {
			Name = "CoinParticle" .. i,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.75, rng:NextInteger(-60, 60), 0.9, rng:NextInteger(-10, 10)),
			Size = UDim2.fromOffset(size, size),
			BackgroundColor3 = if i % 2 == 0 then C.gold else C.amber,
			BorderSizePixel = 0,
			ZIndex = 31,
			Parent = layer,
		}, {
			make("UICorner", { CornerRadius = UDim.new(1, 0) }),
			stroke(Color3.fromRGB(255, 248, 210), 0.2, 1.2),
		})
		local dx = rng:NextInteger(-170, 170)
		local dy = rng:NextInteger(-220, -80)
		local dur = rng:NextNumber(0.45, 0.75)
		local tw = TweenService:Create(coin, TweenInfo.new(dur, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = UDim2.new(0.75, dx, 0.9, dy),
			BackgroundTransparency = 1,
		})
		tw:Play()
		tw.Completed:Connect(function()
			if coin.Parent then
				coin:Destroy()
			end
		end)
	end

	local popText = makeLabel({
		Name = "CoinPopup",
		Text = "+" .. NumberFormat.coins(coinsEarned, true),
		Font = FONT_HEAVY,
		TextSize = 24,
		TextColor3 = C.gold,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.75, 0.86),
		Size = UDim2.fromOffset(260, 34),
		ZIndex = 32,
		Parent = layer,
	})
	local popTw = TweenService:Create(popText, TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.fromScale(0.75, 0.68),
		TextTransparency = 1,
	})
	popTw:Play()
	popTw.Completed:Connect(function()
		if popText.Parent then
			popText:Destroy()
		end
	end)
end

----------------------------------------------------------------------------
-- Selling flow (chunked + Epic+ confirmation)
----------------------------------------------------------------------------
local function hideConfirm()
	if confirmOverlay then
		confirmOverlay.Visible = false
	end
end

local function executeSale()
	if isSelling then
		return
	end
	hideConfirm()

	-- Snapshot selected uids in deterministic display order; equipped buddies never go to the server
	local buddies = CompanionController.equipped()
	local uids: { string } = {}
	for _, item in entries do
		if selected[item.uid] and not item.buddy and not item.inHabitat and not table.find(buddies, item.uid) then
			table.insert(uids, item.uid)
		end
	end
	if #uids == 0 then
		return
	end

	isSelling = true
	local chunkSize = math.max(1, Market.maxPerSale)
	local totalChunks = math.ceil(#uids / chunkSize)
	local totalSold = 0
	local totalCoins = 0
	local failMessage: string? = nil

	-- anything throwing after isSelling is set must not leave Sell dead for the session
	local runOk, runErr = pcall(function()
		refreshSelectionUI()

		for chunkIdx = 1, totalChunks do
			if chunkIdx > 1 then
				task.wait(CHUNK_DELAY_SEC)
			end
			if totalChunks > 1 then
				setStatus(string.format("Selling batch %d / %d...", chunkIdx, totalChunks), C.cyan)
			else
				setStatus("Selling...", C.cyan)
			end

			local startIdx = (chunkIdx - 1) * chunkSize + 1
			local endIdx = math.min(#uids, chunkIdx * chunkSize)
			local chunk: { string } = {}
			for i = startIdx, endIdx do
				table.insert(chunk, uids[i])
			end

			local okInvoke, rawReply = pcall(Net.invoke, "SellCreatures", chunk)
			if not okInvoke or type(rawReply) ~= "table" then
				failMessage = "Too fast, please try again"
				break
			end
			local reply = rawReply :: SellResult
			if reply.ok then
				totalSold += if type(reply.sold) == "number" then reply.sold else #chunk
				totalCoins += if type(reply.coins) == "number" then reply.coins else 0
				for _, uid in chunk do
					selected[uid] = nil
				end
			else
				failMessage = friendlyReason(reply.reason)
				break
			end
		end
	end)
	if not runOk then
		warn("[Market] sell failed:", runErr)
		failMessage = failMessage or "Sell failed, try again"
	end

	isSelling = false
	refreshAll()

	if totalSold > 0 then
		AudioController.play("CoinsIn")
		playCoinBurst(totalCoins)
		BaseEvents.CreaturesSold:Fire(totalSold, totalCoins)
		HUDController.toast(
			string.format(
				"Sold %d creature%s for +%s!",
				totalSold,
				if totalSold == 1 then "" else "s",
				NumberFormat.coins(totalCoins)
			),
			C.amber,
			totalCoins >= 500
		)
	end

	if failMessage then
		AudioController.play("Warning")
		setStatus(failMessage, C.danger, 3.5)
	end
end

local function onSellClicked()
	if isSelling then
		return
	end
	local count, totalCoins, epicCount, epicNames = selectionSummary()
	if count == 0 then
		return
	end
	if epicCount > 0 and confirmOverlay and confirmBodyLabel then
		local sample = table.concat(epicNames, ", ")
		if epicCount > #epicNames then
			sample ..= string.format(" +%d more", epicCount - #epicNames)
		end
		local msg = string.format(
			"Sell %d creature%s for %s?\nIncludes %d Epic+ creature%s: %s",
			count,
			if count == 1 then "" else "s",
			NumberFormat.coins(totalCoins),
			epicCount,
			if epicCount == 1 then "" else "s",
			sample
		)
		confirmBodyLabel.Text = msg
		confirmOverlay.Visible = true
		AudioController.play("Click")
		return
	end
	task.spawn(executeSale)
end

local function selectCommonUncommon()
	if isSelling then
		return
	end
	table.clear(selected)
	for _, uid in SellPick.quick(entries :: any, "commonUncommon") do
		selected[uid] = true
	end
	AudioController.play("Click")
	renderVisibleRows()
	refreshSelectionUI()
end

local function selectAll()
	if isSelling then
		return
	end
	for _, uid in SellPick.quick(entries :: any, "all") do
		selected[uid] = true
	end
	AudioController.play("Click")
	renderVisibleRows()
	refreshSelectionUI()
end

local function clearSelection()
	if isSelling then
		return
	end
	table.clear(selected)
	AudioController.play("Click")
	renderVisibleRows()
	refreshSelectionUI()
end

----------------------------------------------------------------------------
-- Open / close & UI construction
----------------------------------------------------------------------------
local function close()
	hideConfirm()
	if not isOpen then
		return
	end
	isOpen = false
	isSelling = false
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
	table.clear(demandCards)
	table.clear(rowPool)

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "Market",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	local panelScale = bindUiScale(sg, trove)

	-- Dim backdrop (tap outside panel to close)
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

	-- Main Mission Control panel (fits 1280x720 and 750x381 phone at 0.65 UIScale)
	local panel: Frame = make("Frame", {
		Name = "Panel",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromScale(0.94, 0.94),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Active = true,
		ZIndex = 2,
		Parent = sg,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(540, 420), MaxSize = Vector2.new(880, 560) }),
		corner(12),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.35, 1.8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(540, 420), Vector2.new(880, 560)) -- always inside the safe area (phone test K3)
	addTopSheen(panel, C.cyan, 3)
	addCornerTicks(panel, C.cyan, 3)
	cardScale = make("UIScale", { Scale = 1, Parent = panel })

	-- FX overlay for coin burst particles
	fxLayer = make("Frame", {
		Name = "FxLayer",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 30,
		Parent = panel,
	})

	-- Header (height 68 -> Close button is 68x68 >= 44px physical at 0.65 UIScale)
	local header: Frame = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 68),
		ZIndex = 3,
		Parent = panel,
	})
	makeLabel({
		Name = "Subtitle",
		Text = "STATION // HIGH DEMAND EXCHANGE",
		Font = FONT,
		TextSize = 12,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(0.55, 0, 0, 16),
		ZIndex = 4,
		Parent = header,
	})
	makeLabel({
		Name = "Title",
		Text = string.upper(if STATION then STATION.name else "MARKET"),
		Font = FONT_HEAVY,
		TextSize = 26,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(0.55, 0, 0, 32),
		ZIndex = 4,
		Parent = header,
	})

	local coinsPill: Frame = make("Frame", {
		Name = "CoinsPill",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -80, 0.5, 0),
		Size = UDim2.fromOffset(190, 42),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = header,
	}, {
		corner(8),
		stroke(C.amber, 0.5, 1.2),
		make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
	})
	coinsPillScale = make("UIScale", { Scale = 1, Parent = coinsPill })
	coinsLabel = makeLabel({
		Name = "Coins",
		Text = "0 COINS",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = coinsPill,
	})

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
		TextSize = 24,
		ZIndex = 4,
		Parent = header,
	}, {
		corner(10),
		stroke(C.cyan, 0.65, 1.2),
	})
	trove:Connect(closeBtn.Activated, close)

	-- High Demand board (y = 74, h = 86)
	local boardBox: Frame = make("Frame", {
		Name = "DemandBoard",
		Position = UDim2.fromOffset(0, 74),
		Size = UDim2.new(1, 0, 0, 86),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.amber, 0.55, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 10),
		}),
	})
	local boardTitle = makeLabel({
		Name = "BoardTitle",
		Text = "HIGH DEMAND BOARD",
		Font = FONT_HEAVY,
		TextSize = 13,
		TextColor3 = C.amber,
		Size = UDim2.new(0.5, 0, 0, 18),
		ZIndex = 4,
		Parent = boardBox,
	})
	countdownLabel = makeLabel({
		Name = "Countdown",
		Text = "REFRESHES IN --:--",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.5, 0, 0, 18),
		ZIndex = 4,
		Parent = boardBox,
	})

	local slotCount = math.max(1, Market.slots)
	local slotKindLabels: { TextLabel } = {}
	local slotRow: Frame = make("Frame", {
		Name = "Slots",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, 0, 1, -22),
		ZIndex = 4,
		Parent = boardBox,
	})
	for i = 1, slotCount do
		local scaleW = 1 / slotCount
		local gap = 8
		local lPad = if i == 1 then 0 else gap * 0.5
		local rPad = if i == slotCount then 0 else gap * 0.5
		local cardFrame: Frame = make("Frame", {
			Name = "Demand" .. i,
			Position = UDim2.new((i - 1) * scaleW, lPad, 0, 0),
			Size = UDim2.new(scaleW, -(lPad + rPad), 1, 0),
			BackgroundColor3 = C.panelBot,
			BorderSizePixel = 0,
			ClipsDescendants = true,
			ZIndex = 5,
			Parent = slotRow,
		}, { corner(8) })
		local cardStroke: UIStroke = make("UIStroke", {
			Color = C.amber,
			Transparency = 0.4,
			Thickness = 1.2,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = cardFrame,
		})
		local accent: Frame = make("Frame", {
			Name = "Accent",
			BackgroundColor3 = C.amber,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(0, 5),
			Size = UDim2.new(0, 4, 1, -10),
			ZIndex = 6,
			Parent = cardFrame,
		}, { corner(2) })
		local kindLbl = makeLabel({
			Name = "Kind",
			Text = "CREATURE",
			Font = FONT,
			TextSize = 10,
			TextColor3 = C.muted,
			Position = UDim2.fromOffset(10, 5),
			Size = UDim2.new(1, -78, 0, 14),
			ZIndex = 6,
			Parent = cardFrame,
		})
		local nameLbl = makeLabel({
			Name = "Name",
			Text = "---",
			Font = FONT_HEAVY,
			TextSize = 15,
			TextColor3 = C.fg,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(10, 21),
			Size = UDim2.new(1, -78, 0, 22),
			ZIndex = 6,
			Parent = cardFrame,
		})
		local bonusLbl = makeLabel({
			Name = "Bonus",
			Text = "+100%",
			Font = FONT_HEAVY,
			TextSize = 18,
			TextColor3 = C.gold,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -10, 0.5, 0),
			Size = UDim2.fromOffset(66, 26),
			ZIndex = 6,
			Parent = cardFrame,
		})
		table.insert(slotKindLabels, kindLbl)
		table.insert(demandCards, {
			frame = cardFrame,
			accent = accent,
			stroke = cardStroke,
			kindLabel = kindLbl,
			nameLabel = nameLbl,
			bonusLabel = bonusLbl,
		})
	end

	-- Quick-select toolbar (y = 166, h = 68 -> all buttons >= 68 logical px = 44.2px at 0.65 scale)
	local toolbar: Frame = make("Frame", {
		Name = "Toolbar",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 166),
		Size = UDim2.new(1, 0, 0, 68),
		ZIndex = 3,
		Parent = panel,
	})
	local toolButtons: { { button: TextButton, x: number, width: number, wideX: number, wideW: number } } = {}
	local function toolButton(
		name: string,
		text: string,
		xOffset: number,
		width: number,
		onClick: () -> (),
		wideX: number,
		wideW: number
	)
		local b: TextButton = make("TextButton", {
			Name = name,
			Position = UDim2.fromOffset(xOffset, 0),
			Size = UDim2.fromOffset(width, 68),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Font = FONT,
			Text = text,
			TextColor3 = C.fg,
			TextSize = 14,
			TextWrapped = true,
			ZIndex = 4,
			Parent = toolbar,
		}, {
			corner(10),
			stroke(C.cyan, 0.65, 1.2),
			make("UIPadding", { PaddingLeft = UDim.new(0, 8), PaddingRight = UDim.new(0, 8) }),
		})
		-- the pad keeps a 44 px touch area when the compact row is slimmer than 68 (#535)
		PanelLayout.padHit(b, onClick)
		table.insert(toolButtons, { button = b, x = xOffset, width = width, wideX = wideX, wideW = wideW })
	end
	toolButton("SelectCommon", "SELECT COMMON /\nUNCOMMON", 0, 190, selectCommonUncommon, 0, 250)
	toolButton("SelectAll", "SELECT ALL", 198, 120, selectAll, 256, 110)
	toolButton("Clear", "CLEAR", 326, 92, clearSelection, 372, 90)

	countLabel = makeLabel({
		Name = "SelectedCount",
		Text = "0 / 0 SELECTED",
		Font = FONT_HEAVY,
		TextSize = 15,
		TextColor3 = C.cyan,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(426, 0),
		Size = UDim2.new(1, -426, 1, 0),
		ZIndex = 4,
		Parent = toolbar,
	})

	-- Virtualized creature grid (ScrollingFrame with pooled rows)
	local scroll: ScrollingFrame = make("ScrollingFrame", {
		Name = "CreatureGrid",
		Position = UDim2.fromOffset(0, 240),
		Size = UDim2.new(1, 0, 1, -314),
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.None,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.disabled, 0.4, 1),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
			PaddingLeft = UDim.new(0, 6),
			PaddingRight = UDim.new(0, 2),
		}),
	})
	gridScroll = scroll
	-- Phone / short screens: High Demand board becomes one line, the Select row slims down, so at
	-- least 2 card rows fit (#535). PC and tablet keep the full layout.
	local footerFrame: Frame? = nil
	local function applyCompact()
		local compact = panelScale.Scale < 0.75
		compactBoard = compact
		local boardH = if compact then 30 else 86
		local toolH = if compact then 34 else 68
		local gap = if compact then 3 else 6
		boardBox.Size = UDim2.new(1, 0, 0, boardH)
		boardBox.Position = UDim2.fromOffset(0, if compact then 72 else 74)
		local padV = if compact then 2 else 6
		local boxPad = boardBox:FindFirstChildOfClass("UIPadding")
		if boxPad then
			boxPad.PaddingTop = UDim.new(0, padV)
			boxPad.PaddingBottom = UDim.new(0, padV)
		end
		boardTitle.Text = if compact then "HIGH DEMAND" else "HIGH DEMAND BOARD"
		boardTitle.TextSize = if compact then 15 else 13
		boardTitle.Size = if compact then UDim2.new(0, 120, 1, 0) else UDim2.new(0.5, 0, 0, 18)
		local cd = countdownLabel :: TextLabel
		cd.TextSize = if compact then 15 else 13
		cd.AnchorPoint = if compact then Vector2.new(1, 0.5) else Vector2.new(1, 0)
		cd.Position = if compact then UDim2.fromScale(1, 0.5) else UDim2.fromScale(1, 0)
		cd.Size = if compact then UDim2.new(0, 70, 1, 0) else UDim2.new(0.5, 0, 0, 18)
		slotRow.Position = if compact then UDim2.fromOffset(126, 0) else UDim2.fromOffset(0, 22)
		slotRow.Size = if compact then UDim2.new(1, -202, 1, 0) else UDim2.new(1, 0, 1, -22)
		for i, w in demandCards do
			slotKindLabels[i].Visible = not compact
			w.nameLabel.Position = if compact then UDim2.new(0, 10, 0.5, 0) else UDim2.fromOffset(10, 21)
			w.nameLabel.AnchorPoint = if compact then Vector2.new(0, 0.5) else Vector2.zero
			w.nameLabel.Size = if compact then UDim2.new(1, -62, 0, 22) else UDim2.new(1, -78, 0, 22)
			w.bonusLabel.TextSize = if compact then 16 else 18
			w.bonusLabel.Size = if compact then UDim2.fromOffset(54, 24) else UDim2.fromOffset(66, 26)
		end
		toolbar.Position = UDim2.fromOffset(0, boardH + (if compact then 72 else 74) + gap)
		toolbar.Size = UDim2.new(1, 0, 0, toolH)
		for _, tb in toolButtons do
			tb.button.Position = UDim2.fromOffset(if compact then tb.wideX else tb.x, 0)
			tb.button.Size = UDim2.fromOffset(if compact then tb.wideW else tb.width, toolH)
			tb.button.TextSize = if compact then 16 else 14
			if tb.button.Name == "SelectCommon" then
				tb.button.Text = if compact then "SELECT COMMON / UNCOMMON" else "SELECT COMMON /\nUNCOMMON"
			end
		end
		local countX = if compact then 470 else 426
		local cl = countLabel :: TextLabel
		cl.Position = UDim2.fromOffset(countX, 0)
		cl.Size = UDim2.new(1, -countX, 1, 0)
		local scrollTop = toolbar.Position.Y.Offset + toolH + gap
		scroll.Position = UDim2.fromOffset(0, scrollTop)
		local footerH = if compact then 54 else 68
		if footerFrame and sellButton then
			footerFrame.Size = UDim2.new(1, 0, 0, footerH)
			sellButton.Size = UDim2.fromOffset(316, footerH)
			sellButton.TextSize = if compact then 15 else 17
		end
		scroll.Size = UDim2.new(1, 0, 1, -(scrollTop + footerH + (if compact then 3 else 6)))
		refreshCountdown()
		refreshBoardWidgets()
		renderVisibleRows()
	end
	trove:Connect(panelScale:GetPropertyChangedSignal("Scale"), applyCompact)
	task.defer(applyCompact)
	trove:Connect(scroll:GetPropertyChangedSignal("CanvasPosition"), renderVisibleRows)
	trove:Connect(scroll:GetPropertyChangedSignal("AbsoluteSize"), renderVisibleRows)

	emptyLabel = makeLabel({
		Name = "Empty",
		Text = "No creatures to sell yet. Launch your drone to catch some!",
		Font = FONT_BODY,
		TextSize = 16,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(0.9, 0, 0, 48),
		TextWrapped = true,
		Visible = false,
		ZIndex = 5,
		Parent = scroll,
	})

	-- Footer (status + SELL button, height 68 -> >= 44px physical at 0.65 scale)
	local footer: Frame = make("Frame", {
		Name = "Footer",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 68),
		BackgroundTransparency = 1,
		ZIndex = 3,
		Parent = panel,
	})
	statusLabel = makeLabel({
		Name = "Status",
		Text = "Tap creatures to select. High Demand bonuses apply automatically.",
		Font = FONT_BODY,
		TextSize = 14,
		TextColor3 = C.muted,
		TextWrapped = true,
		Size = UDim2.new(1, -330, 1, 0),
		ZIndex = 4,
		Parent = footer,
	})

	local sellBtn: TextButton = make("TextButton", {
		Name = "Sell",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(316, 68),
		BackgroundColor3 = C.disabled,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "TAP CREATURES TO SELL",
		TextColor3 = C.muted,
		TextSize = 17,
		TextWrapped = true,
		ZIndex = 4,
		Parent = footer,
	}, {
		corner(10),
		make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
	})
	sellButtonStroke = make("UIStroke", {
		Color = C.disabled,
		Transparency = 0.65,
		Thickness = 1.6,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = sellBtn,
	})
	sellButton = sellBtn
	PanelLayout.padHit(sellBtn, onSellClicked) -- 68 px touch area even when the compact footer is slimmer (#535)
	footerFrame = footer

	-- Epic+ confirmation modal overlay
	local overlay: Frame = make("Frame", {
		Name = "ConfirmOverlay",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		Active = true,
		Visible = false,
		ZIndex = 20,
		Parent = panel,
	}, { corner(12) })
	confirmOverlay = overlay

	local dialog: Frame = make("Frame", {
		Name = "ConfirmDialog",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(500, 300),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		ZIndex = 21,
		Parent = overlay,
	}, {
		corner(12),
		stroke(C.danger, 0.25, 2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 16),
			PaddingBottom = UDim.new(0, 16),
			PaddingLeft = UDim.new(0, 18),
			PaddingRight = UDim.new(0, 18),
		}),
	})
	makeLabel({
		Name = "Title",
		Text = "ARE YOU SURE?",
		Font = FONT_HEAVY,
		TextSize = 22,
		TextColor3 = C.danger,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 28),
		ZIndex = 22,
		Parent = dialog,
	})
	confirmBodyLabel = makeLabel({
		Name = "Body",
		Text = "",
		Font = FONT_BODY,
		TextSize = 20, -- phone panel scale ~0.6: 12 px+ on screen (#446)
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 150),
		ZIndex = 22,
		Parent = dialog,
	})

	local cancelBtn: TextButton = make("TextButton", {
		Name = "Cancel",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(0.47, 0, 0, 68),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "CANCEL",
		TextColor3 = C.fg,
		TextSize = 17,
		ZIndex = 22,
		Parent = dialog,
	}, {
		corner(10),
		stroke(C.cyan, 0.55, 1.2),
	})
	trove:Connect(cancelBtn.Activated, function()
		AudioController.play("Click")
		hideConfirm()
	end)

	local confirmBtn: TextButton = make("TextButton", {
		Name = "ConfirmSell",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.new(0.47, 0, 0, 68),
		BackgroundColor3 = C.danger,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "SELL NOW",
		TextColor3 = C.fg,
		TextSize = 17,
		ZIndex = 22,
		Parent = dialog,
	}, {
		corner(10),
		stroke(C.gold, 0.4, 1.2),
	})
	trove:Connect(confirmBtn.Activated, function()
		task.spawn(executeSale)
	end)

	sg.Parent = pg
	return sg
end

function MarketController.open()
	if not isAtBase() then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	refreshAll()
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		if cardScale then
			cardScale.Scale = 0.92
			TweenService:Create(cardScale, POP, { Scale = 1 }):Play()
		end
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
end

function MarketController.close()
	close()
end

function MarketController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- Station discovery & ProximityPrompt
----------------------------------------------------------------------------
-- the player's own plot (PlotLocator); other plots' Markets never open this UI
local function stationContainer(): Instance?
	return PlotLocator.root()
end

local function isMarketPromptPart(inst: Instance): boolean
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
	local existing = part:FindFirstChild("MarketPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "MarketPrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Sell Creatures"
	prompt.ObjectText = if STATION then STATION.name else "Market"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = isAtBase()
	prompt.Parent = part
	prompt.Triggered:Connect(MarketController.open)
	table.insert(prompts, prompt)
end

local function scanPrompts()
	local container = stationContainer()
	if not container then
		return
	end
	for _, d in container:GetDescendants() do
		if isMarketPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end
end

function MarketController.start()
	scanPrompts()

	workspace.DescendantAdded:Connect(function(d: Instance)
		if isMarketPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end)

	PlotLocator.Changed:Connect(scanPrompts)

	-- Keep prompts enabled only at the base (and on the player's own plot); close panel on launch;
	-- tick High Demand board countdown while open.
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
			elseif isOpen then
				refreshCountdown()
			end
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
			refreshAll()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if
			isOpen
			and (
				key == "creatures"
				or key == "habitat"
				or key == "coins"
				or key == "lab"
				or key == "companions"
				or key == "research"
				or key == "potions"
				or key == "passes"
			)
		then
			refreshAll()
		end
	end)
end

return MarketController
