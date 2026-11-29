--!strict
-- LeaderboardBoardsController (Stage 5 social, #217): draws the spawn leaderboards.
-- Every screen part tagged "LeaderboardBoard" (Board attribute = a LeaderboardRules board id; the
-- boards live in Workspace.Base.Leaderboards, so every plot has them) gets a SurfaceGui in PlayerGui
-- (Adornee = the screen, nothing replicated). The top 10 comes from
-- ReplicatedStorage.Leaderboards.<boardId> (LeaderboardService); your own row is highlighted and the
-- bottom line shows your own best. Redraws only when the data changes (no per-frame work).

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local LeaderboardRules = require(Shared.LeaderboardRules)

local Controllers = script.Parent
local DataController = require(Controllers.DataController)

local LeaderboardBoardsController = {}

local TAG = "LeaderboardBoard"
-- 30 px per stud on a 7.3 x 10 stud screen = 219 x 300 px; row text 14 px = 0.47 studs,
-- readable from ~10 studs away.
local PPS = 30 -- SurfaceGui pixels per stud
local ROW_H = 19
local HEADER_H = 48
local FOOTER_H = 22
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local FONT_BODY = Enum.Font.GothamMedium
local TEXT = Color3.fromRGB(240, 244, 250)
local MUTED = Color3.fromRGB(150, 168, 200)
local MEDALS = { Color3.fromRGB(255, 205, 70), Color3.fromRGB(205, 218, 235), Color3.fromRGB(226, 150, 92) }

local player = Players.LocalPlayer

type View = { gui: SurfaceGui, rows: Frame, mine: TextLabel, boardId: string }

local views: { [BasePart]: View } = {}

local function label(parent: Instance, props: { [string]: any }): TextLabel
	local l = Instance.new("TextLabel")
	l.BackgroundTransparency = 1
	l.TextColor3 = TEXT
	l.Font = FONT
	l.TextScaled = false
	l.TextTruncate = Enum.TextTruncate.AtEnd
	for k, v in props do
		(l :: any)[k] = v
	end
	l.Parent = parent
	return l
end

local function entriesOf(boardId: string): { LeaderboardRules.Entry }
	local folder = ReplicatedStorage:FindFirstChild("Leaderboards")
	local holder = folder and folder:FindFirstChild(boardId)
	local raw = holder and holder:GetAttribute("Entries")
	if typeof(raw) ~= "string" then
		return {}
	end
	local ok, decoded = pcall(function()
		return HttpService:JSONDecode(raw)
	end)
	if not ok or typeof(decoded) ~= "table" then
		return {}
	end
	local entries: { LeaderboardRules.Entry } = {}
	for _, e in decoded do
		if typeof(e) == "table" and typeof(e.userId) == "number" and typeof(e.score) == "number" then
			table.insert(entries, e)
		end
	end
	return entries
end

local function renderMine(view: View)
	local data = DataController.get()
	local score = data and LeaderboardRules.score(view.boardId, data) or 0
	view.mine.Text = if score > 0 then "YOU  " .. LeaderboardRules.display(view.boardId, score) else "YOU  -"
end

local function render(view: View)
	for _, child in view.rows:GetChildren() do
		if child:IsA("Frame") or child:IsA("TextLabel") then
			child:Destroy()
		end
	end
	local entries = entriesOf(view.boardId)
	if #entries == 0 then
		label(view.rows, {
			Name = "Empty",
			Size = UDim2.new(1, 0, 0, ROW_H * 2),
			Text = "No scores yet.\nLaunch and be the first!",
			TextColor3 = MUTED,
			Font = FONT_BODY,
			TextSize = 14,
			TextWrapped = true,
			TextTruncate = Enum.TextTruncate.None,
		})
	end
	local board = LeaderboardRules.board(view.boardId)
	for i, e in entries do
		if i > LeaderboardRules.TOP then
			break
		end
		local isMe = e.userId == player.UserId
		local row = Instance.new("Frame")
		row.Name = "Row" .. i
		row.LayoutOrder = i
		row.Size = UDim2.new(1, 0, 0, ROW_H)
		row.BackgroundColor3 = if isMe and board then board.accent else Color3.fromRGB(255, 255, 255)
		row.BackgroundTransparency = if isMe then 0.72 elseif i % 2 == 0 then 0.96 else 1
		row.BorderSizePixel = 0
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 4)
		corner.Parent = row
		row.Parent = view.rows

		label(row, {
			Size = UDim2.new(0, 22, 1, 0),
			Position = UDim2.fromOffset(3, 0),
			Text = tostring(e.rank or i),
			TextColor3 = MEDALS[i] or MUTED,
			Font = FONT_HEAVY,
			TextSize = 15,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		label(row, {
			Size = UDim2.new(0.64, -26, 1, 0),
			Position = UDim2.fromOffset(26, 0),
			Text = tostring(e.name or "?"),
			Font = if isMe then FONT else FONT_BODY,
			TextSize = 14,
			TextXAlignment = Enum.TextXAlignment.Left,
		})
		local value = label(row, {
			Size = UDim2.new(0.36, -4, 1, -4),
			Position = UDim2.new(0.64, 0, 0, 2),
			Text = LeaderboardRules.display(view.boardId, tonumber(e.score) or 0),
			TextColor3 = LeaderboardRules.rarityColor(view.boardId, tonumber(e.score) or 0) or TEXT,
			TextScaled = true, -- long rarity names shrink instead of being cut
			TextTruncate = Enum.TextTruncate.None,
			TextXAlignment = Enum.TextXAlignment.Right,
		})
		local cap = Instance.new("UITextSizeConstraint")
		cap.MaxTextSize = 14
		cap.MinTextSize = 8
		cap.Parent = value
	end
	if #entries > 0 and #entries < LeaderboardRules.TOP then
		label(view.rows, {
			Name = "Invite",
			LayoutOrder = LeaderboardRules.TOP + 1,
			Size = UDim2.new(1, 0, 0, ROW_H + 6),
			Text = "Launch and get on the board!",
			TextColor3 = MUTED,
			Font = FONT_BODY,
			TextSize = 13,
		})
	end
	renderMine(view)
end

local function build(screen: BasePart)
	if views[screen] then
		return
	end
	local boardId = screen:GetAttribute("Board")
	local board = if typeof(boardId) == "string" then LeaderboardRules.board(boardId) else nil
	if not board then
		warn("[LeaderboardBoards] unknown Board attribute on " .. screen:GetFullName())
		return
	end
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Leaderboard_" .. board.id
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = PPS
	gui.LightInfluence = 0
	gui.Brightness = 1.4
	gui.ResetOnSpawn = false
	gui.MaxDistance = 140
	gui.Adornee = screen

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 8)
	pad.PaddingRight = UDim.new(0, 8)
	pad.PaddingTop = UDim.new(0, 7)
	pad.PaddingBottom = UDim.new(0, 5)
	pad.Parent = gui

	label(gui, {
		Name = "Title",
		Size = UDim2.new(1, 0, 0, 26),
		Text = board.icon .. " " .. board.title,
		TextColor3 = board.accent,
		Font = FONT_HEAVY,
		TextSize = 19,
	})
	label(gui, {
		Name = "Subtitle",
		Size = UDim2.new(1, 0, 0, 13),
		Position = UDim2.fromOffset(0, 26),
		Text = string.upper(board.subtitle) .. " · TOP 10",
		TextColor3 = MUTED,
		Font = FONT_BODY,
		TextSize = 11,
	})
	local line = Instance.new("Frame")
	line.Size = UDim2.new(1, 0, 0, 2)
	line.Position = UDim2.fromOffset(0, HEADER_H - 6)
	line.BackgroundColor3 = board.accent
	line.BackgroundTransparency = 0.3
	line.BorderSizePixel = 0
	line.Parent = gui

	local rows = Instance.new("Frame")
	rows.Name = "Rows"
	rows.BackgroundTransparency = 1
	rows.Position = UDim2.fromOffset(0, HEADER_H)
	rows.Size = UDim2.new(1, 0, 1, -HEADER_H - FOOTER_H)
	rows.Parent = gui
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0, 2)
	list.Parent = rows

	local mine = label(gui, {
		Name = "Mine",
		Size = UDim2.new(1, 0, 0, FOOTER_H),
		Position = UDim2.new(0, 0, 1, -FOOTER_H),
		TextColor3 = board.accent,
		TextSize = 15,
	})

	gui.Parent = player:WaitForChild("PlayerGui")
	local view: View = { gui = gui, rows = rows, mine = mine, boardId = board.id }
	views[screen] = view
	render(view)
