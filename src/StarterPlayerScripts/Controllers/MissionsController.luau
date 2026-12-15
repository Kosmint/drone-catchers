--!strict
-- MissionsController (Stage 10 #470): the Missions + Daily Reward panel (plan/00_GAME_DESIGN.md §12).
--   * a "DAILY" button in the HUD's top row, right of the Potions flask (own ScreenGui, nothing else
--     changes; not a 4th button in the left column: that runs into the phone thumbstick, see
--     PotionsController); a "!" badge when something can be claimed; hidden under any open window
--   * login streak strip: 7 day tiles (Config/DailyRewards), today's tile is the CLAIM button
--     -> Net.invoke("ClaimDailyReward"); claimed days say DONE, day 7 (the Luck Potion) is wider
--   * Daily / Weekly tabs: 3 mission rows each (Config/Missions text, progress bar, reward,
--     CLAIM -> Net.invoke("ClaimMission", kind, index)) and the time left until the reset
--   * on join: if today's reward is unclaimed it opens once, after Welcome Back (or any other
--     window) has closed
-- Purely a view of `data.retention` (RetentionService, #466); the server decides every claim.
-- Days are UTC day numbers from the server clock (workspace:GetServerTimeNow()).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local DailyRewards = require(Shared.Config.DailyRewards)
local Missions = require(Shared.Config.Missions)
local Potions = require(Shared.Config.Potions)
local Net = require(Shared.Net)
local PurchaseNotice = require(Shared.PurchaseNotice)
local NumberFormat = require(Shared.Util.NumberFormat)
local PanelClose = require(Shared.Util.PanelClose)
local Stage10View = require(Shared.Stage10View)
local StreakRules = require(Shared.StreakRules)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local AudioController = require(Controllers.AudioController)
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local ModalState = require(Controllers.ModalState)
local PanelLayout = require(Controllers.PanelLayout)
local PurchaseNoticeController = require(Controllers.PurchaseNoticeController)
local UiLayers = require(Controllers.UiLayers)

local player = Players.LocalPlayer

local MissionsController = {}

local STATION_ID = "Missions"
local DAY = 86400
-- Text must be >= 10.5 real px; the panel scale floor is 0.65, so no TextSize below 17 (17 * 0.65 = 11).
local TEXT_MIN = 17
local MIN_BADGE_SCREEN_TEXT = 11
local BADGE_BASE_SIZE = 24
local PANEL_MIN = Vector2.new(320, 260)
local PANEL_MAX = Vector2.new(880, 560)
local TILE_H = 104
local ROW_H = 84
local BTN_H = 56 -- padHit grows the touch area to 68 logical (44 real px at the 0.65 floor)
local AUTO_OPEN_DELAY = 3 -- seconds after the data arrives before the join check (Welcome Back first)
local AUTO_OPEN_GIVE_UP = 60 -- seconds: a player still busy after this doesn't get a surprise panel

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(142, 164, 200),
	cyan = Color3.fromRGB(57, 213, 255),
	cyanDark = Color3.fromRGB(8, 40, 56),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	violet = Color3.fromRGB(176, 140, 255),
	disabled = Color3.fromRGB(36, 49, 74),
}

type Reward = { coins: number?, essence: number?, potions: { [string]: number }?, title: string? }
type Entry = { id: string, progress: number, claimed: boolean, index: number } -- index = the server's list index

local missionById: { [string]: Missions.Mission } = {}
for _, m in Missions.daily do
	missionById[m.id] = m
end
for _, m in Missions.weekly do
	missionById[m.id] = m
end

local gui: ScreenGui? = nil
local guiTrove: any = nil
local isOpen = false
local isBusy = false
local currentKind = "daily"
local autoOpened = false

local statusLabel: TextLabel? = nil
local resetLabel: TextLabel? = nil
local streakLabel: TextLabel? = nil
local tilesFrame: Frame? = nil
local rowsScroll: ScrollingFrame? = nil
local tabButtons: { [string]: TextButton } = {}

