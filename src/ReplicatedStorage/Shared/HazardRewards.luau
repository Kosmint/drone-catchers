--!strict
-- HazardRewards: server-side modifier weight multipliers from active hazards (pure;
-- unit-tested in scripts/tests/HazardRewards.spec.luau).
-- A hazard boosts modifier rolls only when the catch happens inside its active window
-- [t0, t1] (no latency slack) AND inside the hazard's altitude band [bandFrom, bandTo].
local Hazards = require(script.Parent.Config.Hazards)
local HazardSchedule = require(script.Parent.HazardSchedule)

local HazardRewards = {}

-- Weight multipliers for modifier rolls from hazards active at serverElapsed
-- whose band contains the catch altitude. Overlapping boosts take the max.
function HazardRewards.modifierMults(
	events: { HazardSchedule.Event },
	serverElapsed: number,
	altitude: number
): { [string]: number }
	local out: { [string]: number } = {}
	for _, e in events do
		if serverElapsed < e.t0 or serverElapsed > e.t1 then
			continue
		end
		local h = Hazards.byId[e.kind]
		local rewards = if h then h.rewards else nil
		if not h or not rewards then
			continue
		end
		if altitude < h.bandFrom or altitude > h.bandTo then
			continue
		end
		for modifierId, mult in rewards do
			local prev = out[modifierId]
			if prev == nil or mult > prev then
				out[modifierId] = mult
			end
		end
	end
	return out
end

return HazardRewards
