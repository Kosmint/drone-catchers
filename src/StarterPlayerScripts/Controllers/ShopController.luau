--!strict
-- ShopController (Stage 12 #625, plan/01_ARCHITECTURE.md §4d): HUD shop button, Shop Kiosk
-- ProximityPrompt hook, and the Mission Control Shop panel.
--   * Tabs: Passes / Pets / Potions & Luck / Coins (from Shared/ShopCopy).
--   * Live prices from MarketplaceService:GetProductInfo (cached, pcall) with priceProposal fallback.
--   * Shows honest descriptions and base -> boosted odds lines for `showsOdds` entries via ShopCopy.
--   * Hides onSale=false, id=0, and all luck items for PaidRandomRestricted accounts via
--     MonetizationRules.visibleFor (nil counts as restricted). Instant Recharge is never in the shop.
--   * Disables Server Luck while full (MonetizationRules.serverLuckFull) with a short reason.
--   * Prompts MarketplaceService directly; never adds a purchase remote and never mutates client
--     state after a prompt (waits for DataChanged / server attributes).

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Creatures = require(Shared.Config.Creatures)
local Monetization = require(Shared.Config.Monetization)
local Potions = require(Shared.Config.Potions)
local ShopIcons = require(Shared.Config.ShopIcons)
local Social = require(Shared.Config.Social)
local BoostRules = require(Shared.BoostRules)
local EconomyRules = require(Shared.EconomyRules)
local ExpansionRules = require(Shared.ExpansionRules)
local MonetizationRules = require(Shared.MonetizationRules)
local Net = require(Shared.Net)
local PotionRules = require(Shared.PotionRules)
local ResearchRules = require(Shared.ResearchRules)
local ShopCopy = require(Shared.ShopCopy)
local PanelClose = require(Shared.Util.PanelClose)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local CompanionController = require(Controllers.CompanionController)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local ModalState = require(Controllers.ModalState)
local PanelLayout = require(Controllers.PanelLayout)
local PlotLocator = require(Controllers.PlotLocator)
local PotionIcon = require(Controllers.PotionIcon)
local UiLayers = require(Controllers.UiLayers)
local VirtualGrid = require(Controllers.VirtualGrid)

local player = Players.LocalPlayer

local ShopController = {}

local STATION_ID = "Shop"
local KIOSK_NAME = "ShopKiosk"
local PROMPT_PART_NAME = "Prompt"
local PROMPT_NAME = "ShopPrompt"

-- Text must be >= 10.5 real px; panel scale floor is 0.65 -> TextSize >= 17 (17 * 0.65 = 11.05).
local TEXT_MIN = 17
local PANEL_MIN = Vector2.new(320, 280)
local PANEL_MAX = Vector2.new(920, 600)
local TAB_H = 56 -- padHit grows downward by 12 into the gap -> 68 logical (44.2 real px at 0.65)
local TAB_GAP = 12
local BUY_BTN_W = 156
local BUY_BTN_H = 68 -- 44.2 real px at the 0.65 phone scale floor
local MENU_BTN_X = 262 -- top row: Settings (16), Potions (98), Daily (180), Shop (262)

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
	amberDark = Color3.fromRGB(32, 20, 4),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	successBg = Color3.fromRGB(20, 56, 42),
	violet = Color3.fromRGB(186, 132, 255),
	buddy = Color3.fromRGB(255, 120, 190),
	disabled = Color3.fromRGB(36, 49, 74),
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium
local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

type CardPriceRef = {
	entry: Monetization.Entry,
	priceLabel: TextButton,
}

local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local currentTab: ShopCopy.TabId = "passes"
local lastRenderKey: string? = nil

local statusLabel: TextLabel? = nil
local rowsScroll: ScrollingFrame? = nil
local tabButtons: { [ShopCopy.TabId]: TextButton } = {}
local menuButton: TextButton? = nil
local cardPriceRefs: { CardPriceRef } = {}
local serverLuckStatusLabel: TextLabel? = nil
local serverLuckFullShown: boolean? = nil
local serverLuckActiveShown: boolean? = nil

local priceCache: { [string]: number } = {}
local priceFetching: { [string]: boolean } = {}
local hookedPrompts: { [ProximityPrompt]: boolean } = {}
local petViewports: { [string]: ViewportFrame } = {} -- one cached ViewportFrame per pet (creatureId)

local refresh: () -> ()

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
		Thickness = thickness or 1.4,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	})
end

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextSize = math.max(props.TextSize or TEXT_MIN, TEXT_MIN)
	return make("TextLabel", props)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function serverNow(): number
	return math.floor(workspace:GetServerTimeNow())
end

local function isRestricted(): boolean?
	local raw = player:GetAttribute(Monetization.ATTR.randomRestricted)
	if type(raw) == "boolean" then
		return raw
	end
	return nil
end

local function priceCacheKey(entry: Monetization.Entry): string
	return entry.kind .. ":" .. tostring(entry.id)
end

