--!strict
-- AchievementBoardController (Stage 10 #469): the Achievement Board panel (plan/00_GAME_DESIGN.md §12b).
-- The board's ProximityPrompt carries the CollectionService tag "AchievementBoard" (the lead builds
-- it in Studio); this controller only finds it and opens the panel.
--   * six category tabs (Rocket, Collection, Rarity, Rifts, Skill, Economy)
--   * one row per track: name, tier pips, progress bar, reward, CLAIM when the next tier is reached
--   * a "Titles" strip: owned titles + EQUIP
-- The server decides everything (ClaimAchievement / EquipTitle); this asks and redraws from
-- `data.achievements` and `data.titles`. Closes via X / Esc / B only (PanelClose).
--
-- Config/Achievements and ProgressDataRules are merged (#463). AchievementRules (#475) may not be:
-- it is soft-required, and claimableTier falls back to an inline copy of the rule (progress >= goal
-- of the next unclaimed tier; derived tracks read their value from ProgressDataRules.derivedValues).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local PanelClose = require(Shared.Util.PanelClose)
local Config = require(Shared.Config.Achievements)
local Net = require(Shared.Net)
local PurchaseNotice = require(Shared.PurchaseNotice)
local NumberFormat = require(Shared.Util.NumberFormat)
local ProgressDataRules = require(Shared.ProgressDataRules)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PanelLayout = require(Controllers.PanelLayout)
local PurchaseNoticeController = require(Controllers.PurchaseNoticeController)
local UiLayers = require(Controllers.UiLayers)

local player = Players.LocalPlayer

local AchievementBoardController = {}

local STATION_ID = "AchievementBoard"
local TAG = "AchievementBoard"
local CATEGORIES = { "Rocket", "Collection", "Rarity", "Rifts", "Skill", "Economy" }

-- short tab captions where the category name is too wide for a phone
local TAB_NAMES: { [string]: string } = { Collection = "Collect" }

-- Text must be >= 10.5 real px; the panel scale floor is 0.65, so no TextSize below 17 (17 * 0.65 = 11).
local TEXT_MIN = 17
local ROW_HEIGHT = 92
local BTN_H = 56 -- logical; padHit grows the touch area to 68 logical (44 real px at the 0.65 floor)

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	violet = Color3.fromRGB(176, 140, 255),
	disabled = Color3.fromRGB(36, 49, 74),
}

type Part = { letter: string, color: Color3, text: string }
type Reward = { coins: number?, essence: number?, potions: { [string]: number }?, title: string? }
type Tier = { goal: number, reward: Reward }
type Track = {
	id: string,
	name: string?,
	category: string,
	stat: string?,
	derived: boolean?,
	tiers: { Tier },
}

-- soft requires (see the header): nil until the modules are merged
local function softRequire(parent: Instance?, name: string): any?
	local m = if parent then parent:FindFirstChild(name) else nil
	if m and m:IsA("ModuleScript") then
		local ok, res = pcall(require, m)
		if ok then
			return res
		end
		warn("[AchievementBoard] " .. name .. " failed to load: " .. tostring(res))
	end
	return nil
end

local Rules: any? = softRequire(Shared, "AchievementRules")

local function tracksOf(): { Track }
	return (Config :: any).tracks
end

local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local isBusy = false
local currentCategory = CATEGORIES[1]
local connectedPrompts: { [ProximityPrompt]: boolean } = {}

local statusLabel: TextLabel? = nil
local rowsScroll: ScrollingFrame? = nil
local titlesScroll: ScrollingFrame? = nil
local tabButtons: { [string]: TextButton } = {}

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
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextColor3 = props.TextColor3 or C.fg
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextSize = math.max(props.TextSize or TEXT_MIN, TEXT_MIN)
	return make("TextLabel", props)
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

----------------------------------------------------------------------------
-- data helpers
----------------------------------------------------------------------------
local function entryOf(data: any, id: string): any
	local all = if typeof(data) == "table" then data.achievements else nil
	local e = if typeof(all) == "table" then all[id] else nil
	if typeof(e) == "table" then
		return e
	end
	return nil
