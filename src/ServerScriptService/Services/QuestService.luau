--!strict
-- QuestService (Stage 10 #467): the Quest NPCs' daily quests and chains (plan §12c). Rules live in
-- Shared/QuestRules, quests and rewards only in Config/Quests, rewards are paid only through
-- Rewards.grant. Progress comes from ProgressEvents (server-validated actions); no remote adds it.
--
-- NPC active: no `home` = always; with a home = that expansion is owned (ExpansionRules.owned).
-- Offers: data.quests.offers[npcId] = { questId, progress, claimed }, rolled once per UTC day for
-- every active NPC (QuestRules.rollOffers, seed MissionRules.seedFor(userId, day), pools sorted by
-- quest id). An NPC whose chain is unfinished offers its next step. A newly bought expansion adds
-- its NPC's offer at once (the "expansion" event). An offer that already exists today is never
-- re-rolled, so progress and claims survive.
--
-- Remote (Net.luau; the reply is { ok, reason?, chainDone? }):
--   ClaimQuest(npcId: string)
--     Reasons: "bad" (not a string / too long), "no_data", "inactive" (unknown NPC, home not owned,
--     or no offer), "busy" (a flight is running), "far" (no plot, no character, or farther than
--     MAX_DISTANCE studs from the QuestNpc_<npcId> anchor inside the player's OWN plot),
--     "claimed", "not_done", "failed" (a reward was refused; nothing changed).
--     Order: checks -> mark claimed (and move the chain) -> Rewards.grant, no yield in between, so a
--     double fire grants once. Both rewards are validated first; a refusal undoes the marks.
--
-- The anchor: a Part tagged `QuestNpc` with attribute NpcId, one copy in every plot.
-- QA (Studio / owner, via DebugCommand): `quests done|nextday|reset`.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Quests = require(Shared.Config.Quests)
local ExpansionRules = require(Shared.ExpansionRules)
local MissionRules = require(Shared.MissionRules)
local QuestRules = require(Shared.QuestRules)
local BaseService = require(script.Parent.BaseService)
local DataService = require(script.Parent.DataService)
local DebugService = require(script.Parent.DebugService)
local ExpeditionService = require(script.Parent.ExpeditionService)
local ProgressEvents = require(script.Parent.ProgressEvents)
local Rewards = require(script.Parent.Rewards)

local QuestService = {}

local chains: any = Quests.chains -- QuestRules.Chain has no `reward` field

local DAY = 86400
local MAX_DISTANCE = 20 -- studs, character to the NPC anchor
local ANCHOR_TAG = "QuestNpc"
local CHECK_EVERY = 30

-- pool per NPC, sorted by quest id (pairs order can differ between servers)
local poolByNpc: { [string]: { string } } = {}
for questId, quest in Quests.quests do
	local pool = poolByNpc[quest.npc]
	if not pool then
		pool = {}
		poolByNpc[quest.npc] = pool
	end
	table.insert(pool, questId)
end
for _, pool in poolByNpc do
	table.sort(pool)
end

local lastDay: { [Player]: number } = {}

local function today(): number
	return math.floor(os.time() / DAY)
end

local function npcActive(data: any, npcId: string): boolean
	local npc = Quests.npcs[npcId]
	if not npc then
		return false
	end
	return npc.home == nil or ExpansionRules.owned(data, npc.home)
end

-- Rolls today's offers: a new day replaces them all, otherwise only missing active NPCs get one.
local function refresh(player: Player, data: any, day: number)
	local q = data.quests
	if type(q) ~= "table" or type(q.offers) ~= "table" or type(q.chains) ~= "table" then
		return
	end
	local changed = false
	-- roll only when the stored day is older: a slow-clock server must not re-roll (and re-pay) a
	-- day a fast-clock server already moved past
	local stored = q.day
	if type(stored) ~= "number" or stored < day then
		q.day = day
		q.offers = {}
		changed = true
	end
	local active: { string } = {}
	for _, npcId in Quests.npcOrder do
		if npcActive(data, npcId) then
			table.insert(active, npcId)
		end
	end
	local rolled = QuestRules.rollOffers(active, poolByNpc, chains, q.chains, MissionRules.seedFor(player.UserId, day))
	for _, npcId in active do
		local questId = rolled[npcId]
		if questId and q.offers[npcId] == nil then
			q.offers[npcId] = { questId = questId, progress = 0, claimed = false }
			changed = true
		end
	end
	if changed then
		DataService.changed(player, "quests")
	end
	lastDay[player] = day
end

local function refreshIfDue(player: Player, data: any)
	if lastDay[player] ~= today() then
		refresh(player, data, today())
	end
end

-- A `modifier` filter compares info.modifier (the first one only); a quest that means "any modifier
-- on the creature" also matches when info.modifiers lists it.
local function matchInfo(quest: any, info: { [string]: any }): { [string]: any }
	local want = if quest.filter then quest.filter.modifier else nil
	local list = info.modifiers
	if want ~= nil and info.modifier ~= want and type(list) == "table" and table.find(list, want) then
		local copy = table.clone(info)
		copy.modifier = want
		return copy
	end
	return info
end

local function onProgress(player: Player, stat: string, amount: number, info: { [string]: any })
	if player.Parent == nil then
		return -- leaving: late events must not write lastDay after the cleanup
	end
	local data: any = DataService.get(player)
	if not data or type(data.quests) ~= "table" then
		return
	end
	refreshIfDue(player, data)
	if stat == "expansion" then
		refresh(player, data, today()) -- the new land's NPC gets its offer now
	end
	local touched = false
	for _, offer in data.quests.offers do
		local quest = Quests.quests[offer.questId]
		if quest and not offer.claimed and QuestRules.matches(quest, stat, matchInfo(quest, info)) then
			local before = offer.progress
			QuestRules.advance(offer, quest.goal, amount)
			touched = touched or offer.progress ~= before
		end
	end
	if touched then
		DataService.changed(player, "quests")
	end
end

local function onLoaded(player: Player, _data: any)
	local data: any = DataService.get(player)
	if data then
		lastDay[player] = nil
		refresh(player, data, today())
	end
end

-- The player's character is near the NPC anchor that sits inside the player's own plot.
local function nearOwnNpc(player: Player, npcId: string): boolean
	local plot = BaseService.plotModelOf(player)
	local character = player.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not (plot and root and root:IsA("BasePart") and humanoid and humanoid.Health > 0) then
		return false
	end
	for _, anchor in CollectionService:GetTagged(ANCHOR_TAG) do
		if
			anchor:IsA("BasePart")
			and anchor:GetAttribute("NpcId") == npcId
			and anchor:IsDescendantOf(plot)
			and (anchor.Position - root.Position).Magnitude <= MAX_DISTANCE
		then
			return true
		end
	end
	return false
end

type Reply = { ok: boolean, reason: string?, chainDone: boolean? }

function QuestService.claim(player: Player, npcId: unknown): Reply
	if not Guard.string(npcId, 32) then
		return { ok = false, reason = "bad" }
	end
	local id = npcId :: string
	local data: any = DataService.get(player)
	if not data or type(data.quests) ~= "table" then
		return { ok = false, reason = "no_data" }
	end
	if not npcActive(data, id) then
		return { ok = false, reason = "inactive" }
	end
	if ExpeditionService.hasRun(player) then
		return { ok = false, reason = "busy" }
	end
	if not nearOwnNpc(player, id) then
		return { ok = false, reason = "far" }
	end
	refreshIfDue(player, data)
	local offer = data.quests.offers[id]
	local quest = if offer then Quests.quests[offer.questId] else nil
	if not offer or not quest then
		return { ok = false, reason = "inactive" }
	end
	if offer.claimed then
		return { ok = false, reason = "claimed" }
	end
	if offer.progress < quest.goal then
		return { ok = false, reason = "not_done" }
	end
	-- the chain moves only when this quest is the chain's next step
	local chainId: string? = nil
	for cid, chain in Quests.chains do
		if chain.npc == id and chain.steps[(data.quests.chains[cid] or 0) + 1] == offer.questId then
			chainId = cid
		end
	end
	local chain = if chainId then Quests.chains[chainId] else nil
	local before = if chainId then data.quests.chains[chainId] or 0 else 0
	local newStep, finished = 0, false
	if chainId then
		newStep, finished = QuestRules.chainAfterClaim(chains, chainId, before)
	end
	local chainReward = if finished and chain then chain.reward else nil
	if not Rewards.valid(quest.reward) or (chainReward ~= nil and not Rewards.valid(chainReward)) then
		return { ok = false, reason = "failed" }
	end
	-- Rewards.grant refuses potions without data.potions.owned: check before marking anything
	if
		(quest.reward.potions ~= nil or (chainReward ~= nil and chainReward.potions ~= nil))
		and (type(data.potions) ~= "table" or type(data.potions.owned) ~= "table")
	then
		return { ok = false, reason = "failed" }
	end
	-- mark first (no yield until the grants are done), so a second fire finds it claimed
	offer.claimed = true
	if chainId then
		data.quests.chains[chainId] = newStep
	end
	if not Rewards.grant(player, quest.reward, `quest:{offer.questId}`) then
		offer.claimed = false
		if chainId then
			data.quests.chains[chainId] = before
		end
		return { ok = false, reason = "failed" }
	end
	if chainReward then
		Rewards.grant(player, chainReward, `questChain:{chainId}`)
	end
	DataService.changed(player, "quests")
	return { ok = true, chainDone = finished }
end

-- QA: done = finish every unclaimed offer; nextday = pretend a day passed; reset = clear all
local function debugQuests(player: Player, arg: any): string
	local data: any = DataService.get(player)
	if not data or type(data.quests) ~= "table" then
		return "no data"
	end
	if arg == "done" then
		for _, offer in data.quests.offers do
			local quest = Quests.quests[offer.questId]
			if quest then
				offer.progress = quest.goal
			end
		end
	elseif arg == "nextday" then
		data.quests.day = math.max(0, data.quests.day - 1)
	elseif arg == "reset" then
		data.quests.day, data.quests.offers, data.quests.chains = 0, {}, {}
	else
		return "usage: quests <done|nextday|reset>"
	end
	lastDay[player] = nil
	refresh(player, data, today())
	DataService.changed(player, "quests")
	local n = 0
	for _ in data.quests.offers do
		n += 1
	end
	return `day {data.quests.day}, offers {n}`
end

function QuestService.init()
	Net.on("ClaimQuest", QuestService.claim)
	ProgressEvents.connect(onProgress)
	DataService.Loaded:Connect(onLoaded)
	DebugService.commands.quests = debugQuests
	Players.PlayerRemoving:Connect(function(player: Player)
		lastDay[player] = nil
		-- the run is finalized during PlayerRemoving; clear again for anything written after
		task.delay(30, function()
			lastDay[player] = nil
		end)
	end)
end

-- UTC midnight for players who stay online
function QuestService.start()
	while true do
		task.wait(CHECK_EVERY)
		for _, player in Players:GetPlayers() do
			local data: any = DataService.get(player)
			if data then
				local ok, err = pcall(function()
					refreshIfDue(player, data)
				end)
				if not ok then
					warn(`[QuestService] refresh failed for {player.Name}: {err}`)
				end
			end
		end
	end
end

return QuestService
