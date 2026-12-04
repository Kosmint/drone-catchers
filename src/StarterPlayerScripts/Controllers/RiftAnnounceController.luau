--!strict
-- RiftAnnounceController (Stage 11 #509): the rift announcement banner (AnnounceService ->
-- RiftAnnounce({ name, riftId, index, global })).
--   * top centre, under the sky-event chip: "⚡ <name> opened the <Rift name>!" in light text on the
--     usual dark HUD panel; the rift rarity's colours (Config/Rarities) are on the border (with a slow
--     shimmer) and a thin accent bar, never on the text, so dark rarities (Static, Abyssal, Null) read;
--   * global (R6+) banners are bigger and carry an "ACROSS ALL SERVERS" line;
--   * it fits between the top-left button row (Settings, Potions, DAILY) and the Credits panel, both
--     measured live (phone review on PR #511); the text wraps at that width, so a long name goes to
--     two lines instead of widening it. If that space is narrower than MIN_GAP, the banner goes just
--     under the Credits panel instead, centred;
--   * each shows SHOW_SECONDS; more wait in a queue of at most MAX_QUEUE (a new one drops the oldest
--     waiting one; one that waited longer than MAX_WAIT is dropped too);
--   * hidden while a window is open (ModalState) and while this player's own rift entrance /
--     cinematic plays: from RiftOpened (or, if it came before the deploy, from Deployed) for the
--     entrance length (plan/01_ARCHITECTURE.md §4b: screen <= 3 s, cinematic <= 8 s) + 1 s. The time
--     a banner is hidden doesn't count towards its SHOW_SECONDS.
-- Not clickable (labels only, nothing Active), so it never blocks a button (ui-overlap check).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")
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
local WIDTH_SERVER = 460 -- logical px at most
local WIDTH_GLOBAL = 580
local MIN_GAP = 260 -- logical px: a narrower space between the button row and Credits -> under Credits
local GAP = 10 -- logical px kept free next to the buttons / the Credits panel
local PAD_X = 12
local PAD_TOP = 9 -- under the accent bar
local PAD_BOTTOM = 7
local TEXT_SIZE = 22
local TEXT_SIZE_GLOBAL = 24
local SUB_HEIGHT = 18
local FONT = Enum.Font.FredokaOne
-- the top-left button row (ScreenGui, button); the right edge of the visible ones is the left bound
local LEFT_ROW = {
	{ "Settings", "GearButton" },
	{ "Potions", "PotionsButton" },
	{ "MissionsButton", "DailyButton" },
}
local MAX_NAME_BYTES = 160
local ENTRANCE_SECONDS = { screen = 3, cinematic = 8 }
local ENTRANCE_SLACK = 1
local DEPLOY_WAIT = 20 -- s: a RiftOpened that came before the deploy holds banners at most this long

local PANEL = Color3.fromRGB(11, 18, 32)
local FG = Color3.fromRGB(237, 244, 255)
local WHITE = Color3.new(1, 1, 1)
local LIFT_TO = Color3.fromRGB(190, 200, 220) -- near-black rarity colours are lifted towards this
local MIN_LUMA = 0.5 -- below this a rarity colour would vanish on the dark panel
local ACCENT_HEIGHT = 4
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
	accent: UIGradient,
	stroke: UIStroke,
	shine: UIGradient,
	text: TextLabel,
	sub: TextLabel,
	panelScale: UIScale,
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
	local panelScale = PanelLayout.bindScale(gui, trove)

	local group = make("CanvasGroup", {
		Name = "Banner",
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, TOP),
		Size = UDim2.fromOffset(WIDTH_SERVER, 50),
		BackgroundColor3 = PANEL,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Active = false,
		GroupTransparency = 1,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(0, 12) }, group)
	-- thin accent bar along the top in the rarity's colours (the CanvasGroup clips it to the corners)
	local bar = make("Frame", {
		Name = "Accent",
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, ACCENT_HEIGHT),
		Active = false,
	}, group)
	local accent = make("UIGradient", { Rotation = 0 }, bar)
	local stroke = make("UIStroke", {
		Thickness = 3,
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
		Position = UDim2.new(0.5, 0, 0, PAD_TOP),
		Font = FONT,
		TextColor3 = FG,
		TextSize = TEXT_SIZE,
		TextWrapped = true,
		Text = "",
	}, group)
	make("UIStroke", { Thickness = 1.5, Color = PANEL }, text)

	local sub = make("TextLabel", {
		Name = "Sub",
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -PAD_BOTTOM),
		Size = UDim2.new(1, -2 * PAD_X, 0, SUB_HEIGHT),
		Font = Enum.Font.GothamBlack,
		TextColor3 = FG,
		TextScaled = true,
		Text = "ACROSS ALL SERVERS",
	}, group)
	make("UITextSizeConstraint", { MaxTextSize = 16 }, sub)
	make("UIStroke", { Thickness = 1, Color = PANEL }, sub)

	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	local r: Refs = {
		gui = gui,
		group = group,
		scale = scale,
		accent = accent,
		stroke = stroke,
		shine = shine,
		text = text,
		sub = sub,
		panelScale = panelScale,
	}
	refs = r
	return r
