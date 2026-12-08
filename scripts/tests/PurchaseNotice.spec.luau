--!strict
-- Unit tests for Shared/PurchaseNotice (#769). Run: lune run scripts/tests/PurchaseNotice.spec.luau
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local P = mock.require(mock.Shared.PurchaseNotice)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print(`FAIL: {msg}`)
	end
end

local eqMsg = P.message("Pet1", true)
check(eqMsg ~= nil and string.find(eqMsg, "Nimbus is now your buddy!", 1, true) ~= nil, "equipped text")
local fullMsg = P.message("Pet1", false)
check(fullMsg ~= nil and string.find(fullMsg, "Nimbus is in your Storage", 1, true) ~= nil, "storage text")
check(fullMsg ~= nil and string.find(fullMsg, "+ BUDDY", 1, true) ~= nil, "storage text names + BUDDY")
local nilEq = P.message("Pet1", nil)
check(nilEq == fullMsg, "missing equipped counts as not equipped")
check(P.message("NoSuchKey", true) == nil, "unknown key")
check(P.message(5, true) == nil, "non-string key")
check(P.message("Pet2", true) ~= nil, "second pet")

local skinId = (mock.require(mock.Shared.Config.Skins)).list[1].id
local skinMsg = P.message("skin:" .. skinId, nil)
check(skinMsg ~= nil and string.find(skinMsg, "press EQUIP", 1, true) ~= nil, "skin text")
check(P.message("skin:NoSuchSkin", nil) == nil, "unknown skin")
check(P.potionHint({ potions = { Luck = 1 } }) == P.POTION_HINT, "potion hint")
check(P.potionHint({ coins = 5 }) == nil and P.potionHint({ potions = {} }) == nil, "no potion, no hint")
check(P.potionHint(nil) == nil, "potion hint non-table")
check(P.titleHint({ title = "X" }) == P.TITLE_HINT and P.titleHint({ coins = 1 }) == nil, "title hint")

print(`PurchaseNotice: {passed} passed, {failures} failed`)
process.exit(if failures == 0 then 0 else 1)
