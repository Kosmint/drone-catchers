--!strict
-- RiftAnnounceController (Stage 11 #509): the rift announcement banner (AnnounceService ->
-- RiftAnnounce({ name, riftId, index, global })).
--   * top centre, under the sky-event chip: "⚡ <name> opened the <Rift name>!", tinted with the rift
--     rarity's colours (Config/Rarities), with a slow shimmer on its border;
--   * global (R6+) banners are bigger and carry an "ACROSS ALL SERVERS" line;
--   * each shows SHOW_SECONDS; more wait in a queue of at most MAX_QUEUE (a new one drops the oldest
--     waiting one; one that waited longer than MAX_WAIT is dropped too);
--   * hidden while a window is open (ModalState) and while this player's own rift entrance /
--     cinematic plays: from RiftOpened (or, if it came before the deploy, from Deployed) for the
--     entrance length (plan/01_ARCHITECTURE.md §4b: screen <= 3 s, cinematic <= 8 s) + 1 s. The time
--     a banner is hidden doesn't count towards its SHOW_SECONDS.
-- Not clickable (labels only, nothing Active), so it never blocks a button (ui-overlap check).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Rarities = require(Shared.Config.Rarities)
local Rifts = require(Shared.Config.Rifts)
local Trove = require(Shared.Util.Trove)

local Controllers = script.Parent
local LaunchEvents = require(Controllers.LaunchEvents)
local ModalState = require(Controllers.ModalState)
local PanelLayout = require(Controllers.PanelLayout)
local UiLayers = require(Controllers.UiLayers)

local RiftAnnounceController = {}

type Entry = { name: string, tier: Rifts.Rift, global: boolean, at: number }

local SHOW_SECONDS = 5
local MAX_QUEUE = 3
local MAX_WAIT = 60 -- s a banner may wait in the queue before it is old news
local TICK = 0.1
local TOP = 60 -- logical px from the safe-area top: under the sky-event chip (<= 52 at any scale)
local SIZE_SERVER = Vector2.new(460, 50)
local SIZE_GLOBAL = Vector2.new(580, 78)
local MAX_NAME_BYTES = 160
local ENTRANCE_SECONDS = { screen = 3, cinematic = 8 }
local ENTRANCE_SLACK = 1
local DEPLOY_WAIT = 20 -- s: a RiftOpened that came before the deploy holds banners at most this long

local PANEL = Color3.fromRGB(11, 18, 32)
local WHITE = Color3.new(1, 1, 1)
local POP = TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local FADE = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local SHIMMER = TweenInfo.new(2.4, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1)

local trove = Trove.new()
local queue: { Entry } = {}
local current: Entry? = nil
local remaining = 0
local runner: thread? = nil

-- own entrance: banners wait while it plays
local holdUntil = 0
local deployed = false -- this run reached Deployed (reset by AscentStart)
local awaiting: { seconds: number, at: number }? = nil -- RiftOpened before Deployed

type Refs = {
	gui: ScreenGui,
	group: CanvasGroup,
	scale: UIScale,
	fill: UIGradient,
	stroke: UIStroke,
	shine: UIGradient,
	text: TextLabel,
	sub: TextLabel,
	width: UISizeConstraint,
}
local refs: Refs? = nil
local shimmerTween: Tween? = nil