local function setStatus(text: string, color: Color3)
	local lbl = statusLabel
	if not lbl then
		return
	end
	lbl.Text = text
	lbl.TextColor3 = color
	lbl.TextTransparency = 0
	local stamp = os.clock()
	lbl:SetAttribute("Stamp", stamp)
	if text ~= "" then
		task.delay(3, function()
			if lbl.Parent and lbl:GetAttribute("Stamp") == stamp then
				TweenService:Create(lbl, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
			end
		end)
	end
end

----------------------------------------------------------------------------
-- Live price fetching (cached, pcall; never calls GetProductInfo for id 0)
----------------------------------------------------------------------------
local function fetchLivePrice(entry: Monetization.Entry)
	if entry.id == 0 then
		return
	end
	local key = priceCacheKey(entry)
	if priceCache[key] ~= nil or priceFetching[key] then
		return
	end
	priceFetching[key] = true
	task.spawn(function()
		local infoType = if entry.kind == "pass" then Enum.InfoType.GamePass else Enum.InfoType.Product
		local ok, info: any = pcall(function()
			return MarketplaceService:GetProductInfo(entry.id, infoType)
		end)
		priceFetching[key] = nil
		local price = if ok and type(info) == "table" then info.PriceInRobux else nil
		if type(price) == "number" and price == price and price >= 0 then
			priceCache[key] = price
			if isOpen then
				local formatted = ShopCopy.priceText(price, entry.priceProposal)
				for _, ref in cardPriceRefs do
					if ref.entry.key == entry.key and ref.priceLabel.Parent then
						ref.priceLabel.Text = formatted
					end
				end
			end
		end
	end)
end

----------------------------------------------------------------------------
-- Context for ShopCopy (live luck, modifier odds, base income for coin packs)
----------------------------------------------------------------------------
local function buildContext(data: any, ownsPass: boolean): ShopCopy.OddsContext
	local now = serverNow()
	local rawEnds = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckEndsAt)
	local endsAt = if type(rawEnds) == "number" then rawEnds else 0
	local rawServerMult = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckMult)
	local serverMult = if endsAt > now
			and type(rawServerMult) == "number"
			and rawServerMult >= 1
		then rawServerMult
		else 1
	local groupMult = if player:GetAttribute("GroupMember") == true then 1 + Social.group.luck else 1

	local reactorLevel = if type(data) == "table" then EconomyRules.levelOf(data, "base", "luckReactor") else 0
	local infuserLevel = if type(data) == "table" then EconomyRules.levelOf(data, "base", "modifierInfuser") else 0
	local passLuckTotal = MonetizationRules.passTotal(data, "luck")

	local totals: BoostRules.Totals = {}
	local potionLuckMult = 1
	local baseIncomePerSec = 0

	if type(data) == "table" then
		if type(data.creatures) == "table" then
			local habitat = if type(data.habitat) == "table" then data.habitat else {}
			local placed = if type(habitat.placed) == "table" then habitat.placed else nil
			totals = BoostRules.totalsWith(
				data.creatures,
				placed,
				ExpansionRules.slotsFor(data),
				CompanionController.equipped(),
				CompanionController.slots()
			)
			-- Base online income/s without coin passes, timed potions, or events (§4d)
			local rawIncome = EconomyRules.incomePerSecond(data.creatures, placed)
			local researchIncome = ResearchRules.incomeMult(ResearchRules.effects(data))
			local cappedBoost = EconomyRules.capBoost(BoostRules.incomeMult(totals) * researchIncome)
			baseIncomePerSec = rawIncome * cappedBoost
		end
		if type(data.potions) == "table" then
			local fx = PotionRules.effects(PotionRules.normalize(data.potions), now)
			potionLuckMult = PotionRules.mult(fx, "luck")
		end
	end

	return {
		baseIncomePerSec = baseIncomePerSec,
		reactorLevel = reactorLevel,
		boostTotals = totals,
		passLuckTotal = passLuckTotal,
		potionLuckMult = potionLuckMult,
		serverLuckMult = serverMult,
		groupLuckMult = groupMult,
		infuserLevel = infuserLevel,
		ownsPass = ownsPass,
		serverLuckEndsAt = endsAt,
		now = now,
	}
end

----------------------------------------------------------------------------
-- Visual helpers per entry
----------------------------------------------------------------------------
local function entryStyle(entry: Monetization.Entry): (Color3, string?)
	if entry.kind == "pass" then
		for _, fx in entry.effects do
			if fx.kind == "luck" then
				return C.success, "L"
			elseif fx.kind == "coins" then
				return C.amber, "C"
			elseif fx.kind == "petSlots" or (fx.kind == "cosmetic" and fx.id == "PetTrail") then
				return C.buddy, "P"
			end
		end
		return C.cyan, "+"
	end
	for _, fx in entry.effects do
		if fx.kind == "potion" and type(fx.id) == "string" then
			local def = Potions.byId[fx.id]
			return if def then def.color else C.cyan, nil
		elseif fx.kind == "serverLuck" then
			return C.success, "x2"
		elseif fx.kind == "coinPack" then
			return C.amber, "$"
		end
	end
	return C.cyan, "*"
end

local function isServerLuckEntry(entry: Monetization.Entry): boolean
	for _, fx in entry.effects do
		if fx.kind == "serverLuck" then
			return true
		end
	end
	return false
end