end

-- (progress, claimed) of a track; derived tracks read their value from the profile
local function progressOf(track: Track, e: any, derived: { [string]: number }): (number, number)
	local claimed = if e and typeof(e.claimed) == "number" then e.claimed else 0
	if track.derived then
		return derived[track.stat or ""] or 0, claimed
	end
	return if e and typeof(e.progress) == "number" then e.progress else 0, claimed
end

-- the tier index that can be claimed now, or nil
local function claimableTier(track: Track, e: any, derived: { [string]: number }): number?
	if Rules and typeof(Rules.claimableTier) == "function" then
		local ok, res = pcall(Rules.claimableTier, track, e, derived)
		if ok and (res == nil or typeof(res) == "number") then
			return res
		end
	end
	local progress, claimed = progressOf(track, e, derived)
	local nextTier = track.tiers[claimed + 1]
	if nextTier and progress >= nextTier.goal then
		return claimed + 1
	end
	return nil
end

local function prettyTitle(id: string): string
	local names: any = (Config :: any).titles
	local named = if names then names[id] else nil
	if typeof(named) == "string" then
		return named
	elseif typeof(named) == "table" and typeof(named.name) == "string" then
		return named.name
	end
	return (id:gsub("(%l)(%u)", "%1 %2"):gsub("_", " "))
end

-- owned titles as a list (the data may hold a list or an id set)
local function ownedTitles(data: any): ({ string }, string)
	local t = if typeof(data) == "table" then data.titles else nil
	local list: { string } = {}
	local equipped = ""
	if typeof(t) == "table" then
		if typeof(t.equipped) == "string" then
			equipped = t.equipped
		end
		local owned = t.owned
		if typeof(owned) == "table" then
			for k, v in owned do
				if typeof(k) == "number" and typeof(v) == "string" then
					table.insert(list, v)
				elseif typeof(k) == "string" and v == true then
					table.insert(list, k)
				end
			end
		end
	end
	table.sort(list)
	return list, equipped
end

local function rewardParts(r: Reward): { Part }
	local out: { Part } = {}
	if r.coins and r.coins > 0 then
		table.insert(out, { letter = "C", color = C.amber, text = NumberFormat.short(r.coins) })
	end
	if r.essence and r.essence > 0 then
		table.insert(out, { letter = "E", color = C.violet, text = NumberFormat.short(r.essence) })
	end
	if r.potions then
		for _, n in r.potions do
			table.insert(out, { letter = "P", color = C.success, text = "x" .. tostring(n) })
		end
	end
	if r.title then
		table.insert(out, { letter = "T", color = C.cyan, text = prettyTitle(r.title) })
	end
	return out
end

----------------------------------------------------------------------------
-- feedback
----------------------------------------------------------------------------
local function setStatus(text: string, color: Color3)
	local l = statusLabel
	if not l then
		return
	end
	l.Text = text
	l.TextColor3 = color
	l.TextTransparency = 0
	local stamp = os.clock()
	l:SetAttribute("Stamp", stamp)
	if text ~= "" then
		task.delay(3, function()
			if l.Parent and l:GetAttribute("Stamp") == stamp then
				TweenService:Create(l, TweenInfo.new(0.4), { TextTransparency = 1 }):Play()
			end
		end)
	end
end

local function friendlyReason(reason: string?): string
	if reason == "not_ready" or reason == "goal" then
		return "Not there yet"
	elseif reason == "claimed" or reason == "done" then
		return "Already claimed"
	elseif reason == "not_on_plot" then
		return "Go back to your base to do this!"
	elseif reason == "inrun" then
		return "Land first, then claim"
	elseif reason == "owned" or reason == "not_owned" then
		return "You don't have that title"
	end
	return "Try again"
end

