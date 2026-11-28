--!strict
-- Mood: who wants which intensity right now (plan/00_GAME_DESIGN.md §8; Stage 3 contract #58).
-- Any system asks for a mood under its own source name; the highest active request wins
-- (Danger > Tension > Calm). A Triumph stinger overrides everything for a few seconds.
-- This module only aggregates requests (pure, client-side state, unit-tested in
-- scripts/tests/Mood.spec.luau). MoodController (#59) calls evaluate() every frame,
-- applies hysteresis + effects (music, colour, vignette) and fires its own Changed signal.
--
--   Mood.request("Lightning", "Danger", 2)   -- for 2 s (nil = until released)
--   Mood.release("Lightning")
--   Mood.triumph(4)                           -- Legendary+ catch
--   local state, triumph = Mood.evaluate(os.clock())
local Mood = {}

export type State = "Calm" | "Tension" | "Danger"

local RANK: { [State]: number } = { Calm = 0, Tension = 1, Danger = 2 }
Mood.RANK = RANK

type Request = { state: State, untilT: number? }

local requests: { [string]: Request } = {}
local triumphUntil = -math.huge

-- now defaults to os.clock(); tests pass their own clock
function Mood.request(source: string, state: State, seconds: number?, now: number?)
	local t = now or os.clock()
	requests[source] = { state = state, untilT = if seconds then t + seconds else nil }
end

function Mood.release(source: string)
	requests[source] = nil
end

function Mood.triumph(seconds: number?, now: number?)
	local t = now or os.clock()
	triumphUntil = math.max(triumphUntil, t + (seconds or 4))
end

-- (winning state, triumph active?). Expired requests are dropped here.
function Mood.evaluate(now: number?): (State, boolean)
	local t = now or os.clock()
	local best: State = "Calm"
	for source, r in requests do
		local untilT = r.untilT
		if untilT and t > untilT then
			requests[source] = nil
		elseif RANK[r.state] > RANK[best] then
			best = r.state
		end
	end
	return best, t <= triumphUntil
end

-- Which sources currently ask for something (debug overlay / tests).
function Mood.sources(): { [string]: State }
	local out: { [string]: State } = {}
	for source, r in requests do
		out[source] = r.state
	end
	return out
end

-- Run end: forget everything so the next run starts calm.
function Mood.reset()
	table.clear(requests)
	triumphUntil = -math.huge
end

return Mood