----------------------------------------------------------------------------
-- Purchase prompt (client prompts MarketplaceService; server grants)
----------------------------------------------------------------------------
local function promptEntry(entry: Monetization.Entry)
	if entry.id == 0 then
		return
	end
	if not MonetizationRules.visibleFor(entry, isRestricted()) then
		refresh()
		return
	end
	local data = DataController.get()
	if entry.kind == "pass" and MonetizationRules.owns(data, entry.key) then
		refresh()
		return
	end
	if isServerLuckEntry(entry) then
		local endsAt = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckEndsAt)
		if MonetizationRules.serverLuckFull(entry, endsAt, serverNow()) then
			setStatus("Server Luck is full right now.", C.amber)
			refresh()
			return
		end
	end

	AudioController.play("Click")
	local ok, err = pcall(function()
		if entry.kind == "pass" then
			MarketplaceService:PromptGamePassPurchase(player, entry.id)
		else
			MarketplaceService:PromptProductPurchase(player, entry.id)
		end
	end)
	if not ok then
		warn("[ShopController] purchase prompt failed: " .. tostring(err))
		setStatus("Could not open Roblox checkout. Try again.", C.danger)
	end
end

----------------------------------------------------------------------------
-- Panel refresh
----------------------------------------------------------------------------
local function updateTabs()
	local restricted = isRestricted()
	for _, tab in ShopCopy.TABS do
		local btn = tabButtons[tab.id]
		if btn then
			local active = currentTab == tab.id
			btn.Text = ShopCopy.tabLabel(tab.id, restricted)
			btn.BackgroundColor3 = if active then C.cyan else C.inset
			btn.TextColor3 = if active then C.cyanDark else C.fg
		end
	end
end

----------------------------------------------------------------------------
-- PETS tab: one card per special pet (exact pet, real bonus, owned state)
----------------------------------------------------------------------------
local PET_CARD_H = 176
local PET_VP = 104

local function petViewport(def: Creatures.Creature): ViewportFrame
	local cached = petViewports[def.id]
	if cached then
		return cached
	end
	local vp: ViewportFrame = make("ViewportFrame", {
		Name = "PetViewport",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Ambient = Color3.fromRGB(205, 210, 225),
		LightColor = Color3.fromRGB(255, 255, 250),
		LightDirection = Vector3.new(-1, -1.4, -1),
	})
	local cam: Camera = make("Camera", { FieldOfView = 34, Parent = vp })
	vp.CurrentCamera = cam
	-- real model from Assets.Creatures, else the tinted Placeholder (VirtualGrid does the fallback)
	local m, centre, size = VirtualGrid.clonePreviewModel(def, 1)
	if m then
		local tanHalf = math.tan(math.rad(cam.FieldOfView / 2))
		local halfY = math.max(size.Y / 2, 0.25)
		local halfXZ = math.max(math.sqrt(size.X * size.X + size.Z * size.Z) / 2, 0.25)
		local dist = math.max(halfY / (0.8 * tanHalf), halfXZ / (0.8 * tanHalf)) + halfXZ * 0.3
		m:PivotTo(CFrame.Angles(0.08, 0.55, 0) * CFrame.new(-centre))
		cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.12, dist), Vector3.zero)
		m.Parent = vp
	end
	petViewports[def.id] = vp
	return vp
end

-- Cached viewports live inside the card list; detach them before the cards are destroyed.
local function detachPetViewports()
	for _, vp in petViewports do
		vp.Parent = nil
	end
end

local function destroyPetViewports()
	for id, vp in petViewports do
		vp:Destroy()
		petViewports[id] = nil
	end
end