local rowRefs: { [number]: { fill: Frame, count: TextLabel, goal: number } } = {} -- list index -> row parts
local lastKey: string? = nil -- the panel layout key; the same key updates progress in place

local menuButton: TextButton? = nil
local menuBadge: Frame? = nil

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

local function now(): number
	return workspace:GetServerTimeNow()
end

local function today(): number
	return math.floor(now() / DAY)
end

----------------------------------------------------------------------------
-- state from data.retention
----------------------------------------------------------------------------
local function retention(): any?
	local data = DataController.get()
	local r = if type(data) == "table" then data.retention else nil
	return if type(r) == "table" then r else nil
end

-- the first-run tutorial is on (Shared/Config/Tutorial; TutorialService owns data.tutorial)
local function tutorialRunning(): boolean
	local data = DataController.get()
	local t = if type(data) == "table" then data.tutorial else nil
	if type(t) ~= "table" or t.done == true or t.skipped == true then
		return false
	end
	if t.started == true then
		return true
	end
	-- a brand-new player (no runs yet) whose first snapshot arrived before the server set
	-- started = true (TutorialService.onLoaded): the tutorial is about to run (#760)
	local stats = if type(data) == "table" then data.stats else nil
	local runs = if type(stats) == "table" and type(stats.totalRuns) == "number" then stats.totalRuns else 0
	return runs == 0
end

local function entries(kind: string): { Entry }
	local r = retention()
	local missions = r and r.missions
	local slot = if type(missions) == "table" then missions[kind] else nil
	local list = if type(slot) == "table" then slot.list else nil
	local out: { Entry } = {}
	if type(list) == "table" then
		for i, e in list do
			if type(e) == "table" and type(e.id) == "string" then
				local p = if type(e.progress) == "number" and e.progress == e.progress then e.progress else 0
				table.insert(out, { id = e.id, progress = p, claimed = e.claimed == true, index = i })
			end
		end
	end
	return out
end

-- (can claim today, today's reward slot 1..7, streak). Just after UTC midnight the server's refresh
-- may not have run yet: the streak is then worked out the way the server will (StreakRules.onLogin).
local function dailyState(): (boolean, number, number)
	local r = retention()
	if not r then
		return false, 1, 1
	end
	local day = today()
	local streak: any = r.loginStreak
	if r.lastLoginDay ~= day then
		streak = StreakRules.onLogin(r.lastLoginDay, r.loginStreak, day, DailyRewards.missedResetsTo)
	end
	local canClaim = StreakRules.canClaim(r.lastRewardDay, day)
	local slot = StreakRules.rewardIndex(streak, #DailyRewards.rewards)
	return canClaim, slot, if type(streak) == "number" and streak == streak then streak else 1
end

local function missionReady(e: Entry): boolean
	local m = missionById[e.id]
	return m ~= nil and not e.claimed and e.progress >= m.goal
end

local function claimableCount(): number
	local n = 0
	local canClaim = dailyState()
	if canClaim then
		n += 1
	end
	for _, kind in { "daily", "weekly" } do
		for _, e in entries(kind) do
			if missionReady(e) then
				n += 1
			end
		end
	end
	return n
end

-- two short lines for a day tile: "1.2K coins" / "+5 essence"
local function tileLines(reward: Reward?): (string, string)
	if type(reward) ~= "table" then
		return "", ""
	end
	local first, second = "", ""
	if type(reward.coins) == "number" then
		first = NumberFormat.coins(reward.coins)
	end
	if type(reward.essence) == "number" then
		local t = NumberFormat.short(reward.essence) .. " essence"
		if first == "" then
			first = t
		else
			second = "+" .. t
		end
	end
	if type(reward.potions) == "table" then
		for id, n in reward.potions do
			local def = Potions.byId[id]
			local name = if def then def.name else id
			local t = if type(n) == "number" and n > 1 then `{n}x {name}` else name
			if first == "" then
				first = t
			elseif second == "" then
				second = "+" .. t
			end
		end
	end
	return first, second
end

----------------------------------------------------------------------------
-- feedback
----------------------------------------------------------------------------
local FAIL_TEXT: { [string]: string } = {
	not_ready = "Not done yet. Keep going!",
	claimed = "Already claimed",
	unknown = "That mission is gone. A new one is coming!",
	failed = "Couldn't claim right now. Try again!",
	no_data = "Couldn't claim right now. Try again!",
	bad = "Couldn't claim right now. Try again!",
}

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

-- "+reward" rising from the claimed tile / row while it flashes green. Drawn in an overlay on the
-- ScreenGui at the target's place, because the data refresh that comes with a claim (often before
-- the reply) rebuilds the target. `rect` = the target's absolute position and size at the click.
type Rect = { pos: Vector2, size: Vector2 }

local function rectOf(target: GuiObject): Rect
	return { pos = target.AbsolutePosition, size = target.AbsoluteSize }
end

local function celebrate(rect: Rect?, rewardText: string)
	local sg = gui
	if not (sg and rect) then
		return
	end
	local uiScale = sg:FindFirstChildOfClass("UIScale")
	local k = if uiScale and uiScale.Scale > 0 then uiScale.Scale else 1
	local origin = sg.AbsolutePosition
	local overlay: Frame = make("Frame", {
		Name = "Celebrate",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset((rect.pos.X - origin.X) / k, (rect.pos.Y - origin.Y) / k),
		Size = UDim2.fromOffset(rect.size.X / k, rect.size.Y / k),
		ZIndex = 20,
		Parent = sg,
	})
	local flash: Frame = make("Frame", {
		BackgroundColor3 = C.success,
		BackgroundTransparency = 0.55,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 20,
		Parent = overlay,
	}, { corner(10) })
	TweenService:Create(flash, TweenInfo.new(0.7), { BackgroundTransparency = 1 }):Play()
	local pop: TextLabel = label({
		Text = rewardText,
		Font = Enum.Font.GothamBlack,
		TextSize = 24,
		TextColor3 = C.amber,
		TextStrokeColor3 = C.panel,
		TextStrokeTransparency = 0.2,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(320, 32),
		ZIndex = 21,
		Parent = overlay,
	})
	TweenService:Create(pop, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.new(0.5, 0, 0.5, -48),
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}):Play()
	task.delay(1.3, function()
		overlay:Destroy()
	end)
end

local refresh: () -> ()

-- `rewardOf(reply)` (optional) picks the reward the server actually paid, for the "+reward" text
local function request(
	remote: string,
	args: { any },
	target: GuiObject?,
	reward: Reward?,
	okText: string,
	rewardOf: ((any) -> Reward?)?
)
	if isBusy then
		return
	end
	local rect = if target then rectOf(target) else nil
	isBusy = true
	setStatus("Claiming...", C.muted)
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke(remote, table.unpack(args))
		end)
		isBusy = false
		if not isOpen then
			return
		end
		if ok and typeof(res) == "table" and res.ok then
			local paid = if rewardOf then rewardOf(res) or reward else reward
			if remote == "ClaimDailyReward" then
				AudioController.play("CoinsIn")
			end
			celebrate(rect, "+" .. Stage10View.rewardText(paid))
			local hint = PurchaseNotice.potionHint(paid)
			if hint ~= nil then
				PurchaseNoticeController.show(hint)
			end
			setStatus(okText, C.success)
		else
			local reason = if ok and typeof(res) == "table" and type(res.reason) == "string" then res.reason else ""
			setStatus(FAIL_TEXT[reason] or "Couldn't claim right now. Try again!", C.danger)
		end
		refresh()
	end)