end

local function drop(screen: Instance)
	local view = views[screen :: BasePart]
	if view then
		view.gui:Destroy()
		views[screen :: BasePart] = nil
	end
end

local function renderBoard(boardId: string)
	for _, view in views do
		if view.boardId == boardId then
			render(view)
		end
	end
end

local function watchHolder(holder: Instance)
	holder:GetAttributeChangedSignal("Entries"):Connect(function()
		renderBoard(holder.Name)
	end)
	renderBoard(holder.Name)
end

function LeaderboardBoardsController.init() end

function LeaderboardBoardsController.start()
	for _, inst in CollectionService:GetTagged(TAG) do
		if inst:IsA("BasePart") then
			build(inst)
		end
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(function(inst: Instance)
		if inst:IsA("BasePart") then
			build(inst)
		end
	end)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(drop)

	task.spawn(function()
		local folder = ReplicatedStorage:WaitForChild("Leaderboards")
		for _, holder in folder:GetChildren() do
			watchHolder(holder)
		end
		folder.ChildAdded:Connect(watchHolder)
	end)

	DataController.Changed:Connect(function(key: string)
		if key == "stats" or key == "collection" or key == "coins" then
			for _, view in views do
				renderMine(view)
			end
		end
	end)
	DataController.Loaded:Connect(function()
		for _, view in views do
			renderMine(view)
		end
	end)
end

return LeaderboardBoardsController