local function buildPetCard(
	parent: ScrollingFrame,
	entry: Monetization.Entry,
	info: ShopCopy.PetInfo,
	layoutOrder: number,
	data: any
)
	local def = Creatures.byId[info.creatureId]
	local ownedCount = ShopCopy.petsOwned(if data then data.creatures else nil, info.creatureId)
	local card: Frame = make("Frame", {
		Name = entry.key,
		LayoutOrder = layoutOrder,
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, PET_CARD_H),
		Parent = parent,
	}, {
		corner(10),
		stroke(if ownedCount > 0 then C.success else C.buddy, if ownedCount > 0 then 0.35 else 0.65, 1.5),
	})

	local vpHolder: Frame = make("Frame", {
		Name = "Preview",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 12, 0.5, 0),
		Size = UDim2.fromOffset(PET_VP, PET_VP),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		Parent = card,
	}, { corner(12), stroke(C.buddy, 0.5, 1.5) })
	local vp = petViewport(def)
	vp.Size = UDim2.fromScale(1, 1)
	vp.Parent = vpHolder

	local textCol: Frame = make("Frame", {
		Name = "TextCol",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(PET_VP + 24, 10),
		Size = UDim2.new(1, -(PET_VP + 24 + BUY_BTN_W + 24), 1, -20),
		Parent = card,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	label({
		Name = "Title",
		LayoutOrder = 1,
		Text = info.name,
		Font = FONT_HEAVY,
		TextSize = 22,
		TextColor3 = C.fg,
		Size = UDim2.new(1, 0, 0, 26),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = textCol,
	})
	if info.bonusText ~= "" then
		label({
			Name = "Bonus",
			LayoutOrder = 2,
			Text = `Buddy bonus: {info.bonusText}`,
			Font = FONT,
			TextSize = TEXT_MIN,
			TextColor3 = C.buddy,
			TextWrapped = true,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.new(1, 0, 0, 20),
			Parent = textCol,
		})
	end
	label({
		Name = "Lore",
		LayoutOrder = 3,
		Text = info.lore,
		Font = FONT_BODY,
		TextSize = TEXT_MIN,
		TextColor3 = C.muted,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 20),
		Parent = textCol,
	})
	if ownedCount > 0 then
		label({
			Name = "OwnedCount",
			LayoutOrder = 4,
			Text = `OWNED ×{ownedCount}`,
			Font = FONT_HEAVY,
			TextSize = 18,
			TextColor3 = C.success,
			Size = UDim2.new(1, 0, 0, 22),
			Parent = textCol,
		})
	end
	label({
		Name = "WhereNote",
		LayoutOrder = 5,
		Text = ShopCopy.PET_WHERE_NOTE,
		Font = FONT_BODY,
		TextSize = TEXT_MIN,
		TextColor3 = C.muted,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 20),
		Parent = textCol,
	})

	-- Right column: (BUY ANOTHER caption), price button, honest note
	local right: Frame = make("Frame", {
		Name = "Buy",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(BUY_BTN_W, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		Parent = card,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	if ownedCount > 0 then
		label({
			Name = "Another",
			LayoutOrder = 1,
			Text = "BUY ANOTHER",
			Font = FONT_HEAVY,
			TextSize = TEXT_MIN,
			TextColor3 = C.success,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.new(1, 0, 0, 20),
			Parent = right,
		})
	end

	local cached = priceCache[priceCacheKey(entry)]
	fetchLivePrice(entry)
	local buyBtn: TextButton = make("TextButton", {
		Name = "BuyButton",
		LayoutOrder = 2,
		Size = UDim2.fromOffset(BUY_BTN_W, BUY_BTN_H),
		BackgroundColor3 = C.amber,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = ShopCopy.priceText(cached, entry.priceProposal),
		TextColor3 = C.amberDark,
		TextSize = 20,
		AutoButtonColor = true,
		Parent = right,
	}, {
		corner(10),
		stroke(Color3.fromRGB(255, 232, 168), 0.35, 1.5),
	})
	local scale: UIScale = make("UIScale", { Scale = 1, Parent = buyBtn })
	buyBtn.MouseButton1Down:Connect(function()
		scale.Scale = 0.94
		TweenService:Create(scale, POP, { Scale = 1 }):Play()
	end)
	buyBtn.Activated:Connect(function()
		promptEntry(entry)
	end)
	table.insert(cardPriceRefs, { entry = entry, priceLabel = buyBtn })

	label({
		Name = "Note",
		LayoutOrder = 3,
		Text = ShopCopy.PET_NOTE,
		Font = FONT_BODY,
		TextSize = TEXT_MIN,
		TextColor3 = C.muted,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 20),
		Parent = right,
	})
end

local function buildCard(
	parent: ScrollingFrame,
	entry: Monetization.Entry,
	layoutOrder: number,
	data: any,
	baseCtx: ShopCopy.OddsContext
)
	local petInfo = ShopCopy.petInfo(entry)
	if petInfo ~= nil then
		buildPetCard(parent, entry, petInfo, layoutOrder, data)
		return
	end
	local owned = entry.kind == "pass" and MonetizationRules.owns(data, entry.key)
	local ctx = table.clone(baseCtx)
	ctx.ownsPass = owned
	local desc = ShopCopy.description(entry, ctx)
	local oddsLine = ShopCopy.oddsLine(entry, ctx)

	local slStatus: ShopCopy.ServerLuckStatus? = nil
	if isServerLuckEntry(entry) then
		local endsAt = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckEndsAt)
		local mult = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckMult)
		local st = ShopCopy.serverLuckStatus(entry, endsAt, ctx.now or serverNow(), mult)
		slStatus = st
		serverLuckFullShown = st.full
		serverLuckActiveShown = st.active
	end

	local extraLine: string? = nil
	local extraColor = C.cyan
	if slStatus ~= nil then
		if slStatus.full and slStatus.reason then
			extraLine = slStatus.reason
			extraColor = C.amber
		elseif slStatus.active and slStatus.statusLine then
			extraLine = slStatus.statusLine
			extraColor = C.cyan
		end
	end

	local accent, glyph = entryStyle(entry)
	local cardH = 108
	if oddsLine ~= nil and extraLine ~= nil then
		cardH = 164
	elseif oddsLine ~= nil or extraLine ~= nil then
		cardH = 136
	end

	local card: Frame = make("Frame", {
		Name = entry.key,
		LayoutOrder = layoutOrder,
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, cardH),
		Parent = parent,
	}, {
		corner(10),
		stroke(if owned then C.success else accent, if owned then 0.35 else 0.65, 1.5),
	})

	-- Left accent bar
	make("Frame", {
		Name = "Accent",
		BackgroundColor3 = if owned then C.success else accent,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(0, 5, 1, -16),
		Parent = card,
	}, { corner(3) })

	-- Geometric badge icon (coloured bottle for potions, glyph for everything else)
	local isPotion = false
	local stat: string? = nil
	local tier: number? = nil
	for _, fx in entry.effects do
		if fx.kind == "potion" and type(fx.id) == "string" and Potions.byId[fx.id] then
			isPotion = true
			stat = Potions.byId[fx.id].stat
			tier = PotionIcon.tierOf(fx.id)
		end
	end
	-- Potions always use the generated bottle icon; passes, pets and coins keep uploaded art.
	local iconId = if isPotion then nil else ShopIcons[entry.key]
	local badge: Frame = make("Frame", {
		Name = "Icon",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 16, 0.5, 0),
		Size = UDim2.fromOffset(48, 48),
		BackgroundColor3 = accent,
		BackgroundTransparency = if iconId ~= nil then 1 else 0.82,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		corner(12),
	})
	if iconId == nil then
		stroke(accent, 0.3, 1.5).Parent = badge
	end
	if iconId ~= nil then
		-- Uploaded art is a rounded square with its own background: it fills the badge.
		make("ImageLabel", {
			Name = "IconImage",
			BackgroundTransparency = 1,
			Image = iconId,
			ScaleType = Enum.ScaleType.Fit,
			Size = UDim2.fromScale(1, 1),
			Parent = badge,
		})
	elseif glyph ~= nil then
		label({
			Text = glyph,
			Font = FONT_HEAVY,
			TextSize = 22,
			TextColor3 = accent,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			Parent = badge,
		})
	else
		PotionIcon.build(badge, accent, 36, stat, tier)
	end

	-- Text column (left of the action button)
	local textCol: Frame = make("Frame", {
		Name = "TextCol",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(76, 10),
		Size = UDim2.new(1, -(76 + BUY_BTN_W + 24), 1, -20),
		Parent = card,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			Padding = UDim.new(0, 4),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	label({
		Name = "Title",
		LayoutOrder = 1,
		Text = entry.name,
		Font = FONT_HEAVY,
		TextSize = 20,
		TextColor3 = C.fg,
		Size = UDim2.new(1, 0, 0, 24),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = textCol,
	})

	label({
		Name = "Description",
		LayoutOrder = 2,
		Text = desc,
		Font = FONT_BODY,
		TextSize = TEXT_MIN,
		TextColor3 = C.muted,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 20),
		Parent = textCol,
	})

	if oddsLine ~= nil then
		local oddsColor = if entry.key == "PotionModifier" then C.violet else C.success
		label({
			Name = "Odds",
			LayoutOrder = 3,
			Text = oddsLine,
			Font = FONT,
			TextSize = TEXT_MIN,
			TextColor3 = oddsColor,
			TextWrapped = true,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.new(1, 0, 0, 20),
			Parent = textCol,
		})
	end

	if extraLine ~= nil then
		local stLbl = label({
			Name = "Status",
			LayoutOrder = 4,
			Text = extraLine,
			Font = FONT,
			TextSize = TEXT_MIN,
			TextColor3 = extraColor,
			TextWrapped = true,
			AutomaticSize = Enum.AutomaticSize.Y,
			Size = UDim2.new(1, 0, 0, 20),
			Parent = textCol,
		})
		if slStatus ~= nil then
			serverLuckStatusLabel = stLbl
		end
	end

	-- Right side: Owned badge (Frame, not a fake button), Full disabled button, or Buy button
	if owned then
		local ownedBadge: Frame = make("Frame", {
			Name = "Owned",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(BUY_BTN_W, BUY_BTN_H),
			BackgroundColor3 = C.successBg,
			BorderSizePixel = 0,
			Parent = card,
		}, {
			corner(10),
			stroke(C.success, 0.25, 1.6),
		})
		label({
			Text = "OWNED",
			Font = FONT_HEAVY,
			TextSize = 20,
			TextColor3 = C.success,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			Parent = ownedBadge,
		})
		return
	end

	local isFull = slStatus ~= nil and slStatus.full
	if isFull then
		local fullBadge: Frame = make("Frame", {
			Name = "Full",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(BUY_BTN_W, BUY_BTN_H),
			BackgroundColor3 = C.disabled,
			BorderSizePixel = 0,
			Parent = card,
		}, {
			corner(10),
			stroke(C.amber, 0.55, 1.4),
		})
		label({
			Text = "FULL",
			Font = FONT_HEAVY,
			TextSize = 20,
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			Parent = fullBadge,
		})
		return
	end

	local cached = priceCache[priceCacheKey(entry)]
	local priceLabel = ShopCopy.priceText(cached, entry.priceProposal)
	fetchLivePrice(entry)

	local buyBtn: TextButton = make("TextButton", {
		Name = "Buy",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(BUY_BTN_W, BUY_BTN_H),
		BackgroundColor3 = C.amber,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = priceLabel,
		TextColor3 = C.amberDark,
		TextSize = 20,
		AutoButtonColor = true,
		Parent = card,
	}, {
		corner(10),
		stroke(Color3.fromRGB(255, 232, 168), 0.35, 1.5),
	})
	local scale: UIScale = make("UIScale", { Scale = 1, Parent = buyBtn })
	buyBtn.MouseButton1Down:Connect(function()
		scale.Scale = 0.94
		TweenService:Create(scale, POP, { Scale = 1 }):Play()
	end)
	buyBtn.Activated:Connect(function()
		promptEntry(entry)
	end)
	table.insert(cardPriceRefs, { entry = entry, priceLabel = buyBtn })
end

local function computeRenderKey(visible: { Monetization.Entry }, data: any, baseCtx: ShopCopy.OddsContext): string
	local parts: { string } = { currentTab, tostring(isRestricted()) }
	for _, entry in visible do
		local owned = entry.kind == "pass" and MonetizationRules.owns(data, entry.key)
		local ctx = table.clone(baseCtx)
		ctx.ownsPass = owned
		table.insert(parts, entry.key)
		table.insert(parts, if owned then "1" else "0")
		local pet = ShopCopy.petInfo(entry)
		if pet ~= nil then
			table.insert(parts, tostring(ShopCopy.petsOwned(if data then data.creatures else nil, pet.creatureId)))
		end
		table.insert(parts, ShopCopy.description(entry, ctx))
		table.insert(parts, ShopCopy.oddsLine(entry, ctx) or "")
		if isServerLuckEntry(entry) then
			local endsAt = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckEndsAt)
			local mult = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckMult)
			local st = ShopCopy.serverLuckStatus(entry, endsAt, baseCtx.now or serverNow(), mult)
			table.insert(parts, if st.full then "F" elseif st.active then "A" else "I")
		end
	end
	return table.concat(parts, "|")
