--!strict
-- QuestDialogController (Stage 10 #471): the Quest NPC dialog (plan/00_GAME_DESIGN.md §12c).
-- Each NPC has an anchor Part tagged "QuestNpc" (attribute NpcId = Collector / Engineer /
-- Astronomer / Merchant) holding a "Talk" ProximityPrompt (the lead builds them in Studio, #472).
-- Talking opens a speech-bubble card at the bottom of the screen:
--   * the NPC's portrait colour, name and one of its greeting lines (Config/Quests npcs[id].lines)
--   * today's quest (data.quests.offers[npcId]): text, progress n / goal, reward, "Chain step k/n"
--   * CLAIM when the goal is reached -> Net.invoke("ClaimQuest", npcId); the server decides
-- The camera is left alone. Closes with X / Esc / B, when the player walks out of the prompt's range,
-- on launch, or when another station opens. Purely a view: it redraws from `data.quests`.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local PurchaseNotice = require(Shared.PurchaseNotice)
local PanelClose = require(Shared.Util.PanelClose)
local Quests = require(Shared.Config.Quests)
local Stage10View = require(Shared.Stage10View)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local BaseEvents = require(Controllers.BaseEvents)
local DataController = require(Controllers.DataController)
local ExpeditionController = require(Controllers.ExpeditionController)
local FlightController = require(Controllers.FlightController)
local LaunchEvents = require(Controllers.LaunchEvents)
local PanelLayout = require(Controllers.PanelLayout)
local PlotLocator = require(Controllers.PlotLocator)
local PurchaseNoticeController = require(Controllers.PurchaseNoticeController)
local WelcomeBackController = require(Controllers.WelcomeBackController)
local UiLayers = require(Controllers.UiLayers)

local player = Players.LocalPlayer

local QuestDialogController = {}

local STATION_ID = "QuestDialog"
local TAG = "QuestNpc"
-- Text must be >= 10.5 real px; the scale floor is 0.65, so no TextSize below 17 (17 * 0.65 = 11).
local TEXT_MIN = 17
local CARD_MAX = Vector2.new(700, 236)
local CARD_MIN = Vector2.new(320, 200)
-- on touch screens the card keeps clear of the thumbstick (left) and the jump button (right)
local TOUCH_SIDE = 230 -- logical px on each side
-- the tail sits above the NPC name, clear of the 72 px portrait (and its ring)
local TAIL_X = 130
local WALK_AWAY_EXTRA = 2 -- studs past the prompt's range before the card closes

local C = {
	panel = Color3.fromRGB(11, 18, 32),
	inset = Color3.fromRGB(16, 26, 46),
	track = Color3.fromRGB(22, 34, 56),
	fg = Color3.fromRGB(237, 244, 255),
	muted = Color3.fromRGB(160, 180, 212),
	cyan = Color3.fromRGB(57, 213, 255),
	amber = Color3.fromRGB(255, 184, 77),
	danger = Color3.fromRGB(255, 77, 106),
	success = Color3.fromRGB(102, 212, 156),
	violet = Color3.fromRGB(176, 140, 255),
	disabled = Color3.fromRGB(36, 49, 74),
}

-- portrait colour per NPC (matches their outfits in the base: green, orange, navy, teal)
local NPC_COLOR: { [string]: Color3 } = {
	Collector = Color3.fromRGB(120, 200, 110),
	Engineer = Color3.fromRGB(255, 150, 60),
	Astronomer = Color3.fromRGB(90, 110, 230),
	Merchant = Color3.fromRGB(40, 190, 170),
}

local FAIL_TEXT: { [string]: string } = {
	not_ready = "Quests open soon! Come back later.",
	far = "Walk a little closer to talk.",
	not_done = "Not done yet. Keep going!",
	claimed = "Already claimed. New quest tomorrow!",
	inactive = "This friend isn't home yet.",
	busy = "Just a moment...",
}

type Offer = { questId: string, progress: number, claimed: boolean }

local gui: ScreenGui? = nil
local guiTrove: any = nil
local openNpc: string? = nil
local openAnchor: BasePart? = nil
local isBusy = false
local greeting: { [string]: number } = {} -- npcId -> line index picked when the card opened
local prompts: { [ProximityPrompt]: string } = {} -- prompt -> npcId
local anchorTroves: { [Instance]: any } = {} -- tagged anchor -> its connections
local thanked: string? = nil -- npcId whose claim just paid: keep the reward line on screen

local ui: {
	card: Frame?,
	portrait: Frame?,
	initial: TextLabel?,
	name: TextLabel?,
	line: TextLabel?,
	quest: TextLabel?,
	chain: TextLabel?,
	fill: Frame?,
	count: TextLabel?,
	bar: Frame?,
	nextQuest: TextLabel?,
	reward: TextLabel?,
	claim: TextButton?,
	status: TextLabel?,
} =
	{}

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

local function npcName(npcId: string): string
	local npc = Quests.npcs[npcId]
	local name = if npc then npc.name else npcId
	return string.upper(name)
end

-- today's offer for the NPC, or nil (no offer rolled yet / unknown quest)
local function offerFor(npcId: string): (Offer?, any)
	local data = DataController.get()
	local quests = if type(data) == "table" then data.quests else nil
	local offers = if type(quests) == "table" then quests.offers else nil
	local offer = if type(offers) == "table" then offers[npcId] else nil
	if type(offer) ~= "table" or type(offer.questId) ~= "string" then
		return nil, nil
	end
	local quest = Quests.quests[offer.questId]
	if not quest then
		return nil, nil
	end
	return {
		questId = offer.questId,
		progress = if type(offer.progress) == "number" then offer.progress else 0,
		claimed = offer.claimed == true,
	},
		quest
end

-- "Chain step k/n" when the offer is the next step of this NPC's unfinished chain
local function chainText(npcId: string, questId: string): string?
	local data = DataController.get()
	local quests = if type(data) == "table" then data.quests else nil
	local done = if type(quests) == "table" and type(quests.chains) == "table" then quests.chains else {}
	for chainId, chain in Quests.chains do
		if chain.npc == npcId then
			local step = if type(done[chainId]) == "number" then done[chainId] else 0
			local index = table.find(chain.steps, questId)
			if index and index == step + 1 then
				return ("CHAIN STEP %d/%d"):format(index, #chain.steps)
			end
		end
	end
	return nil
end

-- after a claim: where the player is in this NPC's chain (the server already bumped it)
local function claimedChainText(npcId: string, questId: string): { string }?
	for _, chain in Quests.chains do
		if chain.npc == npcId then
			local index = table.find(chain.steps, questId)
			if index then
				if index >= #chain.steps then
					return { "CHAIN COMPLETE" }
				end
				return {
					("Chain %d/%d done · step %d tomorrow"):format(index, #chain.steps, index + 1),
					("Chain %d/%d done"):format(index, #chain.steps),
					("Chain %d/%d"):format(index, #chain.steps),
				}
			end
		end
	end
	return nil
end

-- the first candidate that fits the label's width (the last one when none does)
local function setFitting(l: TextLabel, candidates: { string })
	-- AbsoluteSize is scaled; GetTextSize is in logical px
	local g = gui
	local logical = if g then PanelLayout.logicalSize(g).X else 0
	local scale = if g and logical > 0 then g.AbsoluteSize.X / logical else 1
	local width = l.AbsoluteSize.X / math.max(scale, 0.01)
	local pick = candidates[1]
	if width > 0 then
		for _, c in candidates do
			pick = c
			if TextService:GetTextSize(c, l.TextSize, l.Font, Vector2.new(1e4, 1e4)).X <= width then
				break
			end
		end
	end
	l.Text = pick
end

-- the counter is as wide as its text; the bar takes what is left, with a fixed gap
local COUNT_GAP = 10
local function setCount(text: string)
	local c, bar = ui.count, ui.bar
	if not c or not bar then
		return
	end
	c.Text = text
	local w = math.ceil(TextService:GetTextSize(text, c.TextSize, c.Font, Vector2.new(1e4, 1e4)).X) + 4
	w = math.max(w, 60)
	c.Size = UDim2.fromOffset(w, 24)
	bar.Size = UDim2.new(1, -(w + COUNT_GAP), 0, 14)
end

local function nextQuestText(): string
	return "New quest in " .. Stage10View.resetIn(workspace:GetServerTimeNow(), "daily")
end

local function setStatus(text: string, color: Color3?)
	local s = ui.status
	if s then
		s.Text = text
		s.TextColor3 = color or C.muted
		s.Visible = text ~= ""
	end
end

local function setClaim(state: "claim" | "progress" | "claimed" | "none")
	local btn = ui.claim
	if not btn then
		return
	end
	btn.Visible = state ~= "none"
	-- claimed: a shorter button on top, the countdown sits under it
	btn.AnchorPoint = if state == "claimed" then Vector2.new(1, 0) else Vector2.new(1, 0.5)
	btn.Position = if state == "claimed" then UDim2.fromScale(1, 0) else UDim2.fromScale(1, 0.5)
	btn.Size = UDim2.fromOffset(156, if state == "claimed" then 40 else 60)
	if state == "claim" then
		btn.Text = "CLAIM"
		btn.BackgroundColor3 = C.success
		btn.TextColor3 = C.panel
		btn.AutoButtonColor = true
	elseif state == "claimed" then
		btn.Text = "CLAIMED"
		btn.BackgroundColor3 = C.disabled
		btn.TextColor3 = C.muted
		btn.AutoButtonColor = false
	else
		btn.Text = "IN PROGRESS"
		btn.BackgroundColor3 = C.disabled
		btn.TextColor3 = C.muted
		btn.AutoButtonColor = false
	end
end

-- NPC face portraits: one ViewportFrame per NPC, built once from the model next to the anchor
local portraitViews: { [string]: ViewportFrame } = {} -- cleared when the gui is rebuilt

local function stripClone(model: Instance)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
		end
	end
	for _, d in model:GetDescendants() do
		if
			d:IsA("LuaSourceContainer")
			or d:IsA("Sound")
			or d:IsA("ParticleEmitter")
			or d:IsA("Light")
			or d:IsA("Beam")
			or d:IsA("Trail")
			or d:IsA("BillboardGui")
			or d:IsA("ProximityPrompt")
		then
			d:Destroy()
		end
	end
end

-- Camera aimed at the face from the front, slightly above eye height. Returns false if the model has no usable geometry.
local function aimPortraitCamera(vp: ViewportFrame, model: Model): boolean
	local head = model:FindFirstChild("Head", true)
	local root = model:FindFirstChild("HumanoidRootPart", true)
	local focus: Vector3
	local height: number
	local look: Vector3
	if head and head:IsA("BasePart") then
		local frontPart = if root and root:IsA("BasePart") then root else head
		look = frontPart.CFrame.LookVector
		focus = head.Position + Vector3.new(0, head.Size.Y * 0.2, 0)
		height = head.Size.Y * 1.9 -- head plus hat
	else
		local cf, size = model:GetBoundingBox()
		if size.Magnitude == 0 then
			return false
		end
		look = model:GetPivot().LookVector
		focus = cf.Position + Vector3.new(0, size.Y * 0.5 - size.Y / 6, 0)
		height = size.Y / 3
	end
	look = Vector3.new(look.X, 0, look.Z)
	if look.Magnitude < 0.01 then
		look = Vector3.new(0, 0, -1)
	end
	look = look.Unit
	local fov = 30
	local dist = (height / 0.85 / 2) / math.tan(math.rad(fov / 2))
	local camPos = focus + look * dist + Vector3.new(0, height * 0.1, 0)
	local cam = Instance.new("Camera")
	cam.FieldOfView = fov
	cam.CFrame = CFrame.lookAt(camPos, focus)
	cam.Parent = vp
	vp.CurrentCamera = cam
	return true
end

local function portraitFor(npcId: string): ViewportFrame?
	local cached = portraitViews[npcId]
	if cached then
		return cached
	end
	local portrait = ui.portrait
	local anchor = openAnchor
	if not portrait or not anchor or not anchor.Parent then
		return nil
	end
	local source = anchor.Parent:FindFirstChild("Npc")
	if not source or not source:IsA("Model") then
		return nil
	end
	local clone = source:Clone()
	if not clone then
		return nil
	end
	stripClone(clone)
	local vp = make("ViewportFrame", {
		Name = "Face_" .. npcId,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Ambient = Color3.fromRGB(190, 190, 190),
		LightColor = Color3.fromRGB(255, 255, 255),
		LightDirection = Vector3.new(-0.3, -0.4, -1),
		ZIndex = 2,
		Visible = false,
		Parent = portrait,
	}, { make("UICorner", { CornerRadius = UDim.new(0.5, 0) }) })
	clone.Parent = vp
	if not aimPortraitCamera(vp, clone) then
		vp:Destroy()
		clone:Destroy()
		return nil
	end
	portraitViews[npcId] = vp
	return vp
end

local function refresh()
	local npcId = openNpc
	if not npcId or not ui.card then
		return
	end
	local color = NPC_COLOR[npcId] or C.cyan
	local npc = Quests.npcs[npcId]
	if ui.portrait then
		ui.portrait.BackgroundColor3 = color
	end
	local face = portraitFor(npcId)
	for id, vp in portraitViews do
		vp.Visible = id == npcId and vp == face
	end
	if ui.initial then
		ui.initial.Text = string.sub(npcId, 1, 1)
		ui.initial.Visible = face == nil
	end
	if ui.name then
		ui.name.Text = npcName(npcId)
		ui.name.TextColor3 = color
	end
	if ui.line then
		local lines = if npc then npc.lines else {}
		local i = greeting[npcId] or 1
		ui.line.Text = if #lines > 0 then '"' .. lines[math.clamp(i, 1, #lines)] .. '"' else ""
	end

	local offer, quest = offerFor(npcId)
	if not offer or not quest then
		if ui.quest then
			ui.quest.Text = "No quest yet today. Come back after your next flight!"
		end
		if ui.chain then
			ui.chain.Visible = false
		end
		if ui.fill then
			ui.fill.Size = UDim2.fromScale(0, 1)
		end
		setCount("")
		if ui.nextQuest then
			ui.nextQuest.Visible = false
		end
		if ui.reward then
			ui.reward.Text = ""
		end
		setClaim("none")
		return
	end

	local text, fraction = Stage10View.progressText(offer.progress, quest.goal)
	if ui.quest then
		ui.quest.Text = quest.text
	end
	local chain = if offer.claimed then nil else chainText(npcId, offer.questId)
	local claimedChain = if offer.claimed then claimedChainText(npcId, offer.questId) else nil
	if ui.chain then
		if claimedChain then
			setFitting(ui.chain, claimedChain)
		else
			ui.chain.Text = chain or ""
		end
		ui.chain.Visible = chain ~= nil or claimedChain ~= nil
	end
	if ui.nextQuest then
		ui.nextQuest.Visible = offer.claimed
		ui.nextQuest.Text = nextQuestText()
	end
	if ui.fill then
		ui.fill.Size = UDim2.fromScale(if offer.claimed then 1 else fraction, 1)
		ui.fill.BackgroundColor3 = if offer.claimed or fraction >= 1 then C.success else color
	end
	setCount(text)
	if ui.reward then
		ui.reward.Text = "Reward: " .. Stage10View.rewardText(quest.reward)
	end
	if offer.claimed then
		setClaim("claimed")
		if thanked ~= npcId and ui.status and ui.status.Text == "" then
			setStatus("Done for today. New quest tomorrow!", C.success)
		end
	elseif offer.progress >= quest.goal then
		setClaim("claim")
	else
		setClaim("progress")
	end
end

local function close()
	if not openNpc then
		return
	end
	openNpc = nil
	openAnchor = nil
	thanked = nil
	if gui then
		gui.Enabled = false
	end
	BaseEvents.StationClosed:Fire(STATION_ID)
end

local function pop(target: GuiObject)
	local scale = target:FindFirstChildOfClass("UIScale") or make("UIScale", { Parent = target })
	scale.Scale = 1.12
	TweenService:Create(scale, TweenInfo.new(0.25, Enum.EasingStyle.Back), { Scale = 1 }):Play()
end

local function claim()
	local npcId = openNpc
	if not npcId or isBusy then
		return
	end
	local offer, quest = offerFor(npcId)
	if not offer or not quest or offer.claimed or offer.progress < quest.goal then
		return
	end
	isBusy = true
	setStatus("Claiming...", C.muted)
	task.spawn(function()
		local ok, res = pcall(function()
			return Net.invoke("ClaimQuest", npcId)
		end)
		isBusy = false
		if openNpc ~= npcId then
			return
		end
		if ok and typeof(res) == "table" and res.ok then
			thanked = npcId
			setStatus("+" .. Stage10View.rewardText(quest.reward) .. "  Thank you!", C.success)
			local bonus: any = nil
			if res.chainDone == true then
				for _, chain in Quests.chains do
					if chain.npc == npcId and table.find(chain.steps, offer.questId) then
						bonus = chain.reward
					end
				end
			end
			if bonus ~= nil then
				PurchaseNoticeController.show("Quest chain complete! Bonus: +" .. Stage10View.rewardText(bonus))
			end
			local hint = PurchaseNotice.potionHint(quest.reward) or PurchaseNotice.potionHint(bonus)
			if hint ~= nil then
				WelcomeBackController.queueToast(hint)
			end
			if ui.card then
				pop(ui.card)
			end
		else
			local reason = if ok and typeof(res) == "table" and type(res.reason) == "string" then res.reason else ""
			setStatus(FAIL_TEXT[reason] or "Couldn't claim right now. Try again!", C.danger)
		end
		refresh()
	end)
end

----------------------------------------------------------------------------
-- card
----------------------------------------------------------------------------
local function buildGui(): ScreenGui
	if guiTrove then
		guiTrove:Clean()
	end
	local trove = Trove.new()
	guiTrove = trove
	table.clear(portraitViews) -- the old gui (and the clones in it) was destroyed by the trove
	local sg: ScreenGui = make("ScreenGui", {
		Name = "QuestDialogUI",
		ResetOnSpawn = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.Panel,
		Enabled = false,
	})
	trove:Add(sg)
	PanelLayout.bindScale(sg, trove)
	PanelClose.bind(trove, close)

	local card: Frame = make("Frame", {
		Name = "Card",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -12),
		Size = UDim2.new(1, 0, 0, CARD_MAX.Y),
		BackgroundColor3 = C.panel,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Active = true,
		Parent = sg,
	}, {
		corner(16),
		make("UIStroke", { Color = C.cyan, Transparency = 0.35, Thickness = 1.8 }),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 12),
			PaddingBottom = UDim.new(0, 12),
			PaddingLeft = UDim.new(0, 14),
			PaddingRight = UDim.new(0, 14),
		}),
	})
	ui.card = card
	local cons = PanelLayout.fit(card, CARD_MIN, CARD_MAX)
	-- keep clear of the touch thumbstick and jump button
	local function sideRoom()
		if not UserInputService.TouchEnabled then
			return
		end
		local room = PanelLayout.logicalSize(sg).X - 2 * TOUCH_SIDE
		local want = Vector2.new(math.max(CARD_MIN.X, math.min(cons.MaxSize.X, room)), cons.MaxSize.Y)
		if want ~= cons.MaxSize then
			cons.MaxSize = want
		end
	end
	sideRoom()
	trove:Connect(sg:GetPropertyChangedSignal("AbsoluteSize"), function()
		task.defer(sideRoom)
	end)
	-- PanelLayout's refit (on a viewport change) puts the wide MaxSize back: narrow it again
	trove:Connect(cons:GetPropertyChangedSignal("MaxSize"), function()
		task.defer(sideRoom)
	end)

	-- the speech-bubble tail, pointing up at the NPC
	make("Frame", {
		Name = "Tail",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(TAIL_X, -12),
		Size = UDim2.fromOffset(18, 18),
		Rotation = 45,
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		ZIndex = 0,
		Parent = card,
	}, { make("UIStroke", { Color = C.cyan, Transparency = 0.35, Thickness = 1.8 }) })
	-- covers the tail's lower half and the card's top border under it, so the tail opens into the card
	make("Frame", {
		Name = "TailJoin",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromOffset(TAIL_X, -14),
		Size = UDim2.fromOffset(20, 15),
		BackgroundColor3 = C.panel,
		BorderSizePixel = 0,
		ZIndex = 2,
		Parent = card,
	})

	-- portrait
	local portrait: Frame = make("Frame", {
		Name = "Portrait",
		Size = UDim2.fromOffset(72, 72),
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Parent = card,
	}, {
		make("UICorner", { CornerRadius = UDim.new(0.5, 0) }),
		make("UIStroke", { Color = C.fg, Transparency = 0.2, Thickness = 3 }),
	})
	ui.portrait = portrait
	ui.initial = label({
		Name = "Initial",
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 38,
		TextColor3 = C.panel,
		TextXAlignment = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Parent = portrait,
	})

	local head: Frame = make("Frame", {
		Name = "Head",
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(86, 0),
		Size = UDim2.new(1, -86 - 60, 0, 76),
		Parent = card,
	})
	ui.name = label({
		Name = "NpcName",
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextSize = 22,
		Size = UDim2.new(1, 0, 0, 26),
		Parent = head,
	})
	ui.line = label({
		Name = "Greeting",
		Text = "",
		Font = Enum.Font.GothamMedium,
		TextColor3 = C.muted,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 46),
		Parent = head,
	})

	local closeBtn: TextButton = make("TextButton", {
		Name = "Close",
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(48, 48),
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBlack,
		Text = "X",
		TextColor3 = C.fg,
		TextSize = 22,
		Parent = card,
	}, { corner(10) })
	trove:Connect(closeBtn.Activated, close)
	PanelLayout.padHit(closeBtn, close)

	-- today's quest
	local box: Frame = make("Frame", {
		Name = "Quest",
		BackgroundColor3 = C.inset,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(0, 82),
		Size = UDim2.new(1, 0, 1, -82),
		Parent = card,
	}, {
		corner(12),
		make("UIPadding", {
			PaddingTop = UDim.new(0, 8),
			PaddingBottom = UDim.new(0, 8),
			PaddingLeft = UDim.new(0, 12),
			PaddingRight = UDim.new(0, 12),
		}),
	})
	local left: Frame = make("Frame", {
		Name = "Left",
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -168, 1, 0),
		Parent = box,
	})
	ui.chain = label({
		Name = "Chain",
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextColor3 = C.violet,
		Size = UDim2.new(1, 0, 0, 20),
		TextTruncate = Enum.TextTruncate.AtEnd,
		Visible = false,
		Parent = left,
	})
	ui.quest = label({
		Name = "QuestText",
		Text = "",
		TextWrapped = true,
		TextSize = 19,
		TextYAlignment = Enum.TextYAlignment.Top,
		Position = UDim2.fromOffset(0, 20),
		Size = UDim2.new(1, 0, 0, 44),
		Parent = left,
	})
	local bar: Frame = make("Frame", {
		Name = "Bar",
		BackgroundColor3 = C.track,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 0, 1, -24),
		Size = UDim2.new(1, -90, 0, 14),
		Parent = left,
	}, { corner(7) })
	ui.bar = bar
	ui.fill = make("Frame", {
		Name = "Fill",
		BackgroundColor3 = C.cyan,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
		Parent = bar,
	}, { corner(7) })
	ui.count = label({
		Name = "Count",
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 1, -18),
		Size = UDim2.fromOffset(84, 24),
		Parent = left,
	})
	ui.reward = label({
		Name = "Reward",
		Text = "",
		TextColor3 = C.amber,
		TextTruncate = Enum.TextTruncate.AtEnd,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 20),
		Parent = left,
	})

	ui.nextQuest = label({
		Name = "NextQuest",
		Text = "",
		TextColor3 = C.muted,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Bottom,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.fromScale(1, 1),
		Size = UDim2.fromOffset(156, 36),
		Visible = false,
		Parent = box,
	})

	local claimBtn: TextButton = make("TextButton", {
		Name = "Claim",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.fromScale(1, 0.5),
		Size = UDim2.fromOffset(156, 60),
		BackgroundColor3 = C.disabled,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBlack,
		Text = "IN PROGRESS",
		TextColor3 = C.muted,
		TextSize = 19,
		Parent = box,
	}, { corner(12) })
	ui.claim = claimBtn
	trove:Connect(claimBtn.Activated, claim)
	PanelLayout.padHit(claimBtn, claim)

	-- a dark pill above the card, so the message reads over any sky or floor colour
	local status = label({
		Name = "Status",
		Text = "",
		Font = Enum.Font.GothamBlack,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 0, -8),
		Size = UDim2.fromOffset(0, 32),
		AutomaticSize = Enum.AutomaticSize.X,
		Visible = false,
		Parent = card,
	})
	status.BackgroundTransparency = 0.08
	status.BackgroundColor3 = C.panel
	corner(16).Parent = status
	make("UIPadding", { PaddingLeft = UDim.new(0, 14), PaddingRight = UDim.new(0, 14), Parent = status })
	make("UIStroke", {
		Color = C.cyan,
		Transparency = 0.5,
		Thickness = 1.2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Parent = status,
	})
	ui.status = status

	sg.Parent = player:WaitForChild("PlayerGui")
	return sg
