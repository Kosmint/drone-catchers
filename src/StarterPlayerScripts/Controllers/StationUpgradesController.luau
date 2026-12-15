--!strict
-- StationUpgradesController (Stage 6 #237): the Modifier Infuser and Luck Reactor stations
-- (plan/00_GAME_DESIGN.md §5, plan/02_CONTENT.md §3). Same Mission Control look as the Workshop.
--   * Walk up to the station's `Prompt` on the player's own plot -> panel:
--       Infuser: modifier chance now / next level, cost, the modifiers you've found as chips
--       Reactor: luck x now / next level, cost
--     BUY invokes BuyUpgrade("base", id); the server prices, gates (StationRules unlock) and applies.
--   * Locked (best altitude below the Edge of Space): grey shade + "Unlocks at Edge of Space"
--     banner on the station; the panel still opens and shows the hint, BUY stays locked.
--   * `Core` level visuals (client only, from data): the Infuser slowly cycles through the found
--     modifiers' colours (2.5 s fade + 1.5 s hold per colour, never flashing); the Reactor core
--     grows and brightens with its level.
-- Studio (lead): Workspace.Base.ModifierInfuser / .LuckReactor Models with parts `Prompt`, `Sign`,
-- `Core` and an `Entrance` attachment.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local Modifiers = require(Shared.Config.Modifiers)
local ModifierGrid = require(Shared.ModifierGrid)
local Upgrades = require(Shared.Config.Upgrades)
local BoostRules = require(Shared.BoostRules)
local EconomyRules = require(Shared.EconomyRules)
local ExpansionRules = require(Shared.ExpansionRules)
local PotionRules = require(Shared.PotionRules)
local Rarities = require(Shared.Config.Rarities)
local Rifts = require(Shared.Config.Rifts)
local RiftOddsView = require(Shared.RiftOddsView)
local StationRules = require(Shared.StationRules)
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
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)
local StationBillboard = require(Controllers.StationBillboard)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local StationUpgradesController = {}