end

local function luma(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end

-- a rarity colour bright enough to show on the dark panel (Null's black, Abyssal's navy are lifted)
local function lift(c: Color3): Color3
	local l = luma(c)
	if l >= MIN_LUMA then
		return c
	end
	-- just enough towards LIFT_TO to reach MIN_LUMA (keeps the hue as much as possible)
	return c:Lerp(LIFT_TO, (MIN_LUMA - l) / (luma(LIFT_TO) - l))
end

-- is `obj` drawn (it and every ancestor visible, its ScreenGui enabled)?
local function shown(obj: Instance): boolean
	local o: Instance? = obj
	while o do
		if o:IsA("ScreenGui") then
			return o.Enabled
		elseif o:IsA("GuiObject") and not o.Visible then
			return false
		end
		o = o.Parent
	end
	return false
end

-- where the banner goes, in logical px of our ScreenGui: centre X, top Y and the width it may use.
-- Measured live from the button row and the Credits panel, so it holds at any HUD scale and screen.
local function place(r: Refs, maxWidth: number): (number, number, number)
	local pg = r.gui.Parent
	local s = math.max(r.panelScale.Scale, 0.01)
	local origin = r.gui.AbsolutePosition
	local screenW = PanelLayout.logicalSize(r.gui).X
	local left = PanelLayout.MARGIN
	local right = screenW - PanelLayout.MARGIN
	local walletBottom: number? = nil
	if pg then
		for _, pair in LEFT_ROW do
			local sg = pg:FindFirstChild(pair[1])
			local btn = sg and sg:FindFirstChild(pair[2])
			if btn and btn:IsA("GuiObject") and shown(btn) then
				local edge = (btn.AbsolutePosition.X + btn.AbsoluteSize.X - origin.X) / s
				left = math.max(left, edge + GAP)
			end
		end
		local hud = pg:FindFirstChild("HUD")
		local base = hud and hud:FindFirstChild("Base")
		local wallet = base and base:FindFirstChild("Wallet")
		if wallet and wallet:IsA("GuiObject") and shown(wallet) then
			right = math.min(right, (wallet.AbsolutePosition.X - origin.X) / s - GAP)
			walletBottom = (wallet.AbsolutePosition.Y + wallet.AbsoluteSize.Y - origin.Y) / s
		end
	end
	local room = right - left
	local below = walletBottom
	if room < MIN_GAP and below then
		-- too narrow between them: just under the Credits panel, centred on the screen
		return screenW / 2, below + GAP, math.min(maxWidth, screenW - 2 * PanelLayout.MARGIN)
	end
	return (left + right) / 2, TOP, math.min(maxWidth, math.max(room, 1))
end

-- size and place the banner for `e` (the text wraps at the width it gets; a long name -> 2 lines)
local function layout(r: Refs, e: Entry)
	local cx, y, w = place(r, if e.global then WIDTH_GLOBAL else WIDTH_SERVER)
	local textSize = if e.global then TEXT_SIZE_GLOBAL else TEXT_SIZE
	local inner = math.max(w - 2 * PAD_X, 1)
	local fit = TextService:GetTextSize(r.text.Text, textSize, FONT, Vector2.new(inner, 1e4))
	local textH = math.max(math.ceil(fit.Y), textSize)
	local h = PAD_TOP + textH + PAD_BOTTOM + (if e.global then SUB_HEIGHT + 2 else 0)
	r.text.TextSize = textSize
	r.text.Size = UDim2.fromOffset(inner, textH)
	local size = UDim2.fromOffset(w, h)
	if r.group.Size ~= size then
		r.group.Size = size
	end
	local pos = UDim2.fromOffset(cx, y)
	if r.group.Position ~= pos then
		r.group.Position = pos
	end
end

-- fill the banner for `e` (colours, text, size) and pop it in
local function present(e: Entry)
	local r = refs or build()
	local rarity = Rarities.byId[e.tier.rarity]
	local c1 = lift(if rarity then rarity.color else WHITE)
	local c2 = lift(if rarity and rarity.color2 then rarity.color2 else c1)
	-- the rarity colours go on the border and the accent bar only; the text stays light on the panel
	local colors = ColorSequence.new(c1, c2)
	r.accent.Color = colors
	r.shine.Color = colors -- the stroke itself is white, so the gradient shows the rarity colours as is
	r.text.Text = `⚡ {e.name} opened the {e.tier.name}!`
	r.sub.Visible = e.global
	r.gui.Enabled = true
	layout(r, e)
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
				elseif refs then
					layout(refs :: Refs, cur) -- follows rotation, a window resize, DAILY appearing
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
