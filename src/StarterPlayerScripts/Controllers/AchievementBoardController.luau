--!strict
-- AchievementBoardController (Stage 10 #469, new look #907): the Achievement Board panel
-- (plan/00_GAME_DESIGN.md §12b), built with PanelKit (plan/03_ART_AND_AUDIO.md section 4a).
-- The board's ProximityPrompt carries the CollectionService tag "AchievementBoard" (the lead builds
-- it in Studio); this controller only finds it and opens the panel.
--   * left column: All + the six categories, each with its icon; an amber badge = tracks to claim.
--     The board opens on All: claimable tracks first, then open ones (closest to their next tier
--     first), then finished ones. A category filters that list.
--   * right column: one card per track, in columns that line up: the category icon; the name, what
--     to do (Shared/AchievementText) and a bar with one step per tier; the next reward as pictures;
--     then CLAIM / "2 / 10" (+ "Tier 1 of 2") / DONE.
--   * header: a TITLES 1/4 button left of the wallet switches the right column to the titles: EQUIP /
--     EQUIPPED, or locked + what to do for it
-- The server decides everything (ClaimAchievement / EquipTitle); this asks and redraws from
-- `data.achievements` and `data.titles`. Closes via X / Esc / B only (PanelKit / PanelClose).

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local AchievementRules = require(Shared.AchievementRules)
local AchievementText = require(Shared.AchievementText)
local Config = require(Shared.Config.Achievements)
local Net = require(Shared.Net)
local NumberFormat = require(Shared.Util.NumberFormat)
local PanelRules = require(Shared.PanelRules)
local Potions = require(Shared.Config.Potions)
local ProgressDataRules = require(Shared.ProgressDataRules)
local PurchaseNotice = require(Shared.PurchaseNotice)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PanelKit = require(Controllers.PanelKit)
local PotionIcon = require(Controllers.PotionIcon)
local PurchaseNoticeController = require(Controllers.PurchaseNoticeController)

local AchievementBoardController = {}

local C = PanelKit.C

local STATION_ID = "AchievementBoard"
local TAG = "AchievementBoard"
local ALL = "All"
local TITLES = "Titles" -- the header button's page (not in the left column)
-- the left column: All, then the six track categories
local CATEGORIES: { string } = { ALL }
for _, cat in Config.categories do
	table.insert(CATEGORIES, cat)
end
-- each entry's icon (Config/UiIcons), also the icon on its tracks' cards
local CATEGORY_ICONS: { [string]: string } = {
	All = "Trophy",
	Rocket = "Engine",
	Collection = "Book",
	Rarity = "Sparkle",
	Rifts = "Rift",
	Skill = "Target",
	Economy = "Coin",
}

-- layout of this panel (logical px); spacing comes from PanelRules
local CATEGORY_W = 200 -- the left column
local CATEGORY_ICON = 24
local CARD_H = 104 -- a track card: 3 whole cards + a peek of the next on a phone
local TITLE_CARD_H = 72
local CARD_ICON = 56 -- the category icon at a card's left end
local REWARDS_W = 244 -- the rewards column: MAX_REWARDS rewards of REWARD_W, REWARD_GAP apart
local REWARD_W = 44
local REWARD_GAP = 6
local REWARD_ICON = 40
local MAX_REWARDS = 5 -- every reward is shown; AchievementText.spec checks no tier has more
local END_W = 124 -- the right end of a card (CLAIM / 2 / 10 / DONE)
local BAR_H = 12
local BAR_STEP_GAP = 4
local STACK_GAP = 6 -- name / task / bar in the middle of a card
local BADGE_H = 24
local BADGE_PAD = 7
local STATE_ICON = 24 -- Check / Lock at a card's right end
local TITLE_ICON = 40
local DIM = 0.4 -- how much a finished track's rewards / a locked title's icon fade

-- refresh the board when one of these profile keys changes (derived track values included)
local WATCHED_KEYS: { [string]: boolean } = {
	achievements = true,
	titles = true,
	rocket = true,
	collection = true,
	stats = true,
}

type Reward = Config.Reward
type Track = Config.Track

-- one reward picture: a UiIcons name or a potion, and the amount under it
type RewardTile = { icon: string?, potion: Potions.Def?, amount: string, role: PanelRules.Role }

local guiTrove: any = nil
local win: PanelKit.Window? = nil
local isOpen = false
local isBusy = false
local drawnState = "" -- what the board shows now (see stateOf): a data change that alters nothing is not redrawn
local redrawQueued = false
local cardOrder: { string } = {} -- track ids in the order the cards stand; sorted when the board opens / a category is picked, not on a claim
local currentCategory = CATEGORIES[1]
local connectedPrompts: { [ProximityPrompt]: boolean } = {}