-- Mission Control palette (matches HUD / Hangar / Workshop)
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
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium
local TEXT_MIN = 17 -- smallest logical text size (x0.65 phone scale = 11 real px)

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FLASH_OUT = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GROW = TweenInfo.new(0.8, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local COLOUR_FADE = 2.5 -- seconds of fade between two modifier colours (>= 2 s, no flashing)
local COLOUR_HOLD = 1.5 -- seconds each colour is held
local IDLE_COLOUR = Color3.fromRGB(120, 140, 175) -- Infuser core with no modifiers found yet
local REACTOR_GROW = 0.6 -- the reactor core is (1 + REACTOR_GROW) x its Studio size at max level

type StationDef = {
	id: string,
	upgradeId: string,
	subtitle: string,
	statTitle: string,
	accent: Color3,
}

local DEFS: { StationDef } = {
	{
		id = "ModifierInfuser",
		upgradeId = "modifierInfuser",
		subtitle = "STATION // MODIFIER INFUSION",
		statTitle = "MODIFIER CHANCE PER CATCH",
		accent = Color3.fromRGB(196, 130, 255),
	},
	{
		id = "LuckReactor",
		upgradeId = "luckReactor",
		subtitle = "STATION // LUCK REACTOR",
		statTitle = "REACTOR + CREATURES",
		accent = Color3.fromRGB(102, 232, 156),
	},
}

type OddsRow = { base: TextLabel, now: TextLabel, tag: TextLabel }

type OddsView = {
	luck: TextLabel,
	rows: { OddsRow },
	setView: (boolean) -> (), -- UPGRADE / RIFT ODDS toggle
	shown: string, -- what the labels currently show; refreshOdds rewrites only when it changes
}

type Panel = {
	gui: ScreenGui,
	trove: any,
	scale: UIScale,
	card: Frame,
	cardStroke: UIStroke,
	coins: TextLabel,
	level: TextLabel,
	value: TextLabel,
	nextLine: TextLabel,
	barFill: Frame,
	chips: ScrollingFrame,
	chipsHint: TextLabel,
	cost: TextLabel,
	buy: TextButton,
	status: TextLabel,
	odds: OddsView?, -- Reactor only (Stage 11 #513)
}

type StationHook = {
	def: StationDef,
	model: Model,
	part: BasePart,
	prompt: ProximityPrompt,
	banner: BillboardGui,
	shade: Highlight,
}

type CoreHook = {
	def: StationDef,
	part: BasePart,
	baseSize: Vector3,
	light: PointLight,
	shownLevel: number?,
}

type BuyResult = { ok: boolean, level: number?, cost: number?, reason: string? }

local defById: { [string]: StationDef } = {}
for _, d in DEFS do
	defById[d.id] = d
end

local panels: { [string]: Panel } = {}
local openId: string? = nil
local statusGen: { [string]: number } = {}
local statusPending: { [string]: boolean } = {} -- a timed status is showing; refresh leaves it alone
local shownChips: { [string]: string } = {} -- found-modifier list the chips were built for
local buying: { [string]: boolean } = {}
local stationHooks: { StationHook } = {}
local coreHooks: { CoreHook } = {}
local hookedPrompt: { [BasePart]: boolean } = {}
local hookedCore: { [BasePart]: boolean } = {}

----------------------------------------------------------------------------
-- helpers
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

local function label(props: { [string]: any }): TextLabel
	props.BackgroundTransparency = 1
	props.Font = props.Font or FONT
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return make("TextLabel", props)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function levelOf(data: any, def: StationDef): number
	return if data then EconomyRules.levelOf(data, "base", def.upgradeId) else 0
end

local function upgradeOf(def: StationDef): Upgrades.Upgrade
	return Upgrades.base[def.upgradeId]
end

local function chanceText(c: number): string
	local oneIn = if c > 0 then math.floor(1 / c + 0.5) else 0
	return ("%.1f%%  (1 in %d)"):format(c * 100, oneIn)
end

local function luckText(l: number): string
	return ("x%.2f"):format(l)
end

-- current and next-level stat text for the panel
local function statTexts(def: StationDef, data: any): (string, string)
	if def.id == "ModifierInfuser" then
		local now, nxt = StationRules.modifierChance(data)
		return chanceText(now), chanceText(nxt)
	end
	local now, nxt = StationRules.luck(data)
	return luckText(now), luckText(nxt)
end

-- The luck ExpeditionService snapshots at launch (reactor + aquarium/buddy + luck potion, capped).
-- Returns (luck, reactorOnly): reactorOnly when the creature data isn't here yet.
local function launchLuck(data: any): (number, boolean)
	local lvl = levelOf(data, defById.LuckReactor)
	if type(data) ~= "table" or type(data.creatures) ~= "table" then
		return BoostRules.luck(lvl, {}), true
	end
	local habitat = if type(data.habitat) == "table" then data.habitat else {}
	local placed = if type(habitat.placed) == "table" then habitat.placed else nil
	local totals = BoostRules.totalsWith(
		data.creatures,
		placed,
		ExpansionRules.slotsFor(data),
		CompanionController.equipped(),
		CompanionController.slots()
	)
	local fx = PotionRules.effects(PotionRules.normalize(data.potions), math.floor(workspace:GetServerTimeNow()))
	return BoostRules.luck(lvl, totals, PotionRules.mult(fx, "luck")), false
end

-- Rift Odds rows: text only changes when the luck (or a potion running out) changes the numbers.
local function refreshOdds(p: Panel, data: any)
	local o = p.odds
	if not o then
		return
	end
	local luck, reactorOnly = launchLuck(data)
	local rows = RiftOddsView.rows(Rifts.list, luck, Rifts.MIN_ODDS)
	local text = ("Launch luck ×%.2f %s"):format(
		luck,
		if reactorOnly then "(reactor only)" else "(reactor + creatures + potion)"
	)
	local parts = { text }
	for _, r in rows do
		table.insert(parts, r.now)
	end
	local key = table.concat(parts, "|")
	if o.shown == key then
		return
	end
	o.shown = key
	o.luck.Text = text
	for i, r in rows do
		local v = o.rows[i]
		if v then
			v.base.Text = r.base
			v.now.Text = r.now
			v.now.TextColor3 = if r.better then C.success else C.muted
			v.tag.Visible = not r.available
		end
	end
end

local function friendlyReason(def: StationDef, reason: string?): string
	if reason == "not_on_plot" then
		return "Go back to your base to do this!"
	elseif reason == "coins" then
		return "Not enough coins"
	elseif reason == "max" then
		return "MAX"
	elseif reason == "busy" then
		return "Land first"
	elseif reason == "locked" then
		return StationRules.lockedHint(def.id)
	end
	return "Unavailable"
end

local function defaultStatus(def: StationDef, unlocked: boolean): (string, Color3)
	if not unlocked then
		return StationRules.lockedHint(def.id), C.amber
	elseif def.id == "ModifierInfuser" then
		return "More modifiers = shinier, more valuable creatures", C.muted
	end
	return "Luck makes Rare and rarer creatures appear more often", C.muted
end

local function setStatus(def: StationDef, text: string, color: Color3, resetAfter: number?)
	local p = panels[def.id]
	if not p then
		return
	end
	local gen = (statusGen[def.id] or 0) + 1
	statusGen[def.id] = gen
	p.status.Text = text
	p.status.TextColor3 = color
	statusPending[def.id] = resetAfter ~= nil
	if resetAfter then
		task.delay(resetAfter, function()
			local panel = panels[def.id]
			if statusGen[def.id] == gen and panel then
				statusPending[def.id] = nil
				local t, col = defaultStatus(def, StationRules.unlocked(DataController.get(), def.id))
				panel.status.Text = t
				panel.status.TextColor3 = col
			end
		end)
	end
end

----------------------------------------------------------------------------
-- panel refresh
----------------------------------------------------------------------------
local function refreshChips(def: StationDef, p: Panel, data: any)
	local found: { string } = if def.id == "ModifierInfuser" then StationRules.foundModifiers(data) else {}
	local key = table.concat(found, ",")
	if shownChips[def.id] == key then
		return
	end
	shownChips[def.id] = key
	for _, c in p.chips:GetChildren() do
		if c:IsA("Frame") then
			c:Destroy()
		end
	end
	if def.id ~= "ModifierInfuser" then
		p.chipsHint.Text = ("+%d%% luck per level  |  creature luck boosts add on top"):format(
			math.floor(((upgradeOf(def).value(1) - 1) * 100) + 0.5)
		)
		return
	end
	local have, total = ModifierGrid.counts(found)
	p.chipsHint.Text = if have == 0
		then ("MODIFIERS FOUND  0 / %d  |  catch creatures with modifiers to light them up"):format(total)
		else ("MODIFIERS FOUND  %d / %d"):format(have, total)
	for i, cell in ModifierGrid.cells(found) do
		local chip: Frame = make("Frame", {
			Name = cell.id,
			LayoutOrder = i,
			BackgroundColor3 = C.panelBot,
			BackgroundTransparency = if cell.found then 0 else 0.55,
			BorderSizePixel = 0,
			ClipsDescendants = true,
			ZIndex = 5,
			Parent = p.chips,
		}, { corner(8), stroke(if cell.found then cell.color else C.muted, if cell.found then 0.15 else 0.7, 1.4) })
		if cell.found then
			make("Frame", {
				Name = "Bar",
				Position = UDim2.fromOffset(0, 0),
				Size = UDim2.new(1, 0, 0, 3),
				BackgroundColor3 = cell.color,
				BorderSizePixel = 0,
				ZIndex = 6,
				Parent = chip,
			})
		end
		label({
			Name = "Name",
			Text = if cell.found then cell.name else "?",
			Font = FONT,
			TextSize = 12,
			TextColor3 = if cell.found then C.fg else C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(3, 0),
			Size = UDim2.new(1, -6, 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 6,
			Parent = chip,
		})
	end
end

local function refresh(def: StationDef)
	local p = panels[def.id]
	if not p then
		return
	end
	local data = DataController.get()
	local unlocked = StationRules.unlocked(data, def.id)
	local u = upgradeOf(def)
	local coins = if data and type(data.coins) == "number" then data.coins else 0
	p.coins.Text = NumberFormat.coins(coins, true)

	local lvl = levelOf(data, def)
	local nowText, nextText = statTexts(def, data)
	p.value.Text = nowText
	p.level.Text = ("Lv %d / %d"):format(lvl, u.maxLevel)
	p.barFill.Size = UDim2.fromScale(math.clamp(lvl / u.maxLevel, 0, 1), 1)
	refreshChips(def, p, data)
	refreshOdds(p, data)

	local q = if data then EconomyRules.quote(data, "base", def.upgradeId) else nil
	local isMax = q ~= nil and q.reason == "max"
	if isMax then
		p.nextLine.Text = "Maxed out!"
		p.nextLine.TextColor3 = C.success
		p.cost.Text = "MAX"
		p.cost.TextColor3 = C.muted
	else
		p.nextLine.Text = ("Next Lv %d:  %s"):format(lvl + 1, nextText)
		p.nextLine.TextColor3 = C.fg
		p.cost.Text = if q then NumberFormat.coins(q.cost, true) else "-"
		p.cost.TextColor3 = if q and q.reason == "coins" then C.danger else C.amber
	end

	local btn = p.buy
	local function setBtn(text: string, bg: Color3, fg: Color3, active: boolean)
		btn.Text = text
		btn.BackgroundColor3 = bg
		btn.TextColor3 = fg
		btn.AutoButtonColor = active
	end
	if not q or buying[def.id] then
		setBtn("...", C.disabled, C.muted, false)
	elseif not unlocked then
		setBtn("LOCKED", C.disabled, C.amber, false)
	elseif not isAtBase() then
		setBtn("LAND FIRST", C.disabled, C.amber, false)
	elseif isMax then
		setBtn("MAX", C.disabled, C.muted, false)
	elseif not q.ok then
		setBtn(friendlyReason(def, q.reason), C.disabled, if q.reason == "coins" then C.danger else C.muted, false)
	else
		setBtn("BUY", def.accent, C.cyanDark, true)
	end
	if not statusPending[def.id] then
		local t, col = defaultStatus(def, unlocked)
		p.status.Text = t
		p.status.TextColor3 = col
	end
end

local function flash(def: StationDef)
	local p = panels[def.id]
	if not p then
		return
	end
	p.scale.Scale = 0.97
	TweenService:Create(p.scale, POP, { Scale = 1 }):Play()
	p.cardStroke.Color = def.accent
	p.cardStroke.Transparency = 0
	TweenService:Create(p.cardStroke, FLASH_OUT, { Transparency = 0.6 }):Play()
end

local function onBuy(def: StationDef)
	if buying[def.id] then
		return
	end
	local data = DataController.get()
	if not StationRules.unlocked(data, def.id) then
		setStatus(def, friendlyReason(def, "locked"), C.amber, 3)
		return
	end
	if not isAtBase() then
		setStatus(def, friendlyReason(def, "busy"), C.amber, 2.5)
		return
	end
	if data then
		local q = EconomyRules.quote(data, "base", def.upgradeId)
		if not q.ok then
			setStatus(def, friendlyReason(def, q.reason), if q.reason == "coins" then C.danger else C.muted, 2.5)
			return
		end
	end
	buying[def.id] = true
	refresh(def)
	task.spawn(function()
		local ok, res = pcall(Net.invoke, "BuyUpgrade", "base", def.upgradeId)
		buying[def.id] = nil
		if ok and typeof(res) == "table" then
			local r = res :: BuyResult
			if r.ok then
				flash(def)
				AudioController.play("Click")
				setStatus(def, ("%s Lv %d!"):format(upgradeOf(def).name, r.level or 0), C.success, 2.5)
			else
				setStatus(def, friendlyReason(def, r.reason), if r.reason == "coins" then C.danger else C.amber, 3)
			end
		else
			setStatus(def, "Upgrade failed. Try again.", C.danger, 3)
		end
		refresh(def)
	end)
end

----------------------------------------------------------------------------
-- panel build / open / close
----------------------------------------------------------------------------
local function close()
	local id = openId
	if not id then
		return
	end
	openId = nil
	local p = panels[id]
	if p then
		p.gui.Enabled = false
		if p.odds then
			p.odds.setView(false)
		end
	end
	BaseEvents.StationClosed:Fire(id)
end

local function buildPanel(def: StationDef): Panel
	local trove = Trove.new()
	local station = Base.stationById[def.id]
	local u = upgradeOf(def)
	local sg: ScreenGui = trove:Add(make("ScreenGui", {
		Name = def.id .. "UI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	}))
	-- the panel scale rule + safe area (PanelLayout, phone test K3)
	PanelLayout.bindScale(sg, trove)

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

	-- 640x490 logical px (Luck Reactor +40 for its tabs): both badge rows (100 px) fit under the
	-- 246 px header/body and above the 104 px status/cost/BUY block, so the grid doesn't scroll
	local panelH = if def.id == "LuckReactor" then 530 else 490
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
		make("UISizeConstraint", { MinSize = Vector2.new(480, panelH), MaxSize = Vector2.new(640, panelH) }),
		corner(12),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
		stroke(def.accent, 0.35, 1.8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 14),
			PaddingBottom = UDim.new(0, 14),
			PaddingLeft = UDim.new(0, 18),
			PaddingRight = UDim.new(0, 18),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(480, panelH), Vector2.new(640, panelH)) -- always inside the safe area (phone test K3)
	local scale: UIScale = make("UIScale", { Scale = 1, Parent = panel })

	-- header (68 px tall so the close button stays >= 44 px on phones)
	local header: Frame = make("Frame", {
		Name = "Header",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 68),
		ZIndex = 3,
		Parent = panel,
	})
	label({
		Name = "Subtitle",
		Text = def.subtitle,
		TextSize = 12,
		TextColor3 = def.accent,
		Position = UDim2.fromOffset(0, 6),
		Size = UDim2.new(1, -240, 0, 16),
		ZIndex = 4,
		Parent = header,
	})
	label({
		Name = "Title",
		Text = string.upper(if station then station.name else u.name),
		Font = FONT_HEAVY,
		TextSize = 26,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, -240, 0, 32),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
		Parent = header,
	})
	local pill: Frame = make("Frame", {
		Name = "CoinsPill",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -80, 0.5, 0),
		Size = UDim2.fromOffset(150, 42),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = header,
	}, { corner(8), stroke(C.amber, 0.55, 1.2) })
	local coins = label({
		Name = "Coins",
		Text = "0 COINS",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = pill,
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
	}, { corner(10), stroke(def.accent, 0.65, 1.2) })
	trove:Connect(closeBtn.Activated, close)

	-- Reactor has an UPGRADE | RIFT ODDS toggle (34 px + 6 gap) under the header: push the body down
	local bodyY = if def.id == "LuckReactor" then 40 else 0

	-- stat card: current value, level bar, next level
	local cardStroke = stroke(def.accent, 0.6, 1.4)
	local card: Frame = make("Frame", {
		Name = "Stat",
		Position = UDim2.fromOffset(0, 76 + bodyY),
		Size = UDim2.new(1, 0, 0, 128),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		cardStroke,
		make("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
		}),
	})
	label({
		Name = "StatTitle",
		Text = def.statTitle,
		TextSize = 12,
		TextColor3 = C.muted,
		Size = UDim2.new(0.6, 0, 0, 16),
		ZIndex = 4,
		Parent = card,
	})
	local level = label({
		Name = "Level",
		Text = "Lv 0 / " .. u.maxLevel,
		TextSize = 14,
		TextColor3 = def.accent,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.new(0.4, 0, 0, 16),
		ZIndex = 4,
		Parent = card,
	})
	local value = label({
		Name = "Value",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 34,
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(1, 0, 0, 40),
		ZIndex = 4,
		Parent = card,
	})
	local bar: Frame = make("Frame", {
		Name = "Bar",
		Position = UDim2.fromOffset(0, 66),
		Size = UDim2.new(1, 0, 0, 8),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = card,
	}, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local barFill: Frame = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = def.accent,
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = bar,
	}, { make("UICorner", { CornerRadius = UDim.new(1, 0) }) })
	local nextLine = label({
		Name = "Next",
		Text = "",
		Font = FONT,
		TextSize = 15,
		Position = UDim2.fromOffset(0, 82),
		Size = UDim2.new(1, 0, 0, 24),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
		Parent = card,
	})

	-- found modifiers (Infuser) / how luck works (Reactor)
	local chipsHint = label({
		Name = "ChipsHint",
		Text = "",
		TextSize = 12,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(2, 220 + bodyY),
		Size = UDim2.new(1, -4, 0, 16),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 3,
		Parent = panel,
	})
	-- 14 cells, 7 per row; fills the space down to the status line and scrolls (vertical only) if short
	local chips: ScrollingFrame = make("ScrollingFrame", {
		Name = "Chips",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 246 + bodyY),
		Size = UDim2.new(1, 0, 1, -(246 + bodyY) - 104),
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = def.accent,
		ElasticBehavior = Enum.ElasticBehavior.Never,
		ZIndex = 3,
		Parent = panel,
	}, {
		make("UIGridLayout", {
			CellSize = UDim2.new(1 / 7, -8, 0, 44), -- always 7 per row
			CellPadding = UDim2.fromOffset(8, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		make(
			"UIPadding",
			{ PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 2), PaddingRight = UDim.new(0, 2) }
		),
	})

	-- Reactor: Rift Odds get their own view (UPGRADE | RIFT ODDS toggle swaps the body); text stays
	-- >= TEXT_MIN so it reads on phones, and the 9 rows scroll if the body is short.
	local odds: OddsView? = nil
	if def.id == "LuckReactor" then
		local function tabButton(text: string, x: number): TextButton
			return make("TextButton", {
				Name = text,
				Text = text,
				Font = FONT_HEAVY,
				TextSize = TEXT_MIN,
				TextColor3 = C.fg,
				BackgroundColor3 = C.inset,
				BorderSizePixel = 0,
				AutoButtonColor = true,
				Position = UDim2.fromOffset(x, 76),
				Size = UDim2.fromOffset(180, 34),
				ZIndex = 4,
				Parent = panel,
			}, { corner(8), stroke(def.accent, 0.6, 1.2) })
		end
		local tabUpgrade = tabButton("UPGRADE", 0)
		local tabOdds = tabButton("RIFT ODDS", 188)
		local body: Frame = make("Frame", {
			Name = "RiftOdds",
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, 116),
			Size = UDim2.new(1, 0, 0, 186),
			Visible = false,
			ZIndex = 3,
			Parent = panel,
		})
		local luckLabel = label({
			Name = "Luck",
			Text = "",
			TextSize = TEXT_MIN,
			TextColor3 = def.accent,
			Size = UDim2.new(1, 0, 0, 24),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 4,
			Parent = body,
		})
		local scroll: ScrollingFrame = make("ScrollingFrame", {
			Name = "Rows",
			BackgroundColor3 = C.inset,
			BackgroundTransparency = 0.3,
			BorderSizePixel = 0,
			Position = UDim2.fromOffset(0, 28),
			Size = UDim2.new(1, 0, 1, -28),
			CanvasSize = UDim2.new(),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollBarThickness = 5,
			ScrollBarImageColor3 = def.accent,
			ElasticBehavior = Enum.ElasticBehavior.Never,
			ZIndex = 3,
			Parent = body,
		}, {
			corner(8),
			make("UIListLayout", { SortOrder = Enum.SortOrder.LayoutOrder, Padding = UDim.new(0, 2) }),
			make("UIPadding", {
				PaddingLeft = UDim.new(0, 8),
				PaddingRight = UDim.new(0, 10),
				PaddingTop = UDim.new(0, 3),
				PaddingBottom = UDim.new(0, 3),
			}),
		})
		local rows: { OddsRow } = {}
		for i, rift in Rifts.list do
			local rar = Rarities.byId[rift.rarity]
			local rarColour = if rar then rar.color else C.muted
			local row: Frame = make("Frame", {
				Name = rift.id,
				LayoutOrder = i,
				BackgroundTransparency = 1,
				Size = UDim2.new(1, 0, 0, 26),
				ZIndex = 4,
				Parent = scroll,
			})
			local accent: Frame = make("Frame", {
				Name = "Accent",
				Size = UDim2.new(0, 4, 1, -4),
				Position = UDim2.fromOffset(0, 2),
				BackgroundColor3 = rarColour,
				BorderSizePixel = 0,
				ZIndex = 5,
				Parent = row,
			}, { corner(2) })
			if rar and rar.color2 then
				make("UIGradient", { Rotation = 90, Color = ColorSequence.new(rar.color, rar.color2), Parent = accent })
			end
			label({
				Name = "Name",
				Text = rift.name,
				TextSize = TEXT_MIN,
				TextColor3 = C.fg,
				Position = UDim2.fromOffset(10, 0),
				Size = UDim2.new(0.26, -10, 1, 0),
				TextTruncate = Enum.TextTruncate.AtEnd,
				ZIndex = 5,
				Parent = row,
			})
			local base = label({
				Name = "Base",
				Text = "",
				Font = FONT_BODY,
				TextSize = TEXT_MIN,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Right,
				Position = UDim2.fromScale(0.26, 0),
				Size = UDim2.fromScale(0.17, 1),
				ZIndex = 5,
				Parent = row,
			})
			label({
				Text = "→",
				TextSize = TEXT_MIN,
				TextColor3 = C.muted,
				TextXAlignment = Enum.TextXAlignment.Center,
				Position = UDim2.fromScale(0.43, 0),
				Size = UDim2.fromScale(0.06, 1),
				ZIndex = 5,
				Parent = row,
			})
			local now = label({
				Name = "Now",
				Text = "",
				TextSize = TEXT_MIN,
				TextColor3 = C.muted,
				Position = UDim2.fromScale(0.5, 0),
				Size = UDim2.fromScale(0.2, 1),
				ZIndex = 5,
				Parent = row,
			})
			local tag = label({
				Name = "Tag",
				Text = "No creatures yet",
				Font = FONT_BODY,
				TextSize = TEXT_MIN,
				TextColor3 = C.muted,
				TextTransparency = 0.35,
				TextXAlignment = Enum.TextXAlignment.Right,
				Position = UDim2.fromScale(0.7, 0),
				Size = UDim2.fromScale(0.3, 1),
				TextTruncate = Enum.TextTruncate.AtEnd,
				ZIndex = 5,
				Parent = row,
			})
			rows[i] = { base = base, now = now, tag = tag }
		end
		local function setView(showOdds: boolean)
			card.Visible = not showOdds
			chipsHint.Visible = not showOdds
			chips.Visible = not showOdds
			body.Visible = showOdds
			tabUpgrade.BackgroundColor3 = if showOdds then C.inset else def.accent
			tabUpgrade.TextColor3 = if showOdds then C.fg else C.cyanDark
			tabOdds.BackgroundColor3 = if showOdds then def.accent else C.inset
			tabOdds.TextColor3 = if showOdds then C.cyanDark else C.fg
			if showOdds then
				scroll.CanvasPosition = Vector2.zero
			end
		end
		trove:Connect(tabUpgrade.Activated, function()
			setView(false)
		end)
		trove:Connect(tabOdds.Activated, function()
			setView(true)
		end)
		setView(false)
		odds = { luck = luckLabel, rows = rows, shown = "", setView = setView }
	end

	-- status + cost + BUY (168x68 -> 109x44 at 0.65)
	local status = label({
		Name = "Status",
		Text = "",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 2, 1, -76),
		Size = UDim2.new(1, -4, 0, 20),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 4,
		Parent = panel,
	})
	local cost = label({
		Name = "Cost",
		Text = "",
		Font = FONT_HEAVY,
		TextSize = 20,
		TextColor3 = C.amber,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, -184, 0, 68),
		ZIndex = 4,
		Parent = panel,
	})
	local buy: TextButton = make("TextButton", {
		Name = "Buy",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(168, 68),
		BackgroundColor3 = def.accent,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "BUY",
		TextColor3 = C.cyanDark,
		TextSize = 16,
		TextWrapped = true,
		ZIndex = 4,
		Parent = panel,
	}, { corner(10), make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }) })
	trove:Connect(buy.Activated, function()
		onBuy(def)
	end)

	sg.Parent = player:WaitForChild("PlayerGui")
	return {
		gui = sg,
		trove = trove,
		scale = scale,
		card = card,
		cardStroke = cardStroke,
		coins = coins,
		level = level,
		value = value,
		nextLine = nextLine,
		barFill = barFill,
		chips = chips,
		chipsHint = chipsHint,
		cost = cost,
		buy = buy,
		status = status,
		odds = odds,
	}
