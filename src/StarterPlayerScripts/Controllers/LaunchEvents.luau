--!strict
-- LaunchEvents: client-side launch sequence signals (Stage 4 contract #150). ExpeditionController
-- drives the state machine base -> console -> countdown -> minigame -> ignition -> ascent ->
-- separation -> flight and fires these; the Stage 4 helper modules listen (they never drive it):
--   ConsoleOpened()                       launch console UI opened (#156)
--   ChapterChosen(chapterId)              the player pressed LAUNCH (#156 or the base button)
--   Countdown(n)                          3, 2, 1 (#152 FX)
--   MinigameStart({ speed, timeout, startedAt })   startedAt = os.clock() (#153 UI)
--   MinigamePressed(pressAt)              the UI reports the press, seconds after startedAt
--   MinigameResult(grade)                 "Perfect" | "Good" | "Bad", decided by the server
--   Ignition()                            engines fire (#152)
--   AscentStart(rocket: Model?, seconds)  the rocket climbs (#154 camera, #155 debris)
--   AscentProgress(alpha)                 0..1 each frame of the ascent
--   Separation()                          upper stage pops, the drone slides out (#154)
--   Deployed()                            flight begins
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signal = require(ReplicatedStorage.Shared.Util.Signal)

local LaunchEvents = {}

LaunchEvents.ConsoleOpened = Signal.new()
LaunchEvents.ChapterChosen = Signal.new() -- (chapterId: number)
LaunchEvents.Countdown = Signal.new() -- (n: number)
LaunchEvents.MinigameStart = Signal.new() -- ({ speed: number, timeout: number, startedAt: number })
LaunchEvents.MinigamePressed = Signal.new() -- (pressAt: number)
LaunchEvents.MinigameResult = Signal.new() -- (grade: string)
LaunchEvents.Ignition = Signal.new()
LaunchEvents.AscentStart = Signal.new() -- (rocket: Model?, seconds: number)
LaunchEvents.AscentProgress = Signal.new() -- (alpha: number)
LaunchEvents.Separation = Signal.new()
LaunchEvents.Deployed = Signal.new()

return LaunchEvents
