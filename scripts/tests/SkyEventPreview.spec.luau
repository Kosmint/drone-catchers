--!strict
-- Unit tests for Shared/SkyEventPreview (Studio-only fake sky event; run with lune).
-- Run from the repo root:  lune run scripts/tests/SkyEventPreview.spec.luau

local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local SkyEvents = mock.require(mock.Shared.Config.SkyEvents)
local Chapters = mock.require(mock.Shared.Config.Chapters)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- mocks
local isStudio = true
local attribute: any = nil
local env = {
	game = {
		GetService = function(_self: any, name: string): any
			if name == "RunService" then
				return {
					IsStudio = function()
						return isStudio
					end,
				}
			end
			error("unexpected service " .. name)
		end,
	},
	workspace = {
		GetAttribute = function(_self: any, name: string): any
			if name == "SkyEventPreview" then
				return attribute
			end
			return nil
		end,
	},
	script = mock.Shared.SkyEventPreview,
	require = mock.require,
	type = type,
	error = error,
}

local path = "src/ReplicatedStorage/Shared/SkyEventPreview.luau"
if not fs.isFile(path) then
	path = "../../" .. path
end
local chunk = luau.load(luau.compile(fs.readFile(path)), {
	debugName = path,
	environment = env,
	injectGlobals = false,
})
local Preview = chunk()

local list = SkyEvents.list
check(#list >= 2, "at least two sky events exist")
local evA, evB = list[1], list[2]
local function expectedZone(ev: any): string
	return ev.zones[1] or Chapters.get(ev.chapter).zones[1].id
end

-- 1. outside Studio
do
	isStudio = false
	attribute = evA.id
	check(Preview.occurrence(100) == nil, "outside Studio -> nil even with attribute set")
	isStudio = true
end

-- 2. invalid attribute values
do
	attribute = evA.id
	local p0 = Preview.occurrence(100)
	check(p0 ~= nil and p0.startsAt == 100, "valid id starts at now=100")
	for label, v in { ["unset"] = false, ["number"] = 5, ["table"] = {}, ["unknown id"] = "NoSuchEvent" } do
		attribute = if v == false then nil else v
		check(Preview.occurrence(110) == nil, label .. " -> nil")
		-- cache cleared: a valid id now starts fresh at the new now
		attribute = evA.id
		local p = Preview.occurrence(120)
		check(p ~= nil and p.startsAt == 120, label .. " clears the cache (fresh startsAt)")
		Preview.occurrence(120)
	end
	attribute = nil
	Preview.occurrence(130)
end

-- 3. valid id shape
do
	attribute = evA.id
	local now = 1000
	local p = Preview.occurrence(now)
	check(p ~= nil, "valid id -> occurrence")
	if p then
		check(p.id == evA.id, "occurrence id")
		check(p.chapter == evA.chapter, "occurrence chapter")
		check(p.zone == expectedZone(evA), "occurrence zone is first event zone / chapter first zone")
		check(p.startsAt == now, "startsAt == now")
		check(p.endsAt == now + evA.minutes.min * 60, "endsAt == now + min minutes")
		check(p.window == -1, "window == -1")
	end
	attribute = nil
	Preview.occurrence(1)
end

-- 4. caching and restart
do
	attribute = evA.id
	local first = Preview.occurrence(500)
	assert(first, "occurrence")
	local endsAt = first.endsAt
	local mid = Preview.occurrence(500 + 10)
	check(mid ~= nil and mid.startsAt == 500, "same id before endsAt keeps startsAt")
	local last = Preview.occurrence(endsAt - 1)
	check(last ~= nil and last.startsAt == 500, "one second before endsAt still cached")
	local atEnd = Preview.occurrence(endsAt)
	check(atEnd ~= nil and atEnd.startsAt == endsAt, "at endsAt restarts at new now")
	local after = Preview.occurrence(endsAt + 999)
	check(after ~= nil and after.startsAt == endsAt + 999, "after endsAt of restarted run, restarts again")
end

-- 5. switching id
do
	attribute = evA.id
	local a = Preview.occurrence(2000)
	attribute = evB.id
	local b = Preview.occurrence(2010)
	check(a ~= nil and b ~= nil and b.id == evB.id, "switching id gives new event id")
	check(b ~= nil and b.startsAt == 2010, "switching id starts fresh at new now")
	check(b ~= nil and b.zone == expectedZone(evB), "switched event zone")
end

-- 6. fallback to chapter's first zone when the event has no zones
do
	local saved = evA.zones
	evA.zones = {}
	attribute = nil
	Preview.occurrence(1)
	attribute = evA.id
	local p = Preview.occurrence(3000)
	check(p ~= nil and p.zone == Chapters.get(evA.chapter).zones[1].id, "no zones -> chapter first zone")
	evA.zones = saved
end

if failures > 0 then
	print(("SkyEventPreview: %d failure(s), %d passed"):format(failures, passed))
	process.exit(1)
end
print(("SkyEventPreview: %d passed"):format(passed))
