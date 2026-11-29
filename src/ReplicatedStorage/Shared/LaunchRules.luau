--!strict
-- LaunchRules: the timing mini-game, shared by the client UI and the server (contract #150;
-- plan/00_GAME_DESIGN.md §3.3). Pure; unit-tested in scripts/tests/LaunchRules.spec.luau.
-- The server always grades (serverGrade); the client only reports when it pressed.
local Rocket = require(script.Parent.Config.Rocket)

export type Grade = "Perfect" | "Good" | "Bad"
export type Params = { speed: number, timeout: number }

local LaunchRules = {}

local M = Rocket.minigame

-- bar speed (cycles/s) for a chapter: grows slightly per chapter
function LaunchRules.params(chapter: number): Params
	return { speed = M.baseSpeed + M.perChapter * math.max(0, chapter - 1), timeout = M.timeout }
end

-- marker position 0..1 at t seconds after the bar started: a triangle wave 0 -> 1 -> 0
function LaunchRules.barPosition(t: number, speed: number): number
	local phase = (math.max(0, t) * speed) % 1
	return if phase < 0.5 then phase * 2 else 2 - phase * 2
end

-- grade of a marker position (the sweet spot is in the middle of the bar)
function LaunchRules.gradeAt(pos: number): Grade
	local d = math.abs(pos - 0.5)
	if d <= M.sweetWidth / 2 then
		return "Perfect"
	elseif d <= M.goodWidth / 2 then
		return "Good"
	end
	return "Bad"
end

-- Server grade for a reported press. pressAt = seconds after the bar started (client), nil =
-- no press; serverElapsed = the server's own seconds since it told the client to start.
-- Implausible reports are clamped to "Good" (never a failed launch, never a free Perfect).
function LaunchRules.serverGrade(pressAt: number?, serverElapsed: number, params: Params): Grade
	if type(pressAt) ~= "number" or pressAt ~= pressAt then
		return "Good"
	end
	if pressAt < M.minPress or pressAt > params.timeout then
		return "Good"
	end
	local lag = serverElapsed - pressAt
	if lag < -0.2 or lag > M.clockSlack + 0.5 then
		-- the report arrives after the press (+ latency), never before it
		return "Good"
	end
	return LaunchRules.gradeAt(LaunchRules.barPosition(pressAt, params.speed))
end

return LaunchRules
