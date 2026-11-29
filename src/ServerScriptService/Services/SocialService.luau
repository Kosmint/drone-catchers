--!strict
-- SocialService (Stage 5 social, plan/00_GAME_DESIGN.md §5c, #216): plot visits + preset reactions.
-- Kids' game: reactions are the Config/Social presets only; there is no free text anywhere.
--
-- Remotes (validated here, rate-limited by Net):
--   VisitPlot(targetUserId)              -> { ok = true, index } | { ok = false, reason, wait? }
--       target = another player on this server with a plot; caller has a character, a plot of
--       their own, is not in a run, and waits Social.visitCooldownSeconds between moves
--   ReturnHome()                         -> { ok = true } | { ok = false, reason, wait? }
--   SendReaction(targetUserId, id)       -> { ok = true, total } | { ok = false, reason, wait? }
--       known id, target on this server and not you, Shared/ReactionLimiter limits; a refusal
--       changes nothing. Success: +1 to the target's saved social.reactions[id], plot attribute
--       React<Id> updated, ReactionReceived(fromDisplayName, id) fired to the target.
-- State:
--   player attribute "VisitingPlot" = plot index while visiting someone (nil at home). Cleared
--   (and sent home) when the host leaves or you launch; cleared on respawn or walking home.
--   plot attributes ReactHeart / ReactStar / ReactClap = the owner's saved totals (plot sign).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local PlotRules = require(Shared.PlotRules)
local ReactionLimiter = require(Shared.ReactionLimiter)
local Social = require(Shared.Config.Social)

local Services = script.Parent
local BaseService = require(Services.BaseService)
local DataService = require(Services.DataService)
local ExpeditionService = require(Services.ExpeditionService)

local SocialService = {}

type Reply = { [string]: any }

local MAX_USER_ID = 2 ^ 53
local WATCH_SECONDS = 0.5

local limiter = ReactionLimiter.new(Social.reactionCooldownSeconds, Social.sameTargetTypeSeconds)
local visiting: { [Player]: Player } = {} -- visitor -> host
local lastMove: { [Player]: number } = {}

local function refuse(player: Player, what: string, reason: string, remaining: number?): Reply
	print(("[SocialService] %s refused for %s: %s"):format(what, player.Name, reason))
	return { ok = false, reason = reason, wait = if remaining then math.ceil(remaining) else nil }
end

-- another player on this server, from a client-sent UserId
local function playerFrom(userId: unknown): Player?
	if not Guard.int(userId, 1, MAX_USER_ID) then
		return nil
	end
	local p = Players:GetPlayerByUserId(userId :: number)
	return if p and p.Parent == Players then p else nil
end

local function moveCooldown(player: Player): number?
	local since = os.clock() - (lastMove[player] or -math.huge)
	if since < Social.visitCooldownSeconds then
		return Social.visitCooldownSeconds - since
	end
	return nil
end

local function stopVisiting(player: Player)
	visiting[player] = nil
	if player:GetAttribute("VisitingPlot") ~= nil then
		player:SetAttribute("VisitingPlot", nil)
	end
end

local function sendHome(player: Player)
	stopVisiting(player)
	if player.Parent and BaseService.plotOf(player) then
		BaseService.moveToPlot(player, player)
	end
end

----------------------------------------------------------------------------
-- plot sign attributes
----------------------------------------------------------------------------
local function syncPlotAttributes(owner: Player)
	local plot = BaseService.plotModelOf(owner)
	local data = DataService.get(owner)
	if not (plot and data) then
		return
	end
	local totals = data.social.reactions
	for _, r in Social.reactions do
		local n = totals[r.id] or 0
		if plot:GetAttribute(r.attribute) ~= n then
			plot:SetAttribute(r.attribute, n)
		end
	end
end

----------------------------------------------------------------------------
-- handlers
----------------------------------------------------------------------------
local function onVisitPlot(player: Player, targetUserId: unknown): Reply
	local host = playerFrom(targetUserId)
	if not host then
		return refuse(player, "VisitPlot", "offline")
	end
	if host == player then
		return refuse(player, "VisitPlot", "self")
	end
	local index = BaseService.plotOf(host)
	if not index then
		return refuse(player, "VisitPlot", "no_plot")
	end
	if not BaseService.plotOf(player) then
		return refuse(player, "VisitPlot", "no_home")
	end
	if ExpeditionService.hasRun(player) then
		return refuse(player, "VisitPlot", "in_run")
	end
	local remaining = moveCooldown(player)
	if remaining then
		return refuse(player, "VisitPlot", "cooldown", remaining)
	end
	if not BaseService.moveToPlot(player, host) then
		return refuse(player, "VisitPlot", "no_character")
	end
	lastMove[player] = os.clock()
	visiting[player] = host
	player:SetAttribute("VisitingPlot", index)
	return { ok = true, index = index }
end

local function onReturnHome(player: Player): Reply
	if not BaseService.plotOf(player) then
		return refuse(player, "ReturnHome", "no_home")
	end
	if ExpeditionService.hasRun(player) then
		return refuse(player, "ReturnHome", "in_run")
	end
	local remaining = moveCooldown(player)
	if remaining then
		return refuse(player, "ReturnHome", "cooldown", remaining)
	end
	if not BaseService.moveToPlot(player, player) then
		return refuse(player, "ReturnHome", "no_character")
	end
	lastMove[player] = os.clock()
	stopVisiting(player)
	return { ok = true }
end

local function onSendReaction(player: Player, targetUserId: unknown, reactionId: unknown): Reply
	if not Guard.oneOf(reactionId, Social.reactionById) then
		return refuse(player, "SendReaction", "bad")
	end
	local id = reactionId :: string
	local target = playerFrom(targetUserId)
	if not target then
		return refuse(player, "SendReaction", "offline")
	end
	if target == player then
		return refuse(player, "SendReaction", "self")
	end
	local data = DataService.get(target)
	if not data or not DataService.get(player) then
		return refuse(player, "SendReaction", "loading")
	end
	local now = os.clock()
	local ok, reason, remaining = limiter:check(player.UserId, target.UserId, id, now)
	if not ok then
		return refuse(player, "SendReaction", reason or "slow", remaining)
	end
	limiter:commit(player.UserId, target.UserId, id, now)

	local totals = data.social.reactions
	local total = math.max(0, math.floor(tonumber(totals[id]) or 0)) + 1
	totals[id] = total
	DataService.changed(target, "social")
	syncPlotAttributes(target)
	Net.fire(target, "ReactionReceived", player.DisplayName, id)
	return { ok = true, total = total }
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
local function watch()
	for visitor, host in visiting do
		if visitor.Parent == nil then
			visiting[visitor] = nil
			lastMove[visitor] = nil
		elseif host.Parent == nil or BaseService.plotOf(host) == nil or ExpeditionService.hasRun(visitor) then
			-- host gone (PlayerRemoving normally handles it; safety net) or launched while visiting
			sendHome(visitor)
		else
			-- walked (or fell) back home on their own
			local character = visitor.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			local home = BaseService.plotOf(visitor)
			if root and root:IsA("BasePart") and home and PlotRules.indexAt(root.Position) == home then
				stopVisiting(visitor)
			end
		end
	end
	limiter:prune(os.clock())
	for _, p in Players:GetPlayers() do
		syncPlotAttributes(p) -- cheap: only writes attributes that differ (plots made after load)
	end
end

function SocialService.init()
	Net.on("VisitPlot", onVisitPlot)
	Net.on("ReturnHome", onReturnHome)
	Net.on("SendReaction", onSendReaction)

	DataService.Loaded:Connect(function(player: Player)
		syncPlotAttributes(player)
	end)
	Players.PlayerAdded:Connect(function(player: Player)
		-- respawning puts you on your own PlotSpawn (RespawnLocation): no longer visiting
		player.CharacterAdded:Connect(function()
			stopVisiting(player)
		end)
	end)
	for _, player in Players:GetPlayers() do
		player.CharacterAdded:Connect(function()
			stopVisiting(player)
		end)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		-- the host left: send their visitors home (their plot is being destroyed)
		for visitor, host in visiting do
			if host == player and visitor ~= player then
				sendHome(visitor)
			end
		end
		visiting[player] = nil
		lastMove[player] = nil
		-- keyed by UserId and only pruned (not forgotten), so leaving and rejoining never resets
		-- the 10 min same-target window; prune keeps memory bounded to live windows
		limiter:prune(os.clock())
	end)
end

function SocialService.start()
	while true do
		task.wait(WATCH_SECONDS)
		local ok, err = pcall(watch :: any)
		if not ok then
			warn("[SocialService] watch failed: " .. tostring(err))
		end
	end
end

return SocialService