end

----------------------------------------------------------------------------
-- open / close
----------------------------------------------------------------------------
function QuestDialogController.open(npcId: string, anchor: BasePart?)
	if not isAtBase() or not Quests.npcs[npcId] then
		return
	end
	local existing = gui
	local sg: ScreenGui = if existing and existing.Parent then existing else buildGui()
	gui = sg
	local npc = Quests.npcs[npcId]
	if openNpc ~= npcId then
		greeting[npcId] = math.random(1, math.max(1, #npc.lines))
	end
	thanked = nil
	openNpc = npcId
	openAnchor = anchor
	setStatus("", C.muted)
	if not sg.Enabled then
		sg.Enabled = true
		BaseEvents.StationOpened:Fire(STATION_ID)
	end
	refresh()
	if ui.card then
		pop(ui.card)
	end
end

function QuestDialogController.close()
	close()
end

function QuestDialogController.isOpen(): boolean
	return openNpc ~= nil
end

----------------------------------------------------------------------------
-- prompt discovery (CollectionService tag "QuestNpc" on each NPC's anchor Part)
----------------------------------------------------------------------------
local function unhookAnchor(inst: Instance)
	local t = anchorTroves[inst]
	if t then
		anchorTroves[inst] = nil
		t:Clean()
	end
	for prompt in prompts do
		if prompt:IsDescendantOf(inst) then
			prompts[prompt] = nil
		end
	end
end

local function hookAnchor(inst: Instance)
	local npcId = inst:GetAttribute("NpcId")
	if type(npcId) ~= "string" or not Quests.npcs[npcId] then
		return
	end
	if anchorTroves[inst] then
		return
	end
	if not inst:IsA("BasePart") then
		warn(`[QuestDialog] {inst:GetFullName()} is tagged {TAG} but is not a Part; walking away won't close the card`)
	end
	local anchor = if inst:IsA("BasePart") then inst else nil
	local trove = Trove.new()
	anchorTroves[inst] = trove
	local function hook(d: Instance)
		if not d:IsA("ProximityPrompt") or prompts[d] then
			return
		end
		prompts[d] = npcId
		trove:Connect(d.Triggered, function()
			-- every plot has its own NPCs; only the player's own ones talk
			if PlotLocator.owns(inst) then
				QuestDialogController.open(npcId, anchor)
			end
		end)
		trove:Connect(d.Destroying, function()
			prompts[d] = nil
		end)
	end
	for _, d in inst:GetDescendants() do
		hook(d)
	end
	trove:Connect(inst.DescendantAdded, hook)
end

local function walkedAway(): boolean
	local anchor = openAnchor
	if not anchor or not anchor.Parent then
		return false
	end
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then
		return false
	end
	local range = 10
	for prompt, npcId in prompts do
		if npcId == openNpc and prompt:IsDescendantOf(anchor) then
			range = prompt.MaxActivationDistance
			break
		end
	end
	return (root.Position - anchor.Position).Magnitude > range + WALK_AWAY_EXTRA
end

function QuestDialogController.start()
	for _, inst in CollectionService:GetTagged(TAG) do
		hookAnchor(inst)
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(hookAnchor)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(unhookAnchor)

	-- like the stations: prompts only at the base; the open NPC's prompt hides behind the card
	task.spawn(function()
		while true do
			task.wait(0.25)
			local atBase = isAtBase()
			for prompt, npcId in prompts do
				-- other players' (and empty) plots keep their NPC prompts off
				local want = atBase and npcId ~= openNpc and PlotLocator.owns(prompt)
				if prompt.Enabled ~= want then
					prompt.Enabled = want
				end
			end
			if openNpc and (not atBase or walkedAway()) then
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
	-- the countdown ticks while a claimed card is open
	task.spawn(function()
		while true do
			task.wait(1)
			local n = ui.nextQuest
			if openNpc and n and n.Visible then
				refresh() -- also re-fits the chain line once the card has a real size
			end
		end
	end)
	DataController.Changed:Connect(function(key: string)
		if openNpc and key == "quests" then
			refresh()
		end
	end)
end

return QuestDialogController
