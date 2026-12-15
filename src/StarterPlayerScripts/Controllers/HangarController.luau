--!strict
-- HangarController (Stage 5 #173): Drone Hangar station UI (plan/00_GAME_DESIGN.md §5,
-- plan/02_CONTENT.md §4). Walk up to the player's Hangar station -> ProximityPrompt ->
-- Mission Control panel listing all 7 drone stat upgrades in Config/Base.forSale.drone.
-- Server is authoritative: UI shows EconomyRules quotes, invokes BuyUpgrade("drone", id),
-- fires BaseEvents.UpgradeBought on ok, and refreshes from DataController.Changed.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Base = require(Shared.Config.Base)
local Drone = require(Shared.Config.Drone)
local Tech = require(Shared.Config.Tech)
local Upgrades = require(Shared.Config.Upgrades)
local EconomyRules = require(Shared.EconomyRules)
local HitsText = require(Shared.HitsText)
local Net = require(Shared.Net)
local NumberFormat = require(Shared.Util.NumberFormat)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PlotLocator = require(Controllers.PlotLocator)
local PanelLayout = require(script.Parent.PanelLayout)
local UiLayers = require(script.Parent.UiLayers)

local player = Players.LocalPlayer

local HangarController = {}

local STATION_ID = "Hangar"
local STATION = Base.stationById[STATION_ID]

-- Display order for the 7 drone upgrades (filtered by Config/Base.forSale.drone)
local PREFERRED_ORDER = {
	"battery",
	"speed",
	"beamStrength",
	"beamRange",
	"cargo",
	"scanner",
	"armor",
}

-- Mission Control palette (matches HUDController / LaunchConsoleController)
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

local SPIN_SPEED = 0.7
local FILL_HEIGHT = 0.68
local FILL_WIDTH = 0.88

type RowWidgets = {
	id: string,
	upgrade: Upgrades.Upgrade,
	bulkButtons: { TextButton }, -- x10, MAX
	frame: Frame,
	stroke: UIStroke,
	scale: UIScale,
	levelLabel: TextLabel,
	statLabel: TextLabel,
	costLabel: TextLabel,
	buyButton: TextButton,
}

type BuyResult = {
	ok: boolean,
	level: number?,
	cost: number?,
	bought: number?,
	spent: number?,
	reason: string?,
}

local gui: ScreenGui? = nil
local guiTrove: any = nil
local viewportTrove: any = nil
local cardScale: UIScale? = nil
local coinsLabel: TextLabel? = nil
local totalLevelLabel: TextLabel? = nil
local headerLabel: TextLabel? = nil
local tierLabel: TextLabel? = nil
local summaryLine1: TextLabel? = nil
local summaryLine2: TextLabel? = nil
local statusLabel: TextLabel? = nil
local viewportFrame: ViewportFrame? = nil
local rows: { RowWidgets } = {}
local prompts: { ProximityPrompt } = {}
local buying: { [string]: boolean } = {}
local isOpen = false
local statusGen = 0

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
	if unit == "hits" then
		return HitsText.count(v)
	end
	local num = formatNumber(v)
	if not unit or unit == "" then
		return num
	end
	if unit == "s" or unit == "x" then
		return num .. unit
	end
	return num .. " " .. unit
end

-- Multiplier rows ("x" unit) read as a bonus percent for kids: "+0% -> +2.5% speed";
-- seconds / studs / slots keep their absolute text ("90s -> 96s").
local function formatChange(u: any, curVal: number, nextVal: number, level: number, maxLevel: number): string
	if u.unit == "hits" then
		return HitsText.change(u.value, level, maxLevel)
	end
	if u.unit == "x" then
		return string.format(
			"%s -> %s %s",
			NumberFormat.bonusPercent(curVal),
			NumberFormat.bonusPercent(nextVal),
			string.lower(u.name)
		)
	end
	return string.format("%s -> %s", formatStat(curVal, u.unit), formatStat(nextVal, u.unit))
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
		return "Station locked"
	end
	return "Unavailable"