end

local function open(def: StationDef)
	if not isAtBase() then
		return
	end
	if openId and openId ~= def.id then
		close()
	end
	local old = panels[def.id]
	local panel: Panel
	if old and old.gui.Parent then
		panel = old
	else
		if old then
			old.trove:Clean()
		end
		panel = buildPanel(def)
		panels[def.id] = panel
		shownChips[def.id] = nil
	end
	refresh(def)
	if openId ~= def.id then
		openId = def.id
		panel.gui.Enabled = true
		panel.scale.Scale = 0.92
		TweenService:Create(panel.scale, POP, { Scale = 1 }):Play()
		BaseEvents.StationOpened:Fire(def.id)
	end
end

function StationUpgradesController.open(stationId: string)
	local def = defById[stationId]
	if def then
		open(def)
	end
end

function StationUpgradesController.close()
	close()
end

function StationUpgradesController.isOpen(): boolean
	return openId ~= nil
end

----------------------------------------------------------------------------
-- world: prompts, locked look, Core visuals (own plot only)
----------------------------------------------------------------------------
local function stationDefOf(inst: Instance): (StationDef?, Model?)
	local node: Instance? = inst.Parent
	while node and node ~= workspace do
		if node:IsA("Model") and defById[node.Name] then
			return defById[node.Name], node
		end
		node = node.Parent
	end
	return nil, nil
