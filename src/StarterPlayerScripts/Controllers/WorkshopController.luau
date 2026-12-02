--!strict
-- WorkshopController (Stage 5 #174): Rocket Workshop station UI (plan/00_GAME_DESIGN.md §5,
-- plan/02_CONTENT.md §4 Rocket). Walk up to the player's Workshop station -> ProximityPrompt
-- (usable only after the first run per Config/Base; before that, a locked look with
-- "Fly once to open the Workshop") -> Mission Control panel listing rocket upgrades in
-- Config/Base.forSale.rocket (engine today; fuel and heatShield appear automatically when
-- added there), current rocket tier & visual stage, what the next engine level adds, and a
-- 3D ViewportFrame preview of the next rocket look.
-- Server is authoritative: UI shows EconomyRules quotes, invokes BuyUpgrade("rocket", id),
-- fires BaseEvents.UpgradeBought on ok, and refreshes from DataController.Changed.
-- The pad rocket updates on its own via PadRocketController (#172).
-- Stage 9 #337: a "Propulsion Tech" card at the end of the list shows what the next tech still
-- needs (TechRules.quote: engine / collection % / coins); its BUY button exists only when the quote
-- is ok. BuyTech -> on ok the panel closes and TechUnlockController plays the unlock cinematic.
-- #376: the card says up front that installing resets the Engine to Lv 1, and INSTALL opens a
-- confirm step (price, the reset, the engine re-buy total from EconomyRules.upgradeTotal; same
-- look and flow as the Market's Epic+ sell confirm). Only CONFIRM sends BuyTech.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local Chapters = require(Shared.Config.Chapters)
local Rocket = require(Shared.Config.Rocket)
local Upgrades = require(Shared.Config.Upgrades)
local EconomyRules = require(Shared.EconomyRules)
local Tech = require(Shared.Config.Tech)
local TechRules = require(Shared.TechRules)
local Net = require(Shared.Net)
local Stats = require(Shared.Stats)
local NumberFormat = require(Shared.Util.NumberFormat)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PadRocketController = require(Controllers.PadRocketController)
local PlotLocator = require(Controllers.PlotLocator)
local TechUnlockController = require(Controllers.TechUnlockController)

local player = Players.LocalPlayer

local WorkshopController = {}

local STATION_ID = "Workshop"
local STATION = Base.stationById[STATION_ID]
local LOCKED_MESSAGE = "Fly once to open the Workshop"
local DEFAULT_STATUS = "Upgrade your rocket to reach higher sky zones"

-- Display order for rocket upgrades (filtered by Config/Base.forSale.rocket)
local PREFERRED_ORDER = {
	"engine",
	"fuel",
	"heatShield",
	"gravityShield",
}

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
}

local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium

local POP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FLASH_OUT = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local SPIN_SPEED = 0.65
local FILL_HEIGHT = 0.78
local FILL_WIDTH = 0.84
local VIEWPORT_WIDTH = 124
local VIEWPORT_HEIGHT = 96
local VIEWPORT_BOX_HEIGHT = 120

type RowWidgets = {
	id: string,
	upgrade: Upgrades.Upgrade,
	frame: Frame,
	stroke: UIStroke,
	scale: UIScale,
	levelLabel: TextLabel,
	effectLabel: TextLabel,
	costLabel: TextLabel,
	buyButton: TextButton,
	bulkButtons: { TextButton }, -- x10, MAX (#400)
}

type TechCardWidgets = {
	frame: Frame,
	stroke: UIStroke,
	title: TextLabel,
	subtitle: TextLabel,
	engineLine: TextLabel,
	collectionLine: TextLabel,
	coinsLine: TextLabel,
	resetLine: TextLabel,
	buyButton: TextButton,
}

type StationHook = {
	part: BasePart,
	model: Model,
	prompt: ProximityPrompt,
	lockBanner: BillboardGui,
	lockShade: Highlight,
}

type BuyResult = {
	ok: boolean,
	level: number?,
	cost: number?,
	bought: number?,
	spent: number?,
	reason: string?,
}

type PreviewTarget = {
	level: number,
	tier: Rocket.Tier,
	stage: number,
	isMaxLook: boolean,
}

local gui: ScreenGui? = nil
local guiTrove: any = nil
local viewportTrove: any = nil
local cardScale: UIScale? = nil
local coinsLabel: TextLabel? = nil
local tierTitleLabel: TextLabel? = nil
local maxAltLabel: TextLabel? = nil
local techLineLabel: TextLabel? = nil
local nextAddLabel: TextLabel? = nil
local nextAddBox: Frame? = nil
local nextAddStroke: UIStroke? = nil
local previewCaptionLabel: TextLabel? = nil
local previewBadgeLabel: TextLabel? = nil
local previewBadgeFrame: Frame? = nil
local previewFallbackLabel: TextLabel? = nil
local statusLabel: TextLabel? = nil
local viewportFrame: ViewportFrame? = nil

local rows: { RowWidgets } = {}
local techCard: TechCardWidgets? = nil
local buyingTech = false
local confirmOverlay: Frame? = nil
local confirmBodyLabel: TextLabel? = nil
local confirmTechId: string? = nil -- the tech the open confirm step is about
local stationHooks: { StationHook } = {}
local buying: { [string]: boolean } = {}
local isOpen = false
local statusGen = 0
local shownPreviewModel: string? = nil
local shownPreviewStage: number? = nil

-- forward declarations (the tech card buys -> closes the panel and refreshes)
local refresh: () -> ()
local close: () -> ()
local refreshTechCard: (data: any, unlocked: boolean, atBase: boolean) -> ()
local lowerChaptersText: (chapter: number) -> string
local buildTechCard: (list: ScrollingFrame, trove: any) -> TechCardWidgets

----------------------------------------------------------------------------
-- Helpers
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

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

-- Mirrors BaseService.stationUnlocked using Config/Base unlock rule
local function isStationUnlocked(data: any): boolean
	if not STATION then
		return false
	end
	if STATION.unlock == "start" then
		return true
	end
	if not data then
		return false
	end
	local stats = data.stats
	if STATION.unlock == "firstRun" then
		local runs = if stats and typeof(stats.totalRuns) == "number" then stats.totalRuns else 0
		return runs > 0
	elseif STATION.unlock == "firstCatch" then
		local catches = if stats and typeof(stats.totalCatches) == "number" then stats.totalCatches else 0
		return catches > 0
	end
	return true
end

local function engineLevelOf(data: any): number
	local lvl = data and data.rocket and data.rocket.engine
	if typeof(lvl) ~= "number" or lvl ~= lvl then
		return 1
	end
	return math.clamp(math.floor(lvl), 1, Upgrades.rocket.engine.maxLevel)
end

local function altitudeKmForEngine(data: any, engineLevel: number): number
	local chapterId = Stats.maxChapter(data)
	local tech = if data and data.rocket and typeof(data.rocket.tech) == "string" then data.rocket.tech else "Chemical"
	local sample = { rocket = { engine = engineLevel, tech = tech } }
	local studs = Stats.maxAltitude(sample, chapterId)
	return Chapters.toKm(chapterId, studs)
end

local function formatKm(km: number): string
	return NumberFormat.short(math.floor(km + 0.5)) .. " km"
end

local function formatNumber(v: number): string
	local rounded = math.floor(v + 0.5)
	if math.abs(v - rounded) < 1e-4 then
		return NumberFormat.short(rounded)
	end
	local s = string.format("%.3f", v)
	s = s:gsub("0+$", ""):gsub("%.$", "")
	return s
end

local function formatStat(v: number, unit: string?): string
	local num = formatNumber(v)
	if not unit or unit == "" then
		return num
	end
	if unit == "s" or unit == "x" then
		return num .. unit
	end
	return num .. " " .. unit
end

local function friendlyReason(reason: string?): string
	if reason == "not_on_plot" then
		return "Go back to your base to do this!"
	elseif reason == "coins" then
		return "Not enough coins"
	elseif reason == "max" then
		return "MAX"
	elseif reason == "busy" then
		return "Land first"
	elseif reason == "locked" then
		return LOCKED_MESSAGE
	end
	return "Unavailable"
end

local function rocketUpgradeIds(): { string }
	local forSale = Base.forSale.rocket
	local ids: { string } = {}
	local added: { [string]: boolean } = {}
	if not forSale then
		return ids
	end
	for _, id in PREFERRED_ORDER do
		if forSale[id] and Upgrades.rocket[id] then
			table.insert(ids, id)
			added[id] = true
		end
	end
	local extras: { string } = {}
	for id, enabled in forSale do
		if enabled and not added[id] and Upgrades.rocket[id] then
			table.insert(extras, id)
		end
	end
	table.sort(extras)
	for _, id in extras do
		table.insert(ids, id)
	end
	return ids
end

local function effectLineFor(id: string, u: Upgrades.Upgrade, data: any, level: number, isMax: boolean): string
	if id == "engine" then
		local curKm = altitudeKmForEngine(data, math.max(1, level))
		if isMax then
			return string.format("Max altitude up  (%s MAX)", formatKm(curKm))
		end
		local nextKm = altitudeKmForEngine(data, level + 1)
		return string.format("Max altitude up  (%s -> %s)", formatKm(curKm), formatKm(nextKm))
	elseif id == "fuel" then
		if isMax then
			return "Steadier ascent & wider Perfect window (MAX)"
		end
		return "Steadier ascent & wider Perfect launch window"
	elseif id == "heatShield" then
		if isMax then
			return "Re-entry & solar heat protection (MAX)"
		end
		return "Re-entry & solar heat protection"
	elseif id == "gravityShield" then
		if isMax then
			return "Gravity pull resistance (MAX)"
		end
		return "Gravity pull resistance"
	end
	local curVal = u.value(level)
	if isMax then
		return formatStat(curVal, u.unit) .. "  (MAX)"
	end
	local nextVal = u.value(level + 1)
	return string.format("%s -> %s", formatStat(curVal, u.unit), formatStat(nextVal, u.unit))
end

-- Find the next rocket visual look (next engine level that changes tier model or visualStage).
-- Falls back to the current look once all visual milestones are unlocked.
local function nextPreviewTarget(curLevel: number, tech: string?): PreviewTarget
	local curTier = Rocket.tierFor(curLevel, tech)
	local curStage = Rocket.visualStage(curLevel)
	local maxLevel = Upgrades.rocket.engine.maxLevel

	for lvl = curLevel + 1, maxLevel do
		local t = Rocket.tierFor(lvl, tech)
		local s = Rocket.visualStage(lvl)
		if t.model ~= curTier.model or s > curStage then
			return { level = lvl, tier = t, stage = s, isMaxLook = false }
		end
	end

	return { level = curLevel, tier = curTier, stage = curStage, isMaxLook = true }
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
				local data = DataController.get()
				if isStationUnlocked(data) then
					statusLabel.Text = DEFAULT_STATUS
					statusLabel.TextColor3 = C.muted
				else
					statusLabel.Text = LOCKED_MESSAGE
					statusLabel.TextColor3 = C.amber
				end
			end
		end)
	end
end

local function flashRow(row: RowWidgets)
	row.scale.Scale = 0.96
	TweenService:Create(row.scale, POP, { Scale = 1 }):Play()
	row.frame.BackgroundColor3 = Color3.fromRGB(28, 64, 92)
	row.stroke.Color = C.cyan
	row.stroke.Transparency = 0
	TweenService:Create(row.frame, FLASH_OUT, { BackgroundColor3 = C.inset }):Play()
	TweenService:Create(row.stroke, FLASH_OUT, { Color = C.disabled, Transparency = 0.25 }):Play()
end

----------------------------------------------------------------------------
-- Rocket 3D preview (ViewportFrame showing the next visual look; spins only while open)
----------------------------------------------------------------------------
local function stopPreview()
	if viewportTrove then
		viewportTrove:Clean()
		viewportTrove = nil
	end
	shownPreviewModel = nil
	shownPreviewStage = nil
end

local function rocketTemplate(modelName: string): Model?
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local rockets = assets and assets:FindFirstChild("Rockets")
	if not rockets then
		return nil
	end
	local tpl = rockets:FindFirstChild(modelName) or rockets:FindFirstChild("T1")
	return if tpl and tpl:IsA("Model") then tpl else nil
end

local function preparePreviewRocket(model: Model, shownStage: number)
	local maxStages = math.max(4, #Rocket.engineVisuals)
	for i = 1, maxStages do
		local stageFolder = model:FindFirstChild("Stage" .. i)
		if stageFolder and i > shownStage then
			stageFolder:Destroy()
		end
	end
	for _, d in model:GetDescendants() do
		if
			d:IsA("LuaSourceContainer")
			or d:IsA("Sound")
			or d:IsA("ParticleEmitter")
			or d:IsA("Beam")
			or d:IsA("Light")
		then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
end

local function updatePreview(target: PreviewTarget)
	local vp = viewportFrame
	if not vp or not isOpen then
		return
	end
	if shownPreviewModel == target.tier.model and shownPreviewStage == target.stage and viewportTrove ~= nil then
		return
	end

	stopPreview()

	local tpl = rocketTemplate(target.tier.model)
	if previewFallbackLabel then
		previewFallbackLabel.Visible = tpl == nil
		if not tpl then
			previewFallbackLabel.Text = string.format("%s\nSTAGE %d", target.tier.id, target.stage)
		end
	end
	if not tpl then
		return
	end

	local trove = Trove.new()
	viewportTrove = trove
	shownPreviewModel = target.tier.model
	shownPreviewStage = target.stage

	local clone = tpl:Clone()
	clone.Name = "PreviewRocket"
	preparePreviewRocket(clone, target.stage)
	trove:Add(clone)

	local cam: Camera = trove:Add(make("Camera", { FieldOfView = 34, Parent = vp }))
	vp.CurrentCamera = cam

	clone:PivotTo(CFrame.new())
	local box, size = clone:GetBoundingBox()
	local centre = box.Position
	local radius = math.max(size.Magnitude / 2, 0.5)
	local tanHalf = math.tan(math.rad(cam.FieldOfView / 2))
	local aspect = VIEWPORT_WIDTH / VIEWPORT_HEIGHT
	local halfY = math.max(size.Y / 2, 0.5)
	local halfXZ = math.max(math.sqrt(size.X * size.X + size.Z * size.Z) / 2, 0.5)
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfXZ / (FILL_WIDTH * tanHalf * aspect)) + halfXZ * 0.25
	cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.1, dist), Vector3.zero)
	clone.Parent = vp

	local t0 = os.clock()
	trove:Connect(RunService.RenderStepped, function()
		local t = os.clock() - t0
		local spin = CFrame.Angles(math.sin(t * 1.1) * 0.04, t * SPIN_SPEED + 0.4, 0)
		local bob = CFrame.new(0, math.sin(t * 1.8) * radius * 0.02, 0)
		clone:PivotTo(bob * spin * CFrame.new(-centre))
	end)