end

local function droneUpgradeIds(): { string }
	local forSale = Base.forSale.drone
	local ids: { string } = {}
	local added: { [string]: boolean } = {}
	if not forSale then
		return ids
	end
	for _, id in PREFERRED_ORDER do
		if forSale[id] and Upgrades.drone[id] then
			table.insert(ids, id)
			added[id] = true
		end
	end
	local extras: { string } = {}
	for id, enabled in forSale do
		if enabled and not added[id] and Upgrades.drone[id] then
			table.insert(extras, id)
		end
	end
	table.sort(extras)
	for _, id in extras do
		table.insert(ids, id)
	end
	return ids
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
				statusLabel.Text = "Upgrade your drone systems for deeper flights"
				statusLabel.TextColor3 = C.muted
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
-- Drone 3D preview (only ticks while the Hangar panel is open)
----------------------------------------------------------------------------
local function stopPreview()
	if viewportTrove then
		viewportTrove:Clean()
		viewportTrove = nil
	end
end

local function currentDroneTier(): Drone.Tier
	local data = DataController.get()
	local tech = data and data.rocket and data.rocket.tech
	return Drone.tierFor(if typeof(tech) == "string" then tech else nil)
end

local function techName(id: string): string
	local t = Tech.byId[id]
	return if t then t.name else id
end

local function startPreview()
	stopPreview()
	local vp = viewportFrame
	if not vp then
		return
	end
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local drones = assets and assets:FindFirstChild("Drones")
	local tpl = Drone.resolveModel(drones, currentDroneTier())
	if not tpl then
		return
	end

	local trove = Trove.new()
	viewportTrove = trove

	local m = tpl:Clone()
	m.Name = "PreviewDrone"
	for _, d in m:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("ParticleEmitter") then
			d:Destroy()
		end
	end
	trove:Add(m)

	local cam: Camera = trove:Add(make("Camera", { FieldOfView = 34, Parent = vp }))
	vp.CurrentCamera = cam

	m:PivotTo(CFrame.new())
	local box, size = m:GetBoundingBox()
	local centre = box.Position
	local radius = math.max(size.Magnitude / 2, 0.5)
	local tanHalf = math.tan(math.rad(cam.FieldOfView / 2))
	local aspect = 116 / 72
	local halfY = math.max(size.Y / 2, 0.25)
	local halfXZ = math.max(math.sqrt(size.X * size.X + size.Z * size.Z) / 2, 0.25)
	local dist = math.max(halfY / (FILL_HEIGHT * tanHalf), halfXZ / (FILL_WIDTH * tanHalf * aspect)) + halfXZ * 0.25
	cam.CFrame = CFrame.lookAt(Vector3.new(0, dist * 0.22, dist), Vector3.zero)
	m.Parent = vp

	local t0 = os.clock()
	trove:Connect(RunService.RenderStepped, function()
		local t = os.clock() - t0
		local spin = CFrame.Angles(math.sin(t * 1.4) * 0.06, t * SPIN_SPEED + 0.5, 0)
		local bob = CFrame.new(0, math.sin(t * 2.0) * radius * 0.04, 0)
		m:PivotTo(bob * spin * CFrame.new(-centre))
	end)
end