local tracksScroll: ScrollingFrame? = nil
local categoryButtons: { [string]: PanelKit.Button } = {}
local categoryBadges: { [string]: { root: Frame, label: TextLabel } } = {}
local titlesButton: PanelKit.Button? = nil

-- a category's icon (UiIcons name)
local function categoryIcon(cat: string): string
	return CATEGORY_ICONS[cat] or "Title"
end

local function isAtBase(): boolean
	return ExpeditionController.isAtBase() and not FlightController.state.active
end

local function message(text: string, color: Color3?)
	local w = win
	if w then
		w.message(text, color)
	end
end

----------------------------------------------------------------------------
-- data helpers
----------------------------------------------------------------------------
local function entryOf(data: any, id: string): AchievementRules.Entry?
	local all = if typeof(data) == "table" then data.achievements else nil
	local e = if typeof(all) == "table" then all[id] else nil
	if typeof(e) == "table" then
		return e :: any
	end
	return nil
end

-- the number of claimed tiers, clamped to the track
local function claimedOf(track: Track, e: AchievementRules.Entry?): number
	local n = if e and typeof(e.claimed) == "number" and e.claimed == e.claimed then e.claimed else 0
	return math.clamp(math.floor(n), 0, #track.tiers)
end

local function claimableOf(track: Track, e: AchievementRules.Entry?, derived: { [string]: number }): number?
	return AchievementRules.claimableTier(track :: any, e, derived)
end

local function titleName(id: string): string
	local t = Config.titleById[id]
	return if t then t.name else id
end

-- "Catch 10K creatures": what to do for the track tier that gives a title (Config/Achievements)
local function titleSource(id: string): string?
	for _, track in Config.tracks do
		for _, tier in track.tiers do
			if tier.reward.title == id then
				local text = AchievementText.task(track, tier.goal)
				return if text ~= "" then text else track.name
			end
		end
	end
	return nil
end

-- the share of the current tier done (0..1); 1 for a finished track
local function tierShare(track: Track, progress: number, claimed: number): number
	local i = claimed + 1
	if i > #track.tiers then
		return 1
	end
	local from = if i > 1 then track.tiers[i - 1].goal else 0
	local to = track.tiers[i].goal
	return if to > from then math.clamp((progress - from) / (to - from), 0, 1) else 1
end

local function ownedTitles(data: any): ({ [string]: boolean }, string)
	local t = if typeof(data) == "table" then data.titles else nil
	local owned: { [string]: boolean } = {}
	local equipped = ""
	if typeof(t) == "table" then
		if typeof(t.equipped) == "string" then
			equipped = t.equipped
		end
		if typeof(t.owned) == "table" then
			for k, v in t.owned do
				if typeof(k) == "number" and typeof(v) == "string" then
					owned[v] = true
				elseif typeof(k) == "string" and v == true then
					owned[k] = true
				end
			end
		end
	end
	return owned, equipped
end

-- the pictures of a reward, in a fixed order: coins, essence, potions (Config/Potions order), title
local function rewardTiles(r: Reward): { RewardTile }
	local out: { RewardTile } = {}
	if r.coins and r.coins > 0 then
		table.insert(out, { icon = "Coin", amount = NumberFormat.short(r.coins), role = "body" })
	end
	if r.essence and r.essence > 0 then
		table.insert(out, { icon = "Essence", amount = NumberFormat.short(r.essence), role = "body" })
	end
	local potions = r.potions
	if potions then
		for _, def in Potions.list do
			local n = potions[def.id]
			if n and n > 0 then
				table.insert(out, { potion = def, amount = "x" .. NumberFormat.short(n), role = "body" })
			end
		end
	end
	if r.title then
		table.insert(out, { icon = "Title", amount = "Title", role = "note" })
	end
	return out
end

-- the floating "+100K coins  +1 potion" line of the claim celebration
local function rewardLine(r: Reward?): string
	if not r then
		return "Claimed!"
	end
	local parts: { string } = {}
	if r.coins and r.coins > 0 then
		table.insert(parts, "+" .. NumberFormat.coins(r.coins))
	end
	if r.essence and r.essence > 0 then
		table.insert(parts, "+" .. NumberFormat.short(r.essence) .. " essence")
	end
	if r.potions then
		local n = 0
		for _, count in r.potions do
			n += count
		end
		if n > 0 then
			table.insert(parts, "+" .. NumberFormat.count(n, "potion"))
		end
	end
	if r.title then
		table.insert(parts, "+" .. titleName(r.title))
	end
	return if #parts > 0 then table.concat(parts, "  ") else "Claimed!"
end

-- fade a part of a card (finished reward tiles, a locked title) without a CanvasGroup
local function dim(root: Instance)
	local function fade(t: number): number
		return 1 - (1 - t) * (1 - DIM)
	end
	local list = root:GetDescendants()
	table.insert(list, root)
	for _, d in list do
		if d:IsA("GuiObject") and d.BackgroundTransparency < 1 then
			d.BackgroundTransparency = fade(d.BackgroundTransparency)
		end
		if d:IsA("ImageLabel") then
			d.ImageTransparency = fade(d.ImageTransparency)
		elseif d:IsA("TextLabel") then
			d.TextTransparency = fade(d.TextTransparency)
		elseif d:IsA("UIStroke") then
			d.Transparency = fade(d.Transparency)
		end
	end
end

----------------------------------------------------------------------------
-- small builders
----------------------------------------------------------------------------
local function frame(parent: Instance, props: { [string]: any }): Frame
	local f = Instance.new("Frame")
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	for k, v in props do
		(f :: any)[k] = v
	end
	f.Parent = parent
	return f
end

local function corner(parent: Instance, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, r)
	c.Parent = parent
end

local function listLayout(parent: Instance, horizontal: boolean, gap: number, centred: boolean?): UIListLayout
	local l = Instance.new("UIListLayout")
	l.FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
	l.SortOrder = Enum.SortOrder.LayoutOrder
	l.Padding = UDim.new(0, gap)
	l.VerticalAlignment = Enum.VerticalAlignment.Center
	l.HorizontalAlignment = if centred then Enum.HorizontalAlignment.Center else Enum.HorizontalAlignment.Left
	l.Parent = parent
	return l
end

local function fill(parent: Instance)
	local f = Instance.new("UIFlexItem")
	f.FlexMode = Enum.UIFlexMode.Fill
	f.Parent = parent
end

local function clearList(scroll: Instance)
	for _, c in scroll:GetChildren() do
		if c:IsA("GuiObject") then
			c:Destroy()
		end
	end
end

----------------------------------------------------------------------------
-- feedback
----------------------------------------------------------------------------
-- running celebration effects by track id: a redraw takes them off the old card and puts them on
-- the new card of the same track, so they play to the end (see buildList)
local effects: { [string]: { Instance } } = {}

local function dropEffects(trackId: string)
	local list = effects[trackId]
	effects[trackId] = nil
	if list then
		for _, inst in list do
			inst:Destroy()
		end
	end
end

local function dropAllEffects()
	for id in effects do
		dropEffects(id)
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

-- small celebration on the claimed track's card (found again by name: the list may have been
-- redrawn by the data change before the reply came): a green flash and the reward rising from it
local function celebrate(trackId: string, text: string)
	local scroll = tracksScroll
	local card = if scroll then scroll:FindFirstChild(trackId) else nil
	if not (card and card:IsA("GuiObject")) then
		return
	end
	dropEffects(trackId)
	local flash = frame(card, {
		Name = "Flash",
		BackgroundColor3 = C.success,
		BackgroundTransparency = 0.55,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		-- the card's padding insets its children: grow back over it
		Size = UDim2.new(1, 2 * PanelRules.CARD_PAD, 1, 2 * PanelRules.CARD_PAD),
		ZIndex = 5,
	})
	corner(flash, PanelRules.CARD_CORNER)
	TweenService:Create(flash, TweenInfo.new(0.7), { BackgroundTransparency = 1 }):Play()
	-- the reward text sits on its own small dark pill over the rewards column (on a phone the
	-- card's centre is the rewards column), so it never mixes with the icons under it
	-- a holder over the card's content area rises; the pill inside keeps its right edge within the
	-- rewards column: centred while it fits, else right-aligned to the column, growing leftwards
	local pop = frame(card, {
		Name = "Pop",
		BackgroundTransparency = 1,
		Position = UDim2.fromScale(0, 0),
		Size = UDim2.fromScale(1, 1),
		ZIndex = 6,
	})
	local pill = frame(pop, {
		Name = "Pill",
		BackgroundColor3 = C.dark,
		BackgroundTransparency = 0.05,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(0, 32),
		AutomaticSize = Enum.AutomaticSize.X,
		ZIndex = 6,
	})
	corner(pill, 8)
	local popPad = Instance.new("UIPadding")
	popPad.PaddingLeft = UDim.new(0, 8)
	popPad.PaddingRight = UDim.new(0, 8)
	popPad.Parent = pill
	local popText = PanelKit.text(pill, "section", {
		Text = text,
		TextColor3 = C.amber,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromOffset(0, 32),
		AutomaticSize = Enum.AutomaticSize.X,
		ZIndex = 7,
	})
	local function placePill()
		local rewardsCol = card:FindFirstChild("Rewards", true)
		local holderW = pop.AbsoluteSize.X
		if not (rewardsCol and rewardsCol:IsA("GuiObject")) or holderW <= 0 then
			pill.AnchorPoint = Vector2.new(0.5, 0.5)
			return
		end
		local colLeft = rewardsCol.AbsolutePosition.X - pop.AbsolutePosition.X
		local colW = rewardsCol.AbsoluteSize.X
		local right = colLeft + colW - math.max(0, (colW - pill.AbsoluteSize.X) / 2)
		pill.Position = UDim2.fromScale(right / holderW, 0.5)
	end
	placePill()
	pill:GetPropertyChangedSignal("AbsoluteSize"):Connect(placePill)
	TweenService:Create(pop, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.fromOffset(0, -10),
	}):Play()
	-- fully readable for about 0.6 s, then pill and text fade together
	local fade = TweenInfo.new(0.6, Enum.EasingStyle.Linear)
	task.delay(0.6, function()
		if pill.Parent then
			TweenService:Create(pill, fade, { BackgroundTransparency = 1 }):Play()
			TweenService:Create(popText, fade, { TextTransparency = 1 }):Play()
		end
	end)
	local mine: { Instance } = { flash, pop }
	effects[trackId] = mine
	task.delay(0.8, function()
		-- out of the list too: the list only ever holds living instances
		local at = table.find(mine, flash)
		if at then
			table.remove(mine, at)
		end
		flash:Destroy()
	end)
	task.delay(1.2, function()
		pop:Destroy()
		if effects[trackId] == mine then
			effects[trackId] = nil
		end
	end)