end

----------------------------------------------------------------------------
-- Propulsion Tech card (#337)
----------------------------------------------------------------------------
local function requirementLine(lbl: TextLabel, met: boolean, text: string)
	lbl.Text = (if met then "DONE  " else "NEED  ") .. text
	lbl.TextColor3 = if met then C.success else C.amber
end

local function techReasonText(reason: string?): string
	if reason == "engine" then
		return "Max the Engine first"
	elseif reason == "collection" then
		return "Catch more Chapter 1 creatures"
	elseif reason == "coins" then
		return "Not enough coins"
	end
	return friendlyReason(reason)
end

-- "Chapter 1 stays fully open." / "Chapters 1-2 stay fully open."
function lowerChaptersText(chapter: number): string
	if chapter <= 2 then
		return "Chapter 1 stays fully open."
	end
	return string.format("Chapters 1-%d stay fully open.", chapter - 1)
end

local function hideTechConfirm()
	confirmTechId = nil
	if confirmOverlay then
		confirmOverlay.Visible = false
	end
end

function refreshTechCard(data: any, unlocked: boolean, atBase: boolean)
	local card = techCard
	if not card then
		return
	end
	local nextTech = if data then TechRules.nextTech(data) else nil
	if not data or not nextTech then
		-- every tech we have is bought (or loading): show the current one, no button
		local tech = if data and data.rocket and typeof(data.rocket.tech) == "string" then data.rocket.tech else nil
		local owned = if tech then Tech.byId[tech] else nil
		card.title.Text = if owned then "PROPULSION TECH: " .. string.upper(owned.name) else "PROPULSION TECH"
		card.subtitle.Text = if owned
			then string.format("Installed. Chapter %d is open on the LAUNCH button.", owned.chapter)
			else "Loading..."
		card.subtitle.TextColor3 = if owned then C.success else C.muted
		card.engineLine.Visible = false
		card.collectionLine.Visible = false
		card.coinsLine.Visible = false
		card.resetLine.Visible = false
		card.buyButton.Visible = false
		card.stroke.Color = if owned then C.success else C.disabled
		return
	end

	local chapter = Chapters.list[nextTech.chapter]
	local q = TechRules.quote(data, nextTech.id)
	local engineMax = Upgrades.rocket.engine.maxLevel
	card.title.Text = "PROPULSION TECH: " .. string.upper(nextTech.name)
	card.subtitle.Text =
		string.format("Opens Chapter %d  ·  %s", nextTech.chapter, if chapter then chapter.name else "?")
	card.subtitle.TextColor3 = C.cyan
	card.engineLine.Visible = true
	card.collectionLine.Visible = true
	card.coinsLine.Visible = true
	-- said before buying, not only in the confirm step (#376)
	card.resetLine.Visible = true
	card.resetLine.Text = string.format(
		"Installing resets your Engine to Lv 1 (Chapter %d starts low). %s",
		nextTech.chapter,
		lowerChaptersText(nextTech.chapter)
	)
	requirementLine(
		card.engineLine,
		q.missing.engine == 0,
		string.format("Engine Lv %d / %d", engineMax - q.missing.engine, engineMax)
	)
	local collectionChapter = Chapters.list[nextTech.collectionChapter]
	requirementLine(
		card.collectionLine,
		q.missing.collection == 0,
		string.format(
			"%s: %d / %d caught  (need %d)",
			if collectionChapter then collectionChapter.name else "Chapter",
			q.caught,
			q.total,
			q.need
		)
	)
	requirementLine(
		card.coinsLine,
		q.missing.coins == 0,
		string.format(
			"%s / %s coins",
			NumberFormat.short(math.max(0, q.cost - q.missing.coins)),
			NumberFormat.short(q.cost)
		)
	)
	card.stroke.Color = if q.ok then C.amber else C.disabled

	-- no fake buttons: the BUY button exists only when the quote is ok (#337)
	local canBuy = q.ok and unlocked and atBase
	card.buyButton.Visible = canBuy or buyingTech
	card.buyButton.Text = if buyingTech then "..." else "INSTALL"
	card.buyButton.AutoButtonColor = canBuy and not buyingTech
	card.buyButton.BackgroundColor3 = if buyingTech then C.disabled else C.amber
end

-- the tech the player can install right now, or nil (with a status message)
local function installableTech(): Tech.Tech?
	local data = DataController.get()
	local nextTech = if data then TechRules.nextTech(data) else nil
	if not data or not nextTech then
		return nil
	end
	if not isAtBase() then
		setStatus(friendlyReason("busy"), C.amber, 2.5)
		return nil
	end
	local q = TechRules.quote(data, nextTech.id)
	if not q.ok then
		setStatus(techReasonText(q.reason), C.amber, 2.5)
		refresh()
		return nil
	end
	return nextTech
end

-- CONFIRM in the confirm step: the only place that sends BuyTech (#376)
local function executeTechBuy()
	local wanted = confirmTechId
	hideTechConfirm()
	if buyingTech or not wanted then
		return
	end
	local nextTech = installableTech()
	if not nextTech or nextTech.id ~= wanted then
		return
	end
	buyingTech = true
	refresh()
	-- keep the old pad rocket until the cinematic swaps it (the data sync may land first)
	PadRocketController.hold(true)
	task.spawn(function()
		local callOk, res = pcall(Net.invoke, "BuyTech", nextTech.id)
		buyingTech = false
		local bought = callOk and typeof(res) == "table" and res.ok == true
		if bought then
			close()
			pcall(TechUnlockController.play, nextTech.id)
		end
		PadRocketController.hold(false) -- after the show: the pad rebuilds as the new tier
		if bought then
			refresh() -- the cinematic was the feedback
			return
		end
		if callOk and typeof(res) == "table" then
			setStatus(techReasonText(res.reason), C.danger, 3)
		else
			setStatus("Install failed, try again", C.danger, 3)
		end
		refresh()
	end)
end

-- INSTALL: open the confirm step; nothing is bought until CONFIRM (#376)
local function onBuyTechClicked()
	if buyingTech then
		return
	end
	local nextTech = installableTech()
	local overlay, body = confirmOverlay, confirmBodyLabel
	if not nextTech or not overlay or not body then
		return
	end
	local engine = Upgrades.rocket.engine
	-- priced for the tech being installed (its engineCostMult), never hard-coded (#400)
	local rebuy = EconomyRules.upgradeTotal("rocket", "engine", 1, engine.maxLevel, nextTech.id)
	body.Text = string.format(
		"Install %s for %s coins?\nYour Engine goes back to Lv 1: Chapter %d starts low. %s\n"
			.. "Bringing the Engine back to Lv %d costs %s coins.",
		nextTech.name,
		NumberFormat.commas(nextTech.cost),
		nextTech.chapter,
		lowerChaptersText(nextTech.chapter),
		engine.maxLevel,
		NumberFormat.commas(rebuy)
	)
	confirmTechId = nextTech.id
	overlay.Visible = true
	AudioController.play("Click")
end

----------------------------------------------------------------------------
-- State -> UI refresh
----------------------------------------------------------------------------
function refresh()
	local data = DataController.get()
	local atBase = isAtBase()
	local unlocked = isStationUnlocked(data)
	local coins = if data and typeof(data.coins) == "number" then data.coins else 0

	if coinsLabel then
		coinsLabel.Text = NumberFormat.short(coins) .. " COINS"
	end

	-- Rocket tier, stage, next-level summary, and next-look preview
	local engineMax = Upgrades.rocket.engine.maxLevel
	local curEngine = engineLevelOf(data)
	local tech = if data and data.rocket and typeof(data.rocket.tech) == "string" then data.rocket.tech else "Chemical"
	local curTier = Rocket.tierFor(curEngine, tech)
	local curStage = Rocket.visualStage(curEngine)
	local maxStages = #Rocket.engineVisuals
	local curKm = altitudeKmForEngine(data, curEngine)
	local preview = nextPreviewTarget(curEngine, tech)

	if tierTitleLabel then
		tierTitleLabel.Text = string.format("ROCKET TIER %s  |  STAGE %d / %d", curTier.id, curStage, maxStages)
	end
	if maxAltLabel then
		maxAltLabel.Text = "MAX ALT " .. string.upper(formatKm(curKm))
	end
	if techLineLabel then
		techLineLabel.Text = string.format("Engine Lv %d / %d  |  Propulsion: %s", curEngine, engineMax, tech)
	end

	if nextAddLabel then
		local highlightMilestone = false
		if curEngine >= engineMax then
			nextAddLabel.Text = string.format("Engine maxed! Reach %s", formatKm(curKm))
			nextAddLabel.TextColor3 = C.success
		else
			local nextLvl = curEngine + 1
			local nextTier = Rocket.tierFor(nextLvl, tech)
			local nextStage = Rocket.visualStage(nextLvl)
			local nextKm = altitudeKmForEngine(data, nextLvl)
			if nextTier.id ~= curTier.id then
				highlightMilestone = true
				nextAddLabel.Text = string.format(
					"Next Lv %d: Tier %s rocket + Stage %d look (%s)",
					nextLvl,
					nextTier.id,
					nextStage,
					formatKm(nextKm)
				)
				nextAddLabel.TextColor3 = C.amber
			elseif nextStage > curStage then
				highlightMilestone = true
				nextAddLabel.Text =
					string.format("Next Lv %d: Visual Stage %d upgrade (%s)", nextLvl, nextStage, formatKm(nextKm))
				nextAddLabel.TextColor3 = C.amber
			else
				nextAddLabel.Text =
					string.format("Next Lv %d: Max altitude %s -> %s", nextLvl, formatKm(curKm), formatKm(nextKm))
				nextAddLabel.TextColor3 = C.fg
			end
		end
		if nextAddBox then
			nextAddBox.BackgroundColor3 = if highlightMilestone then Color3.fromRGB(36, 32, 22) else C.panelBot
		end
		if nextAddStroke then
			nextAddStroke.Color = if highlightMilestone then C.amber else C.cyan
			nextAddStroke.Transparency = if highlightMilestone then 0.25 else 0.72
		end
	end

	if previewCaptionLabel then
		if preview.isMaxLook then
			previewCaptionLabel.Text = string.format(
				"Preview: Tier %s Stage %d (all visual upgrades unlocked)",
				preview.tier.id,
				preview.stage
			)
			previewCaptionLabel.TextColor3 = C.success
		else
			local unlocksNext = preview.level == curEngine + 1
			previewCaptionLabel.Text = string.format(
				"Preview: Tier %s Stage %d  (unlocks at Engine Lv %d)",
				preview.tier.id,
				preview.stage,
				preview.level
			)
			previewCaptionLabel.TextColor3 = if unlocksNext then C.amber else C.muted
		end
	end

	if previewBadgeLabel and previewBadgeFrame then
		if preview.isMaxLook then
			previewBadgeLabel.Text = "MAX LOOK"
			previewBadgeLabel.TextColor3 = C.cyanDark
			previewBadgeFrame.BackgroundColor3 = C.success
		elseif preview.level == curEngine + 1 then
			previewBadgeLabel.Text = string.format("NEXT LV %d!", preview.level)
			previewBadgeLabel.TextColor3 = C.cyanDark
			previewBadgeFrame.BackgroundColor3 = C.amber
		else
			previewBadgeLabel.Text = string.format("NEXT: LV %d", preview.level)
			previewBadgeLabel.TextColor3 = C.cyanDark
			previewBadgeFrame.BackgroundColor3 = C.cyan
		end
	end

	if isOpen then
		updatePreview(preview)
	end

	if not unlocked and statusLabel and statusGen == 0 then
		statusLabel.Text = LOCKED_MESSAGE
		statusLabel.TextColor3 = C.amber
	end

	-- Upgrade rows
	for _, row in rows do
		local u = row.upgrade
		if not data then
			row.levelLabel.Text = "Lv - / " .. tostring(u.maxLevel)
			row.effectLabel.Text = "Loading..."
			row.costLabel.Text = "-"
			row.costLabel.TextColor3 = C.muted
			row.buyButton.Text = "..."
			row.buyButton.BackgroundColor3 = C.disabled
			row.buyButton.TextColor3 = C.muted
			row.buyButton.AutoButtonColor = false
			continue
		end

		local q = EconomyRules.quote(data, "rocket", row.id)
		local isMax = q.reason == "max" or q.level >= q.maxLevel
		if isMax then
			row.levelLabel.Text = string.format("Lv %d / %d  MAX", q.level, q.maxLevel)
			row.levelLabel.TextColor3 = C.amber
			row.effectLabel.Text = effectLineFor(row.id, u, data, q.level, true)
			row.effectLabel.TextColor3 = C.fg
			row.costLabel.Text = "MAX"
			row.costLabel.TextColor3 = C.muted
		else
			row.levelLabel.Text = string.format("Lv %d / %d", q.level, q.maxLevel)
			row.levelLabel.TextColor3 = C.cyan
			row.effectLabel.Text = effectLineFor(row.id, u, data, q.level, false)
			row.effectLabel.TextColor3 = C.muted
			row.costLabel.Text = NumberFormat.short(q.cost) .. " COINS"
			row.costLabel.TextColor3 = if q.reason == "coins" then C.danger else C.amber
		end

		-- x10 / MAX: shown while the next level can be bought (the server checks every level)
		local bulkOn = data ~= nil and unlocked and atBase and q.ok and not buying[row.id]
		for _, b in row.bulkButtons do
			b.Visible = not isMax
			b.BackgroundColor3 = if bulkOn then C.cyan else C.disabled
			b.TextColor3 = if bulkOn then C.cyanDark else C.muted
			b.AutoButtonColor = bulkOn
		end

		if buying[row.id] then
			row.buyButton.Text = "..."
			row.buyButton.BackgroundColor3 = C.disabled
			row.buyButton.TextColor3 = C.muted
			row.buyButton.AutoButtonColor = false
		elseif not unlocked then
			row.buyButton.Text = "Locked"
			row.buyButton.BackgroundColor3 = C.disabled
			row.buyButton.TextColor3 = C.amber
			row.buyButton.AutoButtonColor = false
		elseif not atBase then
			row.buyButton.Text = friendlyReason("busy")
			row.buyButton.BackgroundColor3 = C.disabled
			row.buyButton.TextColor3 = C.amber
			row.buyButton.AutoButtonColor = false
		elseif isMax then
			row.buyButton.Text = "MAX"
			row.buyButton.BackgroundColor3 = C.disabled
			row.buyButton.TextColor3 = C.muted
			row.buyButton.AutoButtonColor = false
		elseif not q.ok then
			row.buyButton.Text = friendlyReason(q.reason)
			row.buyButton.BackgroundColor3 = C.disabled
			row.buyButton.TextColor3 = if q.reason == "coins" then C.danger else C.muted
			row.buyButton.AutoButtonColor = false
		else
			row.buyButton.Text = "BUY"
			row.buyButton.BackgroundColor3 = C.cyan
			row.buyButton.TextColor3 = C.cyanDark
			row.buyButton.AutoButtonColor = true
		end
	end

	refreshTechCard(data, unlocked, atBase)
end

local function onBuyClicked(row: RowWidgets, amount: (number | string)?)
	if buying[row.id] then
		return
	end
	if not isAtBase() then
		setStatus(friendlyReason("busy"), C.amber, 2.5)
		refresh()
		return
	end
	local data = DataController.get()
	if not isStationUnlocked(data) then
		setStatus(friendlyReason("locked"), C.amber, 3)
		refresh()
		return
	end
	if data then
		local q = EconomyRules.quote(data, "rocket", row.id)
		if not q.ok then
			setStatus(friendlyReason(q.reason), if q.reason == "coins" then C.danger else C.muted, 2.5)
			refresh()
			return
		end
	end

	local prevLevel = if row.id == "engine" then engineLevelOf(data) else 0
	local rocketTech = if data and data.rocket and typeof(data.rocket.tech) == "string" then data.rocket.tech else nil
	local prevTierId = if row.id == "engine" then Rocket.tierFor(prevLevel, rocketTech).id else ""
	local prevStage = if row.id == "engine" then Rocket.visualStage(prevLevel) else 0

	buying[row.id] = true
	refresh()

	task.spawn(function()
		local callOk, res = pcall(Net.invoke, "BuyUpgrade", "rocket", row.id, amount)
		buying[row.id] = nil
		if callOk and typeof(res) == "table" then
			local r = res :: BuyResult
			if r.ok then
				local newLevel = r.level or 1
				flashRow(row)
				if (r.bought or 1) > 1 then
					setStatus(
						string.format(
							"Bought %d levels: %s Lv %d for %s coins!",
							r.bought or 1,
							row.upgrade.name,
							newLevel,
							NumberFormat.commas(r.spent or r.cost or 0)
						),
						C.success,
						3
					)
				elseif row.id == "engine" then
					local newTier = Rocket.tierFor(newLevel, rocketTech)
					local newStage = Rocket.visualStage(newLevel)
					if newTier.id ~= prevTierId then
						setStatus(
							string.format("Engine Lv %d! Rocket upgraded to Tier %s!", newLevel, newTier.id),
							C.amber,
							3.5
						)
					elseif newStage > prevStage then
						setStatus(
							string.format("Engine Lv %d! Rocket Stage %d visuals unlocked!", newLevel, newStage),
							C.amber,
							3.5
						)
					else
						setStatus(string.format("Upgraded %s to Lv %d!", row.upgrade.name, newLevel), C.success, 2.5)
					end
				else
					setStatus(string.format("Upgraded %s to Lv %d!", row.upgrade.name, newLevel), C.success, 2.5)
				end
				BaseEvents.UpgradeBought:Fire("rocket", row.id, newLevel)
			else
				local msg = friendlyReason(r.reason)
				setStatus(msg, if r.reason == "coins" or r.reason == "busy" then C.danger else C.amber, 3)
			end
		else
			setStatus("Upgrade failed, try again", C.danger, 3)
		end
		refresh()
	end)
end

----------------------------------------------------------------------------
-- Open / Close & GUI builder
----------------------------------------------------------------------------
function close()
	hideTechConfirm()
	if not isOpen then
		return
	end
	isOpen = false
	stopPreview()
	if gui then
		gui.Enabled = false
	end
	BaseEvents.StationClosed:Fire(STATION_ID)
end

-- the Propulsion Tech card: last in the upgrades list (#337)
function buildTechCard(list: ScrollingFrame, trove: any): TechCardWidgets
	local frame: Frame = make("Frame", {
		Name = "PropulsionTech",
		LayoutOrder = 1000,
		Size = UDim2.new(1, 0, 0, 158),
		BackgroundColor3 = Color3.fromRGB(26, 24, 40),
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = list,
	}, {
		corner(10),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 10),
		}),
	})
	local cardStroke: UIStroke = make("UIStroke", {
		Color = C.disabled,
		Transparency = 0.15,
		Thickness = 1.6,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = frame,
	})
	local title = makeLabel({
		Name = "Title",
		Text = "PROPULSION TECH",
		Font = FONT_HEAVY,
		TextSize = 18,
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(0, 0),
		Size = UDim2.new(1, -182, 0, 24),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
		Parent = frame,
	})
	local subtitle = makeLabel({
		Name = "Subtitle",
		Text = "",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 25),
		Size = UDim2.new(1, -182, 0, 18),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
		Parent = frame,
	})
	local function line(name: string, y: number): TextLabel
		return makeLabel({
			Name = name,
			Text = "",
			Font = FONT_BODY,
			TextSize = 14,
			TextColor3 = C.muted,
			Position = UDim2.fromOffset(0, y),
			Size = UDim2.new(1, -182, 0, 20),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 5,
			Parent = frame,
		})
	end
	local engineLine = line("Engine", 48)
	local collectionLine = line("Collection", 70)
	local coinsLine = line("Coins", 92)
	-- the engine reset, in plain words before buying (#376); two lines on narrow panels
	local resetLine = makeLabel({
		Name = "EngineReset",
		Text = "",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.danger,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(0, 114),
		Size = UDim2.new(1, -182, 0, 30),
		Visible = false,
		ZIndex = 5,
		Parent = frame,
	})

	-- shown only when TechRules.quote is ok (168x68 like the row buttons: >= 44 px on phones)
	local buyBtn: TextButton = make("TextButton", {
		Name = "Buy",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(168, 68),
		BackgroundColor3 = C.amber,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "INSTALL",
		TextColor3 = C.cyanDark,
		TextSize = 18,
		Visible = false,
		ZIndex = 5,
		Parent = frame,
	}, {
		corner(10),
	})
	trove:Connect(buyBtn.Activated, onBuyTechClicked)

	return {
		frame = frame,
		stroke = cardStroke,
		title = title,
		subtitle = subtitle,
		engineLine = engineLine,
		collectionLine = collectionLine,
		coinsLine = coinsLine,
		resetLine = resetLine,
		buyButton = buyBtn,
	}
end

-- the INSTALL confirm step: same look and flow as the Market's Epic+ sell confirm (#376)
local function buildTechConfirm(panel: Frame, trove: any)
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
		Size = UDim2.new(1, -8, 0, 270),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		ZIndex = 21,
		Parent = overlay,
	}, {
		make("UISizeConstraint", { MaxSize = Vector2.new(500, 270) }),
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
		TextSize = 15,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Top,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.new(1, 0, 0, 124),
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
		hideTechConfirm()
	end)

	local confirmBtn: TextButton = make("TextButton", {
		Name = "ConfirmInstall",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.new(0.47, 0, 0, 68),
		BackgroundColor3 = C.danger,
		BorderSizePixel = 0,
		Font = FONT_HEAVY,
		Text = "INSTALL",
		TextColor3 = C.fg,
		TextSize = 17,
		ZIndex = 22,
		Parent = dialog,
	}, {
		corner(10),
		stroke(C.amber, 0.4, 1.2),
	})
	trove:Connect(confirmBtn.Activated, executeTechBuy)
end

local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	table.clear(rows)
	techCard = nil
	confirmOverlay = nil
	confirmBodyLabel = nil
	confirmTechId = nil

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "WorkshopUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 15,
		Enabled = false,
	})
	trove:Add(sg)

	-- Match HUDController UIScale (0.65 on landscape phones, 1.0 on 1280x720 PC)
	local uiScale: UIScale = make("UIScale", { Parent = sg })
	local camConn: RBXScriptConnection? = nil
	local function rescale()
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local vp = cam.ViewportSize
		uiScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.65, 1.25)
	end
	local function bindCamera()
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		local cam = workspace.CurrentCamera
		if cam then
			camConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(rescale)
		end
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

	-- Dimmed backdrop (tap outside to close)
	make("TextButton", {
		Name = "Backdrop",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 1,
		Parent = sg,
	})
	PanelClose.bind(trove, close)

	-- Main Mission Control panel (760x520 logical px -> fits 750x381 phone at 0.65 scale)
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
		make("UISizeConstraint", { MinSize = Vector2.new(460, 340), MaxSize = Vector2.new(760, 520) }),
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
		Text = "STATION // ROCKET PROPULSION",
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
		Text = string.upper(if STATION then STATION.name else "ROCKET WORKSHOP"),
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
		Size = UDim2.fromOffset(180, 42),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 4,
		Parent = header,
	}, {
		corner(8),
		stroke(C.amber, 0.55, 1.2),
		make("UIPadding", { PaddingLeft = UDim.new(0, 12), PaddingRight = UDim.new(0, 12) }),
	})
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

	-- Rocket tier + next look preview strip
	local previewCard: Frame = make("Frame", {
		Name = "RocketPreview",
		Position = UDim2.fromOffset(0, 76),
		Size = UDim2.new(1, 0, 0, 134),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.cyan, 0.7, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 7),
			PaddingBottom = UDim.new(0, 7),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 12),
		}),
	})

	local vpHolder: Frame = make("Frame", {
		Name = "ViewportHolder",
		Size = UDim2.fromOffset(VIEWPORT_WIDTH, VIEWPORT_BOX_HEIGHT),
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.12,
		BorderSizePixel = 0,
		ClipsDescendants = true,
		ZIndex = 4,
		Parent = previewCard,
	}, {
		corner(8),
		stroke(C.cyan, 0.72, 1),
	})

	local vpFrame: ViewportFrame = make("ViewportFrame", {
		Name = "RocketViewport",
		Size = UDim2.new(1, 0, 0, VIEWPORT_HEIGHT),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Ambient = Color3.fromRGB(170, 190, 220),
		LightColor = Color3.fromRGB(255, 250, 240),
		LightDirection = Vector3.new(-1, -1.2, -1),
		ZIndex = 5,
		Parent = vpHolder,
	})
	viewportFrame = vpFrame

	previewFallbackLabel = makeLabel({
		Name = "Fallback",
		Text = "ROCKET",
		Font = FONT_HEAVY,
		TextSize = 13,
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, VIEWPORT_HEIGHT),
		Visible = false,
		ZIndex = 6,
		Parent = vpHolder,
	})

	local badge: Frame = make("Frame", {
		Name = "PreviewBadge",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -4),
		Size = UDim2.new(1, -10, 0, 20),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		ZIndex = 7,
		Parent = vpHolder,
	}, {
		corner(6),
	})
	previewBadgeFrame = badge
	previewBadgeLabel = makeLabel({
		Name = "Text",
		Text = "NEXT: LV 5",
		Font = FONT_HEAVY,
		TextSize = 11,
		TextColor3 = C.cyanDark,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 8,
		Parent = badge,
	})

	local infoBox: Frame = make("Frame", {
		Name = "Summary",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(VIEWPORT_WIDTH + 14, 0),
		Size = UDim2.new(1, -(VIEWPORT_WIDTH + 14), 1, 0),
		ZIndex = 4,
		Parent = previewCard,
	})
	tierTitleLabel = makeLabel({
		Name = "TierTitle",
		Text = "ROCKET TIER T1  |  STAGE 1 / 4",
		Font = FONT_HEAVY,
		TextSize = 16,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 2),
		Size = UDim2.new(0.68, 0, 0, 22),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
		Parent = infoBox,
	})
	maxAltLabel = makeLabel({
		Name = "MaxAlt",
		Text = "MAX ALT 46 KM",
		Font = FONT_HEAVY,
		TextSize = 13,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 4),
		Size = UDim2.new(0.32, 0, 0, 18),
		ZIndex = 5,
		Parent = infoBox,
	})
	techLineLabel = makeLabel({
		Name = "TechLine",
		Text = "Engine Lv 1 / 30  |  Propulsion: Chemical",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 0, 18),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
		Parent = infoBox,
	})

	local nextBox: Frame = make("Frame", {
		Name = "NextAddBox",
		Position = UDim2.fromOffset(0, 50),
		Size = UDim2.new(1, 0, 0, 42),
		BackgroundColor3 = C.panelBot,
		BorderSizePixel = 0,
		ZIndex = 5,
		Parent = infoBox,
	}, {
		corner(8),
		make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10) }),
	})
	nextAddBox = nextBox
	nextAddStroke = make("UIStroke", {
		Color = C.cyan,
		Transparency = 0.72,
		Thickness = 1.2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = nextBox,
	})
	nextAddLabel = makeLabel({
		Name = "NextAdd",
		Text = "",
		Font = FONT,
		TextSize = 14,
		TextColor3 = C.fg,
		TextWrapped = true,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 6,
		Parent = nextBox,
	})

	previewCaptionLabel = makeLabel({
		Name = "PreviewCaption",
		Text = "",
		Font = FONT_BODY,
		TextSize = 12,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 98),
		Size = UDim2.new(1, 0, 0, 18),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
		Parent = infoBox,
	})

	-- Feedback / status line
	statusLabel = makeLabel({
		Name = "Status",
		Text = DEFAULT_STATUS,
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(2, 218),
		Size = UDim2.new(1, -4, 0, 20),
		ZIndex = 4,
		Parent = panel,
	})

	-- Rocket upgrade rows (driven by Config/Base.forSale.rocket)
	local list: ScrollingFrame = make("ScrollingFrame", {
		Name = "UpgradesList",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 244),
		Size = UDim2.new(1, 0, 1, -244),
		CanvasSize = UDim2.fromScale(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollBarThickness = 6,
		ScrollBarImageColor3 = C.cyan,
		ZIndex = 3,
		Parent = panel,
	}, {
		make("UIListLayout", {
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 2),
			PaddingBottom = UDim.new(0, 4),
			PaddingRight = UDim.new(0, 10),
		}),
	})

	for idx, id in rocketUpgradeIds() do
		local u = Upgrades.rocket[id]
		local rowFrame: Frame = make("Frame", {
			Name = "Row_" .. id,
			LayoutOrder = idx,
			Size = UDim2.new(1, 0, 0, 84),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			ZIndex = 4,
			Parent = list,
		}, {
			corner(10),
			make("UIPadding", {
				PaddingTop = UDim.new(0, 7),
				PaddingBottom = UDim.new(0, 7),
				PaddingLeft = UDim.new(0, 14),
				PaddingRight = UDim.new(0, 10),
			}),
		})
		local rowStroke: UIStroke = make("UIStroke", {
			Color = C.disabled,
			Transparency = 0.25,
			Thickness = 1.2,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Parent = rowFrame,
		})
		local rowScale: UIScale = make("UIScale", { Scale = 1, Parent = rowFrame })

		makeLabel({
			Name = "Name",
			Text = u.name,
			Font = FONT_HEAVY,
			TextSize = 18,
			TextColor3 = C.fg,
			Position = UDim2.fromOffset(0, 2),
			Size = UDim2.new(0.48, 0, 0, 24),
			ZIndex = 5,
			Parent = rowFrame,
		})
		local lvlLbl = makeLabel({
			Name = "Level",
			Text = "Lv 1 / " .. tostring(u.maxLevel),
			Font = FONT,
			TextSize = 13,
			TextColor3 = C.cyan,
			Position = UDim2.fromOffset(0, 28),
			Size = UDim2.new(0.48, 0, 0, 18),
			ZIndex = 5,
			Parent = rowFrame,
		})
		local effectLbl = makeLabel({
			Name = "Effect",
			Text = "",
			Font = FONT_BODY,
			TextSize = 13,
			TextColor3 = C.muted,
			Position = UDim2.fromOffset(0, 48),
			Size = UDim2.new(0.4, 0, 0, 18),
			TextTruncate = Enum.TextTruncate.AtEnd,
			ZIndex = 5,
			Parent = rowFrame,
		})
		local costLbl = makeLabel({
			Name = "Cost",
			Text = "",
			Font = FONT_HEAVY,
			TextSize = 16,
			TextColor3 = C.amber,
			TextXAlignment = Enum.TextXAlignment.Right,
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -244, 0.5, 0),
			Size = UDim2.fromOffset(140, 30),
			ZIndex = 5,
			Parent = rowFrame,
		})

		-- BUY button: 168x68 logical px -> 109x44.2 physical px at 0.65 UIScale
		local buyBtn: TextButton = make("TextButton", {
			Name = "Buy",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.fromOffset(168, 68),
			BackgroundColor3 = C.cyan,
			BorderSizePixel = 0,
			Font = FONT_HEAVY,
			Text = "BUY",
			TextColor3 = C.cyanDark,
			TextSize = 16,
			TextWrapped = true,
			ZIndex = 5,
			Parent = rowFrame,
		}, {
			corner(10),
			make("UIPadding", { PaddingLeft = UDim.new(0, 6), PaddingRight = UDim.new(0, 6) }),
		})

		-- x10 / MAX bulk buttons (#400), stacked left of the BUY button
		local bulkButtons: { TextButton } = {}
		for i, def in { { text = "x10" }, { text = "MAX" } } do
			local b: TextButton = make("TextButton", {
				Name = "Bulk_" .. def.text,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -176, 0.5, if i == 1 then -18 else 18),
				Size = UDim2.fromOffset(56, 32),
				BackgroundColor3 = C.cyan,
				BorderSizePixel = 0,
				Font = FONT_HEAVY,
				Text = def.text,
				TextColor3 = C.cyanDark,
				TextSize = 14,
				ZIndex = 5,
				Parent = rowFrame,
			}, { corner(8) })
			table.insert(bulkButtons, b)
		end

		local entry: RowWidgets = {
			id = id,
			bulkButtons = bulkButtons,
			upgrade = u,
			frame = rowFrame,
			stroke = rowStroke,
			scale = rowScale,
			levelLabel = lvlLbl,
			effectLabel = effectLbl,
			costLabel = costLbl,
			buyButton = buyBtn,
		}
		table.insert(rows, entry)

		trove:Connect(buyBtn.Activated, function()
			onBuyClicked(entry)
		end)
		trove:Connect(bulkButtons[1].Activated, function()
			onBuyClicked(entry, 10)
		end)
		trove:Connect(bulkButtons[2].Activated, function()
			onBuyClicked(entry, "max")
		end)
	end

	techCard = buildTechCard(list, trove)
	buildTechConfirm(panel, trove)

	sg.Parent = pg
	return sg
