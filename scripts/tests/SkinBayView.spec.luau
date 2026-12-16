--!strict
-- Shared/SkinBayView (Stage 12 #622), run with lune:
--   lune run scripts/tests/SkinBayView.spec.luau
-- Card states, labels, no fake Robux button, readable reasons.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Skins = mock.require(Shared.Config.Skins)
local SkinBayView = mock.require(Shared.SkinBayView)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local function data(coins: number, owned: { [string]: boolean }?, eq: { rocket: string, drone: string }?): any
	local o: { [string]: boolean } = { Default = true }
	for k, v in owned or {} do
		o[k] = v
	end
	return { coins = coins, skins = { owned = o, equipped = eq or { rocket = "Default", drone = "Default" } } }
end

local function find(cards: { any }, id: string): any
	for _, c in cards do
		if c.id == id then
			return c
		end
	end
	return nil
end

local rockets = SkinBayView.cards(data(0), "rocket")
check(rockets[1].id == "Default" and rockets[1].state == "equipped", "Default first and equipped")
check(#rockets == #Skins.byKind.rocket + 1, "every rocket skin has a card")
local sunset = find(rockets, "SunsetStripes")
check(sunset.state == "buy" and sunset.enabled == false, "coin skin without coins: buy, disabled")
check(sunset.hint == "Needs 25K coins", "hint says the short price")
check(sunset.label == "BUY  25K", "label says the short price")
check(find(SkinBayView.cards(data(24999), "rocket"), "SunsetStripes").enabled == false, "one coin short: disabled")
check(find(SkinBayView.cards(data(25000), "rocket"), "SunsetStripes").enabled, "coin skin with coins: enabled")

local mint = find(SkinBayView.cards(data(15000), "drone"), "MintScout")
check(mint.enabled and mint.label == "BUY  15K", "15,000 coin skin with coins: BUY  15K")
local mintShort = find(SkinBayView.cards(data(14999), "drone"), "MintScout")
check(not mintShort.enabled and mintShort.hint == "Needs 15K coins", "15,000 coin skin one short: hint 15K")

-- a Robux skin with a real id but off sale stays COMING SOON; once on sale it can be bought (#730).
-- Both states are forced here, so the check holds whatever Config/Monetization ships.
do
	local Monetization = mock.require(Shared.Config.Monetization)
	local key = Skins.byId.CometChaser.source.product
	local entry = Monetization.byKey[key]
	check(entry ~= nil and entry.id > 0, "CometChaser product has an id")
	local saved = entry.onSale
	entry.onSale = false
	local comet = find(SkinBayView.cards(data(0), "rocket"), "CometChaser")
	check(
		comet.state == "soon" and comet.enabled == false and comet.action == "none",
		"off-sale Robux skin: COMING SOON, no action"
	)
	check(comet.label:find("COMING SOON") ~= nil, "label says COMING SOON")
	entry.onSale = true
	local onSale = find(SkinBayView.cards(data(0), "rocket"), "CometChaser")
	check(onSale.state == "robux" and onSale.label:find("BUY") ~= nil, "on-sale Robux skin: BUY")
	check(onSale.action == "robux" and onSale.enabled == true, "on-sale Robux skin: robux action, enabled")
	check(SkinBayView.productId(Skins.byId.CometChaser) == entry.id, "productId of an on-sale skin")
	local owned = find(SkinBayView.cards(data(0, { CometChaser = true }), "rocket"), "CometChaser")
	check(owned.action == "equip", "owned Robux skin: equip, not buy again")
	entry.onSale = false
	check(SkinBayView.productId(Skins.byId.CometChaser) == nil, "no productId while off sale")
	entry.onSale = saved
	check(SkinBayView.productId(Skins.byId.SunsetStripes) == nil, "no productId for a coin skin")
end
local nw = find(rockets, "NullWalker")
check(nw.state == "locked" and nw.action == "none" and nw.hint:find("Achievement") ~= nil, "achievement hint")
local aur = find(SkinBayView.cards(data(0), "drone"), "Aurora")
check(aur.hint:find("Aurora Night") ~= nil, "event hint names the event")

local d2 = data(0, { SunsetStripes = true }, { rocket = "SunsetStripes", drone = "Default" })
local r2 = SkinBayView.cards(d2, "rocket")
check(find(r2, "SunsetStripes").state == "equipped", "equipped card")
check(find(r2, "Default").state == "owned" and find(r2, "Default").action == "equip", "Default can be re-equipped")
check(r2[2].id == "SunsetStripes", "owned skins sort before locked ones")
check(find(SkinBayView.cards(d2, "drone"), "SunsetStripes") == nil, "no cross-kind cards")

check(SkinBayView.cards(nil, "drone")[1].state == "equipped", "no data does not crash")
for _, r in { "not_ready", "bad", "no_data", "unknown", "wrong_kind", "not_owned", "not_for_coins", "owned", "coins" } do
	check(SkinBayView.reasonText(r) ~= "Try again.", "reason " .. r .. " has its own message")
end
check(SkinBayView.reasonText(nil) == "Try again.", "nil reason falls back")

-- effectChips (#697)
do
	local slotRank: { [string]: number } = { flame = 1, beam = 2, trail = 3, capture = 4, sound = 5 }
	local slotLabel: { [string]: string } = {
		flame = "Flame",
		beam = "Beam",
		trail = "Trail",
		capture = "Pop",
		sound = "Sound",
	}

	local function checkChips(skin: any, expectDefault: boolean)
		local chips = SkinBayView.effectChips(skin)
		check(#chips >= 1, skin.id .. " (" .. skin.kind .. ") returns >= 1 chip")
		local allowed = Skins.SLOTS[skin.kind]
		local prevRank = 0
		for _, chip in chips do
			check(allowed[chip.slot] == true, skin.id .. " chip slot allowed: " .. tostring(chip.slot))
			local r = slotRank[chip.slot] or 99
			check(r > prevRank, skin.id .. " chip order stable at " .. tostring(chip.slot))
			prevRank = r
			check(chip.label == slotLabel[chip.slot], skin.id .. " chip label matches " .. tostring(chip.slot))
			local presetId = if expectDefault then Skins.DEFAULTS[skin.kind][chip.slot] else skin.effects[chip.slot]
			local preset = Skins.PRESETS[chip.slot][presetId]
			local matches = preset ~= nil
				and chip.color == preset.color
				and chip.accent == preset.accent
				and chip.style == preset.style
			check(matches, skin.id .. " chip preset matches Config/Skins for " .. tostring(chip.slot))
		end
	end

	for _, skin in Skins.list do
		checkChips(skin, false)
		-- calling twice returns the exact same order
		local a, b = SkinBayView.effectChips(skin), SkinBayView.effectChips(skin)
		check(#a == #b, skin.id .. " chip count deterministic")
		for i = 1, #a do
			check(a[i].slot == b[i].slot, skin.id .. " chip slot deterministic at " .. tostring(i))
		end
	end

	-- non-Default skin omits slots set to Default
	local sampleTint = Skins.list[1].tint
	local partial = SkinBayView.effectChips({
		id = "PartialTest",
		kind = "rocket",
		name = "Partial",
		blurb = "",
		source = { kind = "coins", cost = 1 },
		tint = sampleTint,
		effects = { flame = "Sunset", trail = "Default" },
	})
	check(#partial == 1 and partial[1].slot == "flame", "non-Default skin excludes Default preset slots")

	-- Default skins return all default presets for their kind (both direct call and card)
	for _, kind in { "rocket", "drone" } do
		local defSkin = {
			id = Skins.DEFAULT_ID,
			kind = kind,
			name = "Standard",
			blurb = "The classic look",
			source = { kind = "default" },
			tint = sampleTint,
			effects = {},
		}
		checkChips(defSkin, true)
		local expectedCount = 0
		for _ in Skins.SLOTS[kind] do
			expectedCount += 1
		end
		local card = SkinBayView.cards(data(0), kind)[1]
		check(#card.chips == expectedCount, "Default " .. kind .. " card has all default preset chips")
	end
end

-- preview is carried into every card (nil or an rbxassetid string)
for _, kind in { "rocket", "drone" } do
	for _, c in SkinBayView.cards(data(0), kind) do
		local src = if c.id == Skins.DEFAULT_ID then Skins.DEFAULT_PREVIEW[kind] else Skins.byId[c.id].preview
		check(c.preview == src, "card " .. c.id .. " carries preview")
	end
end

print(`SkinBayView: {passed} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