-- small celebration: a burst of "+reward" text rising from the claimed row and the row flashing green
local function celebrate(row: GuiObject?, rewardText: string)
	local g = gui
	if not (g and row and row.Parent) then
		return
	end
	local flash: Frame = make("Frame", {
		BackgroundColor3 = C.success,
		BackgroundTransparency = 0.55,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = row,
	}, { corner(10) })
	TweenService:Create(flash, TweenInfo.new(0.7), { BackgroundTransparency = 1 }):Play()
	task.delay(0.8, function()
		flash:Destroy()
	end)
	local pop: TextLabel = label({
		Text = rewardText,
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(300, 34),
		ZIndex = 6,
		Parent = row,
	})
	TweenService:Create(pop, TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.new(0.5, 0, 0.5, -34),
		TextTransparency = 1,
	}):Play()
	task.delay(1.2, function()
		pop:Destroy()
	end)
end

----------------------------------------------------------------------------
-- requests
----------------------------------------------------------------------------
local function requestClaim(track: Track, tierIndex: number, row: GuiObject?)
	if isBusy then
		return
	end
	isBusy = true
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke("ClaimAchievement", track.id)
		end)
		isBusy = false
		if ok and typeof(res) == "table" and res.ok then
			local tier = track.tiers[tierIndex]
			local parts: { Part } = if tier then rewardParts(tier.reward) else {}
			local texts = {}
			for _, p in parts do
				table.insert(texts, "+" .. p.text)
			end
			celebrate(row, if #texts > 0 then table.concat(texts, "  ") else "Claimed!")
			local reward = if tier then tier.reward else nil
			local hint = PurchaseNotice.potionHint(reward) or PurchaseNotice.titleHint(reward)
			if hint ~= nil then
				PurchaseNoticeController.show(hint)
			end
			setStatus((track.name or track.id) .. " claimed!", C.success)
		else
			setStatus(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.danger)
		end
	end)
end

local function requestEquip(titleId: string)
	if isBusy then
		return
	end
	isBusy = true
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke("EquipTitle", titleId)
		end)
		isBusy = false
		if ok and typeof(res) == "table" and res.ok then
			setStatus("Title: " .. prettyTitle(titleId), C.success)
		else
			setStatus(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.danger)
		end
	end)
end

----------------------------------------------------------------------------
-- redraw
----------------------------------------------------------------------------
local function actionButton(parent: Instance, text: string, color: Color3, textColor: Color3, onClick: (() -> ())?)
	-- inert pills (DONE / goal) are plain labels, not buttons, so no touch-size rule applies
	local btn: any = make(if onClick then "TextButton" else "TextLabel", {
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(150, BTN_H),
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBlack,
		Text = text,
		TextColor3 = textColor,
		TextSize = 20,
		Parent = parent,
	}, { corner(10) })
	if onClick then
		btn.Activated:Connect(onClick)
		PanelLayout.padHit(btn, onClick)
	end
	return btn
end