end

local function inMyPlot(inst: Instance): boolean
	return PlotLocator.owns(inst)
end

-- LOCKED sign size: scale part is studs (grows as you walk up), offset part is pixels (keeps it
-- readable from 30-45 studs on a phone, never fills the screen)
local LOCK_BANNER_SIZE = UDim2.new(8, 90, 2, 28)
local LOCK_BANNER_MAX_DISTANCE = 45 -- studs: not shown from across the plaza

local function buildBanner(def: StationDef, model: Model, part: BasePart): BillboardGui
	local station = Base.stationById[def.id]
	local bb: BillboardGui = make("BillboardGui", {
		Name = "StationLockBanner",
		Size = LOCK_BANNER_SIZE,
		ResetOnSpawn = false,
		Enabled = false,
		Parent = part,
	})
	-- above the station's sign, where the player sees it while walking up (humans 2026-12-01)
	StationBillboard.place(bb, part, model)
	bb.MaxDistance = LOCK_BANNER_MAX_DISTANCE
	local card: Frame = make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Parent = bb,
	}, {
		corner(18),
		make("UIGradient", { Rotation = 90, Color = ColorSequence.new(C.panelTop, C.panelBot) }),
		stroke(C.amber, 0.3, 3),
	})
	-- text is laid out in scale of the card so it follows the banner size
	label({
		Text = "LOCKED  //  " .. string.upper(if station then station.name else def.id),
		Font = FONT_HEAVY,
		TextScaled = true,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromScale(0.04, 0.1),
		Size = UDim2.fromScale(0.92, 0.36),
		Parent = card,
	})
	label({
		Text = StationRules.lockedHint(def.id),
		Font = FONT_BODY,
		TextScaled = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromScale(0.04, 0.54),
		Size = UDim2.fromScale(0.92, 0.34),
		Parent = card,
	})
	return bb