end

----------------------------------------------------------------------------
-- streak strip
----------------------------------------------------------------------------
local function buildTiles()
	local holder = tilesFrame
	if not holder then
		return
	end
	for _, c in holder:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	local canClaim, slot, rawStreak = dailyState()
	local tiles = Stage10View.streakTiles(DailyRewards.rewards, slot, not canClaim)
	if streakLabel then
		local streak = math.max(1, math.floor(rawStreak))
		streakLabel.Text = if streak == 1 then "Day 1. Come back tomorrow!" else `{streak} days in a row!`
	end
	-- six tiles of width w and a 1.35w day-7 tile across the strip
	local gap = 6
	local weightTotal = 6 + 1.35
	for _, t in tiles do
		local big = t.day == 7
		local weight = if big then 1.35 else 1
		local isToday = t.state == "today"
		local claimed = t.state == "claimed"
		local accent = if big then C.violet elseif isToday then C.cyan else C.track
		local tile: any = make(if isToday then "TextButton" else "Frame", {
			Name = "Day" .. t.day,
			LayoutOrder = t.day,
			Size = UDim2.new(weight / weightTotal, -gap * (6 / weightTotal) * weight, 1, 0),
			BackgroundColor3 = if isToday then C.cyanDark else C.inset,
			BorderSizePixel = 0,
			Parent = holder,
		}, {
			corner(10),
			make("UIStroke", {
				Color = accent,
				Transparency = if isToday or big then 0.1 else 0.5,
				Thickness = if isToday then 2.5 else 1.5,
				ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			}),
		})
		if isToday then
			tile.Text = ""
			tile.AutoButtonColor = false
		end
		local first, second = tileLines(DailyRewards.rewards[t.day])
		local dim = if t.state == "locked" then 0.35 else 0
		label({
			Text = "DAY " .. t.day,
			TextColor3 = if isToday then C.cyan elseif big then C.violet else C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(0, 6),
			Size = UDim2.new(1, 0, 0, 20),
			TextTransparency = dim,
			Parent = tile,
		})
		label({
			Text = first,
			Font = Enum.Font.GothamBlack,
			TextColor3 = if big then C.violet else C.amber,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextWrapped = true,
			Position = UDim2.fromOffset(2, 28),
			Size = UDim2.new(1, -4, 0, 22),
			TextTransparency = dim,
			Parent = tile,
		})
		label({
			Text = second,
			TextColor3 = C.fg,
			TextXAlignment = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(2, 50),
			Size = UDim2.new(1, -4, 0, 20),
			TextTransparency = dim,
			Parent = tile,
		})
		-- bottom strip: CLAIM on today's tile, DONE on claimed ones, BEST PRIZE on day 7 ahead
		if isToday or claimed or big then
			make("TextLabel", {
				Name = "Strip",
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.new(0.5, 0, 1, -6),
				Size = UDim2.new(1, -12, 0, 24),
				BackgroundColor3 = if isToday then C.success elseif claimed then C.track else C.violet,
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBlack,
				Text = if isToday then "CLAIM" elseif claimed then "DONE" else "BEST PRIZE",
				TextColor3 = if isToday or not claimed then C.panel else C.success,
				TextSize = TEXT_MIN,
				Parent = tile,
			}, { corner(6) })
		end
		if isToday then
			local function claimDaily()
				request(
					"ClaimDailyReward",
					{},
					tile,
					DailyRewards.rewards[t.day],
					"Daily reward claimed!",
					function(res)
						return if type(res.day) == "number" then DailyRewards.rewards[res.day] else nil
					end
				)
			end
			tile.Activated:Connect(claimDaily)
			-- a gentle pulse so the eye finds the one tile that does something
			local s = make("UIScale", { Parent = tile })
			local tween = TweenService:Create(
				s,
				TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ Scale = 1.04 }
			)
			tween:Play()
			tile.Destroying:Once(function()
				tween:Cancel()
			end)
		end
	end