end

local function tickLiveTimers()
	if not isOpen then
		return
	end
	local slEntry = Monetization.byKey.ServerLuck
	if currentTab == "potions" and slEntry and MonetizationRules.visibleFor(slEntry, isRestricted()) then
		local endsAt = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckEndsAt)
		local mult = ReplicatedStorage:GetAttribute(Monetization.ATTR.serverLuckMult)
		local st = ShopCopy.serverLuckStatus(slEntry, endsAt, serverNow(), mult)
		if st.full ~= serverLuckFullShown or st.active ~= serverLuckActiveShown then
			lastRenderKey = nil
			refresh()
			return
		end
		local lbl = serverLuckStatusLabel
		if lbl and lbl.Parent then
			if st.full and st.reason then
				lbl.Text = st.reason
			elseif st.active and st.statusLine then
				lbl.Text = st.statusLine
			end
		end
	end
	-- Re-check render key so an expiring luck potion updates odds lines without rebuilding when unchanged
	local data = DataController.get()
	local visible = ShopCopy.visibleEntries(currentTab, isRestricted())
	local baseCtx = buildContext(data, false)
	if computeRenderKey(visible, data, baseCtx) ~= lastRenderKey then
		refresh()
	end
end

function refresh()
	updateTabs()
	local scroll = rowsScroll
	if not (isOpen and scroll) then
		return
	end
	local data = DataController.get()
	local visible = ShopCopy.visibleEntries(currentTab, isRestricted())
	local baseCtx = buildContext(data, false)
	local key = computeRenderKey(visible, data, baseCtx)
	if key == lastRenderKey then
		return
	end
	lastRenderKey = key

	table.clear(cardPriceRefs)
	serverLuckStatusLabel = nil
	serverLuckFullShown = nil
	serverLuckActiveShown = nil
	detachPetViewports()
	for _, child in scroll:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end

	if #visible == 0 then
		label({
			Name = "Empty",
			Text = ShopCopy.emptyText(currentTab),
			Font = FONT_BODY,
			TextSize = 18,
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.new(1, 0, 0, 80),
			Parent = scroll,
		})
		return
	end

	for i, entry in visible do
		buildCard(scroll, entry, i, data, baseCtx)
	end