end

local function syncStations()
	local atBase = isAtBase()
	local data = DataController.get()
	for i = #stationHooks, 1, -1 do
		local h = stationHooks[i]
		if not (h.part.Parent and h.model.Parent and h.prompt.Parent) then
			h.prompt:Destroy()
			h.banner:Destroy()
			h.shade:Destroy()
			hookedPrompt[h.part] = nil
			table.remove(stationHooks, i)
		else
			local mine = atBase and data ~= nil and inMyPlot(h.part)
			local locked = mine and not StationRules.unlocked(data, h.def.id)
			-- the prompt stays on while locked: the panel explains what unlocks it
			if h.prompt.Enabled ~= mine then
				h.prompt.Enabled = mine
			end
			if h.banner.Enabled ~= locked then
				h.banner.Enabled = locked
			end
			if h.shade.Enabled ~= locked then
				h.shade.Enabled = locked
			end
		end
	end
	if openId and not isAtBase() then
		close()
	end
end

local function hookPrompt(def: StationDef, model: Model, part: BasePart)
	if hookedPrompt[part] or part:FindFirstChild("StationUpgradePrompt") then
		return
	end
	hookedPrompt[part] = true
	local station = Base.stationById[def.id]
	local prompt: ProximityPrompt = make("ProximityPrompt", {
		Name = "StationUpgradePrompt",
		ActionText = if station then station.prompt else "Upgrade",
		ObjectText = if station then station.name else def.id,
		HoldDuration = 0.2,
		MaxActivationDistance = 12,
		RequiresLineOfSight = false,
		Enabled = false,
		Parent = part,
	})
	prompt.Triggered:Connect(function()
		open(def)
	end)
	local shade: Highlight = make("Highlight", {
		Name = "StationLockedShade",
		Adornee = model,
		DepthMode = Enum.HighlightDepthMode.Occluded,
		FillColor = Color3.fromRGB(14, 20, 34),
		FillTransparency = 0.55,
		OutlineColor = Color3.fromRGB(120, 138, 170),
		OutlineTransparency = 0.35,
		Enabled = false,
		Parent = model,
	})
	table.insert(stationHooks, {
		def = def,
		model = model,
		part = part,
		prompt = prompt,
		banner = buildBanner(def, model, part),
		shade = shade,
	})
	syncStations()