end

function WorkshopController.open()
	if not isAtBase() or not isStationUnlocked(DataController.get()) then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		refresh()
		if cardScale then
			cardScale.Scale = 0.92
			TweenService:Create(cardScale, POP, { Scale = 1 }):Play()
		end
		BaseEvents.StationOpened:Fire(STATION_ID)
	else
		refresh()
	end
end

function WorkshopController.close()
	close()
end

function WorkshopController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- Station discovery, ProximityPrompt, and world locked look
----------------------------------------------------------------------------
-- the player's own plot (PlotLocator); other plots' Workshops never open this UI
local function stationContainer(): Instance?
	return PlotLocator.root()
end

local function isWorkshopPromptPart(inst: Instance): boolean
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

local function buildLockBanner(part: BasePart): BillboardGui
	local old = part:FindFirstChild("WorkshopLockBanner")
	if old and old:IsA("BillboardGui") then
		return old
	end
	local bb: BillboardGui = make("BillboardGui", {
		Name = "WorkshopLockBanner",
		Adornee = part,
		Size = UDim2.fromOffset(244, 62),
		StudsOffsetWorldSpace = Vector3.new(0, 4.2, 0),
		MaxDistance = 44,
		AlwaysOnTop = false,
		ResetOnSpawn = false,
		Enabled = false,
		Parent = part,
	})
	local card: Frame = make("Frame", {
		Name = "Card",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Parent = bb,
	}, {
		corner(10),
		make("UIGradient", {
			Rotation = 90,
			Color = ColorSequence.new(C.panelTop, C.panelBot),
		}),
		stroke(C.amber, 0.3, 1.8),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
			PaddingLeft = UDim.new(0, 10),
			PaddingRight = UDim.new(0, 10),
		}),
	})
	makeLabel({
		Name = "Header",
		Text = "LOCKED  //  ROCKET WORKSHOP",
		Font = FONT_HEAVY,
		TextSize = 12,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 2),
		Size = UDim2.new(1, 0, 0, 18),
		Parent = card,
	})
	makeLabel({
		Name = "Hint",
		Text = LOCKED_MESSAGE,
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.fg,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextWrapped = true,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, 0, 0, 26),
		Parent = card,
	})
	return bb