end

----------------------------------------------------------------------------
-- Panel lifecycle
----------------------------------------------------------------------------
local function close()
	if not isOpen then
		return
	end
	isOpen = false
	if guiTrove then
		guiTrove:Clean()
		guiTrove = nil
	end
	destroyPetViewports()
	if gui then
		gui:Destroy()
		gui = nil
	end
	statusLabel = nil
	rowsScroll = nil
	lastRenderKey = nil
	serverLuckStatusLabel = nil
	serverLuckFullShown = nil
	serverLuckActiveShown = nil
	table.clear(tabButtons)
	table.clear(cardPriceRefs)
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function buildPanel(): ScreenGui
	local trove = Trove.new()
	guiTrove = trove

	local sg: ScreenGui = make("ScreenGui", {
		Name = "Shop",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
	})
	PanelLayout.bindScale(sg, trove)

	-- Full-screen dimmed backdrop: swallows taps, never closes (PanelClose: X / Esc / B only)
	make("TextButton", {
		Name = "Backdrop",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = Color3.fromRGB(6, 10, 20),
		BackgroundTransparency = 0.42,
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
		make("UISizeConstraint", { MinSize = PANEL_MIN, MaxSize = PANEL_MAX }),
		corner(12),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.cyan, 0.35, 1.8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, PANEL_MIN, PANEL_MAX)

	-- Header
	label({
		Name = "Title",
		Text = "SHOP",
		Font = FONT_HEAVY,
		TextSize = 26,
		Size = UDim2.fromOffset(140, 32),
		Parent = panel,
	})
	label({
		Name = "Subtitle",
		Text = "OPTIONAL BOOSTS & SUPPORT",
		Font = FONT,
		TextSize = TEXT_MIN,
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(0, 32),
		Size = UDim2.new(0.55, 0, 0, 20),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})
	statusLabel = label({
		Name = "Status",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -64, 0, 14),
		Size = UDim2.new(0.45, -72, 0, 24),
		TextTruncate = Enum.TextTruncate.AtEnd,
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
		Parent = panel,
	}, { corner(10) })
	trove:Connect(closeBtn.Activated, function()
		AudioController.play("Click")
		close()
	end)
	PanelLayout.padHit(closeBtn, close)

	-- Tabs
	local tabsTop = 58
	local tabsFrame: Frame = make("Frame", {
		Name = "Tabs",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, tabsTop),
		Size = UDim2.new(1, 0, 0, TAB_H),
		Parent = panel,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	local restricted = isRestricted()
	local tabCount = #ShopCopy.TABS
	local totalPad = (tabCount - 1) * 8
	for i, tab in ShopCopy.TABS do
		local btn: TextButton = make("TextButton", {
			Name = "Tab_" .. tab.id,
			LayoutOrder = i,
			Size = UDim2.new(1 / tabCount, -math.ceil(totalPad / tabCount), 1, 0),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Font = FONT_HEAVY,
			Text = ShopCopy.tabLabel(tab.id, restricted),
			TextColor3 = C.fg,
			TextSize = 18,
			Parent = tabsFrame,
		}, { corner(8) })
		tabButtons[tab.id] = btn
		local function pick()
			if currentTab ~= tab.id then
				AudioController.play("Click")
				currentTab = tab.id
				refresh()
				if rowsScroll then
					rowsScroll.CanvasPosition = Vector2.zero
				end
			end
		end
		trove:Connect(btn.Activated, pick)
		PanelLayout.padHit(btn, pick, PanelLayout.MIN_HIT, "down")
	end

	-- Scrollable card list
	local footerH = 26
	local listTop = tabsTop + TAB_H + TAB_GAP
	rowsScroll = make("ScrollingFrame", {
		Name = "Items",
		Position = UDim2.fromOffset(0, listTop),
		Size = UDim2.new(1, 0, 1, -(listTop + footerH + 6)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = panel,
	}, {
		make("UIListLayout", {
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 2),
			PaddingBottom = UDim.new(0, 6),
			PaddingRight = UDim.new(0, 8),
		}),
	})

	-- Free-path footer note
	label({
		Name = "Footer",
		Text = ShopCopy.FOOTER_NOTE,
		Font = FONT_BODY,
		TextSize = TEXT_MIN,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, footerH),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})

	sg.Parent = player:WaitForChild("PlayerGui")
	return sg
