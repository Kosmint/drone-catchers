--!strict
-- PlotRules (Stage 5 #189): pure plot helpers shared by BaseService and the client (no Roblox
-- instance APIs). Plots run along +X: index i sits at Base.plotOrigin + ((i-1) * plotSpacing, 0, 0).
-- Unit tests: scripts/tests/PlotRules.spec.luau (run with lune).
local Base = require(script.Parent.Config.Base)

local PlotRules = {}

-- centre of plot `index` (1..Base.maxPlots)
function PlotRules.origin(index: number): Vector3
	return Base.plotOrigin + Vector3.new((index - 1) * Base.plotSpacing, 0, 0)
end

-- lowest index 1..maxPlots that has no owner, or nil when every plot is taken
function PlotRules.firstFree(owners: { [number]: any }, maxPlots: number?): number?
	for i = 1, maxPlots or Base.maxPlots do
		if owners[i] == nil then
			return i
		end
	end
	return nil
end

-- a "PlotIndex" attribute value as a valid plot index, else nil
function PlotRules.index(value: unknown): number?
	if typeof(value) ~= "number" then
		return nil
	end
	local n = value :: number
	if n ~= n or n % 1 ~= 0 or n < 1 or n > Base.maxPlots then
		return nil
	end
	return n
end

-- plot index whose area contains world position `pos` (nearest centre along X), or nil when it
-- is further than half a spacing from every plot (e.g. in FlightSpace)
function PlotRules.indexAt(pos: Vector3): number?
	local rel = pos - Base.plotOrigin
	local half = Base.plotSpacing / 2
	if math.abs(rel.Z) > half then
		return nil
	end
	local i = math.floor(rel.X / Base.plotSpacing + 0.5) + 1
	if i < 1 or i > Base.maxPlots then
		return nil
	end
	return i
end

return PlotRules