end

-- Reactor: size and light grow with the level (tweened when the level changes)
local function updateReactor(h: CoreHook, lvl: number, maxLevel: number)
	if h.shownLevel == lvl then
		return
	end
	local t = math.clamp(lvl / maxLevel, 0, 1)
	local info = if h.shownLevel == nil then TweenInfo.new(0) else GROW
	h.shownLevel = lvl
	TweenService:Create(h.part, info, { Size = h.baseSize * (1 + REACTOR_GROW * t) }):Play()
	TweenService:Create(h.light, info, {
		Brightness = if lvl > 0 then 0.6 + 2.4 * t else 0.2,
		Range = 8 + 14 * t,
	}):Play()
end

local function hookCore(def: StationDef, part: BasePart)
	if hookedCore[part] then
		return
	end
	hookedCore[part] = true
	local light: PointLight = make("PointLight", {
		Name = "StationCoreGlow",
		Color = if def.id == "LuckReactor" then def.accent else IDLE_COLOUR,
		Brightness = 0.2,
		Range = 8,
		Shadows = false,
		Parent = part,
	})
	local h: CoreHook = { def = def, part = part, baseSize = part.Size, light = light, shownLevel = nil }
	table.insert(coreHooks, h)
	if def.id == "LuckReactor" then
		local u = upgradeOf(def)
		updateReactor(h, levelOf(DataController.get(), def), u.maxLevel)
	end
