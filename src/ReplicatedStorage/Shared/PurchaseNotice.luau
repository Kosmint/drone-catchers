--!strict
-- PurchaseNotice (#769): the short message a buyer sees after the server granted a product
-- (PurchaseGranted). Pure: key (+ whether a pet was auto-equipped) -> text, nil when a product has
-- no message yet (potions, coins, skins come in a follow-up). Covered by
-- scripts/tests/PurchaseNotice.spec.luau.

local Shared = script.Parent
local Monetization = require(Shared.Config.Monetization)
local ShopCopy = require(Shared.ShopCopy)
local Skins = require(Shared.Config.Skins)

local PurchaseNotice = {}

-- Hints shown once after a reward that needs a follow-up step (#773).
PurchaseNotice.POTION_HINT = "Tap the bottle button (top left) and press USE."
PurchaseNotice.TITLE_HINT = "Equip it on the Achievements board."

-- POTION_HINT when the reward holds at least one potion, else nil.
function PurchaseNotice.potionHint(reward: unknown): string?
	if type(reward) ~= "table" then
		return nil
	end
	local potions = (reward :: any).potions
	if type(potions) == "table" and next(potions) ~= nil then
		return PurchaseNotice.POTION_HINT
	end
	return nil
end

-- TITLE_HINT when the reward holds a title, else nil.
function PurchaseNotice.titleHint(reward: unknown): string?
	if type(reward) == "table" and type((reward :: any).title) == "string" then
		return PurchaseNotice.TITLE_HINT
	end
	return nil
end

function PurchaseNotice.message(key: unknown, equipped: unknown): string?
	if type(key) ~= "string" then
		return nil
	end
	-- "skin:<id>": a skin unlocked outside the shop (achievement tier, sky event)
	if string.sub(key, 1, 5) == "skin:" then
		local skin = Skins.byId[string.sub(key, 6)]
		if skin == nil then
			return nil
		end
		return `New skin: {skin.name}! Open the Skin Bay and press EQUIP.`
	end
	local entry = Monetization.byKey[key]
	if entry == nil then
		return nil
	end
	local pet = ShopCopy.petInfo(entry)
	if pet ~= nil then
		if equipped == true then
			if pet.bonusText ~= "" then
				return `{pet.name} is now your buddy! It follows you: {pet.bonusText}.`
			end
			return `{pet.name} is now your buddy! It follows you.`
		end
		return `{pet.name} is in your Storage. Open Storage and tap + BUDDY to bring it along.`
	end
	return nil
end

return PurchaseNotice