end

----------------------------------------------------------------------------
-- mission rows
----------------------------------------------------------------------------
local function buildRow(scroll: Instance, kind: string, index: number, e: Entry)
	local m = missionById[e.id]
	if not m then
		return
	end
	local ready = missionReady(e)
	local row: Frame = make("Frame", {
		Name = "Mission" .. index,
		LayoutOrder = index,
		Size = UDim2.new(1, -8, 0, ROW_H),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Parent = scroll,
	}, {
		corner(10),
		make("UIStroke", {
			Color = if ready then C.success else C.track,
			Transparency = if ready then 0.2 else 0.5,
			Thickness = 1.5,
		}),
	})
	local right = 150 + 24
	label({
		Name = "Text",
		Text = m.text,
		Font = Enum.Font.GothamBlack,
		TextSize = 19,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -right - 14, 0, 24),
		Parent = row,
	})
	local text, fraction = Stage10View.progressText(e.progress, m.goal)
	local done = e.claimed
	local track: Frame = make("Frame", {
		Name = "Bar",
		Position = UDim2.fromOffset(14, 38),
		Size = UDim2.new(1, -right - 14 - 92, 0, 12),
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		Parent = row,
	}, { corner(6) })
	local fill: Frame = make("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(if done then 1 else fraction, 1),
		BackgroundColor3 = if done or ready then C.success else C.cyan,
		BorderSizePixel = 0,
		Parent = track,
	}, { corner(6) })
	local count = label({
		Name = "Count",
		Text = text,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -right, 0, 32),
		Size = UDim2.fromOffset(86, 22),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = row,
	})
	if not done then
		rowRefs[index] = { fill = fill, count = count, goal = m.goal }
	end
	label({
		Name = "Reward",
		Text = "Reward: " .. Stage10View.rewardText(m.reward),
		TextColor3 = C.amber,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(14, 56),
		Size = UDim2.new(1, -right - 14, 0, 22),
		Parent = row,
	})
	if ready then
		local btn: TextButton = make("TextButton", {
			Name = "Claim",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(150, BTN_H),
			BackgroundColor3 = C.success,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBlack,
			Text = "CLAIM",
			TextColor3 = C.panel,
			TextSize = 20,
			Parent = row,
		}, { corner(10) })
		local function claimMission()
			request("ClaimMission", { kind, index }, row, m.reward, "Mission complete!")
		end
		btn.Activated:Connect(claimMission)
		PanelLayout.padHit(btn, claimMission)
	else
		-- an inert pill (a label, not a button)
		make("TextLabel", {
			Name = "State",
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Size = UDim2.fromOffset(150, BTN_H),
			BackgroundColor3 = C.disabled,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBlack,
			Text = if done then "DONE" else "IN PROGRESS",
			TextColor3 = if done then C.success else C.muted,
			TextSize = TEXT_MIN,
			Parent = row,
		}, { corner(10) })
	end
