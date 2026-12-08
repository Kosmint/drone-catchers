--!strict
-- PurchaseNotice (#769): the short message a buyer sees after the server granted a product
-- (PurchaseGranted). Pure: key (+ whether a pet was auto-equipped) -> text, nil when a product has
-- no message yet (potions, coins, skins come in a follow-up). Covered by
-- scripts/tests/PurchaseNotice.spec.luau.

local Shared = script.Parent
local Monetization = require(Shared.Config.Monetization)
local ShopCopy = require(Shared.ShopCopy)

local PurchaseNotice = {}

function PurchaseNotice.message(key: unknown, equipped: unknown): string?
	if type(key) ~= "string" then
		return nil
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
