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
check(sunset.hint:find("25000") ~= nil, "hint says the price")
check(find(SkinBayView.cards(data(25000), "rocket"), "SunsetStripes").enabled, "coin skin with coins: enabled")

local comet = find(rockets, "CometChaser")
check(comet.state == "soon" and comet.enabled == false and comet.action == "none", "Robux skin: COMING SOON, no action")
check(comet.label:find("COMING SOON") ~= nil, "label says COMING SOON")
-- a Robux skin with a real id but off sale stays COMING SOON; once on sale it shows as premium
do
	local Monetization = mock.require(Shared.Config.Monetization)
	local key = Skins.byId.CometChaser.source.product
	local entry = Monetization.byKey[key]
	check(entry ~= nil and entry.id > 0 and entry.onSale ~= true, "CometChaser product has an id and is off sale")
	local saved = entry.onSale
	entry.onSale = true
	local onSale = find(SkinBayView.cards(data(0), "rocket"), "CometChaser")
	check(onSale.state == "robux" and onSale.label:find("PREMIUM") ~= nil, "on-sale Robux skin: PREMIUM")
	entry.onSale = saved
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

print(`SkinBayView: {passed} passed, {failures} failed`)
if failures > 0 then
	process.exit(1)
end
