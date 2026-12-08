--!strict
-- TradeService (Stage 7.5 #306, plan/00_GAME_DESIGN.md §12d): gifts and trades between two players on
-- this server. Server-authoritative; the pure rules are TradeRules, the journal + commit + recovery are
-- TradeStore. No free text anywhere: players only pick creatures and press buttons.
--
-- Remotes (validated here, rate-limited by Net; every reply { ok = true, ... } | { ok = false, reason }):
--   TradeRequest(targetUserId)          ask another player to trade (they get a request to answer)
--   TradeRespond(requestId, accept)     the target answers; accept opens the trade screen for both
--   TradeSetOffer(tradeId, {uid})       replace your offer (<= Trade.maxOfferItems, uids <= 64 chars)
--   TradeConfirm(tradeId)               confirm; both confirmed -> Trade.countdownSeconds countdown
--   TradeCancel(tradeId)                close the trade (also: request you sent)
--   GiftOffer(targetUserId, uid)        offer one creature as a gift (Accept / Decline prompt)
--   GiftRespond(giftId, accept)         the receiver answers within Trade.giftPromptSeconds
--   TradeState (server -> client)       the player's whole view, see viewFor
-- Session rules:
--   * one open request, trade or gift per player; a player in a run can't open, accept or confirm
--   * a trade needs a creature on both sides (one-sided transfers are gifts, with their daily limit)
--   * offered creatures are frozen (TradeLocks / TradeService.isLocked) from the first offer until
--     the trade or gift closes: sell, evolve, fuse, place and equip refuse them with "in_trade"; a
--     player whose trade is committing can't launch
--   * after a decline, an expiry or the sender's own cancel the same sender can't request or gift that target for
--     PAIR_COOLDOWN seconds; a target already in a request is "target_busy" for everyone else
--   * after a finished trade or gift, both players wait Trade.afterTradeCooldown seconds before they
--     can send or receive a new request / gift: "trade_cooldown" / "target_trade_cooldown", with
--     `wait` = whole seconds left (one trade costs ~10 UpdateAsync; this keeps the DataStore budget)
--   * any DataService.changed(player, creatures | habitat | companions | lab) of a player in a trade
--     resets both confirmations (and the countdown) and drops offered uids that are no longer
--     offerable; a gift whose creature is no longer offerable is cancelled. Commit re-validates anyway.
--   * leaving (DataService.Releasing, which also covers BindToClose) cancels anything not committing
--   * policy: IsPaidItemTradingAllowed for both players (TradeRules.policyAllows), read on load for
--     canTrade and again right before commit. Errors fail closed.
-- Kill switch: Config/Trade.enabled (default false) refuses every remote below except TradeCancel.
-- QA: debug commands `tradeenable <on|off|real>` (Studio), `tradestate` (this player's trade state), `tradepolicy <on|off|real>` (Studio
-- override for the policy, to test the policy-false path) and `tradefailed [userId]` (trade sides
-- recovery refused, from the journal's failed_<userId> list).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local TradeRules = require(Shared.TradeRules)
local TradeJournal = require(Shared.TradeJournal)
local TradeCommitRun = require(Shared.TradeCommitRun)
local Trade = require(Shared.Config.Trade)

local Services = script.Parent
local DataService = require(Services.DataService)
local DebugService = require(Services.DebugService)
local ExpeditionService = require(Services.ExpeditionService)
local TradeStore = require(Services.TradeStore)
local TradeLocks = require(Services.TradeLocks)

local TradeService = {}

type Reply = { [string]: any }

type Request = { kind: "request", id: string, from: Player, to: Player, expiresAt: number }
type Gift = {
	kind: "gift",
	id: string,
	from: Player,
	to: Player,
	uid: string,
	expiresAt: number,
	committing: boolean,
}
type Session = {
	kind: "trade",
	id: string,
	a: Player,
	b: Player,
	offers: { [Player]: { string } },
	confirmed: { [Player]: boolean },
	countdownEndsAt: number?,
	token: number,
	committing: boolean,
}
type Activity = Request | Gift | Session

local MAX_USER_ID = 2 ^ 53
local MAX_UID = TradeJournal.MAX_ID_LENGTH
local RECHECK_KEYS: { [string]: boolean } = { creatures = true, habitat = true, companions = true, lab = true }
local PAIR_COOLDOWN = 120 -- seconds a declined / expired / cancelled sender waits before asking the same target again

local activityOf: { [Player]: Activity } = {}
local cooldownUntil: { [Player]: { [Player]: number } } = {} -- [sender][target] = os.clock() deadline
local tradeCooldownUntil: { [Player]: number } = {} -- os.clock() deadline after a finished trade / gift

local function offerOf(s: Session, p: Player): { string }
	local list = s.offers[p]
	if list == nil then
		return {}
	end
	return list
end
local canTrade: { [Player]: boolean } = {}
local policyOverride: { [Player]: boolean } = {} -- debug `tradepolicy` (Studio / owner only)
local enabledOverride: boolean? = nil -- debug `tradeenable` (Studio only); live servers use Trade.enabled

-- kill switch: Config/Trade.enabled, or the Studio-only override
local function isEnabled(): boolean
	if enabledOverride ~= nil then
		return enabledOverride
	end
	return Trade.enabled == true
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function newId(): string
	return HttpService:GenerateGUID(false)
end

-- `wait`: whole seconds left, for the cooldown reasons only
local function refuse(player: Player, what: string, reason: string, waitSeconds: number?): Reply
	print(("[TradeService] %s refused for %s: %s"):format(what, player.Name, reason))
	return { ok = false, reason = reason, wait = waitSeconds }
end

-- the reason to refuse `action` while the kill switch is off, else nil; checked before any state is read
local function gate(player: Player, action: string): Reply?
	local why = TradeRules.gateReason(isEnabled(), action)
	if why then
		return refuse(player, action, why)
	end
	return nil
end

-- another player on this server, from a client-sent UserId
local function playerFrom(userId: unknown): Player?
	if not Guard.int(userId, 1, MAX_USER_ID) then
		return nil
	end
	local p = Players:GetPlayerByUserId(userId :: number)
	return if p and p.Parent == Players then p else nil
end

local function validUid(v: unknown): boolean
	return Guard.string(v, MAX_UID) and v ~= ""
end

-- a client-sent list of uids: a plain array of 0..maxOfferItems non-empty strings
local function uidList(v: unknown): { string }?
	if typeof(v) ~= "table" then
		return nil
	end
	local t = v :: { [any]: any }
	local n = #t
	if n > Trade.maxOfferItems then
		return nil
	end
	local count = 0
	for _ in t do
		count += 1
		if count > n then
			return nil
		end
	end
	local out: { string } = {}
	for i = 1, n do
		if not validUid(t[i]) then
			return nil
		end
		out[i] = t[i]
	end
	return out
end

----------------------------------------------------------------------------
-- policy
----------------------------------------------------------------------------
-- Fresh PolicyService read; any error or a missing / non-true field = false (fail closed).
local function fetchPolicy(player: Player): boolean
	local override = policyOverride[player]
	if override ~= nil then
		return override
	end
	local ok, info = pcall(function()
		return PolicyService:GetPolicyInfoForPlayerAsync(player)
	end)
	if not ok then
		warn(`[TradeService] policy read failed for {player.Name}: {info}`)
		return false
	end
	return TradeRules.policyAllows(info)
end

----------------------------------------------------------------------------
-- state replication
----------------------------------------------------------------------------
local function creatureCard(data: any, uid: string): any
	local c = if data and typeof(data.creatures) == "table" then data.creatures[uid] else nil
	if typeof(c) ~= "table" then
		return { uid = uid }
	end
	return {
		uid = uid,
		id = c.id,
		stage = c.stage,
		size = c.size,
		modifiers = if typeof(c.modifiers) == "table" then table.clone(c.modifiers) else {},
	}
end

-- What one player sees. kind = "none" | "request" | "trade" | "gift"; notice = why the last thing
-- closed or changed (a reason code, never text from another player).
local function viewFor(player: Player, notice: string?): { [string]: any }
	local data = DataService.get(player)
	local view: { [string]: any } = {
		canTrade = isEnabled() and canTrade[player] == true,
		giftsLeft = if data then TradeRules.giftsLeft(data, os.time()) else 0,
		kind = "none",
		notice = notice,
	}
	local act = activityOf[player]
	if act == nil then
		return view
	end
	view.kind = act.kind
	view.id = act.id
	if act.kind == "request" then
		local r = act :: Request
		view.incoming = r.to == player
		view.partnerUserId = if r.to == player then r.from.UserId else r.to.UserId
		view.expiresAt = r.expiresAt
	elseif act.kind == "gift" then
		local g = act :: Gift
		view.incoming = g.to == player
		view.partnerUserId = if g.to == player then g.from.UserId else g.to.UserId
		view.creature = creatureCard(DataService.get(g.from), g.uid)
		view.expiresAt = g.expiresAt
		view.committing = g.committing
	else
		local s = act :: Session
		local partner = if s.a == player then s.b else s.a
		local partnerData = DataService.get(partner)
		local theirs = {}
		for _, uid in offerOf(s, partner) do
			table.insert(theirs, creatureCard(partnerData, uid))
		end
		view.partnerUserId = partner.UserId
		view.mine = table.clone(offerOf(s, player))
		view.theirs = theirs
		view.myConfirmed = s.confirmed[player] == true
		view.theirConfirmed = s.confirmed[partner] == true
		view.countdownEndsAt = s.countdownEndsAt
		view.committing = s.committing
	end
	return view
end

-- Only a UI update: an error here is logged and never stops the caller (close, commit, handlers).
local function push(player: Player, notice: string?)
	if not player.Parent then
		return
	end
	local ok, err = pcall(function()
		Net.fire(player, "TradeState", viewFor(player, notice))
	end)
	if not ok then
		warn(`[TradeService] TradeState push to {player.Name} errored: {err}`)
	end
end

----------------------------------------------------------------------------
-- open / close
----------------------------------------------------------------------------
local function partiesOf(act: Activity): (Player, Player)
	if act.kind == "trade" then
		local s = act :: Session
		return s.a, s.b
	end
	local x = act :: any
	return x.from, x.to
end

local function isCommitting(act: Activity): boolean
	return (act :: any).committing == true
end

-- Ends an activity for both players (no-op if it already ended). notice goes to both. `unaccepted`:
-- a request / gift the target never accepted was cancelled (TradeCancel), so the pair cooldown starts
-- too; a failed commit that reports "cancelled" does not pass it.
local function close(act: Activity, notice: string, unaccepted: boolean?)
	local p1, p2 = partiesOf(act)
	local wasOpen = false
	for _, p in { p1, p2 } do
		if activityOf[p] == act then
			activityOf[p] = nil
			wasOpen = true
		end
	end
	if act.kind == "trade" then
		(act :: Session).token += 1 -- stops a running countdown
	elseif
		wasOpen
		and (notice == "declined" or notice == "expired" or unaccepted == true)
		and p1.Parent
		and p2.Parent
	then
		-- request / gift that was never accepted (p1 is the sender). A cancel too, so cancel-and-resend
		-- can't spam the target's prompt or keep them busy (review L4)
		local mine = cooldownUntil[p1] or {}
		mine[p2] = os.clock() + PAIR_COOLDOWN
		cooldownUntil[p1] = mine
	end
	if wasOpen then
		push(p1, notice)
		push(p2, notice)
	end
end

local function open(act: Activity)
	local p1, p2 = partiesOf(act)
	activityOf[p1] = act
	activityOf[p2] = act
	push(p1)
	push(p2)
end

-- Everything the player is in that is not committing yet (leaving, policy lost, shutdown).
local function cancelFor(player: Player, notice: string)
	local act = activityOf[player]
	if act and not isCommitting(act) then
		close(act, notice)
	end
end

-- uids this player offers anywhere except `except` (TradeRules.canOffer extraLocked). One activity per
-- player makes this empty today; kept so a second offer path can never double-offer a creature.
local function extraLocked(player: Player, except: Activity?): { [string]: boolean }
	local out: { [string]: boolean } = {}
	local act = activityOf[player]
	if act and act ~= except then
		if act.kind == "trade" then
			for _, uid in offerOf(act :: Session, player) do
				out[uid] = true
			end
		elseif act.kind == "gift" and (act :: Gift).from == player then
			out[(act :: Gift).uid] = true
		end
	end
	return out
end

-- Common gate for opening / accepting: loaded, policy ok, not in a run.
local function readyReason(player: Player): string?
	if DataService.get(player) == nil then
		return "not_loaded"
	end
	if canTrade[player] ~= true then
		return "not_allowed"
	end
	if ExpeditionService.hasRun(player) then
		return "in_run"
	end
	return nil
end

local function resetConfirmations(s: Session)
	s.confirmed = {}
	s.countdownEndsAt = nil
	s.token += 1
end

----------------------------------------------------------------------------
-- commit (TradeStore does the journal / apply / save steps)
----------------------------------------------------------------------------
local function party(p: Player): TradeStore.Party
	return {
		userId = p.UserId,
		get = function(): any?
			return DataService.get(p)
		end,
		save = function(): boolean
			return DataService.saveNow(p)
		end,
	}
end

local function afterApply(p1: Player, p2: Player, gift: boolean)
	return function()
		for _, p in { p1, p2 } do
			DataService.changed(p, "creatures")
			DataService.changed(p, "tradeRecords")
			if not (gift and p == p1) then -- a gift sender receives nothing
				DataService.changed(p, "modifiersFound")
			end
		end
		if gift then
			DataService.changed(p1, "trade")
		end
	end
end

-- Policy for both, fresh. Returns the reason to refuse, or nil.
local function policyGate(p1: Player, p2: Player): string?
	for _, p in { p1, p2 } do
		if not fetchPolicy(p) then
			if p.Parent then -- never re-add a player who already left
				canTrade[p] = false
			end
			return "not_allowed"
		end
	end
	return nil
end

-- Both players still here with their profiles, the activity still open, nobody in a run. Run before
-- the policy read and (through TradeStore.commit) before and after the journal writes.
local function liveCheck(act: Activity, p1: Player, p2: Player): string?
	if activityOf[p1] ~= act or activityOf[p2] ~= act then
		return "cancelled"
	end
	if DataService.get(p1) == nil or DataService.get(p2) == nil then
		return "left"
	end
	if ExpeditionService.hasRun(p1) or ExpeditionService.hasRun(p2) then
		return "in_run"
	end
	return nil
end

local function commitNow(
	act: Activity,
	p1: Player,
	p2: Player,
	giveA: { string },
	giveB: { string },
	gift: boolean
): (boolean, string?)
	local early = liveCheck(act, p1, p2)
	if early then
		return false, early
	end
	local st = TradeStore.live()
	if not st then
		return false, "store_error"
	end
	local policy = policyGate(p1, p2)
	if policy then
		return false, policy
	end
	return TradeStore.commit(st :: DataStore, {
		tradeId = newId(),
		a = party(p1),
		b = party(p2),
		giveA = giveA,
		giveB = giveB,
		gift = gift,
		now = os.time(),
		beforeApply = function(): string?
			return liveCheck(act, p1, p2)
		end,
		afterApply = afterApply(p1, p2, gift),
		-- review L2: that side errored after the commit and is still pending; the player still holds
		-- what they gave. Make them rejoin so recovery applies it before they can sell / trade it.
		onNotApplied = function(key: string)
			local p = if key == "a" then p1 else p2
			task.defer(function()
				if p.Parent then
					p:Kick("Your trade needs a moment to finish. Please rejoin!")
				end
			end)
		end,
	})
end

-- Marks the activity committing, tells both players, commits, then clears `committing` and ends the
-- activity. TradeCommitRun pcalls every step, so nothing that throws (a push, the commit, the close)
-- can leave `committing` stuck at true with the offered creatures locked.
local function runCommit(act: Activity, p1: Player, p2: Player, giveA: { string }, giveB: { string }, gift: boolean)
	TradeCommitRun.run(act :: any, {
		notify = function()
			push(p1)
			push(p2)
		end,
		commit = function(): (boolean, string?)
			return commitNow(act, p1, p2, giveA, giveB, gift)
		end,
		finish = function(ok: boolean, reason: string?)
			print(
				("[TradeService] %s %s <-> %s: %s"):format(
					if gift then "gift" else "trade",
					p1.Name,
					p2.Name,
					if ok then "done" else tostring(reason)
				)
			)
			if ok then
				local untilAt = os.clock() + Trade.afterTradeCooldown
				tradeCooldownUntil[p1] = untilAt
				tradeCooldownUntil[p2] = untilAt
			end
			close(act, if ok then "done" else (reason or "failed"))
		end,
	})
end

local function startCountdown(s: Session)
	s.token += 1
	local token = s.token
	s.countdownEndsAt = serverNow() + Trade.countdownSeconds
	task.delay(Trade.countdownSeconds, function()
		if s.token ~= token or activityOf[s.a] ~= s or activityOf[s.b] ~= s or s.committing then
			return
		end
		runCommit(s, s.a, s.b, table.clone(offerOf(s, s.a)), table.clone(offerOf(s, s.b)), false)
	end)
end

----------------------------------------------------------------------------
-- handlers
----------------------------------------------------------------------------
local function sessionFor(player: Player, tradeId: unknown): Session?
	if not Guard.string(tradeId, MAX_UID) then
		return nil
	end
	local act = activityOf[player]
	if act and act.kind == "trade" and act.id == tradeId then
		return act :: Session
	end
	return nil
end

-- The target, or nil + reason (+ whole seconds left for the after-trade cooldown reasons).
local function pairCheck(player: Player, targetUserId: unknown): (Player?, string?, number?)
	local target = playerFrom(targetUserId)
	if not target then
		return nil, "offline"
	end
	if target == player then
		return nil, "self"
	end
	local mine = readyReason(player)
	if mine then
		return nil, mine
	end
	if DataService.get(target) == nil or canTrade[target] ~= true then
		return nil, "target_not_allowed"
	end
	local now = os.clock()
	local myWait = TradeRules.cooldownLeft(tradeCooldownUntil[player], now)
	if myWait > 0 then
		return nil, "trade_cooldown", myWait -- client: "Wait %d s before the next trade"
	end
	local theirWait = TradeRules.cooldownLeft(tradeCooldownUntil[target], now)
	if theirWait > 0 then
		return nil, "target_trade_cooldown", theirWait
	end
	local cooled = cooldownUntil[player]
	if cooled and cooled[target] and os.clock() < cooled[target] then
		return nil, "cooldown"
	end
	if activityOf[player] then
		return nil, "busy"
	end
	if activityOf[target] then
		return nil, "target_busy"
	end
	return target, nil
end

local function onTradeRequest(player: Player, targetUserId: unknown): Reply
	local off = gate(player, "TradeRequest")
	if off then
		return off
	end
	local target, why, waitSeconds = pairCheck(player, targetUserId)
	if not target then
		return refuse(player, "TradeRequest", why or "invalid", waitSeconds)
	end
	local r: Request = {
		kind = "request",
		id = newId(),
		from = player,
		to = target,
		expiresAt = serverNow() + Trade.giftPromptSeconds,
	}
	open(r)
	task.delay(Trade.giftPromptSeconds, function()
		if activityOf[r.to] == r then
			close(r, "expired")
		end
	end)
	return { ok = true, id = r.id }
end

local function onTradeRespond(player: Player, requestId: unknown, accept: unknown): Reply
	local off = gate(player, "TradeRespond")
	if off then
		return off
	end
	if not Guard.string(requestId, MAX_UID) or not Guard.boolean(accept) then
		return refuse(player, "TradeRespond", "invalid")
	end
	local act = activityOf[player]
	if not (act and act.kind == "request" and act.id == requestId and (act :: Request).to == player) then
		return refuse(player, "TradeRespond", "no_request")
	end
	local r = act :: Request
	if accept ~= true then
		close(r, "declined")
		return { ok = true }
	end
	for _, p in { r.from, r.to } do
		local why = readyReason(p)
		if why then
			return refuse(player, "TradeRespond", if p == player then why else "target_" .. why)
		end
	end
	close(r, "accepted")
	local s: Session = {
		kind = "trade",
		id = newId(),
		a = r.from,
		b = r.to,
		offers = { [r.from] = {}, [r.to] = {} },
		confirmed = {},
		countdownEndsAt = nil,
		token = 0,
		committing = false,
	}
	open(s)
	return { ok = true, id = s.id }
end

local function onTradeSetOffer(player: Player, tradeId: unknown, uids: unknown): Reply
	local off = gate(player, "TradeSetOffer")
	if off then
		return off
	end
	local s = sessionFor(player, tradeId)
	if not s then
		return refuse(player, "TradeSetOffer", "no_trade")
	end
	local list = uidList(uids)
	if not list then
		return refuse(player, "TradeSetOffer", "bad_offer")
	end
	if s.committing then
		return refuse(player, "TradeSetOffer", "committing")
	end
	local data = DataService.get(player)
	if not data then
		return refuse(player, "TradeSetOffer", "not_loaded")
	end
	local ok, reason = TradeRules.canOffer(data, list, extraLocked(player, s), ExpeditionService.hasRun(player))
	if not ok then
		return refuse(player, "TradeSetOffer", reason or "bad_offer")
	end
	s.offers[player] = list
	resetConfirmations(s)
	push(s.a, "offer_changed")
	push(s.b, "offer_changed")
	return { ok = true }
end

local function onTradeConfirm(player: Player, tradeId: unknown): Reply
	local off = gate(player, "TradeConfirm")
	if off then
		return off
	end
	local s = sessionFor(player, tradeId)
	if not s then
		return refuse(player, "TradeConfirm", "no_trade")
	end
	if s.committing then
		return refuse(player, "TradeConfirm", "committing")
	end
	local why = readyReason(player)
	if why then
		return refuse(player, "TradeConfirm", why)
	end
	-- both sides must offer something; a one-sided transfer is a gift (daily limit)
	if #(offerOf(s, s.a)) == 0 or #(offerOf(s, s.b)) == 0 then
		return refuse(player, "TradeConfirm", "empty_side")
	end
	s.confirmed[player] = true
	if s.confirmed[s.a] and s.confirmed[s.b] and s.countdownEndsAt == nil then
		startCountdown(s)
	end
	push(s.a)
	push(s.b)
	return { ok = true }
end

local function onTradeCancel(player: Player, id: unknown): Reply
	if not Guard.string(id, MAX_UID) then
		return refuse(player, "TradeCancel", "invalid")
	end
	local act = activityOf[player]
	if not act or act.id ~= id then
		return refuse(player, "TradeCancel", "nothing_open")
	end
	if isCommitting(act) then
		return refuse(player, "TradeCancel", "committing")
	end
	-- a request or gift reaching here was never accepted (an accepted gift is committing, refused above)
	close(act, "cancelled", act.kind ~= "trade")
	return { ok = true }
end

local function onGiftOffer(player: Player, targetUserId: unknown, uid: unknown): Reply
	local off = gate(player, "GiftOffer")
	if off then
		return off
	end
	if not validUid(uid) then
		return refuse(player, "GiftOffer", "bad_offer")
	end
	local target, why, waitSeconds = pairCheck(player, targetUserId)
	if not target then
		return refuse(player, "GiftOffer", why or "invalid", waitSeconds)
	end
	local data = DataService.get(player)
	local targetData = DataService.get(target)
	if not data or not targetData then
		return refuse(player, "GiftOffer", "not_loaded")
	end
	if TradeRules.giftsLeft(data, os.time()) <= 0 then
		return refuse(player, "GiftOffer", "gift_limit")
	end
	local ok, reason = TradeRules.canOffer(data, { uid :: string }, extraLocked(player, nil), false)
	if not ok then
		return refuse(player, "GiftOffer", reason or "bad_offer")
	end
	local okRoom, roomReason = TradeRules.canReceive(targetData, 1, 0)
	if not okRoom then
		return refuse(player, "GiftOffer", "target_" .. (roomReason or "storage_full"))
	end
	local g: Gift = {
		kind = "gift",
		id = newId(),
		from = player,
		to = target,
		uid = uid :: string,
		expiresAt = serverNow() + Trade.giftPromptSeconds,
		committing = false,
	}
	open(g)
	task.delay(Trade.giftPromptSeconds, function()
		if activityOf[g.to] == g and not g.committing then
			close(g, "expired")
		end
	end)
	return { ok = true, id = g.id }
end

local function onGiftRespond(player: Player, giftId: unknown, accept: unknown): Reply
	local off = gate(player, "GiftRespond")
	if off then
		return off
	end
	if not Guard.string(giftId, MAX_UID) or not Guard.boolean(accept) then
		return refuse(player, "GiftRespond", "invalid")
	end
	local act = activityOf[player]
	if not (act and act.kind == "gift" and act.id == giftId and (act :: Gift).to == player) then
		return refuse(player, "GiftRespond", "no_gift")
	end
	local g = act :: Gift
	if g.committing then
		return refuse(player, "GiftRespond", "committing")
	end
	if accept ~= true then
		close(g, "declined")
		return { ok = true }
	end
	local why = readyReason(player)
	if why then
		return refuse(player, "GiftRespond", why)
	end
	g.committing = true -- set now: a second GiftRespond before the spawned commit starts is refused
	task.spawn(runCommit, g, g.from, g.to, { g.uid }, {}, true)
	return { ok = true }
end

----------------------------------------------------------------------------
-- profile changes: reset confirmations, drop what can no longer be offered
----------------------------------------------------------------------------
local function onDataChanged(player: Player, key: string)
	if not RECHECK_KEYS[key] then
		return
	end
	local act = activityOf[player]
	if act == nil or isCommitting(act) then
		return
	end
	if act.kind == "trade" then
		local s = act :: Session
		local dropped = false
		for _, p in { s.a, s.b } do
			local data = DataService.get(p)
			local keep: { string } = {}
			for _, uid in offerOf(s, p) do
				if data and TradeRules.canOffer(data, { uid }, nil, false) then
					table.insert(keep, uid)
				else
					dropped = true
				end
			end
			s.offers[p] = keep
		end
		resetConfirmations(s)
		push(s.a, if dropped then "offer_changed" else "reset")
		push(s.b, if dropped then "offer_changed" else "reset")
	elseif act.kind == "gift" then
		local g = act :: Gift
		local data = DataService.get(g.from)
		if not (data and TradeRules.canOffer(data, { g.uid }, nil, false)) then
			close(g, "item_unavailable")
		end
	end
end

----------------------------------------------------------------------------
-- debug
----------------------------------------------------------------------------
local function tradeStateText(player: Player): string
	local data = DataService.get(player)
	local view = viewFor(player)
	local st = TradeStore.live()
	local pending: { string } = {}
	local pendingOk = false
	if st then
		pendingOk, pending = TradeStore.readPending(st :: DataStore, player.UserId)
	end
	local records = if data and typeof(data.tradeRecords) == "table" then data.tradeRecords else {}
	local applied = 0
	if data and typeof(data.appliedTrades) == "table" then
		for _ in data.appliedTrades do
			applied += 1
		end
	end
	return HttpService:JSONEncode({
		view = view,
		policyOverride = policyOverride[player],
		gifts = if data then data.trade else nil,
		records = #records,
		lastRecord = records[#records],
		appliedTrades = applied,
		pending = if pendingOk then pending else "unreadable",
	})
end

-- `tradefailed` (this player) or `tradefailed "<userId>"`: trade sides recovery refused, kept for a human
local function tradeFailedText(player: Player, arg: any): string
	local userId = player.UserId
	if arg ~= nil then
		local n = tonumber(arg)
		if n == nil or not Guard.int(n, 1, MAX_USER_ID) then
			return 'usage: tradefailed or tradefailed "<userId>"'
		end
		userId = n
	end
	local st = TradeStore.live()
	if not st then
		return "trade journal unavailable"
	end
	local ok, list = TradeStore.readFailed(st :: DataStore, userId)
	if not ok then
		return "failed list unreadable"
	end
	return HttpService:JSONEncode({ userId = userId, failed = list })
end

----------------------------------------------------------------------------
-- lifecycle
----------------------------------------------------------------------------
-- true while uid is in this player's open trade offer or the gift they are offering (review item 1)
function TradeService.isLocked(player: Player, uid: string): boolean
	local act = activityOf[player]
	if act == nil then
		return false
	end
	if act.kind == "trade" then
		return table.find(offerOf(act :: Session, player), uid) ~= nil
	elseif act.kind == "gift" then
		local g = act :: Gift
		return g.from == player and g.uid == uid
	end
	return false
end

function TradeService.isCommitting(player: Player): boolean
	local act = activityOf[player]
	return act ~= nil and isCommitting(act)
end

function TradeService.init()
	TradeLocks.bind(TradeService.isLocked, TradeService.isCommitting)
	Net.on("TradeRequest", onTradeRequest)
	Net.on("TradeRespond", onTradeRespond)
	Net.on("TradeSetOffer", onTradeSetOffer)
	Net.on("TradeConfirm", onTradeConfirm)
	Net.on("TradeCancel", onTradeCancel)
	Net.on("GiftOffer", onGiftOffer)
	Net.on("GiftRespond", onGiftRespond)

	DataService.Loaded:Connect(function(player: Player)
		local allowed = fetchPolicy(player)
		if player.Parent then
			canTrade[player] = allowed
			push(player)
		end
	end)
	DataService.Changed:Connect(onDataChanged)
	-- fired before the final save on leave and on BindToClose: open trades never reach that save
	DataService.Releasing:Connect(function(player: Player)
		cancelFor(player, "partner_left")
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		cancelFor(player, "partner_left")
		canTrade[player] = nil
		policyOverride[player] = nil
		cooldownUntil[player] = nil
		tradeCooldownUntil[player] = nil
		for _, targets in cooldownUntil do
			targets[player] = nil
		end
	end)
	game:BindToClose(function()
		for player in activityOf do
			cancelFor(player, "server_closing")
		end
	end)

	DebugService.commands.tradestate = function(player: Player): string
		return tradeStateText(player)
	end
	DebugService.commands.tradepolicy = function(player: Player, arg: any): string
		if not RunService:IsStudio() then
			return "tradepolicy works in Studio only (live servers always use the real policy)"
		end
		if arg ~= "on" and arg ~= "off" and arg ~= "real" then
			return 'usage: tradepolicy "<on|off|real>"'
		end
		if arg == "real" then
			policyOverride[player] = nil
		else
			policyOverride[player] = arg == "on"
		end
		local allowed = fetchPolicy(player)
		if not player.Parent then
			return "left"
		end
		canTrade[player] = allowed
		if not allowed then
			cancelFor(player, "not_allowed")
		end
		push(player)
		return "canTrade = " .. tostring(allowed)
	end
	DebugService.commands.tradeenable = function(_player: Player, arg: any): string
		if not RunService:IsStudio() then
			return "tradeenable works in Studio only (live servers always use Config/Trade.enabled)"
		end
		if arg ~= "on" and arg ~= "off" and arg ~= "real" then
			return 'usage: tradeenable "<on|off|real>"'
		end
		if arg == "real" then
			enabledOverride = nil
		else
			enabledOverride = arg == "on"
		end
		if not isEnabled() then
			for p in activityOf do
				cancelFor(p, "not_allowed")
			end
		end
		for _, p in Players:GetPlayers() do
			push(p)
		end
		return "trade enabled = " .. tostring(isEnabled())
	end
	DebugService.commands.tradefailed = function(player: Player, arg: any): string
		return tradeFailedText(player, arg)
	end
end

return TradeService