end

local function buildLockShade(model: Model): Highlight
	local old = model:FindFirstChild("WorkshopLockedShade")
	if old and old:IsA("Highlight") then
		return old
	end
	local hl: Highlight = make("Highlight", {
		Name = "WorkshopLockedShade",
		Adornee = model,
		DepthMode = Enum.HighlightDepthMode.Occluded,
		FillColor = Color3.fromRGB(14, 20, 34),
		FillTransparency = 0.55,
		OutlineColor = Color3.fromRGB(120, 138, 170),
		OutlineTransparency = 0.35,
		Enabled = false,
		Parent = model,
	})
	return hl
end

local function syncStationState()
	local atBase = isAtBase()
	local data = DataController.get()
	local dataLoaded = data ~= nil
	local unlocked = isStationUnlocked(data)
	local container = stationContainer()

	for i = #stationHooks, 1, -1 do
		local h = stationHooks[i]
		if not h.part.Parent or not h.model.Parent or not h.prompt.Parent then
			if h.lockBanner.Parent then
				h.lockBanner:Destroy()
			end
			if h.lockShade.Parent then
				h.lockShade:Destroy()
			end
			table.remove(stationHooks, i)
		else
			local inMyPlot = atBase and container ~= nil and h.part:IsDescendantOf(container)
			local promptOn = inMyPlot and dataLoaded and unlocked
			local lockedLookOn = inMyPlot and dataLoaded and not unlocked
			if h.prompt.Enabled ~= promptOn then
				h.prompt.Enabled = promptOn
			end
			if h.lockBanner.Enabled ~= lockedLookOn then
				h.lockBanner.Enabled = lockedLookOn
			end
			if h.lockShade.Enabled ~= lockedLookOn then
				h.lockShade.Enabled = lockedLookOn
			end
		end
	end

	if (not atBase or not unlocked) and isOpen then
		close()
	end
