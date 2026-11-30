--!strict
-- SettingsService: server-authoritative profile settings updates (Stage 3, #139).
-- Validates client requests via Guard and writes only the known keys
-- (musicVolume, sfxVolume, shake, launchAlerts) into DataService.get(player).settings.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Net = require(Shared.Net)
local Guard = require(Shared.Util.Guard)
local DataService = require(script.Parent.DataService)

local ALLOWED_KEYS: { [string]: boolean } = {
	musicVolume = true,
	sfxVolume = true,
	shake = true,
	launchAlerts = true,
}

local SettingsService = {}

type UpdateResult = { ok: boolean, reason: string? }

local function handleUpdateSetting(player: Player, key: unknown, value: unknown): UpdateResult
	if not Guard.oneOf(key, ALLOWED_KEYS) then
		return { ok = false, reason = "bad" }
	end

	local k = key :: string
	local data = DataService.get(player)
	if not data then
		return { ok = false, reason = "no_data" }
	end

	if k == "shake" then
		if not Guard.boolean(value) then
			return { ok = false, reason = "bad" }
		end
		data.settings.shake = value :: boolean
	elseif k == "launchAlerts" then
		if not Guard.boolean(value) then
			return { ok = false, reason = "bad" }
		end
		data.settings.launchAlerts = value :: boolean
	elseif k == "musicVolume" then
		if not Guard.number(value, 0, 1) then
			return { ok = false, reason = "bad" }
		end
		data.settings.musicVolume = math.clamp(math.round((value :: number) * 100) / 100, 0, 1)
	elseif k == "sfxVolume" then
		if not Guard.number(value, 0, 1) then
			return { ok = false, reason = "bad" }
		end
		data.settings.sfxVolume = math.clamp(math.round((value :: number) * 100) / 100, 0, 1)
	else
		return { ok = false, reason = "bad" }
	end

	DataService.changed(player, "settings")
	return { ok = true }
end

function SettingsService.init()
	Net.on("UpdateSetting", handleUpdateSetting)
end

return SettingsService