end

----------------------------------------------------------------------------
-- requests
----------------------------------------------------------------------------
local function requestClaim(track: Track, tierIndex: number)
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
			-- the tier the server says was claimed (the drawn card may lag behind the data)
			local tier = track.tiers[if typeof(res.tier) == "number" then res.tier else tierIndex]
			local reward = if tier then tier.reward else nil
			celebrate(track.id, rewardLine(reward))
			local hint = PurchaseNotice.potionHint(reward) or PurchaseNotice.titleHint(reward)
			if hint ~= nil then
				PurchaseNoticeController.show(hint)
			end
			message(track.name .. " claimed!", C.success)
		else
			message(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.danger)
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
			message("Title: " .. titleName(titleId), C.success)
		else
			message(friendlyReason(if ok and typeof(res) == "table" then res.reason else nil), C.danger)
		end
	end)
end

----------------------------------------------------------------------------
-- track cards
----------------------------------------------------------------------------
local function buildReward(parent: Instance, tile: RewardTile, order: number)
	local box = frame(parent, {
		Name = "Reward",
		LayoutOrder = order,
		Size = UDim2.fromOffset(REWARD_W, REWARD_ICON + PanelRules.TEXT.body.size + 6),
	})
	local slot = frame(box, {
		Name = "Icon",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Size = UDim2.fromOffset(REWARD_ICON, REWARD_ICON),
	})
	local def = tile.potion
	if def then
		PotionIcon.build(slot, def.color, REWARD_ICON, def.stat, PotionIcon.tierOf(def.id))
	elseif tile.icon then
		PanelKit.icon(slot, tile.icon, REWARD_ICON)
	end
	PanelKit.text(box, tile.role, {
		Name = "Amount",
		Text = tile.amount,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.fromScale(0.5, 1),
		Size = UDim2.new(1, 0, 0, PanelRules.TEXT.body.size + 6),
	})
