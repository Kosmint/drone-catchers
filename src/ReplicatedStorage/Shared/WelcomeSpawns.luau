--!strict
-- WelcomeSpawns (#856): a few calm Common creatures right next to the deploy point, so a brand-new
-- player has something to catch before they can steer. SpawnGen places every other creature at a
-- random point of its whole zone band, which left half of the new-player flights with nothing in
-- beam range for the first 10 s.
--
-- Only while GentleStart is active: the server decides it from the profile at launch, keeps it on
-- the run and sends it in the launch reply (`welcome`), so SpawnGen.build gives both sides the same
-- plan. The creatures are normal plan entries (catch validation, cargo and value as always). Without
-- the flag nothing here runs and the plan is the one SpawnGen always built.
--
--   ID_BASE = 90_000               creature i gets id ID_BASE + i (fixed: the plan's last id depends on the
--                                  final max altitude, which the client may not know yet)
--   add(plan, nextGroup)           puts the creatures at the front of the deploy zone's queue
--   hoverY() -> number             altitude where a drone that nobody steers comes to rest
-- Reads no Roblox services; covered by scripts/tests/WelcomeSpawns.spec.luau.

local Shared = script.Parent
local Balance = require(Shared.Config.Balance)
local Creatures = require(Shared.Config.Creatures)

local WelcomeSpawns = {}

-- Fixed id base: below EventSpawns.ID_OFFSET (100_000) and inside the server's id checks. Plan ids
-- stay far below it (a few hundred), so nothing collides.
WelcomeSpawns.ID_BASE = 90_000

-- own Random stream: the rest of the plan keeps its draws
local SALT = 856_001

-- behaviours that stay where they are put: no fleeing, hiding or chasing, no swarm
local CALM = { Drifter = true, Caller = true }

-- Offsets from the resting drone, in studs: `side` 1 = the first creature's side (random per run),
-- -1 = the other one. Beside the drone, because the tutorial card covers the middle of the screen
-- from about 8 studs above it (PC) or 11 studs below it (phone). The Scout Drone's beam reaches
-- 23 studs: the first two are in reach at once, the third may need a small move.
type Slot = { side: number, x: { number }, y: { number } }
WelcomeSpawns.SLOTS = {
	{ side = 1, x = { 9, 13 }, y = { -3, 3 } },
	{ side = -1, x = { 12, 17 }, y = { 1, 5 } },
	{ side = 1, x = { 19, 24 }, y = { -7, -3 } },
} :: { Slot }
WelcomeSpawns.MAX_DRIFT = 0.5 -- studs/s, always toward the drone's side of the sky
local EDGE = 2 -- studs inside the zone band

-- The rocket drops the drone at deployAltitude with deploySpeed; drag stops it after v / drag studs.
function WelcomeSpawns.hoverY(): number
	local F = Balance.flight
	return F.deployAltitude + F.deploySpeed / F.drag
end

-- plan: SpawnGen.Plan (typed any: SpawnGen requires this module). nextGroup = the first
-- unused group number of the plan (only used to tell groups apart inside one queue).
function WelcomeSpawns.add(plan: any, nextGroup: number)
	local hover = WelcomeSpawns.hoverY()
	local zp: any = nil
	for _, z in plan.zones do
		if z.from <= hover then
			zp = z -- zones go up: the last one that starts below the drone is the drone's zone
		end
	end
	if not zp then
		return
	end
	local pool: { Creatures.Creature } = {}
	local inZone: { Creatures.Creature }? = Creatures.byZone[zp.zone]
	if not inZone then
		return
	end
	for _, c in inZone do
		if c.rarity == "Common" and c.condition == nil and CALM[c.behavior] then
			table.insert(pool, c)
		end
	end
	if #pool == 0 then
		return -- a zone without a calm Common creature (Chapter 2 starts in one)
	end

	local rng = Random.new(plan.seed + SALT)
	local side = if rng:NextInteger(0, 1) == 0 then -1 else 1
	local first = rng:NextInteger(0, #pool - 1)
	local n = #WelcomeSpawns.SLOTS
	for _, s in zp.queue do
		s.index += n
	end
	for i, slot in WelcomeSpawns.SLOTS do
		local dir = side * slot.side
		local s = {
			id = WelcomeSpawns.ID_BASE + i,
			creature = pool[(first + i - 1) % #pool + 1].id, -- mixed kinds, not three of the same
			zone = zp.zone,
			index = i,
			group = nextGroup + i - 1,
			slot = 1,
			x = dir * rng:NextNumber(slot.x[1], slot.x[2]),
			y = math.clamp(hover + rng:NextNumber(slot.y[1], slot.y[2]), zp.from + EDGE, zp.to - EDGE),
			phase = rng:NextNumber(0, math.pi * 2),
			drift = -dir * rng:NextNumber(0.1, WelcomeSpawns.MAX_DRIFT),
		}
		table.insert(zp.queue, i, s)
		plan.byId[s.id] = s
	end
	zp.active += n -- extra creatures: the zone's own ones are all still out at deploy
end

return WelcomeSpawns