end

local function buildRows()
	local scroll = rowsScroll
	if not scroll then
		return
	end
	for _, c in scroll:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
	table.clear(rowRefs)
	local list = entries(currentKind)
	for _, e in list do
		buildRow(scroll, currentKind, e.index, e)
	end
	if #list == 0 then
		label({
			Name = "Empty",
			Text = "New missions are on the way!",
			TextColor3 = C.muted,
			TextXAlignment = Enum.TextXAlignment.Center,
			Size = UDim2.new(1, 0, 0, 40),
			Parent = scroll,
		})
	end
end

local function updateTabs()
	for kind, btn in tabButtons do
		local on = kind == currentKind
		btn.BackgroundColor3 = if on then C.cyan else C.inset
		btn.TextColor3 = if on then C.panel else C.fg
		local ready = 0
		for _, e in entries(kind) do
			if missionReady(e) then
				ready += 1
			end
		end
		local name = if kind == "daily" then "DAILY" else "WEEKLY"
		btn.Text = if ready > 0 then `{name}  ({ready}!)` else name
	end
end

local function updateReset()
	local l = resetLabel
	if l then
		local kind = if currentKind == "weekly" then "weekly" else "daily"
		l.Text = "New missions in " .. Stage10View.resetIn(now(), kind)
	end
end

local function updateBadge()
	local b = menuBadge
	if b then
		b.Visible = claimableCount() > 0
	end
end

