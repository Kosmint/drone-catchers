--!strict
-- Unit tests for Shared/PlotRules (run with lune).
-- Run from the repo root:  lune run scripts/tests/PlotRules.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")
local roblox = require("@lune/roblox")
local Vector3 = roblox.Vector3

local mock = MockShared.create()
local Shared = mock.Shared
local Base = mock.require(Shared.Config.Base)
local PlotRules = mock.require(Shared.PlotRules)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- origin: index 1 at plotOrigin, then +plotSpacing along X
check(PlotRules.origin(1) == Base.plotOrigin, "plot 1 sits at plotOrigin")
check(PlotRules.origin(2) == Base.plotOrigin + Vector3.new(Base.plotSpacing, 0, 0), "plot 2 one spacing along +X")
check(PlotRules.origin(Base.maxPlots).X == Base.plotOrigin.X + (Base.maxPlots - 1) * Base.plotSpacing, "last plot X")
check(Base.plotSpacing == 400 and Base.plotOrigin == Vector3.new(0, 0, 0), "contract: plot i at x = (i-1) * 400")
-- plots stay far from FlightSpace (X 20000)
check(PlotRules.origin(Base.maxPlots).X + Base.plotSpacing < 20000 - 1000, "plots far from FlightSpace")

-- firstFree
check(PlotRules.firstFree({}) == 1, "empty -> 1")
check(PlotRules.firstFree({ [1] = true, [2] = true }) == 3, "1,2 taken -> 3")
check(PlotRules.firstFree({ [1] = true, [3] = true }) == 2, "gap reused -> 2")
local full = {}
for i = 1, Base.maxPlots do
	full[i] = true
end
check(PlotRules.firstFree(full) == nil, "full -> nil")
check(PlotRules.firstFree({ [1] = true }, 1) == nil, "custom max")

-- index (attribute validation)
check(PlotRules.index(1) == 1, "index 1")
check(PlotRules.index(Base.maxPlots) == Base.maxPlots, "index max")
check(PlotRules.index(0) == nil, "index 0 invalid")
check(PlotRules.index(Base.maxPlots + 1) == nil, "index > max invalid")
check(PlotRules.index(1.5) == nil, "fraction invalid")
check(PlotRules.index(0 / 0) == nil, "NaN invalid")
check(PlotRules.index("1") == nil, "string invalid")
check(PlotRules.index(nil) == nil, "nil invalid")

-- indexAt
check(PlotRules.indexAt(Vector3.new(0, 5, 0)) == 1, "centre of plot 1")
check(PlotRules.indexAt(Vector3.new(190, 5, 30)) == 1, "edge of plot 1")
check(PlotRules.indexAt(Vector3.new(210, 5, 0)) == 2, "edge of plot 2")
check(PlotRules.indexAt(Vector3.new(400, 0, 0)) == 2, "centre of plot 2")
check(PlotRules.indexAt(Vector3.new(-300, 0, 0)) == nil, "left of plot 1")
check(PlotRules.indexAt(Vector3.new(20000, 100, 0)) == nil, "FlightSpace is no plot")
check(PlotRules.indexAt(Vector3.new(0, 0, 500)) == nil, "far along Z")

if failures > 0 then
	print(("PlotRules.spec: %d failure(s)"):format(failures))
	process.exit(1)
end
print("PlotRules.spec: all passed")
