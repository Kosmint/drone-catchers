--!strict
-- Unit tests for Shared/RiftDebriefView (Stage 11 #528, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftDebriefView.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftDebriefView = mock.require(mock.Shared.RiftDebriefView)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0

local anomaly = { id = "Anomaly", name = "Anomaly", index = 1 }

local function catch(creatureId: any, name: any, rarity: any, value: any, modifiers: any?)
	return { creatureId = creatureId, name = name, rarity = rarity, value = value, modifiers = modifiers }
end

-- isRift that flags the given ids as rift creatures.
local function riftIds(ids: { [string]: boolean }): (creatureId: any) -> boolean
	return function(creatureId: any): boolean
		return ids[creatureId] == true
	end
end

-- no rift -> nil
do
	check(RiftDebriefView.build({}, nil, 64, riftIds({})) == nil, "nil rift -> nil")
	check(RiftDebriefView.build({}, "x" :: any, 64, riftIds({})) == nil, "string rift -> nil")
	check(RiftDebriefView.build({}, 123 :: any, 64, riftIds({})) == nil, "number rift -> nil")
end

-- header: m:ss and the bad-seconds fallback
do
	local isRift = riftIds({})
	check(RiftDebriefView.build({}, anomaly, 5, isRift).header == "ANOMALY RIFT · 0:05 inside", "5 s -> 0:05")
	check(RiftDebriefView.build({}, anomaly, 64, isRift).header == "ANOMALY RIFT · 1:04 inside", "64 s -> 1:04")
	check(RiftDebriefView.build({}, anomaly, 720, isRift).header == "ANOMALY RIFT · 12:00 inside", "720 s -> 12:00")
	check(RiftDebriefView.build({}, anomaly, nil, isRift).header == "ANOMALY RIFT", "nil seconds -> no inside part")
	check(RiftDebriefView.build({}, anomaly, nan, isRift).header == "ANOMALY RIFT", "NaN seconds -> no inside part")
	check(RiftDebriefView.build({}, anomaly, -1, isRift).header == "ANOMALY RIFT", "negative seconds -> no inside part")
	check(
		RiftDebriefView.build({}, anomaly, math.huge, isRift).header == "ANOMALY RIFT",
		"inf seconds -> no inside part"
	)
	check(
		RiftDebriefView.build({}, anomaly, "x" :: any, isRift).header == "ANOMALY RIFT",
		"string seconds -> no inside part"
	)
end

-- rift name: "Rift" suffix added only when missing (no double "RIFT")
do
	local flicker = { id = "Flicker", name = "Flicker Rift", index = 2 }
	local v = RiftDebriefView.build({}, flicker, 64, riftIds({}))
	check(v.header == "FLICKER RIFT · 1:04 inside", "name with 'Rift' isn't doubled")

	local noName = { id = "Null", index = 9 }
	local v2 = RiftDebriefView.build({}, noName, 64, riftIds({}))
	check(v2.header == "NULL RIFT · 1:04 inside", "missing name falls back to id")
end

-- grouping with and without modifiers
do
	local isRift = riftIds({ GlitchMoth = true })
	local catches = {
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 100, { "Glitched" }),
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 200, { "Glitched" }),
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 50, nil),
	}
	local v = RiftDebriefView.build(catches, anomaly, 64, isRift)
	check(#v.riftRows == 2, "same name+mods merge; the no-modifier catch is its own row")
	check(v.riftRows[1].text == "2× Glitch Moth  [Glitched]", "modifier row text")
	check(v.riftRows[1].count == 2 and v.riftRows[1].value == 300, "modifier row count/value")
	check(v.riftRows[1].valueText == "300", "modifier row valueText")
	check(v.riftRows[1].rarity == "Anomalous", "modifier row rarity")
	check(v.riftRows[2].text == "1× Glitch Moth", "no-modifier row text")
	check(v.riftRows[2].count == 1 and v.riftRows[2].value == 50, "no-modifier row count/value")
	check(#v.otherRows == 0, "no other catches")
end

-- ordering: highest value first, ties by name
do
	local isRift = riftIds({ Alpha = true, Beta = true, Gamma = true })
	local catches = {
		catch("Beta", "Beta Moth", "Anomalous", 100),
		catch("Alpha", "Alpha Moth", "Anomalous", 100),
		catch("Gamma", "Gamma Moth", "Anomalous", 300),
	}
	local v = RiftDebriefView.build(catches, anomaly, 64, isRift)
	check(v.riftRows[1].text == "1× Gamma Moth", "highest value first")
	check(v.riftRows[2].text == "1× Alpha Moth", "tie broken by name (Alpha before Beta)")
	check(v.riftRows[3].text == "1× Beta Moth", "tie broken by name")
end

-- rift rows vs other rows
do
	local isRift = riftIds({ GlitchMoth = true })
	local catches = {
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 30000),
		catch("CloudFin", "Cloud Fin", "Common", 15000),
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 30000),
	}
	local v = RiftDebriefView.build(catches, anomaly, 64, isRift)
	check(#v.riftRows == 1 and v.riftRows[1].value == 60000, "rift catches grouped together")
	check(#v.otherRows == 1 and v.otherRows[1].value == 15000, "other catches grouped together")
	check(v.riftRows[1].text == "2× Glitch Moth", "rift row text")
	check(v.otherRows[1].text == "1× Cloud Fin", "other row text")
	check(v.otherRows[1].rarity == "Common", "other row keeps rarity")
end

-- totals and their texts
do
	local isRift = riftIds({ GlitchMoth = true })
	local catches = {
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 60000),
		catch("CloudFin", "Cloud Fin", "Common", 15000),
	}
	local v = RiftDebriefView.build(catches, anomaly, 64, isRift)
	check(v.riftTotal == 60000, "rift total")
	check(v.riftTotalText == "Rift haul: 60K", "rift haul text")
	check(v.total == 75000, "grand total")
	check(v.totalText == "Cargo value: 75K", "cargo value text")
	check(v.empty == false, "not empty")
	check(v.emptyText == nil, "no empty text")
end

-- rift with zero rift catches -> empty
do
	local isRift = riftIds({})
	local catches = { catch("CloudFin", "Cloud Fin", "Common", 15000) }
	local v = RiftDebriefView.build(catches, anomaly, 64, isRift)
	check(v.empty == true, "no rift catches -> empty")
	check(v.emptyText == "The rift closed before you caught anything.", "empty text")
	check(#v.riftRows == 0, "no rift rows")
	check(v.riftTotal == 0 and v.riftTotalText == "Rift haul: 0", "zero rift haul")
	check(v.total == 15000 and v.totalText == "Cargo value: 15K", "total still counts others")

	local v2 = RiftDebriefView.build(nil, anomaly, 64, isRift)
	check(v2 ~= nil and v2.empty == true and #v2.riftRows == 0, "nil catches -> empty view")

	-- recalled while the rift was still open -> "you left"; at (or near) the end -> "closed"
	local timed = { id = "Anomaly", name = "Anomaly", index = 1, duration = 60 }
	local LEFT = "You left the rift before catching anything."
	local CLOSED = "The rift closed before you caught anything."
	check(RiftDebriefView.build(nil, timed, 39, isRift).emptyText == LEFT, "39 s of 60 -> left early")
	check(RiftDebriefView.build(nil, timed, 0, isRift).emptyText == LEFT, "0 s of 60 -> left early")
	check(RiftDebriefView.build(nil, timed, 58.5, isRift).emptyText == CLOSED, "58.5 s of 60 -> closed (slack)")
	check(RiftDebriefView.build(nil, timed, 60, isRift).emptyText == CLOSED, "60 s of 60 -> closed")
	check(RiftDebriefView.build(nil, timed, nil, isRift).emptyText == CLOSED, "unknown seconds -> closed")
	check(RiftDebriefView.build(nil, timed, 0 / 0, isRift).emptyText == CLOSED, "NaN seconds -> closed")
	check(RiftDebriefView.build(nil, timed, -5, isRift).emptyText == CLOSED, "negative seconds -> closed")
	local badDuration = { id = "Anomaly", name = "Anomaly", index = 1, duration = "60" }
	check(RiftDebriefView.build(nil, badDuration, 10, isRift).emptyText == CLOSED, "junk duration -> closed")
	check(RiftDebriefView.build(nil, timed, 58, isRift).emptyText == CLOSED, "58 s of 60 -> closed (boundary)")
	check(RiftDebriefView.build(nil, timed, 57.9, isRift).emptyText == LEFT, "57.9 s of 60 -> left")
	check(RiftDebriefView.build(nil, timed, math.huge, isRift).emptyText == CLOSED, "inf seconds -> closed")
	for _, d in { 0 / 0, math.huge, -math.huge } do
		local r = { id = "Anomaly", name = "Anomaly", index = 1, duration = d }
		check(RiftDebriefView.build(nil, r, 10, isRift).emptyText == CLOSED, "junk duration " .. tostring(d))
	end
	check(RiftDebriefView.build(nil, anomaly, 10, isRift).emptyText == CLOSED, "no duration -> closed")

	-- the server's RiftClosed reason wins over the time guess
	check(RiftDebriefView.build(nil, timed, 60, isRift, "ended").emptyText == LEFT, "ended at 60 s -> left")
	check(RiftDebriefView.build(nil, timed, 10, isRift, "time").emptyText == CLOSED, "time at 10 s -> closed")
	check(RiftDebriefView.build(nil, anomaly, nil, isRift, "ended").emptyText == LEFT, "ended, no timing -> left")
	check(RiftDebriefView.build(nil, timed, 10, isRift, "hits").emptyText == CLOSED, "other reason -> closed")
	check(RiftDebriefView.build(nil, timed, 10, isRift, 7).emptyText == CLOSED, "junk reason -> closed")
end

-- rift catches + leaving early: never an empty text
do
	local timed = { id = "Anomaly", name = "Anomaly", index = 1, duration = 60 }
	local v = RiftDebriefView.build(
		{ catch("GlitchMoth", "Glitch Moth", "Anomalous", 100) },
		timed,
		10,
		riftIds({ GlitchMoth = true }),
		"ended"
	)
	check(v.empty == false and v.emptyText == nil, "rift catch + left early -> no empty text")
	check(v.ejected == false and v.ejectedText == nil, "rift catch + left early -> not ejected")
end

-- closedBy == "ejected" (#576): with and without catches, plus non-ejected and junk reasons
do
	local timed = { id = "Anomaly", name = "Anomaly", index = 1, duration = 60 }
	local isRift = riftIds({ GlitchMoth = true })
	local oneRiftCatch = { catch("GlitchMoth", "Glitch Moth", "Anomalous", 100) }
	local EJECTED_EMPTY = "Too many hits! The rift threw you out."
	local EJECTED_CATCH = "Thrown out after too many hits. Your catch is safe."
	local CLOSED = "The rift closed before you caught anything."
	local LEFT = "You left the rift before catching anything."

	-- ejected, nothing caught (nil, empty, or only non-rift catches)
	local vNil = RiftDebriefView.build(nil, timed, 18, isRift, "ejected")
	check(
		vNil.empty == true and vNil.ejected == true and vNil.emptyText == EJECTED_EMPTY and vNil.ejectedText == nil,
		"ejected + nil catches -> ejected empty text"
	)
	local vEmpty = RiftDebriefView.build({}, timed, 60, isRift, "ejected")
	check(vEmpty.empty == true and vEmpty.ejected == true, "ejected at 60 s -> empty and ejected")
	check(vEmpty.emptyText == EJECTED_EMPTY and vEmpty.ejectedText == nil, "ejected at 60 s -> ejected empty text")
	local vNoTime = RiftDebriefView.build(nil, anomaly, nil, isRift, "ejected")
	check(
		vNoTime.empty == true and vNoTime.ejected == true and vNoTime.emptyText == EJECTED_EMPTY,
		"ejected with no timing -> ejected empty text"
	)
	local otherOnly = { catch("CloudFin", "Cloud Fin", "Common", 15000) }
	local vOtherOnly = RiftDebriefView.build(otherOnly, timed, 22, isRift, "ejected")
	check(
		vOtherOnly.empty == true and vOtherOnly.ejected == true and vOtherOnly.emptyText == EJECTED_EMPTY,
		"ejected + only non-rift catches -> ejected empty text"
	)
	check(vOtherOnly.ejectedText == nil and #vOtherOnly.otherRows == 1, "ejected + only non-rift -> keeps other rows")

	-- ejected, something caught in the rift
	local mixedCatches = {
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 30000),
		catch("CloudFin", "Cloud Fin", "Common", 15000),
	}
	local vCaught = RiftDebriefView.build(mixedCatches, timed, 24, isRift, "ejected")
	check(vCaught.empty == false and vCaught.emptyText == nil, "ejected + rift catch -> not empty")
	check(vCaught.ejected == true and vCaught.ejectedText == EJECTED_CATCH, "ejected + rift catch -> safe catch line")
	check(
		#vCaught.riftRows == 1 and vCaught.riftTotal == 30000 and #vCaught.otherRows == 1 and vCaught.total == 45000,
		"ejected + rift catch -> keeps normal rows and totals"
	)

	-- "time", "ended", nil keep exact existing texts and never set ejected
	local vTimeEmpty = RiftDebriefView.build(nil, timed, 10, isRift, "time")
	check(
		vTimeEmpty.emptyText == CLOSED and vTimeEmpty.ejected == false and vTimeEmpty.ejectedText == nil,
		"time empty -> closed, not ejected"
	)
	local vEndedEmpty = RiftDebriefView.build(nil, timed, 60, isRift, "ended")
	check(
		vEndedEmpty.emptyText == LEFT and vEndedEmpty.ejected == false and vEndedEmpty.ejectedText == nil,
		"ended empty -> left, not ejected"
	)
	local vNilEarly = RiftDebriefView.build(nil, timed, 10, isRift, nil)
	check(
		vNilEarly.emptyText == LEFT and vNilEarly.ejected == false and vNilEarly.ejectedText == nil,
		"nil early empty -> left, not ejected"
	)
	local vNilEnd = RiftDebriefView.build(nil, timed, 60, isRift, nil)
	check(
		vNilEnd.emptyText == CLOSED and vNilEnd.ejected == false and vNilEnd.ejectedText == nil,
		"nil end empty -> closed, not ejected"
	)
	for _, reason in { "time", "ended" } do
		local vCatch = RiftDebriefView.build(oneRiftCatch, timed, 10, isRift, reason)
		check(vCatch.empty == false and vCatch.emptyText == nil, "catch with " .. reason .. " -> not empty")
		check(vCatch.ejected == false and vCatch.ejectedText == nil, "catch with " .. reason .. " -> no extra line")
	end
	local vNilCatch = RiftDebriefView.build(oneRiftCatch, timed, 10, isRift, nil)
	check(vNilCatch.empty == false and vNilCatch.emptyText == nil, "catch with nil -> not empty")
	check(vNilCatch.ejected == false and vNilCatch.ejectedText == nil, "catch with nil -> no extra line")

	-- junk closedBy (number, unknown string, wrong case, boolean, table) -> neutral text, not ejected
	local junkReasons: { any } = { 7, "hits", "Ejected", "unknown", true, {} }
	for _, bad in junkReasons do
		local vBadEmpty = RiftDebriefView.build(nil, timed, 10, isRift, bad)
		check(vBadEmpty.empty == true and vBadEmpty.emptyText == CLOSED, "junk " .. tostring(bad) .. " -> neutral")
		check(vBadEmpty.ejected == false and vBadEmpty.ejectedText == nil, "junk " .. tostring(bad) .. " -> not eject")
		local vBadCatch = RiftDebriefView.build(oneRiftCatch, timed, 10, isRift, bad)
		check(vBadCatch.empty == false and vBadCatch.emptyText == nil, "junk catch " .. tostring(bad) .. " -> ok")
		check(vBadCatch.ejected == false and vBadCatch.ejectedText == nil, "junk catch " .. tostring(bad) .. " -> none")
	end
end

-- junk input: skipped entries, NaN/negative values, name fallback, non-string modifiers
do
	local isRift = riftIds({ GlitchMoth = true })
	local catches = {
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 100),
		{ creatureId = "Nameless", value = 50 },
		"junk",
		nil,
		{ creatureId = "Bad", name = "Bad Value", value = nan },
		{ creatureId = "Neg", name = "Negative", value = -20 },
		{ creatureId = "Modded", name = "Modded", value = 10, modifiers = { "B", "A", 7, nil, "B" } },
	}
	local v = RiftDebriefView.build(catches, anomaly, 64, isRift)
	check(v ~= nil, "junk catches still build")
	check(#v.riftRows == 1 and v.riftRows[1].value == 100, "rift catch kept")
	check(v.otherRows[1].text == "1× Nameless", "missing name -> creatureId")
	check(v.otherRows[2].text == "1× Modded  [A, B, B]", "modifiers sorted and non-strings dropped")
	check(v.otherRows[3].text == "1× Bad Value" and v.otherRows[3].value == 0, "NaN value -> 0")
	check(v.otherRows[4].text == "1× Negative" and v.otherRows[4].value == 0, "negative value -> 0")
end

-- an erroring isRift is treated as false
do
	local function boom(_creatureId: any): boolean
		error("isRift blew up")
	end
	local catches = {
		catch("GlitchMoth", "Glitch Moth", "Anomalous", 100),
		catch("CloudFin", "Cloud Fin", "Common", 50),
	}
	local v = RiftDebriefView.build(catches, anomaly, 64, boom :: any)
	check(v ~= nil, "erroring isRift still builds")
	check(#v.riftRows == 0, "erroring isRift -> no rift catches")
	check(#v.otherRows == 2, "everything falls to other rows")
	check(v.empty == true, "erroring isRift -> empty")
end

if failures > 0 then
	print(("RiftDebriefView: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("RiftDebriefView: %d passed"):format(passed))
