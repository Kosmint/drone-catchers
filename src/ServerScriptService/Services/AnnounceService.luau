--!strict
-- AnnounceService (Stage 11 #509): rift announcements, plan/00_GAME_DESIGN.md §9
-- ("R3+ server banner; R6+ global banner"). RiftService calls announce() when a rolled (not
-- QA-forced) rift opens; RiftRules.announceLevel(index) picks the kind.
--
--   announce("server", p)  fires RiftAnnounce to every player in this server.
--   announce("global", p)  fires every player here at once, then publishes on the MessagingService
--                          topic TOPIC so every other server shows it too. At most one publish per
--                          PUBLISH_GAP s per server: the rest still show here, but are not published.
--   p = { name: string, riftId: string, index: number }; the client gets
--       RiftAnnounce({ name, riftId, index, global }).
--
-- Cross-server path (can't be tested in Studio: Studio is one server):
--   * publish: { v = 1, jobId = game.JobId, riftId, index, name, t = os.time() } in a pcall, retried
--     PUBLISH_TRIES times with backoff (1 s, 2 s) on its own thread; never blocks RiftService.
--   * subscribe (start()): SubscribeAsync in a pcall, retried with backoff (2, 4, 8 ... 60 s) until it
--     works. Every received message goes through validate(): a table, v == 1, a jobId string that is
--     not ours (we already showed it), a riftId in Config/Rifts whose index matches and is >= 6, a
--     non-empty display name of <= 40 characters, and t within MAX_AGE s of our os.time(). Anything
--     else is dropped. At most INBOUND_MAX messages per INBOUND_WINDOW s reach this server's players.
--   * debug `announce <1-9>` fires a fake announcement for that tier to this server only: it never
--     publishes.

local MessagingService = game:GetService("MessagingService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local Rifts = require(Shared.Config.Rifts)
local RiftRules = require(Shared.RiftRules)
local DebugService = require(script.Parent.DebugService)

export type Payload = { name: string, riftId: string, index: number }

local AnnounceService = {}

local TOPIC = "DC_RiftAnnounce_v1"
local VERSION = 1
local MAX_NAME = 40 -- characters (Roblox display names are at most 20)
local MAX_NAME_BYTES = 160 -- 40 characters of up to 4 bytes each
local MAX_AGE = 120 -- s: an older (or that far in the future) message is dropped
local GLOBAL_MIN_INDEX = 6
local PUBLISH_GAP = 5 -- s between two publishes of this server
local PUBLISH_TRIES = 3
local SUBSCRIBE_MAX_DELAY = 60 -- s
local INBOUND_WINDOW = 10 -- s
local INBOUND_MAX = 6

local lastPublish = -math.huge
local inboundTimes: { number } = {}
local subscribed = false

-- a display name cut to MAX_NAME characters on a UTF-8 boundary (bad UTF-8 -> "A player")
local function cleanName(name: any): string
	if type(name) ~= "string" or name == "" or utf8.len(name) == nil then
		return "A player"
	end
	if (utf8.len(name) :: number) > MAX_NAME then
		local cut = utf8.offset(name, MAX_NAME + 1)
		name = string.sub(name, 1, (cut :: number) - 1)
	end
	return name
end

-- fires RiftAnnounce to every player in this server
local function fireLocal(p: Payload, global: boolean)
	Net.fireAll("RiftAnnounce", {
		name = p.name,
		riftId = p.riftId,
		index = p.index,
		global = global,
	})
end

-- A message from another server: the payload to show, or nil to drop it.
local function validate(data: any): Payload?
	if type(data) ~= "table" or data.v ~= VERSION then
		return nil
	end
	if not Guard.string(data.jobId, 64) or data.jobId == game.JobId then
		return nil -- ours: already shown when it was published
	end
	if not Guard.string(data.riftId, 32) then
		return nil
	end
	local tier = Rifts.byId[data.riftId]
	if not tier or not Guard.int(data.index, GLOBAL_MIN_INDEX, #Rifts.list) or data.index ~= tier.index then
		return nil
	end
	local name = data.name
	if not Guard.string(name, MAX_NAME_BYTES) or name == "" then
		return nil
	end
	local len = utf8.len(name)
	if len == nil or len > MAX_NAME then
		return nil
	end
	if not Guard.number(data.t) or math.abs(os.time() - data.t) > MAX_AGE then
		return nil
	end
	return { name = name, riftId = tier.id, index = tier.index }
end

-- the inbound cap: true if another message may reach the players now
local function inboundAllowed(): boolean
	local now = os.clock()
	for i = #inboundTimes, 1, -1 do
		if now - inboundTimes[i] > INBOUND_WINDOW then
			table.remove(inboundTimes, i)
		end
	end
	if #inboundTimes >= INBOUND_MAX then
		return false
	end
	table.insert(inboundTimes, now)
	return true
end

local function onMessage(message: any)
	local data = if type(message) == "table" then message.Data else nil
	local p = validate(data)
	if p and inboundAllowed() then
		fireLocal(p, true)
	end
end

local function publish(p: Payload)
	if RunService:IsStudio() then
		return -- never from Studio: a test rift (#531 `rift <n> natural`) must not reach live servers
	end
	local now = os.clock()
	if now - lastPublish < PUBLISH_GAP then
		return -- dropped: this server published less than PUBLISH_GAP s ago
	end
	lastPublish = now
	local message = {
		v = VERSION,
		jobId = game.JobId,
		riftId = p.riftId,
		index = p.index,
		name = p.name,
		t = os.time(),
	}
	task.spawn(function()
		for try = 1, PUBLISH_TRIES do
			local ok, err = pcall(function()
				MessagingService:PublishAsync(TOPIC, message)
			end)
			if ok then
				return
			end
			warn(`[AnnounceService] publish failed ({try}/{PUBLISH_TRIES}): {err}`)
			if try < PUBLISH_TRIES then
				task.wait(2 ^ (try - 1))
			end
		end
	end)
end

-- kind "server" | "global"; anything else (or a bad payload) does nothing
function AnnounceService.announce(kind: string, payload: any)
	if kind ~= "server" and kind ~= "global" then
		return
	end
	if type(payload) ~= "table" or not Guard.string(payload.riftId, 32) then
		return
	end
	local tier = Rifts.byId[payload.riftId]
	if not tier then
		return
	end
	local p: Payload = { name = cleanName(payload.name), riftId = tier.id, index = tier.index }
	local global = kind == "global" and tier.index >= GLOBAL_MIN_INDEX
	fireLocal(p, global)
	if global then
		publish(p)
	end
end

-- the announcement for a rift `player` just opened, by RiftRules.announceLevel (none -> nothing)
function AnnounceService.riftOpened(player: Player, tier: Rifts.Rift)
	local level = RiftRules.announceLevel(tier.index)
	if level == "server" or level == "global" then
		AnnounceService.announce(level, { name = player.DisplayName, riftId = tier.id, index = tier.index })
	end
end

function AnnounceService.init()
	DebugService.commands.announce = function(player: Player, arg: any): string
		local n = if type(arg) == "string" then tonumber(arg) else arg
		if not Guard.int(n, 1, #Rifts.list) then
			return `usage: announce <1-{#Rifts.list}>`
		end
		local tier = Rifts.list[n :: number]
		-- this server only: never published, whatever the tier
		fireLocal(
			{ name = cleanName(player.DisplayName), riftId = tier.id, index = tier.index },
			tier.index >= GLOBAL_MIN_INDEX
		)
		return `announced {tier.name} to this server`
	end
end

function AnnounceService.start()
	task.spawn(function()
		local delay = 2
		while not subscribed do
			local ok, err = pcall(function()
				MessagingService:SubscribeAsync(TOPIC, onMessage)
			end)
			if ok then
				subscribed = true
			else
				warn(`[AnnounceService] subscribe failed, retrying in {delay} s: {err}`)
				task.wait(delay)
				delay = math.min(delay * 2, SUBSCRIBE_MAX_DELAY)
			end
		end
	end)
end

return AnnounceService