end

local function hookPrompt(part: BasePart)
	local model = part.Parent
	if not (model and model:IsA("Model")) then
		return
	end
	local existing = part:FindFirstChild("WorkshopPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "WorkshopPrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Upgrade Rocket"
	prompt.ObjectText = if STATION then STATION.name else "Rocket Workshop"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = false
	prompt.Parent = part
	prompt.Triggered:Connect(WorkshopController.open)

	local hook: StationHook = {
		part = part,
		model = model,
		prompt = prompt,
		lockBanner = buildLockBanner(part),
		lockShade = buildLockShade(model),
	}
	table.insert(stationHooks, hook)
	syncStationState()
end

local function scanPrompts()
	local container = stationContainer()
	if container then
		for _, d in container:GetDescendants() do
			if isWorkshopPromptPart(d) then
				hookPrompt(d :: BasePart)
			end
		end
	end
	syncStationState()
end

function WorkshopController.start()
	scanPrompts()

	workspace.DescendantAdded:Connect(function(d: Instance)
		if isWorkshopPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end)

	PlotLocator.Changed:Connect(scanPrompts)

	-- Keep prompt & locked look synced with base phase, plot ownership, and unlock state
	task.spawn(function()
		while true do
			task.wait(0.25)
			syncStationState()
		end
	end)

	LaunchEvents.ChapterChosen:Connect(close)
	BaseEvents.StationOpened:Connect(function(stationId: string)
		if stationId ~= STATION_ID then
			close()
		end
	end)
	DataController.Loaded:Connect(function()
		syncStationState()
		if isOpen then
			refresh()
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if key == "stats" then
			syncStationState()
		end
		if isOpen and (key == "rocket" or key == "coins" or key == "stats" or key == "collection") then
			refresh()
		end
	end)
end

return WorkshopController
