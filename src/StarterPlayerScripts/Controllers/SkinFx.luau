--!strict
-- SkinFx (Stage 12 #622): which cosmetic presets a player's launch / drone draws with. Reads the
-- server-set Player attributes SkinRocket / SkinDrone (so other players' launches show them too)
-- and, for the local player, falls back to the profile until the attribute arrives. Presets come
-- from SkinRules.effectsFor (Default for any slot the skin leaves out). Cosmetic only.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Skins = require(Shared.Config.Skins)
local SkinRules = require(Shared.SkinRules)
local DataController = require(script.Parent.DataController)

local SkinFx = {}

local ATTR = { rocket = "SkinRocket", drone = "SkinDrone" }

function SkinFx.skinId(player: Player?, kind: "rocket" | "drone"): string
	if player then
		local raw = player:GetAttribute(ATTR[kind])
		if type(raw) == "string" and Skins.byId[raw] then
			return raw
		end
		if player == Players.LocalPlayer then
			local data = DataController.get()
			local eq = if data and data.skins then data.skins.equipped else nil
			local id = if eq then eq[kind] else nil
			if type(id) == "string" and Skins.byId[id] then
				return id
			end
		end
	end
	return Skins.DEFAULT_ID
end

function SkinFx.presets(player: Player?, kind: "rocket" | "drone"): { [string]: Skins.Preset }
	return SkinRules.effectsFor(kind, SkinFx.skinId(player, kind))
end

function SkinFx.presetsForUserId(userId: any, kind: "rocket" | "drone"): { [string]: Skins.Preset }
	local p = if type(userId) == "number" then Players:GetPlayerByUserId(userId) else nil
	return SkinFx.presets(p, kind)
end

-- true when the preset is the plain Default one (callers keep their own look then)
function SkinFx.isDefault(slot: string, preset: Skins.Preset?): boolean
	local presets: { [string]: { [string]: Skins.Preset } } = Skins.PRESETS :: any
	return preset == nil or preset == presets[slot].Default
end

return SkinFx