end

-- the bar: one step per tier; done tiers green, the current one with its share of that step
local function buildBar(parent: Instance, track: Track, progress: number, claimed: number, claimable: boolean)
	local n = #track.tiers
	local bar = frame(parent, { Name = "Bar", LayoutOrder = 3, Size = UDim2.new(1, 0, 0, BAR_H) })
	listLayout(bar, true, BAR_STEP_GAP)
	local stepW = UDim2.new(1 / n, -math.ceil(BAR_STEP_GAP * (n - 1) / n), 1, 0)
	local current = tierShare(track, progress, claimed)
	for i = 1, n do
		local step = frame(bar, {
			Name = "Step" .. i,
			LayoutOrder = i,
			BackgroundColor3 = C.track,
			BackgroundTransparency = 0,
			Size = stepW,
			ClipsDescendants = true,
		})
		corner(step, BAR_H // 2)
		local share = if i <= claimed then 1 elseif i == claimed + 1 then current else 0
		if share > 0 then
			local f = frame(step, {
				Name = "Fill",
				BackgroundColor3 = if i <= claimed or claimable then C.success else C.cyan,
				BackgroundTransparency = 0,
				Size = UDim2.fromScale(share, 1),
			})
			corner(f, BAR_H // 2)
		end
	end
end

-- One card, four columns that line up from card to card: the category icon | name, what to do,
-- bar | the next reward (the last one when all is done) as pictures | CLAIM / 2 / 10 / DONE.
local function buildTrackCard(
	scroll: Instance,
	track: Track,
	order: number,
	e: AchievementRules.Entry?,
	derived: { [string]: number }
)
	local n = #track.tiers
	local progress = AchievementRules.progressOf(track :: any, e, derived)
	local claimed = claimedOf(track, e)
	local claimTier = claimableOf(track, e, derived)
	local allDone = claimed >= n
	local shownIndex = math.min(claimed + 1, n)
	local tier = track.tiers[shownIndex]
	local goal = math.max(1, tier.goal)

	local card = PanelKit.card(scroll, {
		Name = track.id,
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, CARD_H),
	})
	if claimTier then
		PanelKit.setAccent(card, C.success, true)
	end
	-- the card's content sits in its own row, so the claim celebration (also on the card) stays out
	-- of the layout
	local row = frame(card, { Name = "Row", Size = UDim2.fromScale(1, 1) })
	listLayout(row, true, PanelRules.SECTION)

	-- the category icon, no box behind it
	PanelKit.icon(row, categoryIcon(track.category), CARD_ICON, { Name = "Group", LayoutOrder = 1 })

	-- the middle: name, what to do, bar
	local middle = frame(row, { Name = "Middle", LayoutOrder = 2, Size = UDim2.fromScale(0, 1) })
	fill(middle)
	listLayout(middle, false, STACK_GAP)
	PanelKit.text(middle, "name", {
		Name = "Name",
		Text = track.name,
		TextTruncate = Enum.TextTruncate.AtEnd,
		LayoutOrder = 1,
	})
	PanelKit.text(middle, "body", {
		Name = "Task",
		Text = AchievementText.task(track, tier.goal),
		TextColor3 = C.muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		LayoutOrder = 2,
	})
	buildBar(middle, track, progress, claimed, claimTier ~= nil)

	-- the rewards: a fixed width, left aligned (the coin stands in the same place in every row),
	-- no boxes; every reward is shown
	local rewards = frame(row, {
		Name = "Rewards",
		LayoutOrder = 3,
		Size = UDim2.new(0, REWARDS_W, 1, 0),
	})
	listLayout(rewards, true, REWARD_GAP)
	for i, tile in rewardTiles(tier.reward) do
		if i > MAX_REWARDS then
			break
		end
		buildReward(rewards, tile, i)
	end
	if allDone then
		dim(rewards)
	end

	-- the right end
	local right = frame(row, { Name = "End", LayoutOrder = 4, Size = UDim2.new(0, END_W, 1, 0) })
	if claimTier then
		local tierIndex = claimTier
		PanelKit.button(right, {
			text = "CLAIM",
			style = "success",
			onActivated = function()
				requestClaim(track, tierIndex)
			end,
			props = {
				Name = "Claim",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(END_W, PanelRules.BUTTON_H),
			},
		})
	elseif allDone then
		PanelKit.setAccent(card, C.muted)
		listLayout(right, true, PanelRules.SMALL_GAP / 2, true)
		PanelKit.icon(right, "Check", STATE_ICON, { LayoutOrder = 1 })
		PanelKit.text(right, "section", {
			Name = "Done",
			Text = "DONE",
			TextColor3 = C.success,
			LayoutOrder = 2,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, STATE_ICON),
		})
	else
		listLayout(right, false, 0, true)
		PanelKit.text(right, "section", {
			Name = "Progress",
			Text = string.format("%s / %s", NumberFormat.short(math.min(progress, goal)), NumberFormat.short(goal)),
			TextXAlignment = Enum.TextXAlignment.Center,
			LayoutOrder = 1,
		})
		if n > 1 then
			PanelKit.text(right, "note", {
				Name = "Tier",
				Text = string.format("Tier %d of %d", shownIndex, n),
				TextXAlignment = Enum.TextXAlignment.Center,
				LayoutOrder = 2,
			})
		end
	end
