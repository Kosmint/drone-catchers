--!strict
-- AssetPreloadController: warms the content cache in the background so the Collection Book,
-- Catch Card, aquarium, buddy and Evolution Lab show creature models without pop-in, and the
-- first flight's sky is ready. Never blocks anything; failures only warn once.

local ContentProvider = game:GetService("ContentProvider")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SkyArt = require(Shared.Config.SkyArt)
local SkyEventArt = require(Shared.Config.SkyEventArt)

local FOLDER_TIMEOUT = 30
local ASSET_PREFIX = "rbxassetid://"

local AssetPreloadController = {}

local started = false

-- Collect every "rbxassetid://" string found anywhere in a config table.
local function collectIds(value: any, out: { string }, seen: { [any]: boolean })
	if typeof(value) == "string" then
		if string.sub(value, 1, #ASSET_PREFIX) == ASSET_PREFIX then
			table.insert(out, value)
		end
	elseif typeof(value) == "table" then
		if seen[value] then
			return
		end
		seen[value] = true
		for _, v in value do
			collectIds(v, out, seen)
		end
	end
end

local function preload(label: string, list: { any })
	local ok, err = pcall(function()
		ContentProvider:PreloadAsync(list)
	end)
	if not ok then
		warn("[AssetPreload] " .. label .. " failed: " .. tostring(err))
	end
end

function AssetPreloadController.start()
	if started then
		return
	end
	started = true

	task.defer(function()
		local assets = ReplicatedStorage:WaitForChild("Assets", FOLDER_TIMEOUT)
		local creatures = assets and assets:WaitForChild("Creatures", FOLDER_TIMEOUT)
		if creatures then
			preload("creatures", { creatures })
		else
			warn("[AssetPreload] ReplicatedStorage.Assets.Creatures not found; skipping creature preload")
		end

		local ids: { string } = {}
		local seen: { [any]: boolean } = {}
		collectIds(SkyArt, ids, seen)
		collectIds(SkyEventArt, ids, seen)
		if #ids > 0 then
			task.wait()
			preload("sky art", ids)
		end
	end)
end

return AssetPreloadController