-- What decides the layout: tiles, tabs, which rows and their buttons. Progress alone (e.g. coins
-- earned every income tick for a coin mission) doesn't change it and is updated in place, so the
-- list doesn't jump back to the top and a tap isn't lost to a rebuild.
local function layoutKey(): string
	local canClaim, slot, streak = dailyState()
	local parts = { currentKind, tostring(canClaim), tostring(slot), tostring(streak) }
	for _, kind in { "daily", "weekly" } do
		for _, e in entries(kind) do
			table.insert(parts, `{kind}:{e.index}:{e.id}:{e.claimed}:{missionReady(e)}`)
		end
	end
	return table.concat(parts, "|")
end

local function updateProgress()
	for _, e in entries(currentKind) do
		local ref = rowRefs[e.index]
		if ref and ref.fill.Parent then
			local text, fraction = Stage10View.progressText(e.progress, ref.goal)
			ref.count.Text = text
			ref.fill.Size = UDim2.fromScale(fraction, 1)
		end
	end
end

function refresh()
	updateBadge()
	if not isOpen then
		lastKey = nil
		return
	end
	local key = layoutKey()
	if key == lastKey then
		updateProgress()
		updateReset()
		return
	end
	local sameKind = lastKey ~= nil and string.sub(lastKey, 1, #currentKind + 1) == currentKind .. "|"
	lastKey = key
	local scroll = rowsScroll
	local keep = if scroll and sameKind then scroll.CanvasPosition else Vector2.zero
	buildTiles()
	updateTabs()
	buildRows()
	updateReset()
	if scroll then
		scroll.CanvasPosition = keep
	end
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	lastKey = nil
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
		Name = "MissionsUI",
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
		make("UISizeConstraint", { MinSize = PANEL_MIN, MaxSize = PANEL_MAX }),
		corner(12),
		make("UIStroke", { Color = C.cyan, Transparency = 0.35, Thickness = 1.8 }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 10),
			PaddingBottom = UDim.new(0, 10),
			PaddingLeft = UDim.new(0, 16),
			PaddingRight = UDim.new(0, 16),
		}),
	})
	PanelLayout.fit(panel, PANEL_MIN, PANEL_MAX)

	label({
		Text = "DAILY REWARDS",
		Font = Enum.Font.GothamBlack,
		TextSize = 26,
		Size = UDim2.new(0.5, 0, 0, 32),
		Parent = panel,
	})
	statusLabel = label({
		Name = "Status",
		Text = "",
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -64, 0, 6),
		Size = UDim2.new(0.5, -72, 0, 22),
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
		Font = Enum.Font.GothamBlack,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 22,
		Parent = panel,
	}, { corner(10) })
	trove:Connect(closeBtn.Activated, close)
	PanelLayout.padHit(closeBtn, close)

	-- login streak
	label({
		Text = "LOGIN STREAK",
		TextColor3 = C.amber,
		Position = UDim2.fromOffset(0, 34),
		Size = UDim2.fromOffset(150, 22),
		Parent = panel,
	})
	streakLabel = label({
		Name = "Streak",
		Text = "",
		TextColor3 = C.muted,
		Position = UDim2.fromOffset(150, 34),
		Size = UDim2.new(1, -220, 0, 22),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})
	tilesFrame = make("Frame", {
		Name = "Tiles",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 60),
		Size = UDim2.new(1, 0, 0, TILE_H),
		Parent = panel,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})

	-- mission tabs + reset timer
	local tabsTop = 60 + TILE_H + 10
	local tabs: Frame = make("Frame", {
		Name = "Tabs",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, tabsTop),
		Size = UDim2.new(0.6, 0, 0, 52),
		Parent = panel,
	}, {
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Horizontal,
			Padding = UDim.new(0, 6),
			SortOrder = Enum.SortOrder.LayoutOrder,
		}),
	})
	for i, kind in { "daily", "weekly" } do
		local btn: TextButton = make("TextButton", {
			Name = if kind == "daily" then "Daily" else "Weekly",
			LayoutOrder = i,
			Size = UDim2.new(0.5, -3, 1, 0),
			BackgroundColor3 = C.inset,
			BorderSizePixel = 0,
			Font = Enum.Font.GothamBlack,
			Text = string.upper(kind),
			TextColor3 = C.fg,
			TextSize = 19,
			Parent = tabs,
		}, { corner(8) })
		tabButtons[kind] = btn
		local function pick()
			currentKind = kind
			lastKey = nil
			refresh()
			if rowsScroll then
				rowsScroll.CanvasPosition = Vector2.zero
			end
		end
		trove:Connect(btn.Activated, pick)
		PanelLayout.padHit(btn, pick, nil, "down")
	end
	resetLabel = label({
		Name = "Reset",
		Text = "",
		TextColor3 = C.muted,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, tabsTop + 15),
		Size = UDim2.new(0.4, -10, 0, 22),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Parent = panel,
	})

	local rowsTop = tabsTop + 52 + 8
	rowsScroll = make("ScrollingFrame", {
		Name = "Rows",
		Position = UDim2.fromOffset(0, rowsTop),
		Size = UDim2.new(1, 0, 1, -rowsTop),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 5,
		CanvasSize = UDim2.fromOffset(0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		Parent = panel,
	}, {
		make("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }),
		make("UIPadding", { PaddingTop = UDim.new(0, 2), PaddingBottom = UDim.new(0, 4) }),
	})

	sg.Parent = player:WaitForChild("PlayerGui")
	return sg
end

function MissionsController.open()
	if not isAtBase() then
		return
	end
	autoOpened = true -- seen it (by hand or auto): the join auto-open must not show it again
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	if not isOpen then
		isOpen = true
		sg.Enabled = true
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
	-- open on the tab that has something to claim
	local hasDaily, hasWeekly = false, false
	for _, e in entries("daily") do
		hasDaily = hasDaily or missionReady(e)
	end
	for _, e in entries("weekly") do
		hasWeekly = hasWeekly or missionReady(e)
	end
	if hasWeekly and not hasDaily then
		currentKind = "weekly"
	elseif hasDaily then
		currentKind = "daily"
	end
	setStatus("", C.muted)
	refresh()
end

function MissionsController.close()
	close()
end

function MissionsController.isOpen(): boolean
	return isOpen
end

----------------------------------------------------------------------------
-- the HUD button: top row, right of the Potions flask (PotionsController BUTTON_X 98 + 70 + 12)
----------------------------------------------------------------------------
local function buildMenuButton(trove: any)
	local sg: ScreenGui = make("ScreenGui", {
		Name = "MissionsButton",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.PanelLow,
	})
	trove:Add(sg)
	local uiScale = PanelLayout.bindScale(sg, trove)
	local btn: TextButton = make("TextButton", {
		Name = "DailyButton",
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.14,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(180, 12),
		Size = UDim2.fromOffset(70, 70),
		Visible = false,
		Parent = sg,
	}, {
		corner(16),
		make("UIStroke", { Color = C.cyan, Transparency = 0.35, Thickness = 1.8 }),
	})
	-- icon: a little calendar page with a star
	local page: Frame = make("Frame", {
		Name = "Icon",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 9),
		Size = UDim2.fromOffset(32, 28),
		BackgroundColor3 = C.fg,
		BorderSizePixel = 0,
		Parent = btn,
	}, { corner(5) })
	make("Frame", {
		Name = "Top",
		Size = UDim2.new(1, 0, 0, 8),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Parent = page,
	}, { corner(4) })
	make("TextLabel", {
		Name = "Star",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 1, -8),
		Font = Enum.Font.GothamBlack,
		Text = "★",
		TextColor3 = C.amber,
		TextSize = 18,
		Parent = page,
	})
	label({
		Text = "DAILY",
		Font = Enum.Font.GothamBlack,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -3),
		Size = UDim2.new(1, -4, 0, 20),
		Parent = btn,
	})
	local badgeCorner: UICorner = make("UICorner", { CornerRadius = UDim.new(0, BADGE_BASE_SIZE / 2) })
	local badge: Frame = make("Frame", {
		Name = "Badge",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -4, 0, 4),
		Size = UDim2.fromOffset(BADGE_BASE_SIZE, BADGE_BASE_SIZE),
		BackgroundColor3 = C.danger,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 3,
		Parent = btn,
	}, { badgeCorner :: Instance, make("UIStroke", { Color = C.panel, Thickness = 1.5 }) })
	local badgeLabel = label({
		Text = "!",
		Font = Enum.Font.GothamBlack,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = badge,
	})
	local function applyBadgeScale()
		local sc = uiScale.Scale
		local textSize = if sc < 1
			then math.max(TEXT_MIN, math.ceil(MIN_BADGE_SCREEN_TEXT / math.max(sc, 0.25)))
			else TEXT_MIN
		badgeLabel.TextSize = textSize
		local sz = if textSize > TEXT_MIN then math.max(BADGE_BASE_SIZE, textSize + 7) else BADGE_BASE_SIZE
		badge.Size = UDim2.fromOffset(sz, sz)
		badgeCorner.CornerRadius = UDim.new(0, math.ceil(sz / 2))
	end
	applyBadgeScale()
	trove:Connect(uiScale:GetPropertyChangedSignal("Scale"), applyBadgeScale)
	local s: UIScale = make("UIScale", { Parent = btn })
	trove:Connect(btn.MouseButton1Down, function()
		s.Scale = 0.92
		TweenService:Create(s, TweenInfo.new(0.2, Enum.EasingStyle.Back), { Scale = 1 }):Play()
	end)
	trove:Connect(btn.Activated, function()
		if isOpen then
			close()
		else
			MissionsController.open()
		end
	end)
	menuButton = btn
	menuBadge = badge
	sg.Parent = player:WaitForChild("PlayerGui")