----------------------------------------------------------------------------
-- State -> UI refresh
----------------------------------------------------------------------------
local function refresh()
	local data = DataController.get()
	local atBase = isAtBase()
	local coins = if data and typeof(data.coins) == "number" then data.coins else 0
	if coinsLabel then
		coinsLabel.Text = NumberFormat.coins(coins, true)
	end

	local totalLvl = 0
	local totalMax = 0
	local statValues: { [string]: string } = {}

	for _, row in rows do
		local u = row.upgrade
		totalMax += u.maxLevel
		if not data then
			row.levelLabel.Text = "Lv - / " .. tostring(u.maxLevel)
			row.statLabel.Text = "Loading..."
			row.costLabel.Text = "-"
			row.costLabel.TextColor3 = C.muted
			row.buyButton.Text = "..."
			row.buyButton.BackgroundColor3 = C.disabled
			row.buyButton.TextColor3 = C.muted
			row.buyButton.AutoButtonColor = false
			continue
		end

		local q = EconomyRules.quote(data, "drone", row.id)
		totalLvl += q.level
		local curVal = u.value(q.level)
		statValues[row.id] = formatStat(curVal, u.unit)

		local isMax = q.reason == "max" or q.level >= q.maxLevel
		if isMax then
			row.levelLabel.Text = string.format("Lv %d / %d  MAX", q.level, q.maxLevel)
			row.levelLabel.TextColor3 = C.amber
			row.statLabel.Text = (
				if u.unit == "x"
					then NumberFormat.bonusPercent(curVal) .. " " .. string.lower(u.name)
					else formatStat(curVal, u.unit)
			) .. "  (MAX)"
			row.statLabel.TextColor3 = C.fg
			row.costLabel.Text = "MAX"
			row.costLabel.TextColor3 = C.muted
		else
			local nextVal = u.value(q.level + 1)
			row.levelLabel.Text = string.format("Lv %d / %d", q.level, q.maxLevel)
			row.levelLabel.TextColor3 = C.cyan
			row.statLabel.Text = formatChange(u, curVal, nextVal, q.level, q.maxLevel)
			row.statLabel.TextColor3 = C.muted
			row.costLabel.Text = NumberFormat.coins(q.cost, true)
			row.costLabel.TextColor3 = if q.reason == "coins" then C.danger else C.amber
		end

		-- x10 / MAX: shown while the next level can be bought (the server checks every level)
		local bulkOn = atBase and q.ok and not buying[row.id]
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

	local droneTier = currentDroneTier()
	if headerLabel then
		headerLabel.Text = "YOUR DRONE: " .. string.upper(droneTier.name)
	end
	if tierLabel then
		tierLabel.Text = Drone.unlockText(droneTier, techName) or "Top drone tier"
	end
	if totalLevelLabel then
		totalLevelLabel.Text = string.format("TOTAL LV %d / %d", totalLvl, totalMax)
	end
	if summaryLine1 then
		summaryLine1.Text = string.format(
			"Battery %s  |  Speed %s  |  Beam %s (%s)",
			statValues.battery or "-",
			statValues.speed or "-",
			statValues.beamStrength or "-",
			statValues.beamRange or "-"
		)
	end
	if summaryLine2 then
		summaryLine2.Text = string.format(
			"Cargo %s  |  Scanner %s  |  Hull %s",
			statValues.cargo or "-",
			statValues.scanner or "-",
			statValues.armor or "-"
		)
	end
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
	if data then
		local q = EconomyRules.quote(data, "drone", row.id)
		if not q.ok then
			setStatus(friendlyReason(q.reason), if q.reason == "coins" then C.danger else C.muted, 2.5)
			refresh()
			return
		end
	end

	buying[row.id] = true
	refresh()

	task.spawn(function()
		local callOk, res = pcall(Net.invoke, "BuyUpgrade", "drone", row.id, amount)
		buying[row.id] = nil
		if callOk and typeof(res) == "table" then
			local r = res :: BuyResult
			if r.ok then
				local newLevel = r.level or 1
				flashRow(row)
				AudioController.play("UpgradeBought")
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
				else
					setStatus(string.format("Upgraded %s to Lv %d!", row.upgrade.name, newLevel), C.success, 2.5)
				end
				BaseEvents.UpgradeBought:Fire("drone", row.id, newLevel)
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
-- Open / Close
----------------------------------------------------------------------------
local function close()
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

local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	table.clear(rows)

	local pg = player:WaitForChild("PlayerGui")
	local sg: ScreenGui = make("ScreenGui", {
		Name = "HangarUI",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)

	-- the panel scale rule + safe area (PanelLayout, phone test K3)
	PanelLayout.bindScale(sg, trove)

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

	-- Main Mission Control panel (760x540 logical px -> fits 750x381 phone at 0.65 scale)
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
		make("UISizeConstraint", { MinSize = Vector2.new(460, 340), MaxSize = Vector2.new(760, 540) }),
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
	PanelLayout.fit(panel, Vector2.new(460, 340), Vector2.new(760, 540)) -- always inside the safe area (phone test K3)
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
		Text = "STATION // DRONE SYSTEMS",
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
		Text = string.upper(if STATION then STATION.name else "DRONE HANGAR"),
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

	-- Your Drone preview strip (ViewportFrame + live stat summary)
	local preview: Frame = make("Frame", {
		Name = "DronePreview",
		Position = UDim2.fromOffset(0, 76),
		Size = UDim2.new(1, 0, 0, 84),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		ZIndex = 3,
		Parent = panel,
	}, {
		corner(10),
		stroke(C.cyan, 0.72, 1.2),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 6),
			PaddingBottom = UDim.new(0, 6),
			PaddingLeft = UDim.new(0, 8),
			PaddingRight = UDim.new(0, 12),
		}),
	})

	local vpFrame: ViewportFrame = make("ViewportFrame", {
		Name = "DroneViewport",
		Size = UDim2.fromOffset(116, 72),
		BackgroundColor3 = C.panelBot,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Ambient = Color3.fromRGB(165, 185, 215),
		LightColor = Color3.fromRGB(255, 250, 240),
		LightDirection = Vector3.new(-1, -1.2, -1),
		ZIndex = 4,
		Parent = preview,
	}, {
		corner(8),
		stroke(C.cyan, 0.75, 1),
	})
	viewportFrame = vpFrame

	local infoBox: Frame = make("Frame", {
		Name = "Summary",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(130, 0),
		Size = UDim2.new(1, -130, 1, 0),
		ZIndex = 4,
		Parent = preview,
	})
	headerLabel = makeLabel({
		Name = "Header",
		Text = "YOUR DRONE",
		Font = FONT_HEAVY,
		TextSize = 15,
		TextColor3 = C.cyan,
		Position = UDim2.fromOffset(0, 2),
		Size = UDim2.new(0.55, 0, 0, 20),
		ZIndex = 5,
		Parent = infoBox,
	})
	totalLevelLabel = makeLabel({
		Name = "TotalLevel",
		Text = "TOTAL LV 7 / 175",
		Font = FONT,
		TextSize = 13,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 3),
		Size = UDim2.new(0.45, 0, 0, 18),
		ZIndex = 5,
		Parent = infoBox,
	})
	summaryLine1 = makeLabel({
		Name = "Line1",
		Text = "",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.fg,
		Position = UDim2.fromOffset(0, 22),
		Size = UDim2.new(1, 0, 0, 20),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
		Parent = infoBox,
	})
	summaryLine2 = makeLabel({
		Name = "Line2",
		Text = "",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(0, 40),
		Size = UDim2.new(1, 0, 0, 20),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
		Parent = infoBox,
	})
	tierLabel = makeLabel({
		Name = "TierUnlock",
		Text = "",
		Font = FONT,
		TextSize = 12,
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(0, 58),
		Size = UDim2.new(1, 0, 0, 14),
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 5,
		Parent = infoBox,
	})

	-- Feedback / status line
	statusLabel = makeLabel({
		Name = "Status",
		Text = "Upgrade your drone systems for deeper flights",
		Font = FONT_BODY,
		TextSize = 13,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(2, 166),
		Size = UDim2.new(1, -4, 0, 20),
		ZIndex = 4,
		Parent = panel,
	})

	-- Upgrade rows list
	local list: ScrollingFrame = make("ScrollingFrame", {
		Name = "UpgradesList",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 192),
		Size = UDim2.new(1, 0, 1, -192),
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

	for idx, id in droneUpgradeIds() do
		local u = Upgrades.drone[id]
		local rowFrame: Frame = make("Frame", {
			Name = "Row_" .. id,
			LayoutOrder = idx,
			Size = UDim2.new(1, 0, 0, 82),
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
			Size = UDim2.new(0.4, 0, 0, 24),
			ZIndex = 5,
			Parent = rowFrame,
		})
		local lvlLbl = makeLabel({
			Name = "Level",
			Text = "Lv 1 / " .. tostring(u.maxLevel),
			Font = FONT,
			TextSize = 13,
			TextColor3 = C.cyan,
			Position = UDim2.fromOffset(0, 27),
			Size = UDim2.new(0.46, 0, 0, 18),
			ZIndex = 5,
			Parent = rowFrame,
		})
		local statLbl = makeLabel({
			Name = "Stat",
			Text = "",
			Font = FONT_BODY,
			TextSize = 14,
			TextColor3 = C.muted,
			Position = UDim2.fromOffset(0, 47),
			Size = UDim2.new(0.4, 0, 0, 18),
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
			Position = UDim2.new(1, -268, 0.5, 0),
			Size = UDim2.fromOffset(120, 30),
			ZIndex = 5,
			Parent = rowFrame,
		})

		-- BUY button: 112x68 logical px -> 73x44.2 physical px at 0.65 UIScale
		local buyBtn: TextButton = make("TextButton", {
			Name = "Buy",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Size = UDim2.fromOffset(112, 68),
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

		-- x10 / MAX bulk buttons, side by side left of BUY (68 tall = 44 px at 0.65 UIScale)
		local bulkButtons: { TextButton } = {}
		for i, text in { "x10", "MAX" } do
			local b: TextButton = make("TextButton", {
				Name = "Bulk_" .. text,
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, if i == 1 then -190 else -120, 0.5, 0),
				Size = UDim2.fromOffset(64, 68),
				BackgroundColor3 = C.cyan,
				BorderSizePixel = 0,
				Font = FONT_HEAVY,
				Text = text,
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
			statLabel = statLbl,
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

	sg.Parent = pg
	return sg
end

function HangarController.open()
	if not isAtBase() then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	refresh()
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		startPreview()
		if cardScale then
			cardScale.Scale = 0.92
			TweenService:Create(cardScale, POP, { Scale = 1 }):Play()
		end
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
end

function HangarController.close()
	close()
end

function HangarController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- Station discovery & ProximityPrompt
----------------------------------------------------------------------------
-- the player's own plot (PlotLocator); other plots' Hangars never open this UI
local function stationContainer(): Instance?
	return PlotLocator.root()
end

local function isHangarPromptPart(inst: Instance): boolean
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
	local existing = part:FindFirstChild("HangarPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		return
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "HangarPrompt"
	prompt.ActionText = if STATION then STATION.prompt else "Upgrade Drone"
	prompt.ObjectText = if STATION then STATION.name else "Drone Hangar"
	prompt.HoldDuration = 0.2
	prompt.MaxActivationDistance = 12
	prompt.RequiresLineOfSight = false
	prompt.Enabled = isAtBase()
	prompt.Parent = part
	prompt.Triggered:Connect(HangarController.open)
	table.insert(prompts, prompt)
end

local function scanPrompts()
	local container = stationContainer()
	if not container then
		return
	end
	for _, d in container:GetDescendants() do
		if isHangarPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end
end

function HangarController.start()
	scanPrompts()

	workspace.DescendantAdded:Connect(function(d: Instance)
		if isHangarPromptPart(d) then
			hookPrompt(d :: BasePart)
		end
	end)

	PlotLocator.Changed:Connect(scanPrompts)

	-- Keep prompts enabled only at the base (and on the player's own plot); close panel on launch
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
		if isOpen and (key == "drone" or key == "coins" or key == "stats") then
			refresh()
		end
	end)
end

return HangarController