end

local function syncCores()
	local data = DataController.get()
	for i = #coreHooks, 1, -1 do
		local h = coreHooks[i]
		if not h.part.Parent then
			hookedCore[h.part] = nil
			table.remove(coreHooks, i)
		elseif h.def.id == "LuckReactor" then
			updateReactor(h, levelOf(data, h.def), upgradeOf(h.def).maxLevel)
		end
	end
end

-- Infuser: step through the found colours forever (one slow fade + hold per colour)
local function runInfuserCycle()
	local index = 0
	while true do
		local data = DataController.get()
		local found = StationRules.foundModifiers(data)
		local colour = IDLE_COLOUR
		if #found > 0 then
			index = index % #found + 1
			colour = Modifiers.byId[found[index]].color
		end
		local lvl = levelOf(data, defById.ModifierInfuser)
		local t = math.clamp(lvl / upgradeOf(defById.ModifierInfuser).maxLevel, 0, 1)
		local fade = TweenInfo.new(COLOUR_FADE, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
		for _, h in coreHooks do
			if h.def.id == "ModifierInfuser" and h.part.Parent then
				TweenService:Create(h.part, fade, { Color = colour }):Play()
				TweenService:Create(h.light, fade, {
					Color = colour,
					Brightness = if #found > 0 then 0.8 + 1.6 * t else 0.2,
					Range = 8 + 8 * t,
				}):Play()
			end
		end
		task.wait(COLOUR_FADE + COLOUR_HOLD)
	end
end

local function consider(inst: Instance)
	if not inst:IsA("BasePart") or (inst.Name ~= "Prompt" and inst.Name ~= "Core") then
		return
	end
	local def, model = stationDefOf(inst)
	if not (def and model) or not inMyPlot(inst) then
		return
	end
	if inst.Name == "Prompt" then
		hookPrompt(def, model, inst)
	else
		hookCore(def, inst)
	end
end

local function scan()
	local root = PlotLocator.root()
	if root then
		for _, d in root:GetDescendants() do
			consider(d)
		end
	end
	syncStations()
end

function StationUpgradesController.start()
	scan()
	workspace.DescendantAdded:Connect(consider)
	PlotLocator.Changed:Connect(scan)
	task.spawn(function()
		while true do
			task.wait(0.5) -- prompt on/off at the base edge + pruning; data changes come by event
			syncStations()
			syncCores()
			local id = openId
			local pn = if id then panels[id] else nil
			if pn and pn.odds then
				refreshOdds(pn, DataController.get()) -- a luck potion can run out without a data event
			end
		end
	end)
	task.spawn(runInfuserCycle)
	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if openId and stationId ~= openId then
			close()
		end
	end)
	local function onData()
		syncStations()
		syncCores()
		local id = openId
		if id then
			refresh(defById[id])
		end
	end
	DataController.Loaded:Connect(onData)
	DataController.Changed:Connect(function(key: string)
		if
			key == "upgrades"
			or key == "coins"
			or key == "stats"
			or key == "creatures"
			or key == "habitat"
			or key == "modifiersFound"
		then
			onData()
		end
	end)
end

return StationUpgradesController