local function buildTrackRow(scroll: Instance, track: Track, order: number, data: any, derived: { [string]: number })
	local e = entryOf(data, track.id)
	local progress, claimed = progressOf(track, e, derived)
	local tierCount = #track.tiers
	local claimable = claimableTier(track, e, derived)
	local allDone = claimed >= tierCount
	local shownTier = math.min(claimed + 1, tierCount)
	local tier = track.tiers[shownTier]

	local row: Frame = make("Frame", {
		Name = track.id,
		LayoutOrder = order,
		Size = UDim2.new(1, -8, 0, ROW_HEIGHT),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Parent = scroll,
	}, {
		corner(10),
		make("UIStroke", {
			Color = if claimable then C.success elseif allDone then C.muted else C.cyan,
			Transparency = if claimable then 0.1 else 0.75,
			Thickness = 1.5,
		}),
	})

	label({
		Text = track.name or track.id,
		Font = Enum.Font.GothamBlack,
		TextSize = 20,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -190, 0, 24),
		Parent = row,
	})

	-- tier pips: done = green, claimable = amber, rest = dim
	local pips: Frame = make("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(14, 36),
		Size = UDim2.new(1, -190, 0, 12),
		Parent = row,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for i = 1, tierCount do
		make("Frame", {
			LayoutOrder = i,
			Size = UDim2.fromOffset(22, 10),
			BackgroundColor3 = if i <= claimed then C.success elseif i == claimable then C.amber else C.track,
			BorderSizePixel = 0,
			Parent = pips,
		}, { corner(5) })
	end

	-- progress bar toward the next unclaimed tier
	local goal = if tier then math.max(1, tier.goal) else 1
	local shown = if allDone then goal else math.min(progress, goal)
	local bar: Frame = make("Frame", {
		Position = UDim2.fromOffset(14, 56),
		Size = UDim2.new(1, -190, 0, 10),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		Parent = row,
	}, { corner(5) })
	make("Frame", {
		Size = UDim2.fromScale(math.clamp(shown / goal, 0, 1), 1),
		BackgroundColor3 = if allDone then C.muted elseif claimable then C.success else C.cyan,
		BorderSizePixel = 0,
		Parent = bar,
	}, { corner(5) })
	label({
		Text = if allDone
			then "ALL TIERS DONE"
			else string.format("%s / %s", NumberFormat.short(shown), NumberFormat.short(goal)),
		Font = Enum.Font.GothamMedium,
		TextSize = TEXT_MIN,
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(14, 68),
		Size = UDim2.new(0.5, 0, 0, 20),
		Parent = row,
	})
	-- reward of the shown tier
	if tier and not allDone then
		local parts = rewardParts(tier.reward)
		local rewardLine: Frame = make("Frame", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -190, 0, 68),
			Size = UDim2.fromOffset(200, 20),
			Parent = row,
		}, {
			make("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				HorizontalAlignment = Enum.HorizontalAlignment.Right,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, 8),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
		})
		for i, p in parts do
			local chip: Frame = make("Frame", {
				LayoutOrder = i,
				BackgroundTransparency = 1,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, 20),
				Parent = rewardLine,
			}, {
				make("UIListLayout", {
					FillDirection = Enum.FillDirection.Horizontal,
					VerticalAlignment = Enum.VerticalAlignment.Center,
					Padding = UDim.new(0, 4),
					SortOrder = Enum.SortOrder.LayoutOrder,
				}),
			})
			label({
				LayoutOrder = 1,
				Text = p.letter,
				Font = Enum.Font.GothamBlack,
				TextXAlignment = Enum.TextXAlignment.Center,
				TextColor3 = C.panel,
				BackgroundTransparency = 0,
				BackgroundColor3 = p.color,
				Size = UDim2.fromOffset(20, 20),
				Parent = chip,
			}).BackgroundTransparency =
				0
			label({
				LayoutOrder = 2,
				Text = p.text,
				TextColor3 = p.color,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, 20),
				Parent = chip,
			})
		end
	end

	if allDone then
		actionButton(row, "DONE", C.disabled, C.success, nil)
	elseif claimable then
		actionButton(row, "CLAIM", C.success, C.panel, function()
			requestClaim(track, claimable, row)
		end)
	else
		actionButton(row, NumberFormat.short(math.max(0, goal - shown)) .. " TO GO", C.disabled, C.muted, nil)
	end
end

local function updateTabs()
	local data = DataController.get() or {}
	local derived = ProgressDataRules.derivedValues(data)
	for _, cat in CATEGORIES do
		local btn = tabButtons[cat]
		if btn then
			local active = cat == currentCategory
			local ready = 0
			for _, track in tracksOf() do
				if track.category == cat then
					if claimableTier(track, entryOf(data, track.id), derived) then
						ready += 1
					end
				end
			end
			btn.BackgroundColor3 = if active then C.cyan else C.inset
			btn.TextColor3 = if active then C.panel else C.fg
			btn.Text = TAB_NAMES[cat] or cat
			local dot = btn:FindFirstChild("Dot")
			if dot and dot:IsA("GuiObject") then
				dot.Visible = ready > 0
			end
		end
	end
end

