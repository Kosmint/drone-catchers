--!strict
-- PurchaseNoticeController (#769): tells the buyer what a purchase did (a toast, works with the
-- Shop closed). The text comes from Shared/PurchaseNotice; the server fires PurchaseGranted only
-- after the receipt is recorded.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local PurchaseNotice = require(Shared.PurchaseNotice)
local HUDController = require(script.Parent.HUDController)

local PurchaseNoticeController = {}

function PurchaseNoticeController.start()
	Net.on("PurchaseGranted", function(payload: unknown)
		if type(payload) ~= "table" then
			return
		end
		local info = payload :: { key: unknown, equipped: unknown }
		local text = PurchaseNotice.message(info.key, info.equipped)
		if text ~= nil then
			HUDController.toast(text, nil, true)
		end
	end)
end

return PurchaseNoticeController