end

function ShopController.open(tabId: ShopCopy.TabId?)
	if not isAtBase() then
		return
	end
	if tabId == "passes" or tabId == "pets" or tabId == "potions" or tabId == "coins" then
		currentTab = tabId
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildPanel()
	gui = sg
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
	setStatus("", C.muted)
	refresh()
end

function ShopController.close()
	close()
end

function ShopController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- HUD Shop button (top row, right of DAILY at X = 262)
----------------------------------------------------------------------------
local function buildMenuButton(trove: any)
	local sg: ScreenGui = make("ScreenGui", {
		Name = "ShopButton",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.PanelLow,
	})
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove)

	local btn: TextButton = make("TextButton", {
		Name = "ShopButton",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(MENU_BTN_X, 12),
		Size = UDim2.fromOffset(70, 70),
		Visible = false,
		Parent = sg,
	}, {
		corner(16),
		stroke(C.amber, 0.25, 1.8),
	})

	-- Geometric shopping bag icon
	local handle: Frame = make("Frame", {
		Name = "Handle",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		Size = UDim2.fromOffset(16, 10),
		BackgroundTransparency = 1,
		Parent = btn,
	}, {
		corner(6),
		stroke(C.amber, 0.05, 2.2),
	})
	handle.ZIndex = 2
	local bag: Frame = make("Frame", {
		Name = "Bag",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 15),
		Size = UDim2.fromOffset(30, 24),
		BackgroundColor3 = C.amber,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = btn,
	}, { corner(5) })
	make("TextLabel", {
		Name = "Star",
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = FONT_HEAVY,
		Text = "★",
		TextColor3 = C.amberDark,
		TextSize = 17,
		ZIndex = 4,
		Parent = bag,
	})
	label({
		Text = "SHOP",
		Font = FONT_HEAVY,
		TextSize = TEXT_MIN,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -3),
		Size = UDim2.new(1, -4, 0, 20),
		Parent = btn,
	})

	local s: UIScale = make("UIScale", { Scale = 1, Parent = btn })
	trove:Connect(btn.MouseButton1Down, function()
		s.Scale = 0.92
		TweenService:Create(s, POP, { Scale = 1 }):Play()
	end)
	trove:Connect(btn.Activated, function()
		AudioController.play("Click")
		if isOpen then
			close()
		else
			ShopController.open()
		end
	end)

	menuButton = btn
	sg.Parent = player:WaitForChild("PlayerGui")