local function buildRows()
	local scroll = rowsScroll
	if not scroll then
		return
	end
	local keep = scroll.CanvasPosition
	for _, c in scroll:GetChildren() do
		if not (c:IsA("UIListLayout") or c:IsA("UIPadding")) then
			c:Destroy()
		end
	end
	local data = DataController.get() or {}
	local derived = ProgressDataRules.derivedValues(data)
	local order = 0
	for _, track in tracksOf() do
		if track.category == currentCategory then
			order += 1
			buildTrackRow(scroll, track, order, data, derived)
		end
	end
	if order == 0 then
		label({
			Text = "Nothing here yet.",
			TextColor3 = C.muted,
			Size = UDim2.new(1, 0, 0, 30),
			Parent = scroll,
		})
	end
	scroll.CanvasPosition = keep
end

local function buildTitles()
	local scroll = titlesScroll
	if not scroll then
		return
	end
	for _, c in scroll:GetChildren() do
		if not (c:IsA("UIListLayout") or c:IsA("UIPadding")) then
			c:Destroy()
		end
	end
	local list, equipped = ownedTitles(DataController.get() or {})
	if #list == 0 then
		label({
			Text = "No titles yet. Finish tracks to earn them.",
			Font = Enum.Font.GothamMedium,
			TextColor3 = C.muted,
			Size = UDim2.fromOffset(420, BTN_H),
			Parent = scroll,
		})
		return
	end
	for i, id in list do
		local isEquipped = id == equipped
		local chip: Frame = make("Frame", {
			LayoutOrder = i,
			Size = UDim2.fromOffset(250, BTN_H),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Parent = scroll,
		}, {
			corner(10),
			make("UIStroke", { Color = C.cyan, Transparency = if isEquipped then 0.1 else 0.8, Thickness = 1.5 }),
		})
		label({
			Text = prettyTitle(id),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(10, 0),
			Size = UDim2.new(1, -112, 1, 0),
			Parent = chip,
		})
		local btn: TextButton = make("TextButton", {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -6, 0.5, 0),
			Size = UDim2.fromOffset(96, 44),
			BackgroundColor3 = if isEquipped then C.disabled else C.cyan,
			BorderSizePixel = 0,
			AutoButtonColor = not isEquipped,
			Font = Enum.Font.GothamBlack,
			Text = if isEquipped then "ON" else "EQUIP",
			TextColor3 = if isEquipped then C.success else C.panel,
			TextSize = 18,
			Parent = chip,
		}, { corner(8) })
		if not isEquipped then
			btn.Activated:Connect(function()
				requestEquip(id)
			end)
			PanelLayout.padHit(btn, function()
				requestEquip(id)
			end)
		end
	end
end

local function refresh()
	if not isOpen then
		return
	end
	updateTabs()
	buildRows()
	buildTitles()
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	if gui then
		gui.Enabled = false
	end
	BaseEvents.StationClosed:Fire(STATION_ID)
end

