--!strict
-- Unit tests for Config/TradeUi and Shared/TradeView (Stage 7.5 #231, #670).
-- Run from the repo root:  lune run scripts/tests/TradeView.spec.luau

local fs = require("@lune/fs")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local TradeUi = mock.require(Shared.Config.TradeUi)
local TradeRules = mock.require(Shared.TradeRules)
local TradeView = mock.require(Shared.TradeView)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function readRepoFile(relPath: string): string
	if fs.isFile(relPath) then
		return fs.readFile(relPath)
	end
	local alt = "../../" .. relPath
	if fs.isFile(alt) then
		return fs.readFile(alt)
	end
	error("Cannot locate repo file: " .. relPath)
end

local function stripComments(src: string): string
	local lines: { string } = {}
	for line in string.gmatch(src .. "\n", "(.-)\n") do
		local cleaned = string.gsub(line, "%-%-.*$", "")
		table.insert(lines, cleaned)
	end
	return table.concat(lines, "\n")
end

----------------------------------------------------------------------------
-- Config/TradeUi feature flag pinned to false (#670, #671)
----------------------------------------------------------------------------
do
	check(TradeUi.enabled == false, "Config/TradeUi.enabled defaults to false")
	check(TradeUi.genericNotice == "That didn't work. Try again.", "generic notice copy matches spec")
end

----------------------------------------------------------------------------
-- TradeView.screen: every screen kind, buttons, countdown, clamping
----------------------------------------------------------------------------
do
	-- none (and nil / unknown / junk)
	local function checkNone(input: any, label: string)
		local m = TradeView.screen(input, 100)
		check(m.kind == "none" and m.title == "" and m.secondsLeft == 0, "none screen for " .. label)
		check(
			not m.buttons.accept.visible
				and not m.buttons.decline.visible
				and not m.buttons.confirm.visible
				and not m.buttons.cancel.visible,
			"none hides all buttons (" .. label .. ")"
		)
		check(not m.canEditOffer and not m.committing and not m.countingDown, "none flags false (" .. label .. ")")
	end
	checkNone(nil, "nil")
	checkNone({ kind = "none" }, "kind=none")
	checkNone({ kind = "bogus" }, "kind=bogus")
	checkNone("bad", "string")

	-- incomingRequest
	do
		local m = TradeView.screen({ kind = "request", incoming = true, expiresAt = 160 }, 112.4)
		check(m.kind == "incomingRequest", "incomingRequest kind")
		check(m.title ~= "", "incomingRequest has title")
		check(m.secondsLeft == 48, "incomingRequest rounds secondsLeft up (47.6 -> 48)")
		check(m.buttons.accept.visible and m.buttons.accept.enabled, "incomingRequest Accept visible+enabled")
		check(m.buttons.decline.visible and m.buttons.decline.enabled, "incomingRequest Decline visible+enabled")
		check(not m.buttons.confirm.visible and not m.buttons.cancel.visible, "incomingRequest hides Confirm/Cancel")
	end

	-- outgoingRequest
	do
		local m = TradeView.screen({ kind = "request", incoming = false, expiresAt = 130 }, 100)
		check(m.kind == "outgoingRequest", "outgoingRequest kind")
		check(m.title ~= "", "outgoingRequest has title")
		check(m.secondsLeft == 30, "outgoingRequest secondsLeft = 30")
		check(m.buttons.cancel.visible and m.buttons.cancel.enabled, "outgoingRequest Cancel visible+enabled")
		check(
			not m.buttons.accept.visible and not m.buttons.decline.visible and not m.buttons.confirm.visible,
			"outgoingRequest hides Accept/Decline/Confirm"
		)
	end

	-- incomingGift (normal and committing)
	do
		local m = TradeView.screen({ kind = "gift", incoming = true, expiresAt = 260, committing = false }, 200)
		check(m.kind == "incomingGift" and m.title ~= "", "incomingGift kind+title")
		check(m.secondsLeft == 60, "incomingGift secondsLeft = 60")
		check(m.buttons.accept.visible and m.buttons.accept.enabled, "incomingGift Accept enabled")
		check(m.buttons.decline.visible and m.buttons.decline.enabled, "incomingGift Decline enabled")
		check(not m.buttons.confirm.visible and not m.buttons.cancel.visible, "incomingGift hides Confirm/Cancel")

		local mc = TradeView.screen({ kind = "gift", incoming = true, expiresAt = 260, committing = true }, 200)
		check(mc.committing == true and mc.secondsLeft == 0, "incomingGift committing clears timer")
		check(not mc.buttons.accept.enabled and not mc.buttons.decline.enabled, "incomingGift committing locks buttons")
	end

	-- outgoingGift (normal and committing)
	do
		local m = TradeView.screen({ kind = "gift", incoming = false, expiresAt = 245, committing = false }, 200)
		check(m.kind == "outgoingGift" and m.title ~= "", "outgoingGift kind+title")
		check(m.secondsLeft == 45, "outgoingGift secondsLeft = 45")
		check(m.buttons.cancel.visible and m.buttons.cancel.enabled, "outgoingGift Cancel enabled")
		check(not m.buttons.accept.visible and not m.buttons.decline.visible, "outgoingGift hides Accept/Decline")

		local mc = TradeView.screen({ kind = "gift", incoming = false, expiresAt = 245, committing = true }, 200)
		check(mc.committing == true and mc.secondsLeft == 0, "outgoingGift committing clears timer")
		check(not mc.buttons.cancel.enabled, "outgoingGift committing disables Cancel")
	end

	-- trade: empty sides cannot confirm, non-empty sides can confirm, waiting, countdown 5..1, committing
	do
		local card = { uid = "t1", id = "CloudPuff", stage = 1, size = "Normal", modifiers = {} }

		local emptyBoth = TradeView.screen({ kind = "trade", mine = {}, theirs = {} }, 100)
		check(emptyBoth.kind == "trade" and emptyBoth.title ~= "", "trade kind+title")
		check(
			emptyBoth.buttons.confirm.visible and not emptyBoth.buttons.confirm.enabled,
			"empty trade disables Confirm"
		)
		check(emptyBoth.buttons.confirm.label == "CONFIRM", "empty trade label is CONFIRM")
		check(emptyBoth.buttons.cancel.visible and emptyBoth.buttons.cancel.enabled, "empty trade Cancel enabled")
		check(emptyBoth.canEditOffer == true, "trade canEditOffer before commit")

		local emptyMine = TradeView.screen({ kind = "trade", mine = {}, theirs = { card } }, 100)
		check(not emptyMine.buttons.confirm.enabled, "empty mine disables Confirm")

		local emptyTheirs = TradeView.screen({ kind = "trade", mine = { "m1" }, theirs = {} }, 100)
		check(not emptyTheirs.buttons.confirm.enabled, "empty theirs disables Confirm")

		local ready = TradeView.screen({
			kind = "trade",
			mine = { "m1" },
			theirs = { card },
			myConfirmed = false,
			theirConfirmed = false,
		}, 100)
		check(ready.buttons.confirm.enabled and ready.buttons.confirm.label == "CONFIRM", "both sides -> CONFIRM")
		check(ready.secondsLeft == 0 and not ready.countingDown, "no countdown before both confirm")

		local waiting = TradeView.screen({
			kind = "trade",
			mine = { "m1" },
			theirs = { card },
			myConfirmed = true,
			theirConfirmed = false,
		}, 100)
		check(
			not waiting.buttons.confirm.enabled and waiting.buttons.confirm.label == "WAITING FOR THEM",
			"myConfirmed only -> WAITING FOR THEM"
		)
		check(waiting.buttons.cancel.enabled, "Cancel still enabled while waiting")

		-- Countdown 5, 4, 3, 2, 1
		local endsAt = 1005
		for step = 5, 1, -1 do
			local now = endsAt - step + 0.25 -- fractional second inside each tick
			local m = TradeView.screen({
				kind = "trade",
				mine = { "m1" },
				theirs = { card },
				myConfirmed = true,
				theirConfirmed = true,
				countdownEndsAt = endsAt,
				committing = false,
			}, now)
			local want = string.format("TRADING IN %d…", step)
			check(m.secondsLeft == step and m.countingDown, `countdown tick {step}: secondsLeft={m.secondsLeft}`)
			check(
				m.buttons.confirm.label == want and not m.buttons.confirm.enabled,
				`countdown tick {step}: label "{m.buttons.confirm.label}" == "{want}"`
			)
			check(m.buttons.cancel.enabled, `countdown tick {step}: Cancel stays enabled`)
		end

		-- Countdown reaches 0 before committing flips: shows TRADING…, never TRADING IN 0…
		local atZero = TradeView.screen({
			kind = "trade",
			mine = { "m1" },
			theirs = { card },
			myConfirmed = true,
			theirConfirmed = true,
			countdownEndsAt = endsAt,
			committing = false,
		}, endsAt + 0.5)
		check(atZero.secondsLeft == 0 and not atZero.countingDown, "countdown past end clamps at 0")
		check(atZero.buttons.confirm.label == "TRADING…", "countdown at 0 shows TRADING…")

		-- Committing
		local committing = TradeView.screen({
			kind = "trade",
			mine = { "m1" },
			theirs = { card },
			myConfirmed = true,
			theirConfirmed = true,
			countdownEndsAt = endsAt,
			committing = true,
		}, endsAt - 1)
		check(committing.committing and committing.secondsLeft == 0 and not committing.countingDown, "committing")
		check(committing.buttons.confirm.label == "TRADING…" and not committing.buttons.confirm.enabled, "TRADING…")
		check(not committing.buttons.cancel.enabled and not committing.canEditOffer, "committing locks Cancel + edit")
	end

	-- secondsLeft clamping edge cases (never negative, survives NaN / inf / nil)
	do
		local past = TradeView.screen({ kind = "request", incoming = true, expiresAt = 50 }, 120)
		check(past.secondsLeft == 0, "past expiresAt clamps at 0")
		local equal = TradeView.screen({ kind = "request", incoming = true, expiresAt = 100 }, 100)
		check(equal.secondsLeft == 0, "equal expiresAt clamps at 0")
		local nanNow = TradeView.screen({ kind = "request", incoming = true, expiresAt = 200 }, 0 / 0)
		check(nanNow.secondsLeft == 0, "NaN now clamps at 0")
		local infEnd = TradeView.screen({ kind = "request", incoming = true, expiresAt = math.huge }, 100)
		check(infEnd.secondsLeft == 0, "inf expiresAt clamps at 0")
		local nilNow = TradeView.screen({ kind = "request", incoming = true, expiresAt = 200 }, nil)
		check(nilNow.secondsLeft == 0, "nil now clamps at 0")
	end
end

----------------------------------------------------------------------------
-- TradeView.noticeText: scan server & shared source so any new code fails
----------------------------------------------------------------------------
do
	local scanned: { [string]: boolean } = {}
	local function record(code: string)
		if string.match(code, "^[a-z][a-z0-9_]*$") and code ~= "target_" then
			scanned[code] = true
		end
	end

	-- 1. TradeService.luau
	local serviceSrc = stripComments(readRepoFile("src/ServerScriptService/Services/TradeService.luau"))
	for line in string.gmatch(serviceSrc .. "\n", "(.-)\n") do
		-- refuse(player, "HandlerName", <reasonExpr>)
		local refuseRest = string.match(line, 'refuse%(%s*[%w_]+%s*,%s*"[^"]+"%s*,%s*(.+)%)')
		if refuseRest then
			for code in string.gmatch(refuseRest, '"([a-z][a-z0-9_]*)"') do
				record(code)
			end
			if string.find(refuseRest, '"target_"', 1, true) then
				for code in string.gmatch(refuseRest, 'or%s*"([a-z][a-z0-9_]*)"') do
					record("target_" .. code)
				end
			end
		end
		-- close(act, <noticeExpr> [, unaccepted]) -> only inspect 2nd argument
		local closeSecond = string.match(line, "close%(%s*[%w_]+%s*,%s*([^,)]+)")
		if closeSecond then
			for code in string.gmatch(closeSecond, '"([a-z][a-z0-9_]*)"') do
				record(code)
			end
		end
		-- push(player, <noticeExpr>)
		local pushSecond = string.match(line, "push%(%s*[%w_.]+%s*,%s*(.+)%)")
		if pushSecond then
			for code in string.gmatch(pushSecond, '"([a-z][a-z0-9_]*)"') do
				record(code)
			end
		end
		-- cancelFor(player, "code")
		local cancelCode = string.match(line, 'cancelFor%(%s*[%w_]+%s*,%s*"([a-z][a-z0-9_]*)"')
		if cancelCode then
			record(cancelCode)
		end
		-- direct reason returns: return "code" | return nil, "code" | return false, "code"
		local retDirect = string.match(line, '^%s*return%s+"([a-z][a-z0-9_]*)"%s*$')
		if retDirect then
			record(retDirect)
		end
		local retNil = string.match(line, '^%s*return%s+nil%s*,%s*"([a-z][a-z0-9_]*)"')
		if retNil then
			record(retNil)
		end
		local retFalse = string.match(line, '^%s*return%s+false%s*,%s*"([a-z][a-z0-9_]*)"')
		if retFalse then
			record(retFalse)
		end
		-- explicit reason = "code" / notice = "code"
		for code in string.gmatch(line, 'reason%s*=%s*"([a-z][a-z0-9_]*)"') do
			record(code)
		end
		for code in string.gmatch(line, 'notice%s*=%s*"([a-z][a-z0-9_]*)"') do
			record(code)
		end
	end
	-- readyReason codes are also prefixed with "target_" in onTradeRespond
	local readyBlock = string.match(serviceSrc, "local function readyReason.-end\n")
	check(readyBlock ~= nil, "scanner found readyReason in TradeService")
	if readyBlock then
		for code in string.gmatch(readyBlock, 'return%s+"([a-z][a-z0-9_]*)"') do
			record(code)
			record("target_" .. code)
		end
	end

	-- 2. TradeRules.luau
	local rulesSrc = stripComments(readRepoFile("src/ReplicatedStorage/Shared/TradeRules.luau"))
	for code in string.gmatch(rulesSrc, 'add%(%s*uid%s*,%s*"([a-z][a-z0-9_]*)"%s*%)') do
		record(code)
	end
	for code in string.gmatch(rulesSrc, 'return%s+false%s*,%s*"([a-z][a-z0-9_]*)"') do
		record(code)
	end
	for code in string.gmatch(rulesSrc, 'reason%s*=%s*"([a-z][a-z0-9_]*)"') do
		record(code)
	end

	-- 3. TradeStore.luau (TradeStore.commit failure reasons)
	local storeSrc = stripComments(readRepoFile("src/ServerScriptService/Services/TradeStore.luau"))
	local commitBlock = string.match(storeSrc, "function TradeStore%.commit%(.*$")
	check(commitBlock ~= nil, "scanner found TradeStore.commit in TradeStore")
	if commitBlock then
		for line in string.gmatch(commitBlock .. "\n", "(.-)\n") do
			local rf = string.match(line, '^%s*return%s+false%s*,%s*"([a-z][a-z0-9_]*)"')
			if rf then
				record(rf)
			end
			local rfBranch = string.match(line, "^%s*return%s+false%s*,%s*if%s+.+then%s+(.+)$")
			if rfBranch then
				for code in string.gmatch(rfBranch, '"([a-z][a-z0-9_]*)"') do
					record(code)
				end
			end
			local retPair = string.match(line, '^%s*return%s+"([a-z][a-z0-9_]*)"%s*,%s*nil')
			if retPair then
				record(retPair)
			end
			local retSingle = string.match(line, '^%s*return%s+"([a-z][a-z0-9_]*)"%s*$')
			if retSingle then
				record(retSingle)
			end
			local reasonAssign = string.match(line, 'reason%s*=%s*"([a-z][a-z0-9_]*)"')
			if reasonAssign then
				record(reasonAssign)
			end
			local undoCode = string.match(line, 'undoCommitted%(.+,%s*"([a-z][a-z0-9_]*)"%s*%)')
			if undoCode then
				record(undoCode)
			end
			local orFallback = string.match(line, 'or%s*"([a-z][a-z0-9_]*)"')
			if orFallback then
				record(orFallback)
			end
			local lastErr = string.match(line, 'local%s+last.-else%s*"([a-z][a-z0-9_]*)"')
			if lastErr then
				record(lastErr)
			end
		end
	end

	-- 4. TradeCommitRun.luau & TradeLocks.luau
	local commitRunSrc = stripComments(readRepoFile("src/ReplicatedStorage/Shared/TradeCommitRun.luau"))
	for code in string.gmatch(commitRunSrc, 'false%s*,%s*"([a-z][a-z0-9_]*)"') do
		record(code)
	end
	local locksSrc = stripComments(readRepoFile("src/ServerScriptService/Services/TradeLocks.luau"))
	for code in string.gmatch(locksSrc, 'REASON%s*=%s*"([a-z][a-z0-9_]*)"') do
		record(code)
	end

	-- Plus policy (called out in #670)
	record("policy")

	local codeList: { string } = {}
	for code in scanned do
		table.insert(codeList, code)
	end
	table.sort(codeList)
	check(#codeList >= 35, `scanner found {tostring(#codeList)} server reason/notice codes (expected >= 35)`)

	for _, code in codeList do
		local msg = TradeView.noticeText(code)
		check(type(msg) == "string" and #msg > 0, `noticeText("{code}") is non-empty`)
		check(msg ~= TradeUi.genericNotice, `noticeText("{code}") has a specific non-generic message (got "{msg}")`)
		if string.find(code, "_", 1, true) then
			check(
				string.find(msg, code, 1, true) == nil,
				`noticeText("{code}") does not leak raw snake_case code (got "{msg}")`
			)
		end
	end

	-- Cooldown messages with `wait` seconds
	local cd12 = TradeView.noticeText("trade_cooldown", 12)
	check(string.find(cd12, "12", 1, true) ~= nil and cd12 ~= TradeUi.genericNotice, "trade_cooldown includes wait=12")
	local cdFrac = TradeView.noticeText("trade_cooldown", 0.2)
	check(string.find(cdFrac, "1", 1, true) ~= nil, "trade_cooldown rounds fractional wait up to 1")
	local cdZero = TradeView.noticeText("trade_cooldown", 0)
	check(cdZero == TradeUi.notices.trade_cooldown, "trade_cooldown with wait=0 falls back to non-numbered copy")
	local tcd = TradeView.noticeText("target_trade_cooldown", 7)
	check(string.find(tcd, "7", 1, true) ~= nil and tcd ~= TradeUi.genericNotice, "target_trade_cooldown includes 7")

	-- Unknown / invalid codes fall back cleanly and never show raw code
	check(TradeView.noticeText(nil) == TradeUi.genericNotice, "nil code -> generic notice")
	for _, bad in { "unknown_xyzzy_999" :: any, "", 123, {} } do
		local msg = TradeView.noticeText(bad)
		check(msg == TradeUi.genericNotice, `unknown code {tostring(bad)} -> generic notice`)
		if type(bad) == "string" and #bad > 0 then
			check(string.find(msg, bad, 1, true) == nil, "generic notice never echoes unknown code")
		end
	end
end

----------------------------------------------------------------------------
-- TradeView.pickerRows: locks, labels, offered marking, sorting
----------------------------------------------------------------------------
do
	local function owned(id: string, extra: { [string]: any }?): any
		local c: { [string]: any } = { id = id, stage = 1, size = "Normal", modifiers = {}, caughtAt = 100 }
		if extra then
			for k, v in extra do
				c[k] = v
			end
		end
		return c
	end

	local data: any = {
		creatures = {
			u_common_z = owned("DuskMoth"), -- Common, "Dusk Moth"
			u_common_a = owned("BreezeFin"), -- Common, "Breeze Fin"
			u_common_b = owned("CloudPuff"), -- Common, "Cloud Puff"
			u_rare = owned("AmberKite"), -- Rare, "Amber Kite"
			u_epic = owned("DuskManta", { stage = 2, modifiers = { "Golden" } }), -- Epic, "Dusk Manta"
			u_leg = owned("Skyhorn"), -- Legendary, "Skyhorn"
			u_evo = owned("Skyhorn"),
			u_buddy = owned("DuskManta"),
			u_hab = owned("AmberKite"),
			u_cargo = owned("CloudPuff", { inCargo = true }),
			u_robux = owned("Skyhorn", { origin = "robux" }),
			u_other_offer = owned("BreezeFin"),
		},
		lab = { evolutions = { { uid = "u_evo" } } },
		companions = { equipped = { "u_buddy" } },
		habitat = { placed = { "u_hab" } },
	}
	local lockedUids = TradeRules.lockedUids(data, { u_other_offer = true })
	local rows = TradeView.pickerRows(data.creatures, lockedUids, { "u_rare", "u_evo" })

	check(#rows == 12, `pickerRows returns one row per owned creature (got {#rows})`)

	local byUid: { [string]: any } = {}
	for _, r in rows do
		byUid[r.uid] = r
	end

	-- Locked reason labels & never offerable
	local wantLocks: { [string]: string } = {
		u_evo = "Evolving",
		u_buddy = "Buddy",
		u_hab = "In aquarium",
		u_cargo = "On a run",
		u_robux = "Robux pet",
		u_other_offer = "Offered",
	}
	for uid, wantLabel in wantLocks do
		local r = byUid[uid]
		check(r ~= nil, `row exists for {uid}`)
		if r then
			check(r.offerable == false, `locked row {uid} is never offerable`)
			check(r.locked == true and r.greyed == true, `locked row {uid} is locked and greyed`)
			check(r.lockLabel == wantLabel, `locked row {uid} label "{tostring(r.lockLabel)}" == "{wantLabel}"`)
		end
	end
	-- Even when passed in `offered`, a locked creature stays non-offerable
	check(byUid.u_evo.offerable == false and byUid.u_evo.offered == true, "locked + offered stays non-offerable")

	-- Offerable + offered (array form)
	check(byUid.u_rare.offerable == true and byUid.u_rare.offered == true, "u_rare marked offered and offerable")
	check(byUid.u_leg.offerable == true and byUid.u_leg.offered == false, "u_leg not offered")
	check(
		byUid.u_epic.stage == 2 and #byUid.u_epic.modifiers == 1 and byUid.u_epic.modifiers[1] == "Golden",
		"row preserves stage and modifiers"
	)

	-- Offered as set `{ [uid] = true }` works too
	local rowsSet = TradeView.pickerRows(data.creatures, lockedUids, { u_leg = true })
	local foundLeg = false
	for _, r in rowsSet do
		if r.uid == "u_leg" then
			foundLeg = r.offered == true and r.offerable == true
		end
	end
	check(foundLeg, "pickerRows accepts offered as { [uid] = true } set")

	-- Sort order: all 6 offerable rows come first, then all 6 locked rows
	for i = 1, 6 do
		check(rows[i].offerable == true, `row {i} is offerable`)
	end
	for i = 7, 12 do
		check(rows[i].offerable == false, `row {i} is locked`)
	end
	-- Within offerable: Legendary > Epic > Rare > Common (alphabetical by name)
	local offerableOrder = { "u_leg", "u_epic", "u_rare", "u_common_a", "u_common_b", "u_common_z" }
	for i, wantUid in offerableOrder do
		check(rows[i].uid == wantUid, `offerable sort pos {i}: expected {wantUid}, got {rows[i].uid}`)
	end
	-- Within locked: highest rarity first (Legendary u_evo / u_robux tie-broken by uid), then Epic, Rare, Common
	check(rows[7].rarity == "Legendary" and rows[8].rarity == "Legendary", "locked Legendaries sort first")
	check(rows[7].uid == "u_evo" and rows[8].uid == "u_robux", "same-name tie breaks deterministically by uid")
	check(rows[9].uid == "u_buddy", "locked Epic next")
	check(rows[10].uid == "u_hab", "locked Rare next")
	check(rows[11].uid == "u_other_offer" and rows[12].uid == "u_cargo", "locked Commons alphabetical by name")

	-- Unknown lock reason falls back cleanly without leaking raw code
	local customLock = TradeView.pickerRows({ u1 = owned("CloudPuff") }, { u1 = "secret_internal_lock" }, nil)
	check(
		#customLock == 1
			and customLock[1].offerable == false
			and customLock[1].lockLabel == TradeUi.unknownLockReason,
		"unknown lock reason falls back to friendly label"
	)

	-- Empty / nil / junk inputs survive cleanly
	check(#TradeView.pickerRows(nil, nil, nil) == 0, "pickerRows(nil) returns {}")
	check(#TradeView.pickerRows({ bad = "not_a_table" :: any }, nil, nil) == 0, "pickerRows skips non-table entries")
end

----------------------------------------------------------------------------
-- TradeView.giftsLeftText: plural / singular / zero / junk
----------------------------------------------------------------------------
do
	check(TradeView.giftsLeftText(5) == "5 gifts left today", "5 gifts")
	check(TradeView.giftsLeftText(4) == "4 gifts left today", "4 gifts")
	check(TradeView.giftsLeftText(2) == "2 gifts left today", "2 gifts")
	check(TradeView.giftsLeftText(1) == "1 gift left today", "1 gift (singular)")
	check(TradeView.giftsLeftText(0) == "No gifts left today", "0 gifts")
	check(TradeView.giftsLeftText(-3) == "No gifts left today", "negative gifts")
	check(TradeView.giftsLeftText(nil) == "No gifts left today", "nil gifts")
	check(TradeView.giftsLeftText(0 / 0) == "No gifts left today", "NaN gifts")
	check(TradeView.giftsLeftText(math.huge) == "No gifts left today", "inf gifts")
	check(TradeView.giftsLeftText(2.9) == "2 gifts left today", "fractional gifts floored")
	check(TradeView.giftsLeftText(0.9) == "No gifts left today", "sub-1 gifts -> No gifts")
end

print(string.format("TradeView.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