end

----------------------------------------------------------------------------
-- title cards
----------------------------------------------------------------------------
local function buildTitleCard(scroll: Instance, id: string, order: number, owned: boolean, equipped: boolean)
	local card = PanelKit.card(scroll, {
		Name = id,
		LayoutOrder = order,
		Size = UDim2.new(1, 0, 0, TITLE_CARD_H),
	}, if equipped then C.success elseif owned then C.cyan else nil)
	if equipped then
		PanelKit.setAccent(card, C.success, true)
	end
	local row = frame(card, { Name = "Row", Size = UDim2.fromScale(1, 1) })
	listLayout(row, true, PanelRules.SECTION)
	local look = frame(row, { Name = "Look", LayoutOrder = 1, Size = UDim2.fromScale(0, 1) })
	fill(look)
	listLayout(look, true, PanelRules.SECTION)
	local titleIcon = PanelKit.icon(look, "Title", TITLE_ICON, { LayoutOrder = 1 })
	local words = frame(look, { Name = "Words", LayoutOrder = 2, Size = UDim2.fromScale(0, 1) })
	fill(words)
	listLayout(words, false, 0)
	PanelKit.text(words, "name", { Name = "Name", Text = titleName(id), LayoutOrder = 1 })
	if not owned then
		PanelKit.text(words, "note", { Name = "Source", Text = titleSource(id) or "Locked", LayoutOrder = 2 })
	end

	local right = frame(row, { Name = "End", LayoutOrder = 2, Size = UDim2.new(0, END_W, 1, 0) })
	if equipped then
		listLayout(right, true, PanelRules.SMALL_GAP / 2, true)
		PanelKit.icon(right, "Check", STATE_ICON, { LayoutOrder = 1 })
		PanelKit.text(right, "button", {
			Name = "Equipped",
			Text = "EQUIPPED",
			TextColor3 = C.success,
			LayoutOrder = 2,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, STATE_ICON),
		})
	elseif owned then
		PanelKit.button(right, {
			text = "EQUIP",
			style = "primary",
			onActivated = function()
				requestEquip(id)
			end,
			props = {
				Name = "Equip",
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(0.5, 0.5),
				Size = UDim2.fromOffset(END_W, PanelRules.BUTTON_H),
			},
		})
	else
		-- only the icon fades: the name and what to do for it stay readable
		dim(titleIcon)
		listLayout(right, true, 0, true)
		PanelKit.icon(right, "Lock", STATE_ICON, { LayoutOrder = 1 })
	end
