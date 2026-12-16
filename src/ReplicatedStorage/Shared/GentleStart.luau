--!strict
-- GentleStart (#748): pure rules for the new-player safety net. A brand-new player must not lose
-- the first flights: until the tutorial's Catch3 step is done, or for the first FLIGHTS flights
-- (whichever lasts longer, but never past MAX_FLIGHTS saved flights, so a client that never reports
-- its tutorial progress can't keep it on forever), the server gives the run extra hull, battery and creatures per zone.
-- The values go through the normal launch reply (stats, countMult, welcome), so the client sends
-- nothing new. More creatures per zone doesn't put one near the player, so an active GentleStart also
-- turns on Shared/WelcomeSpawns (#856). Reads no Roblox services; covered by scripts/tests/GentleStart.spec.luau.
--
--   isActive(data) -> boolean   data = the player profile (reads tutorial + stats only)
--   apply(stats, countMult) -> countMult   raises stats.armor / stats.battery in place

local GentleStart = {}

GentleStart.FLIGHTS = 2 -- flights always protected
GentleStart.MAX_FLIGHTS = 10 -- hard end, from the server-saved stats.totalRuns only
GentleStart.MIN_HULL = 3 -- hits the drone survives at least (Scout Drone starts at 1)
GentleStart.BATTERY_MULT = 1.25
GentleStart.COUNT_MULT = 1.3 -- creatures per zone (SpawnGen caps it at 1.3)
GentleStart.CATCH_STEP = 3 -- Catch3 is the 3rd tutorial step: done when tutorial.step >= 3

local function num(v: any): number
	return if type(v) == "number" and v == v then v else 0
end

function GentleStart.isActive(data: any): boolean
	if type(data) ~= "table" then
		return false
	end
	local st = data.stats
	local runs = if type(st) == "table" then num(st.totalRuns) else 0
	if runs < GentleStart.FLIGHTS then
		return true
	end
	if runs >= GentleStart.MAX_FLIGHTS then
		return false
	end
	local t = data.tutorial
	if type(t) ~= "table" or t.started ~= true or t.done == true or t.skipped == true then
		return false
	end
	return num(t.step) < GentleStart.CATCH_STEP
end

function GentleStart.apply(stats: { armor: number, battery: number }, countMult: number): number
	stats.armor = math.max(stats.armor, GentleStart.MIN_HULL)
	stats.battery *= GentleStart.BATTERY_MULT
	return math.max(countMult, GentleStart.COUNT_MULT)
end

return GentleStart
