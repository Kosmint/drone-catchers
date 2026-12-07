--!strict
-- TradeView (Stage 7.5 #231, #670): pure view-model helpers for the gift & trade UI.
-- Turns a server TradeState + `now` + owned creatures into screen models, picker rows, and
-- kid-friendly copy. No Instances, no services, no clock reads, no free text anywhere.
-- Covered by scripts/tests/TradeView.spec.luau (run with lune).

local Shared = script.Parent
local Creatures = require(Shared.Config.Creatures)
local Rarities = require(Shared.Config.Rarities)
local TradeUi = require(Shared.Config.TradeUi)

export type CreatureCard = {
	uid: string,
	id: string?,
	stage: number?,
	size: string?,
	modifiers: { string }?,
}

export type TradeState = {
	canTrade: boolean?,
	giftsLeft: number?,
	kind: string?, -- "none" | "request" | "trade" | "gift"
	notice: string?,
	id: string?,
	incoming: boolean?,
	partnerUserId: number?,
	expiresAt: number?,
	creature: CreatureCard?,
	mine: { string }?,
	theirs: { CreatureCard }?,
	myConfirmed: boolean?,
	theirConfirmed: boolean?,
	countdownEndsAt: number?,
	committing: boolean?,
}

export type ScreenKind = "none" | "incomingRequest" | "outgoingRequest" | "trade" | "incomingGift" | "outgoingGift"

export type ButtonState = {
	visible: boolean,
	enabled: boolean,
	label: string,
}

export type ScreenModel = {
	kind: ScreenKind,
	title: string,
	secondsLeft: number, -- whole seconds, never negative
	committing: boolean,
	countingDown: boolean,
	canEditOffer: boolean,
	buttons: {
		accept: ButtonState,
		decline: ButtonState,
		confirm: ButtonState,
		cancel: ButtonState,
	},
}

export type PickerRow = {
	uid: string,
	id: string,
	name: string,
	rarity: string,
	rarityRank: number,
	stage: number,
	size: string,
	modifiers: { string },
	offerable: boolean,
	locked: boolean,
	greyed: boolean,
	offered: boolean,
	lockReason: string?,
	lockLabel: string?,
}

local TradeView = {}

local function finiteNumber(v: any): number?
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return nil
end

-- Whole seconds (rounded up, clamped at 0) until `endsAt`; 0 when missing, expired, or non-finite.
local function wholeSecondsLeft(endsAt: any, now: any): number
	local e = finiteNumber(endsAt)
	local n = finiteNumber(now)
	if e == nil or n == nil then
		return 0
	end
	local diff = e - n
	if diff <= 0 or diff == math.huge then
		return 0
	end
	return math.ceil(diff)
end

local function makeButton(visible: boolean, enabled: boolean, label: string): ButtonState
	return {
		visible = visible,
		enabled = enabled,
		label = label,
	}
end

local function screenKindOf(state: any): ScreenKind
	if type(state) ~= "table" then
		return "none"
	end
	local k = state.kind
	if k == "request" then
		return if state.incoming == true then "incomingRequest" else "outgoingRequest"
	elseif k == "gift" then
		return if state.incoming == true then "incomingGift" else "outgoingGift"
	elseif k == "trade" then
		return "trade"
	end
	return "none"
end

-- Screen model for a server TradeState at server time `now`.
function TradeView.screen(state: TradeState?, now: number?): ScreenModel
	local kind: ScreenKind = screenKindOf(state)
	local title = TradeUi.titles[kind] or ""
	local btns = TradeUi.buttons

	local accept = makeButton(false, false, btns.accept)
	local decline = makeButton(false, false, btns.decline)
	local confirm = makeButton(false, false, btns.confirm)
	local cancel = makeButton(false, false, btns.cancel)

	if kind == "none" or type(state) ~= "table" then
		return {
			kind = "none",
			title = title,
			secondsLeft = 0,
			committing = false,
			countingDown = false,
			canEditOffer = false,
			buttons = {
				accept = accept,
				decline = decline,
				confirm = confirm,
				cancel = cancel,
			},
		}
	end

	local s = state :: TradeState
	local committing = s.committing == true
	local countingDown = false
	local canEditOffer = false
	local secondsLeft = 0

	if kind == "incomingRequest" then
		secondsLeft = wholeSecondsLeft(s.expiresAt, now)
		accept = makeButton(true, true, btns.accept)
		decline = makeButton(true, true, btns.decline)
	elseif kind == "outgoingRequest" then
		secondsLeft = wholeSecondsLeft(s.expiresAt, now)
		cancel = makeButton(true, true, btns.cancel)
	elseif kind == "incomingGift" then
		secondsLeft = if committing then 0 else wholeSecondsLeft(s.expiresAt, now)
		accept = makeButton(true, not committing, btns.accept)
		decline = makeButton(true, not committing, btns.decline)
	elseif kind == "outgoingGift" then
		secondsLeft = if committing then 0 else wholeSecondsLeft(s.expiresAt, now)
		cancel = makeButton(true, not committing, btns.cancel)
	elseif kind == "trade" then
		canEditOffer = not committing
		cancel = makeButton(true, not committing, btns.cancel)

		local mine = s.mine
		local theirs = s.theirs
		local mineCount = if mine ~= nil and type(mine) == "table" then #mine else 0
		local theirsCount = if theirs ~= nil and type(theirs) == "table" then #theirs else 0
		local myConfirmed = s.myConfirmed == true
		local theirConfirmed = s.theirConfirmed == true
		local hasCountdown = finiteNumber(s.countdownEndsAt) ~= nil

		if committing then
			secondsLeft = 0
			confirm = makeButton(true, false, btns.trading)
		elseif hasCountdown then
			secondsLeft = wholeSecondsLeft(s.countdownEndsAt, now)
			if secondsLeft > 0 then
				countingDown = true
				confirm = makeButton(true, false, string.format(btns.tradingIn, secondsLeft))
			else
				confirm = makeButton(true, false, btns.trading)
			end
		elseif myConfirmed and theirConfirmed then
			confirm = makeButton(true, false, btns.trading)
		elseif myConfirmed then
			confirm = makeButton(true, false, btns.waiting)
		else
			confirm = makeButton(true, mineCount > 0 and theirsCount > 0, btns.confirm)
		end
	end

	return {
		kind = kind :: ScreenKind,
		title = title,
		secondsLeft = secondsLeft,
		committing = committing,
		countingDown = countingDown,
		canEditOffer = canEditOffer,
		buttons = {
			accept = accept,
			decline = decline,
			confirm = confirm,
			cancel = cancel,
		},
	}
end

-- Friendly English line for a server reason / notice code. Unknown or non-string codes fall back to
-- TradeUi.genericNotice; raw codes are never shown. Pass optional `waitSeconds` from cooldown replies.
function TradeView.noticeText(code: any, waitSeconds: number?): string
	if type(code) ~= "string" then
		return TradeUi.genericNotice
	end
	local cooldownFmt = TradeUi.cooldownNotices[code]
	if cooldownFmt ~= nil then
		local w = finiteNumber(waitSeconds)
		if w ~= nil and w > 0 then
			return string.format(cooldownFmt, math.ceil(w))
		end
	end
	local text = TradeUi.notices[code]
	if text ~= nil then
		return text
	end
	return TradeUi.genericNotice
end

-- One row per owned creature for the trade / gift picker. `lockedUids` is the map from
-- TradeRules.lockedUids; locked rows are greyed, carry a friendly reason label, and are never
-- offerable. `offered` may be a list of uids (`state.mine`) or a `{ [uid] = true }` set.
-- Sorted: offerable first, then rarity rank (highest first), then name, then uid.
function TradeView.pickerRows(
	creatures: { [string]: any }?,
	lockedUids: { [string]: string }?,
	offered: ({ string } | { [string]: boolean })?
): { PickerRow }
	local rows: { PickerRow } = {}
	if type(creatures) ~= "table" then
		return rows
	end

	local offeredSet: { [string]: boolean } = {}
	if type(offered) == "table" then
		for k, v in offered :: any do
			if type(k) == "number" and type(v) == "string" then
				offeredSet[v] = true
			elseif type(k) == "string" and v == true then
				offeredSet[k] = true
			end
		end
	end

	local locks: { [string]: string } = if type(lockedUids) == "table" then lockedUids else {}

	for uid, owned in creatures do
		if type(uid) == "string" and type(owned) == "table" then
			local id = if type(owned.id) == "string" then owned.id else ""
			local def = Creatures.byId[id]
			local name = if def then def.name elseif id ~= "" then id else "Unknown"
			local rarity = if def then def.rarity else "Common"
			local rarityDef = Rarities.byId[rarity]
			local rarityRank = if rarityDef then rarityDef.rank else 0

			local rawStage = finiteNumber(owned.stage)
			local stage = if rawStage ~= nil and rawStage >= 1 then math.floor(rawStage) else 1
			local size = if type(owned.size) == "string" and owned.size ~= "" then owned.size else "Normal"

			local mods: { string } = {}
			if type(owned.modifiers) == "table" then
				for _, m in owned.modifiers do
					if type(m) == "string" then
						table.insert(mods, m)
					end
				end
			end

			local rawLock = locks[uid]
			local lockReason: string? = if type(rawLock) == "string" and rawLock ~= "" then rawLock else nil
			local locked = lockReason ~= nil
			local lockLabel: string? = if lockReason ~= nil
				then (TradeUi.lockReasons[lockReason] or TradeUi.unknownLockReason)
				else nil
			local isOffered = offeredSet[uid] == true or lockReason == "offered"

			table.insert(rows, {
				uid = uid,
				id = id,
				name = name,
				rarity = rarity,
				rarityRank = rarityRank,
				stage = stage,
				size = size,
				modifiers = mods,
				offerable = not locked,
				locked = locked,
				greyed = locked,
				offered = isOffered,
				lockReason = lockReason,
				lockLabel = lockLabel,
			})
		end
	end

	table.sort(rows, function(a: PickerRow, b: PickerRow): boolean
		if a.offerable ~= b.offerable then
			return a.offerable
		end
		if a.rarityRank ~= b.rarityRank then
			return a.rarityRank > b.rarityRank
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		return a.uid < b.uid
	end)

	return rows
end

-- Plural / singular daily gift counter text ("4 gifts left today", "1 gift left today", "No gifts left today").
function TradeView.giftsLeftText(n: any): string
	local num = finiteNumber(n)
	if num == nil then
		return TradeUi.giftsLeft.none
	end
	local count = math.floor(num)
	if count <= 0 then
		return TradeUi.giftsLeft.none
	elseif count == 1 then
		return TradeUi.giftsLeft.one
	end
	return string.format(TradeUi.giftsLeft.many, count)
end

return TradeView
