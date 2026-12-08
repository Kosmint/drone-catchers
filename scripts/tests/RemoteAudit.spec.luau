--!strict
-- Checks that plan/qa/remote-audit.md lists exactly the client->server remotes in Shared/Net.luau
-- (an entry with `rate`). Run from the repo root:  lune run scripts/tests/RemoteAudit.spec.luau
local fs = require("@lune/fs")
local process = require("@lune/process")

local net = fs.readFile("src/ReplicatedStorage/Shared/Net.luau")
local doc = fs.readFile("plan/qa/remote-audit.md")

local failures = 0
local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

local inNet: { [string]: boolean } = {}
local count = 0
for line in string.gmatch(net, "[^\n]+") do
	local name = string.match(line, '^%s+(%a+) = { kind = "%a+", rate = ')
	if name then
		inNet[name] = true
		count += 1
	end
end
check(count > 0, "found no client->server remotes in Net.luau")

local inDoc: { [string]: boolean } = {}
local rows = 0
for line in string.gmatch(doc, "[^\n]+") do
	local name = string.match(line, "^| %d+ | (%a+) |")
	if name then
		inDoc[name] = true
		rows += 1
	end
end

for name in inNet do
	check(inDoc[name] == true, "remote not in the audit table: " .. name)
end
for name in inDoc do
	check(inNet[name] == true, "audit row without a remote in Net.luau: " .. name)
end
check(rows == count, `audit rows ({rows}) ~= client->server remotes ({count})`)

if failures > 0 then
	print(`{failures} failure(s)`)
	process.exit(1)
end
print(`RemoteAudit.spec: ok ({count} remotes)`)
