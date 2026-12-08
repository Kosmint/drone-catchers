--!strict
-- Net: the single place all remotes are declared.
-- * Server creates every remote at startup (Net.init()). Clients never create remotes.
-- * Every client->server handler is wrapped with a per-player token-bucket rate limit
--   and pcall, so a bad payload can never kill the handler or flood the server.
-- * Handlers must still validate their own arguments with Util.Guard.
--
-- Adding a remote = one line in DEFINITIONS.
--   kind: "event" (RemoteEvent) | "function" (RemoteFunction, client->server only)
--   rate/burst: client->server budget (requests per second / max burst)
--   An event without `rate` is server -> client only: the server drops anything a client fires on it.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

type Def = { kind: "event" | "function", rate: number?, burst: number? }

local DEFINITIONS: { [string]: Def } = {
	-- data replication (server -> client)
	DataSnapshot = { kind = "event" },
	DataChanged = { kind = "event" },
	Notify = { kind = "event" },
	RunEnded = { kind = "event" }, -- server force-ended a run (timeout) -> results
	-- client -> server
	RequestSnapshot = { kind = "event", rate = 0.5, burst = 2 },
	DebugCommand = { kind = "function", rate = 5, burst = 10 },
	RequestLaunch = { kind = "function", rate = 1, burst = 3 },
	ReportCatch = { kind = "function", rate = 8, burst = 12 },
	EndRun = { kind = "function", rate = 1, burst = 3 },
	HazardHit = { kind = "function", rate = 4, burst = 6 }, -- Stage 3 contract #58; rift hazard ids too (#563)
	PredatorHit = { kind = "function", rate = 2, burst = 3 }, -- Stage 3 sky predators #64
	StartReturn = { kind = "function", rate = 1, burst = 3 }, -- Stage 3 re-entry descent #67
	AscentDebrisHit = { kind = "function", rate = 4, burst = 6 }, -- Stage 4 ascent debris #155
	ReportLaunchTiming = { kind = "function", rate = 1, burst = 2 }, -- Stage 4 launch mini-game #150
	UpdateSetting = { kind = "function", rate = 4, burst = 8 }, -- Stage 3 settings panel #139
	SellCreatures = { kind = "function", rate = 2, burst = 4 }, -- Stage 5 Market (EconomyService)
	BuyUpgrade = { kind = "function", rate = 4, burst = 8 }, -- Stage 5 Hangar/Workshop/Storage (UpgradeService)
	-- Stage 9 Propulsion Tech (#337, TechService): BuyTech(techId: string) -> { ok, reason?, tech?, chapter?, cost? }
	BuyTech = { kind = "function", rate = 1, burst = 2 },
	-- Stage 7 base expansions (#270, ExpansionService): BuyExpansion(id: string) -> { ok, reason?, id? }
	BuyExpansion = { kind = "function", rate = 2, burst = 4 },
	OfflineEarnings = { kind = "event" }, -- Stage 5: server -> client "Welcome back" (coins, seconds, capSeconds)
	PlaceInHabitat = { kind = "function", rate = 4, burst = 8 }, -- Stage 6 aquarium boost slots (CreatureService)
	RemoveFromHabitat = { kind = "function", rate = 4, burst = 8 }, -- Stage 6 aquarium boost slots (CreatureService)
	EquipCompanion = { kind = "function", rate = 2, burst = 4 }, -- Stage 6 companions #229 (CreatureService)
	UnequipCompanion = { kind = "function", rate = 2, burst = 4 }, -- Stage 6 companions #229 (CreatureService)
	UsePotion = { kind = "function", rate = 2, burst = 4 }, -- Stage 7 potions (PotionService): UsePotion(id: string)
	-- Stage 7 Research Station (#266, ResearchService): StartResearch(id: string), ClaimResearch(id: string)
	StartResearch = { kind = "function", rate = 2, burst = 4 },
	ClaimResearch = { kind = "function", rate = 2, burst = 4 },
	-- Stage 7 Potion Brewery (#265, BreweryService): StartBrew(potionId: string), ClaimBrew()
	StartBrew = { kind = "function", rate = 2, burst = 4 },
	ClaimBrew = { kind = "function", rate = 2, burst = 4 },
	-- Stage 5 social (#216, SocialService): plot visits + preset reactions, no free text anywhere.
	-- VisitPlot(targetUserId: int), ReturnHome(), SendReaction(targetUserId: int, reactionId: Config/Social id)
	VisitPlot = { kind = "function", rate = 1, burst = 3 },
	ReturnHome = { kind = "function", rate = 1, burst = 3 },
	SendReaction = { kind = "function", rate = 2, burst = 4 },
	ReactionReceived = { kind = "event" }, -- server -> client (fromName: string, reactionId: string)
	-- Stage 7 Evolution Lab (#257, EvolutionService)
	StartEvolution = { kind = "function", rate = 1, burst = 3 },
	ClaimEvolution = { kind = "function", rate = 1, burst = 3 },
	-- Stage 7 Fusion (#263, FusionService)
	StartFusion = { kind = "function", rate = 1, burst = 3 },
	ClaimFusion = { kind = "function", rate = 1, burst = 3 },
	-- Stage 7.5 gifts & trades (#306, TradeService). No free text anywhere; every reply { ok, reason? }.
	-- TradeRequest(targetUserId), TradeRespond(requestId, accept), TradeSetOffer(tradeId, {uid}),
	-- TradeConfirm(tradeId), TradeCancel(tradeId), GiftOffer(targetUserId, uid), GiftRespond(giftId, accept)
	TradeRequest = { kind = "function", rate = 1, burst = 3 },
	TradeRespond = { kind = "function", rate = 2, burst = 4 },
	TradeSetOffer = { kind = "function", rate = 4, burst = 8 },
	TradeConfirm = { kind = "function", rate = 2, burst = 4 },
	TradeCancel = { kind = "function", rate = 2, burst = 4 },
	GiftOffer = { kind = "function", rate = 1, burst = 3 },
	GiftRespond = { kind = "function", rate = 2, burst = 4 },
	TradeState = { kind = "event" }, -- server -> client: the player's whole trade/gift view (TradeService)
	-- Stage 10 progress (contract #463); every reply is { ok, reason?, ... }. Progress never comes
	-- from a remote: these only claim what the server already counted (ProgressEvents).
	ClaimAchievement = { kind = "function", rate = 2, burst = 4 }, -- (trackId: string), AchievementService
	EquipTitle = { kind = "function", rate = 1, burst = 3 }, -- (titleId: string, owned), AchievementService
	ClaimQuest = { kind = "function", rate = 1, burst = 3 }, -- (npcId: string, near the NPC), QuestService
	ClaimMission = { kind = "function", rate = 2, burst = 4 }, -- (kind: "daily"|"weekly", index: 1..3), RetentionService
	ClaimDailyReward = { kind = "function", rate = 1, burst = 2 }, -- (), once per UTC day, RetentionService
	TutorialReport = { kind = "function", rate = 1, burst = 2 }, -- (stepId: client-only step), TutorialService
	SkipTutorial = { kind = "function", rate = 1, burst = 2 }, -- (), TutorialService
	-- Stage 11 Rift Ladder (contract, plan/01_ARCHITECTURE.md §4b), server -> client only, RiftService:
	--   RiftOpened(runId, { id, index, name, seed, duration, maxHits, goal }) when the ascent ends and
	--     the launch rolled a rift (the client plays the entrance, then flies the rift zone); goal =
	--     true on the player's first Rifts.GOAL_CARDS rifts: show the goal card (#580)
	--   RiftClosed(runId, reason: "time" | "ended" | "ejected") the drone is back in the normal sky;
	--     "ejected" = Config/Rifts maxHits rift hazard hits (#563, reported through HazardHit with
	--     a RiftHazards id; the drone keeps its catch)
	RiftOpened = { kind = "event" },
	RiftClosed = { kind = "event" },
	-- Stage 11 announcements (#509), server -> client only, AnnounceService:
	--   RiftAnnounce({ name: string, riftId: string, index: number, global: boolean }) someone opened
	--     an R3+ rift in this server, or an R6+ rift in any server (global = true)
	RiftAnnounce = { kind = "event" },
	-- Stage 12 (contract, plan/01_ARCHITECTURE.md §4d); every reply is { ok, reason?, ... }.
	-- Purchases need no remote: the client prompts MarketplaceService itself and only the server
	-- grants (ProcessReceipt, gamepass ownership). Nothing here is ever a purchase.
	EquipSkin = { kind = "function", rate = 2, burst = 4 }, -- (kind: "rocket"|"drone", skinId), SkinService
	BuySkin = { kind = "function", rate = 1, burst = 3 }, -- (skinId: a Config/Skins coin skin), SkinService
	RedeemCode = { kind = "function", rate = 0.5, burst = 3 }, -- (code: 1..20 chars A-Z 0-9), RetentionService
	CheckGroupReward = { kind = "function", rate = 0.2, burst = 2 }, -- (), group re-check, RetentionService
	-- server -> client only, MonetizationService: someone bought Server Luck in this server
	--   ServerLuckStarted({ name: string, mult: number, seconds: number, endsAt: number })
	ServerLuckStarted = { kind = "event" },
	-- server -> client only, MonetizationService: a purchase was granted AND recorded (not fired for a
	-- retried receipt). equipped is only set for a pet: true when it joined a free buddy slot.
	-- coins is only set when coins were granted (coin pack, recharge fallback): the amount really added.
	--   PurchaseGranted({ key: string, equipped: boolean?, coins: number?, late: boolean? })
	--   key is a product key or "skin:<id>" (skin unlocked outside the shop); late = a catch card
	--   is up, so the client holds the toast until the cards are closed
	PurchaseGranted = { kind = "event" },
	-- server -> client only, ExpeditionService.applyRecharge: a paid Instant Recharge refilled the bar
	--   BatteryRecharged({ runId: number, battery: number }) -- battery = the full bar (seconds)
	BatteryRecharged = { kind = "event" },
}

local FOLDER_NAME = "Remotes"
local IS_SERVER = RunService:IsServer()

local Net = {}

local remotes: { [string]: Instance } = {}

----------------------------------------------------------------------------
-- rate limiting (server only)
----------------------------------------------------------------------------
local buckets: { [Player]: { [string]: { tokens: number, last: number } } } = {}
local violations: { [Player]: number } = {}

local function allow(player: Player, name: string, def: Def): boolean
	local rate = def.rate or 10
	local burst = def.burst or 20
	local now = os.clock()
	local pb = buckets[player]
	if not pb then
		-- a request that arrives after PlayerRemoving would leak a bucket nobody clears
		if player.Parent == nil then
			return false
		end
		pb = {}
		buckets[player] = pb
	end
	local b = pb[name]
	if not b then
		b = { tokens = burst, last = now }
		pb[name] = b
	end
	b.tokens = math.min(burst, b.tokens + (now - b.last) * rate)
	b.last = now
	if b.tokens < 1 then
		violations[player] = (violations[player] or 0) + 1
		if violations[player] % 100 == 1 then
			warn(string.format("[Net] rate limit: %s on %s (%d total)", player.Name, name, violations[player]))
		end
		return false
	end
	b.tokens -= 1
	return true
end

----------------------------------------------------------------------------
-- setup
----------------------------------------------------------------------------
function Net.init()
	if IS_SERVER then
		local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		if folder then
			folder:Destroy()
		end
		folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		for name, def in DEFINITIONS do
			local r = Instance.new(if def.kind == "function" then "RemoteFunction" else "RemoteEvent")
			r.Name = name
			r.Parent = folder
			remotes[name] = r
			-- server -> client events (no rate): drop client fires so they don't queue up in
			-- the engine without a listener (#278)
			if def.kind == "event" and def.rate == nil then
				(r :: RemoteEvent).OnServerEvent:Connect(function() end)
			end
		end
		folder.Parent = ReplicatedStorage
		Players.PlayerRemoving:Connect(function(p)
			buckets[p] = nil
			violations[p] = nil
		end)
	else
		local folder = ReplicatedStorage:WaitForChild(FOLDER_NAME)
		for name in DEFINITIONS do
			remotes[name] = folder:WaitForChild(name)
		end
	end
end

local function get(name: string): any
	local r = remotes[name]
	assert(r, "[Net] unknown or uninitialised remote: " .. name)
	return r
end

----------------------------------------------------------------------------
-- server API
----------------------------------------------------------------------------
-- handler(player, ...) ; for "function" remotes the handler's return value is sent back
function Net.on(name: string, handler: (...any) -> ...any)
	local def = DEFINITIONS[name]
	assert(def, "[Net] unknown remote: " .. name)
	local r = get(name)
	if IS_SERVER then
		if def.kind == "function" then
			r.OnServerInvoke = function(player: Player, ...)
				if not allow(player, name, def) then
					return nil
				end
				local results = table.pack(pcall(handler, player, ...))
				if not results[1] then
					warn("[Net] handler error in " .. name .. ": " .. tostring(results[2]))
					return nil
				end
				return table.unpack(results, 2, results.n)
			end
		else
			r.OnServerEvent:Connect(function(player: Player, ...)
				if not allow(player, name, def) then
					return
				end
				local ok, err = pcall(handler, player, ...)
				if not ok then
					warn("[Net] handler error in " .. name .. ": " .. tostring(err))
				end
			end)
		end
	else
		assert(def.kind == "event", "[Net] client can only listen to events")
		r.OnClientEvent:Connect(handler)
	end
end

-- Server calls Net.fire(player, name, ...); client calls Net.fire(name, ...).
function Net.fire(target: any, name: any, ...: any)
	if IS_SERVER then
		-- Net.fire(player, name, ...)
		get(name):FireClient(target, ...)
	else
		-- Net.fire(name, ...)  (target is the name)
		get(target):FireServer(name, ...)
	end
end

function Net.fireAll(name: string, ...: any)
	assert(IS_SERVER, "fireAll is server-only")
	get(name):FireAllClients(...)
end

-- client -> server request/response
function Net.invoke(name: string, ...: any): ...any
	assert(not IS_SERVER, "invoke is client-only (never InvokeClient from the server)")
	return get(name):InvokeServer(...)
end

return Net