end

local function refreshMenuButton()
	local btn = menuButton
	local show = isAtBase() and not ModalState.isCovered()
	if btn and btn.Visible ~= show then
		btn.Visible = show
	end
end

-- once per session: today's reward is waiting -> open after Welcome Back and any other window.
-- It must never get in the player's way (#526, 2026-12-05):
--   * not while the first-run tutorial runs: it waits for the tutorial to end (finished or
--     skipped) and then opens at the base as a reward moment;
--   * not again after the player opened it by hand (open() marks it seen);
--   * not once the player has started playing: leaving the base (LAUNCH) before it opened cancels
--     it for this session, so it never pops up over the debrief or the next launch. The DAILY
--     button's "!" badge still shows the reward.
local function autoOpenOnJoin()
	task.wait(AUTO_OPEN_DELAY)
	if tutorialRunning() then
		while tutorialRunning() do
			task.wait(0.5)
		end
		task.wait(AUTO_OPEN_DELAY) -- let the tutorial's "complete" moment and its station panel go first
	end
	local started = os.clock()
	while not autoOpened and os.clock() - started < AUTO_OPEN_GIVE_UP do
		if not isAtBase() then
			return -- already playing (or flying after the tutorial): the badge is enough
		end
		if retention() and not ModalState.isCovered() then
			autoOpened = true
			local canClaim = dailyState()
			if canClaim then
				MissionsController.open()
			end
			return
		end
		task.wait(0.5)
	end
end

function MissionsController.start()
	buildMenuButton(Trove.new())
	ModalState.Changed:Connect(refreshMenuButton)
	refreshMenuButton()

	-- the button follows the base; the panel closes on leaving it; the reset timer and the
	-- badge (a new UTC day makes the daily reward claimable) tick here
	task.spawn(function()
		local tick = 0
		while true do
			task.wait(0.25)
			tick += 1
			refreshMenuButton()
			if isOpen and not isAtBase() then
				close()
			end
			if tick % 4 == 0 then
				if isOpen then
					updateReset()
				end
				updateBadge()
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
		if key == "retention" then
			refresh()
		end
	end)
	DataController.Loaded:Connect(function()
		updateBadge()
	end)
	task.spawn(function()
		DataController.wait()
		updateBadge()
		autoOpenOnJoin()
	end)
end

return MissionsController
