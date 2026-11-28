--!strict
-- HazardEvents: the Stage 3 contract between hazard systems (client only, #58).
-- HazardClient drives these from the run's deterministic schedule (Shared/HazardSchedule);
-- each hazard module (WindGust #61, Lightning #62, Meteors #63, ...) listens for its kind,
-- draws it, and reports a hit through HazardClient.hit(event) when the drone is hit.
--
--   Telegraph(event)  : warning starts (event.warnAt): show streaks / flicker / banner, Mood Tension
--   Strike(event)     : dangerous window starts (event.t0): bolt, push, meteor fall, Mood Danger
--   Ended(event)      : window over (event.t1): clean up
--   NearMiss(event)   : a module decided the drone was close but not hit (shockwave, thump)
--   HullChanged(hull, hullMax, event?) : server confirmed a hit (or the run started)
--
-- Listeners never block: keep handlers short, spawn your own effects.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.Shared
local Signal = require(Shared.Util.Signal)
local HazardSchedule = require(Shared.HazardSchedule)

export type Event = HazardSchedule.Event

local HazardEvents = {}

HazardEvents.Telegraph = Signal.new() -- (event: Event)
HazardEvents.Strike = Signal.new() -- (event: Event)
HazardEvents.Ended = Signal.new() -- (event: Event)
HazardEvents.NearMiss = Signal.new() -- (event: Event)
HazardEvents.HullChanged = Signal.new() -- (hull: number, hullMax: number, event: Event?)

return HazardEvents