local function make(class: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(class)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function build(): Refs
	local gui = make("ScreenGui", {
		Name = "RiftAnnounce",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UiLayers.HudMenus, -- over the HUD and the launch feed, under every window
		Enabled = false,
	})
	trove:Add(gui)
	PanelLayout.bindScale(gui, trove)

	local group = make("CanvasGroup", {
		Name = "Banner",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, TOP),
		Size = UDim2.fromOffset(SIZE_SERVER.X, SIZE_SERVER.Y),
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Active = false,
		GroupTransparency = 1,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(0, 12) }, group)
	local width = make("UISizeConstraint", {}, group)
	local fill = make("UIGradient", { Rotation = 0 }, group)
	local stroke = make("UIStroke", {
		Thickness = 2.5,
		Color = WHITE,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, group)
	local shine = make("UIGradient", {
		Rotation = 0,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.35),
			NumberSequenceKeypoint.new(0.45, 0.35),
			NumberSequenceKeypoint.new(0.5, 0),
			NumberSequenceKeypoint.new(0.55, 0.35),
			NumberSequenceKeypoint.new(1, 0.35),
		}),
	}, stroke)
	local scale = make("UIScale", { Scale = 1 }, group)

	local text = make("TextLabel", {
		Name = "Text",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Font = Enum.Font.FredokaOne,
		TextColor3 = WHITE,
		TextScaled = true,
		TextWrapped = true,
		Text = "",
	}, group)
	make("UITextSizeConstraint", { MaxTextSize = 26, MinTextSize = 10 }, text)
	make("UIStroke", { Thickness = 1.5, Color = Color3.fromRGB(20, 14, 30) }, text)

	local sub = make("TextLabel", {
		Name = "Sub",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.new(1, -24, 0, 18),
		Font = Enum.Font.GothamBlack,
		TextColor3 = WHITE,
		TextScaled = true,
		Text = "ACROSS ALL SERVERS",
	}, group)
	make("UITextSizeConstraint", { MaxTextSize = 16 }, sub)
	make("UIStroke", { Thickness = 1, Color = Color3.fromRGB(20, 14, 30) }, sub)

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local r: Refs = {
		gui = gui,
		group = group,
		scale = scale,
		fill = fill,
		stroke = stroke,
		shine = shine,
		text = text,
		sub = sub,
		width = width,
	}
	refs = r
	return r
end

-- fill the banner for `e` (colours, text, size) and pop it in
local function present(e: Entry)
	local r = refs or build()
	local rarity = Rarities.byId[e.tier.rarity]
	local c1 = if rarity then rarity.color else WHITE
	local c2 = if rarity and rarity.color2 then rarity.color2 else c1
	-- the panel colour carries the tint so white text stays readable on any rarity (Null, Hollow)
	r.fill.Color = ColorSequence.new(c1:Lerp(PANEL, 0.55), c2:Lerp(PANEL, 0.55))
	r.stroke.Color = c1:Lerp(c2, 0.5):Lerp(WHITE, 0.35)
	local size = if e.global then SIZE_GLOBAL else SIZE_SERVER
	r.group.Size = UDim2.fromOffset(size.X, size.Y)
	-- never wider than the logical screen (phones)
	local room = PanelLayout.logicalSize(r.gui).X - 2 * PanelLayout.MARGIN
	r.width.MaxSize = Vector2.new(math.max(200, room), math.huge)
	r.text.Text = `⚡ {e.name} opened the {e.tier.name}!`
	if e.global then
		r.text.Position = UDim2.new(0.5, 0, 0, 8)
		r.text.Size = UDim2.new(1, -24, 0, 40)
	else
		r.text.Position = UDim2.new(0.5, 0, 0, 7)
		r.text.Size = UDim2.new(1, -24, 1, -14)
	end
	r.sub.Visible = e.global
	r.sub.TextColor3 = c2:Lerp(WHITE, 0.6)
	r.gui.Enabled = true
	r.group.GroupTransparency = 1
	r.scale.Scale = 0.85
	TweenService:Create(r.group, POP, { GroupTransparency = 0 }):Play()
	TweenService:Create(r.scale, POP, { Scale = 1 }):Play()
	if shimmerTween then
		shimmerTween:Cancel()
	end
	r.shine.Offset = Vector2.new(-1, 0)
	local tw = TweenService:Create(r.shine, SHIMMER, { Offset = Vector2.new(1, 0) })
	tw:Play()
	shimmerTween = tw
end

