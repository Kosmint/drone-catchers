--!strict
-- Unit tests for Shared/Config/ShopIcons, run with lune:
--   lune run scripts/tests/ShopIcons.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Monetization = mock.require(Shared.Config.Monetization)
local ShopIcons = mock.require(Shared.Config.ShopIcons)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local keys: { [string]: boolean } = {}
for _, entry in Monetization.list do
	keys[entry.key] = true
end

local seen: { [string]: string } = {}
for key, id in ShopIcons do
	check(keys[key] == true, "icon key exists in Monetization: " .. key)
	check(string.match(id, "^rbxassetid://%d+$") ~= nil, "icon id format: " .. key)
	check(seen[id] == nil, "icon id is unique: " .. key)
	seen[id] = key
end
for key in keys do
	check(ShopIcons[key] ~= nil, "Monetization key has an icon: " .. key)
end

print(string.format("ShopIcons.spec: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