end

local function refreshMenuButton()
	local btn = menuButton
	local show = isAtBase() and not ModalState.isCovered()
	if btn and btn.Visible ~= show then
		btn.Visible = show
	end
end

----------------------------------------------------------------------------
-- Shop Kiosk ProximityPrompt hook (Workspace.Base.ShopKiosk / player's plot)
----------------------------------------------------------------------------
local function hookPrompt(prompt: ProximityPrompt)
	if not hookedPrompts[prompt] then
		hookedPrompts[prompt] = true
		prompt.Triggered:Connect(function()
			if PlotLocator.owns(prompt) then
				ShopController.open()
			end
		end)
		prompt.Destroying:Once(function()
			hookedPrompts[prompt] = nil
		end)
	end
	local want = isAtBase() and PlotLocator.owns(prompt)
	if prompt.Enabled ~= want then
		prompt.Enabled = want
	end
end

local function refreshPrompts()
	local atBase = isAtBase()
	for prompt in hookedPrompts do
		if not prompt.Parent then
			hookedPrompts[prompt] = nil
		else
			local want = atBase and PlotLocator.owns(prompt)
			if prompt.Enabled ~= want then
				prompt.Enabled = want
			end
		end
	end
end

local function isOwnShopPrompt(inst: Instance): boolean
	if not (inst:IsA("ProximityPrompt") and inst.Name == PROMPT_NAME) then
		return false
	end
	local part = inst.Parent
	local kiosk = if part and part.Name == PROMPT_PART_NAME then part.Parent else nil
	return kiosk ~= nil and kiosk.Name == KIOSK_NAME and PlotLocator.owns(inst)
end

local function isOwnShopContainer(inst: Instance): boolean
	if inst.Name == KIOSK_NAME then
		return PlotLocator.owns(inst)
	end
	if inst.Name == PROMPT_PART_NAME then
		local parent = inst.Parent
		return parent ~= nil and parent.Name == KIOSK_NAME and PlotLocator.owns(inst)
	end
	return false
end

local function scanKiosk()
	local root = PlotLocator.root()
	if not root then
		return
	end
	local kiosk = root:FindFirstChild(KIOSK_NAME)
	local part = if kiosk then kiosk:FindFirstChild(PROMPT_PART_NAME) else nil
	local prompt = if part then part:FindFirstChild(PROMPT_NAME) else nil
	if prompt and prompt:IsA("ProximityPrompt") then
		hookPrompt(prompt)
	end
end

----------------------------------------------------------------------------
-- Start
----------------------------------------------------------------------------
function ShopController.start()
	buildMenuButton(Trove.new())
	ModalState.Changed:Connect(refreshMenuButton)
	refreshMenuButton()

	-- Hook ShopKiosk.Prompt.ShopPrompt now if present, and whenever it appears later.
	-- The Studio prompt is saved with Enabled = false (v614), so hookPrompt enables it
	-- on the player's own plot at the base.
	scanKiosk()
	PlotLocator.Changed:Connect(function()
		scanKiosk()
		refreshPrompts()
	end)
	workspace.DescendantAdded:Connect(function(inst: Instance)
		if isOwnShopPrompt(inst) then
			hookPrompt(inst :: ProximityPrompt)
		elseif isOwnShopContainer(inst) then
			scanKiosk()
		end
	end)

	-- Base visibility + 1 s live refresh for Server Luck countdown / potion expiry while open
	task.spawn(function()
		local ticks = 0
		while true do
			task.wait(0.25)
			ticks += 1
			refreshMenuButton()
			refreshPrompts()
			if isOpen and not isAtBase() then
				close()
			elseif isOpen and ticks % 4 == 0 then
				tickLiveTimers()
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
			refresh()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if not isOpen then
			return
		end
		if key == "passes" then
			setStatus("Pass unlocked!", C.success)
			refresh()
		elseif
			key == "potions"
			or key == "coins"
			or key == "creatures"
			or key == "habitat"
			or key == "companions"
			or key == "upgrades"
			or key == "research"
			or key == "expansions"
		then
			refresh()
		end
	end)

	-- Live attribute updates: PolicyService restriction, GroupMember, and Server Luck
	player:GetAttributeChangedSignal(Monetization.ATTR.randomRestricted):Connect(function()
		if isOpen then
			refresh()
		end
	end)
	player:GetAttributeChangedSignal("GroupMember"):Connect(function()
		if isOpen then
			refresh()
		end
	end)
	ReplicatedStorage:GetAttributeChangedSignal(Monetization.ATTR.serverLuckEndsAt):Connect(function()
		if isOpen then
			tickLiveTimers()
		end
	end)
	ReplicatedStorage:GetAttributeChangedSignal(Monetization.ATTR.serverLuckMult):Connect(function()
		if isOpen then
			tickLiveTimers()
		end
	end)
	Net.on("ServerLuckStarted", function()
		if isOpen then
			tickLiveTimers()
		end
	end)
end

return ShopController