local function stopShimmer()
	if shimmerTween then
		shimmerTween:Cancel()
		shimmerTween = nil
	end
end

-- hide at once (a window opened, the own entrance started); present() shows it again
local function hideNow()
	local r = refs
	if r then
		r.gui.Enabled = false
	end
	stopShimmer()
end

local function fadeOut()
	local r = refs
	stopShimmer()
	if r and r.gui.Enabled then
		local tw = TweenService:Create(r.group, FADE, { GroupTransparency = 1 })
		tw:Play()
		tw.Completed:Wait()
		if current == nil then
			r.gui.Enabled = false
		end
	end
end

local function blocked(): boolean
	if ModalState.isCovered() then
		return true
	end
	local now = os.clock()
	if now < holdUntil then
		return true
	end
	local a = awaiting
	if a then
		if now - a.at < DEPLOY_WAIT then
			return true -- the rift entrance starts at the deploy
		end
		awaiting = nil
	end
	return false
end

local function run()
	local visible = false
	while current or #queue > 0 do
		local dt = task.wait(TICK)
		local now = os.clock()
		-- old news waiting in the queue
		for i = #queue, 1, -1 do
			if now - queue[i].at > MAX_WAIT then
				table.remove(queue, i)
			end
		end
		local isBlocked = blocked()
		-- a banner a window interrupted for too long is old news too
		if isBlocked and current and now - (current :: Entry).at > MAX_WAIT then
			current = nil
			if visible then
				hideNow()
				visible = false
			end
		end
		local cur = current
		if cur then
			if isBlocked then
				if visible then
					hideNow()
					visible = false
				end
			else
				if not visible then
					present(cur)
					visible = true
				end
				remaining -= dt
				if remaining <= 0 then
					current = nil
					visible = false
					fadeOut()
				end
			end
		elseif not isBlocked and #queue > 0 then
			current = table.remove(queue, 1)
			remaining = SHOW_SECONDS
			visible = false
		end
	end
	runner = nil
end

local function push(e: Entry)
	table.insert(queue, e)
	while #queue > MAX_QUEUE do
		table.remove(queue, 1) -- the oldest waiting one
	end
	-- a runner that errored is dead but still set: start a fresh one (never stuck for the session)
	local r = runner
	if not r or coroutine.status(r) == "dead" then
		current = nil
		runner = task.spawn(run)
	end
end

local function onAnnounce(payload: unknown)
	if typeof(payload) ~= "table" then
		return
	end
	local p = payload :: any
	local tier = if typeof(p.riftId) == "string" then Rifts.byId[p.riftId] else nil
	local name = p.name
	if not tier or typeof(name) ~= "string" or name == "" or #name > MAX_NAME_BYTES then
		return
	end
	push({ name = name, tier = tier, global = p.global == true, at = os.clock() })
end

local function onRiftOpened(_runId: unknown, info: unknown)
	local id = if typeof(info) == "table" then (info :: any).id else nil
	local tier = if typeof(id) == "string" then Rifts.byId[id] else nil
	local seconds = (if tier then ENTRANCE_SECONDS[tier.entrance] else nil) or ENTRANCE_SECONDS.cinematic
	seconds += ENTRANCE_SLACK
	if deployed then
		holdUntil = math.max(holdUntil, os.clock() + seconds)
	else
		awaiting = { seconds = seconds, at = os.clock() }
	end
end

function RiftAnnounceController.init()
	Net.on("RiftAnnounce", onAnnounce)
	Net.on("RiftOpened", onRiftOpened)
	trove:Connect(LaunchEvents.AscentStart, function()
		deployed = false
		awaiting = nil
	end)
	trove:Connect(LaunchEvents.Deployed, function()
		deployed = true
		local a = awaiting
		if a then
			awaiting = nil
			holdUntil = math.max(holdUntil, os.clock() + a.seconds)
		end
	end)
end

return RiftAnnounceController