end

----------------------------------------------------------------------------
-- redraw
----------------------------------------------------------------------------
-- tracks with something to claim, per category and in all (ALL)
local function readyCounts(data: any, derived: { [string]: number }): { [string]: number }
	local counts: { [string]: number } = {}
	for _, track in Config.tracks do
		if claimableOf(track, entryOf(data, track.id), derived) then
			counts[track.category] = (counts[track.category] or 0) + 1
			counts[ALL] = (counts[ALL] or 0) + 1
		end
	end
	return counts
end

local function titlesText(data: any): string
	local owned = ownedTitles(data)
	local n = 0
	for _, t in Config.titles do
		if owned[t.id] then
			n += 1
		end
	end
	return string.format("TITLES %d/%d", n, #Config.titles)
end

local function updateCategories(data: any, counts: { [string]: number })
	for _, cat in CATEGORIES do
		local btn = categoryButtons[cat]
		if btn then
			btn.set(cat, true, if cat == currentCategory then "primary" else "quiet")
		end
		local badge = categoryBadges[cat]
		if badge then
			local n = counts[cat] or 0
			badge.root.Visible = n > 0
			badge.label.Text = tostring(n)
		end
	end
	local tb = titlesButton
	if tb then
		tb.set(titlesText(data), true, if currentCategory == TITLES then "primary" else "quiet")
	end
end

-- the tracks of the picked category (all of them on All): claimable first (config order), then
-- open ones closest to their next tier first, then finished ones (config order)
local function shownTracks(data: any, derived: { [string]: number }): { Track }
	local ready: { Track } = {}
	local open: { { track: Track, share: number, index: number } } = {}
	local done: { Track } = {}
	for i, track in Config.tracks do
		if currentCategory == ALL or track.category == currentCategory then
			local e = entryOf(data, track.id)
			local claimed = claimedOf(track, e)
			if claimableOf(track, e, derived) then
				table.insert(ready, track)
			elseif claimed >= #track.tiers then
				table.insert(done, track)
			else
				local progress = AchievementRules.progressOf(track :: any, e, derived)
				table.insert(open, { track = track, share = tierShare(track, progress, claimed), index = i })
			end
		end
	end
	table.sort(open, function(a, b)
		if a.share ~= b.share then
			return a.share > b.share
		end
		return a.index < b.index
	end)
	local out = ready
	for _, o in open do
		table.insert(out, o.track)
	end
	for _, track in done do
		table.insert(out, track)
	end
	return out
end

-- `fromTop`: start at the top (the board was just opened, a new category); otherwise keep the position.
-- `resort`: work the card order out anew; otherwise the cards keep their places, so a claimed card stays
-- where the player sees its flash and its reward rising (it moves at the next open / category pick)
local function buildList(data: any, derived: { [string]: number }, fromTop: boolean?, resort: boolean?)
	local scroll = tracksScroll
	if not scroll then
		return
	end
	local keep = if fromTop then Vector2.zero else scroll.CanvasPosition
	-- take running effects off their cards so the redraw doesn't destroy them with the card
	for _, list in effects do
		for _, inst in list do
			inst.Parent = nil
		end
	end
	clearList(scroll)
	if currentCategory == TITLES then
		local owned, equipped = ownedTitles(data)
		for i, t in Config.titles do
			buildTitleCard(scroll, t.id, i, owned[t.id] == true, t.id == equipped)
		end
	else
		local tracks: { Track }
		if resort or #cardOrder == 0 then
			tracks = shownTracks(data, derived)
			cardOrder = {}
			for _, track in tracks do
				table.insert(cardOrder, track.id)
			end
		else
			local byId: { [string]: Track } = {}
			for _, track in Config.tracks do
				byId[track.id] = track
			end
			tracks = {}
			for _, id in cardOrder do
				local track = byId[id]
				if track then
					table.insert(tracks, track)
				end
			end
		end
		for order, track in tracks do
			buildTrackCard(scroll, track, order, entryOf(data, track.id), derived)
		end
		if #tracks == 0 then
			PanelKit.text(scroll, "body", { Text = "Nothing here yet.", TextColor3 = C.muted })
		end
	end
	-- put the effects on the new card of the same track; no such card: they end here
	for id, list in effects do
		local card = scroll:FindFirstChild(id)
		if card and card:IsA("GuiObject") then
			for _, inst in list do
				inst.Parent = card
			end
		else
			dropEffects(id)
		end
	end
	-- keep the scroll position over a redraw (a claim, a data change); again once the canvas regrew
	scroll.CanvasPosition = keep
	task.defer(function()
		if scroll.Parent then
			scroll.CanvasPosition = keep
		end
	end)
end

-- One string for everything the board shows: the picked category, every track's claimed tier, its
-- claimable tier and its shown progress, and the titles. Coin income ticks change `stats` every few
-- seconds; when nothing on the board moved, the cards (and a press on one) are left alone.
local function stateOf(data: any, derived: { [string]: number }): string
	local parts: { string } = { currentCategory }
	for _, track in Config.tracks do
		local e = entryOf(data, track.id)
		local claimed = claimedOf(track, e)
		local tier = track.tiers[math.min(claimed + 1, #track.tiers)]
		local shown = math.min(AchievementRules.progressOf(track :: any, e, derived), if tier then tier.goal else 0)
		local ready = claimableOf(track, e, derived)
		table.insert(parts, string.format("%s:%d:%d:%s", track.id, claimed, ready or 0, NumberFormat.short(shown)))
	end
	local owned, equipped = ownedTitles(data)
	for _, t in Config.titles do
		table.insert(parts, t.id .. (if owned[t.id] then "+" else "-"))
	end
	table.insert(parts, equipped)
	return table.concat(parts, "|")
end

-- `force`: redraw even when nothing changed (open, a new category); `fromTop`: see buildList
local function refresh(force: boolean?, fromTop: boolean?)
	if not isOpen then
		return
	end
	local data = DataController.get() or {}
	local derived = ProgressDataRules.derivedValues(data)
	local state = stateOf(data, derived)
	if not force and state == drawnState then
		return
	end
	drawnState = state
	updateCategories(data, readyCounts(data, derived))
	buildList(data, derived, fromTop, force)
end

-- several keys can change in one go (a snapshot): redraw once, after them
local function queueRefresh()
	if redrawQueued then
		return
	end
	redrawQueued = true
	task.defer(function()
		redrawQueued = false
		refresh()
	end)
end

local function pick(cat: string)
	if cat == currentCategory then
		return
	end
	currentCategory = cat
	refresh(true, true)
end

local function close()
	if not isOpen then
		return
	end
	isOpen = false
	dropAllEffects()
	local w = win
	if w then
		w.hide()
	end
	BaseEvents.StationClosed:Fire(STATION_ID)
end

----------------------------------------------------------------------------
-- panel
----------------------------------------------------------------------------
local function buildCategoryButton(column: Instance, cat: string, order: number)
	local btn = PanelKit.button(column, {
		text = cat,
		style = "quiet",
		onActivated = function()
			pick(cat)
		end,
		props = {
			Name = "Category_" .. cat,
			LayoutOrder = order,
			Size = UDim2.new(1, 0, 0, PanelRules.TAB_H),
			TextXAlignment = Enum.TextXAlignment.Left,
		},
		-- the column's buttons are 8 px apart: pads meet in the middle of the gap, never over a neighbour
		hit = PanelKit.stackHit(PanelRules.TAB_H),
	})
	categoryButtons[cat] = btn
	-- the icon left of the text: widen the button's left padding and hang the icon in it
	local iconGap = PanelRules.SMALL_GAP
	local btnPad = btn.root:FindFirstChildOfClass("UIPadding")
	if btnPad then
		btnPad.PaddingLeft = UDim.new(0, PanelRules.TEXT_PAD + CATEGORY_ICON + iconGap)
	end
	PanelKit.icon(btn.root, categoryIcon(cat), CATEGORY_ICON, {
		Name = "Icon",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, -(CATEGORY_ICON + iconGap), 0.5, 0),
	})
	local badge = frame(btn.root, {
		Name = "Badge",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		BackgroundColor3 = C.amber,
		BackgroundTransparency = 0,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(BADGE_H, BADGE_H),
		Visible = false,
		ZIndex = 3,
	})
	corner(badge, BADGE_H // 2)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, BADGE_PAD)
	pad.PaddingRight = UDim.new(0, BADGE_PAD)
	pad.Parent = badge
	local label = PanelKit.text(badge, "body", {
		Name = "Count",
		Text = "0",
		TextColor3 = C.dark,
		TextXAlignment = Enum.TextXAlignment.Center,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromScale(0, 1),
		ZIndex = 3,
	})
	categoryBadges[cat] = { root = badge, label = label }
end

local function buildWindow(): PanelKit.Window
	dropAllEffects() -- the old gui is destroyed with its effects
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	table.clear(categoryButtons)
	table.clear(categoryBadges)
	local w = PanelKit.window({
		name = "AchievementBoardUI",
		trove = trove,
		kind = "list",
		eyebrow = "STATION // ACHIEVEMENTS",
		title = "ACHIEVEMENT BOARD",
		onClose = close,
		wallet = true,
	})

	-- header: TITLES 1/4, left of the wallet (the wallet pill keeps LayoutOrder 0)
	local tb = PanelKit.button(w.headerRight, {
		text = "TITLES",
		style = "quiet",
		onActivated = function()
			pick(TITLES)
		end,
		props = { Name = "Titles", LayoutOrder = -1 },
	})
	titlesButton = tb
	trove:Add(function()
		if titlesButton == tb then
			titlesButton = nil
		end
	end)

	-- left column: All + the categories
	local column = frame(w.body, { Name = "Categories", Size = UDim2.new(0, CATEGORY_W, 1, 0) })
	listLayout(column, false, PanelRules.SMALL_GAP).VerticalAlignment = Enum.VerticalAlignment.Top
	for i, cat in CATEGORIES do
		buildCategoryButton(column, cat, i)
	end

	-- right column: the tracks (or titles) of the picked category
	local list = PanelKit.scroll(w.body, "Y", {
		Name = "Tracks",
		Position = UDim2.fromOffset(CATEGORY_W + PanelRules.SECTION, 0),
		Size = UDim2.new(1, -(CATEGORY_W + PanelRules.SECTION), 1, 0),
	})
	listLayout(list, false, PanelRules.CARD_GAP).VerticalAlignment = Enum.VerticalAlignment.Top
	tracksScroll = list
	trove:Add(function()
		if tracksScroll == list then
			tracksScroll = nil
		end
	end)
	return w
end

-- the board always opens on All (claimable tracks first)
function AchievementBoardController.open()
	if not isAtBase() then
		return
	end
	local existing = win
	local w: PanelKit.Window = if existing and existing.gui.Parent then existing else buildWindow()
	win = w
	-- start at the top whenever the board was closed or switches to All; a second open() while it
	-- is already open on All keeps the position
	local fromTop = not isOpen or currentCategory ~= ALL
	currentCategory = ALL
	if not isOpen then
		isOpen = true
		w.show()
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
	refresh(true, fromTop)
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
		if isOpen and WATCHED_KEYS[key] then
			queueRefresh()
		end
	end)
end

return AchievementBoardController