----------------------------------------------------------------------------
-- panel
----------------------------------------------------------------------------
local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	table.clear(tabButtons)
	local sg: ScreenGui = make("ScreenGui", {
		Name = "AchievementBoardUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove)
	make("Frame", {
		Name = "Dim",
		BackgroundColor3 = Color3.fromRGB(4, 8, 16),
		BackgroundTransparency = 0.45,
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
		Size = UDim2.fromScale(0.92, 0.94),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		Active = true,
		Parent = sg,
	}, {
		make("UISizeConstraint", { MinSize = Vector2.new(300, 240), MaxSize = Vector2.new(720, 560) }),
		corner(12),
		make("UIStroke", { Color = C.cyan, Transparency = 0.35, Thickness = 1.8 }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, Vector2.new(300, 240), Vector2.new(720, 560))

	label({
		Text = "STATION // ACHIEVEMENTS",
		TextColor3 = C.cyan,
		Size = UDim2.new(0.7, 0, 0, 20),
		Parent = panel,
	})
	label({
		Text = "ACHIEVEMENT BOARD",
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(0.7, 0, 0, 32),
		Parent = panel,
	})
	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(52, 52),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBlack,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 22,
		Parent = panel,
	}, { corner(10) })
	trove:Connect(closeBtn.Activated, close)
	PanelLayout.padHit(closeBtn, close)

	-- category tabs
	local tabs: Frame = make("Frame", {
		Name = "Tabs",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 58),
		Size = UDim2.new(1, 0, 0, 52),
		Parent = panel,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for i, cat in CATEGORIES do
		local btn: TextButton = make("TextButton", {
			Name = cat,
			LayoutOrder = i,
			Size = UDim2.new(1 / #CATEGORIES, -5, 1, 0),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBold,
			Text = TAB_NAMES[cat] or cat,
			TextColor3 = C.fg,
			TextSize = TEXT_MIN,
			TextScaled = false,
			Parent = tabs,
		}, {
			corner(8),
			make("UITextSizeConstraint", { MinTextSize = TEXT_MIN, MaxTextSize = 20 }),
			make("Frame", {
				Name = "Dot",
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -5, 0, 5),
				Size = UDim2.fromOffset(10, 10),
				BackgroundColor3 = C.amber,
				BorderSizePixel = 0,
				Visible = false,
				ZIndex = 2,
			}, { corner(999) }),
		})
		tabButtons[cat] = btn
		local function pick()
			currentCategory = cat
			updateTabs()
			buildRows()
			if rowsScroll then
				rowsScroll.CanvasPosition = Vector2.zero
			end
		end
		trove:Connect(btn.Activated, pick)
		PanelLayout.padHit(btn, pick, nil, "down")
	end

	statusLabel = label({
		Text = "",
		Position = UDim2.fromOffset(0, 114),
		Size = UDim2.new(1, 0, 0, 22),
		Parent = panel,
	})

	-- titles strip sits at the bottom; track rows fill the space between
	local titlesHeight = BTN_H + 6
	local titlesTop = titlesHeight + 28
	label({
		Text = "TITLES",
		TextColor3 = C.amber,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -titlesHeight - 4),
		Size = UDim2.new(1, 0, 0, 22),
		Parent = panel,
	})
	rowsScroll = make("ScrollingFrame", {
		Name = "Rows",
		Position = UDim2.fromOffset(0, 138),
		Size = UDim2.new(1, 0, 1, -(138 + titlesTop)),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = panel,
	}, {
		make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
		make("UIPadding", { PaddingTop = UDim.new(0, 4), PaddingBottom = UDim.new(0, 4) }),
	})
	titlesScroll = make("ScrollingFrame", {
		Name = "Titles",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, titlesHeight),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 0,
		ScrollingDirection = Enum.ScrollingDirection.X,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		Parent = panel,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 8),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	sg.Parent = player:WaitForChild("PlayerGui")
	return sg
end

function AchievementBoardController.open()
	if not isAtBase() then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
	setStatus("", C.muted)
	refresh()
end

function AchievementBoardController.close()
	close()
end

function AchievementBoardController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- prompt discovery (CollectionService tag "AchievementBoard")
----------------------------------------------------------------------------
local function hookPrompt(inst: Instance)
	if not inst:IsA("ProximityPrompt") or connectedPrompts[inst] then
		return
	end
	connectedPrompts[inst] = true
	inst.Triggered:Connect(AchievementBoardController.open)
	inst.Destroying:Once(function()
		connectedPrompts[inst] = nil
	end)
end

function AchievementBoardController.start()
	for _, inst in CollectionService:GetTagged(TAG) do
		hookPrompt(inst)
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(hookPrompt)

	-- like the other stations: prompts only work at the base; leaving it (launch) closes the panel
	task.spawn(function()
		while true do
			task.wait(0.25)
			local atBase = isAtBase()
			for prompt in connectedPrompts do
				if prompt.Enabled ~= atBase then
					prompt.Enabled = atBase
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
	DataController.Changed:Connect(function(key: string)
		if isOpen and (key == "achievements" or key == "titles") then
			refresh()
		end
	end)
end

return AchievementBoardController
