--!strict
-- Unit tests for Shared/Util/Trove (run with lune).
-- Run from the repo root:  lune run scripts/tests/Trove.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Trove = mock.require(mock.Shared.Util.Trove)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- Add returns the same item it was given
do
	local t = Trove.new()
	local item = {}
	check(t:Add(item) == item, "Add returns the same table it was given")

	local fn = function()
		return nil
	end
	check(t:Add(fn) == fn, "Add returns the same function it was given")
end

-- Clean calls added functions once each, last added first
do
	local order: { string } = {}
	local t = Trove.new()
	t:Add(function()
		table.insert(order, "a")
	end)
	t:Add(function()
		table.insert(order, "b")
	end)
	t:Add(function()
		table.insert(order, "c")
	end)
	t:Clean()
	check(#order == 3, "Clean calls every added function")
	check(order[1] == "c" and order[2] == "b" and order[3] == "a", "Clean runs last added first")
end

-- table cleanup: Destroy wins, Disconnect as fallback, self is the item
do
	local t = Trove.new()

	local destroyedSelf = nil
	local withDestroy = {
		Destroy = function(self: any)
			destroyedSelf = self
		end,
	}
	t:Add(withDestroy)

	local disconnectedSelf = nil
	local onlyDisconnect = {
		Disconnect = function(self: any)
			disconnectedSelf = self
		end,
	}
	t:Add(onlyDisconnect)

	local bothDestroyed = false
	local bothDisconnected = false
	local withBoth = {
		Destroy = function()
			bothDestroyed = true
		end,
		Disconnect = function()
			bothDisconnected = true
		end,
	}
	t:Add(withBoth)

	t:Clean()
	check(destroyedSelf == withDestroy, "table with Destroy gets Destroy with itself as self")
	check(disconnectedSelf == onlyDisconnect, "table with only Disconnect gets Disconnect")
	check(bothDestroyed and not bothDisconnected, "table with both gets only Destroy")
end

-- Connect stores the connection the fake signal made, passes fn, and disconnects on Clean
do
	local received: any = nil
	local made: any = nil
	local disconnected = false
	local signal = {
		Connect = function(_self: any, fn: (...any) -> ())
			received = fn
			made = {
				Disconnect = function()
					disconnected = true
				end,
			}
			return made
		end,
	}

	local t = Trove.new()
	local fn = function()
		return nil
	end
	local conn = t:Connect(signal, fn)
	check(conn == made, "Connect returns the connection the fake signal made")
	check(received == fn, "the fake signal received fn")

	t:Clean()
	check(disconnected, "Clean disconnects the stored connection")
end

-- A second Clean calls nothing again; Destroy is the same function as Clean
do
	local count = 0
	local t = Trove.new()
	t:Add(function()
		count += 1
	end)
	t:Clean()
	check(count == 1, "first Clean calls the item once")
	t:Clean()
	check(count == 1, "second Clean calls nothing again")
	check(Trove.Destroy == Trove.Clean, "Destroy is the same function as Clean")
end

-- Extend: the parent cleans items added to the child
do
	local t = Trove.new()
	local child = t:Extend()
	local count = 0
	child:Add(function()
		count += 1
	end)
	t:Clean()
	check(count == 1, "parent Clean cleans items added to the child trove")
end

-- A cleanup function that errors does not stop the others
do
	local ran: { string } = {}
	local t = Trove.new()
	t:Add(function()
		table.insert(ran, "first")
	end)
	t:Add(function()
		error("boom")
	end)
	t:Add(function()
		table.insert(ran, "third")
	end)
	t:Clean()
	check(#ran == 2, "the two non-erroring cleanups still run")
	check(ran[1] == "third" and ran[2] == "first", "cleanup continues past the erroring item")
end

-- Items added during a Clean are not cleaned in the same pass, but by the next
do
	local t = Trove.new()
	local count = 0
	t:Add(function()
		t:Add(function()
			count += 1
		end)
	end)
	t:Clean()
	check(count == 0, "item added during Clean is not cleaned in that pass")
	t:Clean()
	check(count == 1, "item added during Clean is cleaned by the next Clean")
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("Trove: all tests passed")
