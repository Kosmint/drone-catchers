--!strict
-- SecretSpawns (Stage 11 #602): puts a Secret creature (Config/Secrets, Shared/SecretRules) into a
-- run. Pure, no Roblox services; covered by scripts/tests/SecretSpawns.spec.luau (run with lune).
--
-- The server rolls ONCE per run at launch (ExpeditionService.onRequestLaunch), with its own sky-event
-- snapshot, its own luck and its own Random; the client never sends anything for it. A hit becomes a
-- `Secret` that the server keeps in the run and sends in the launch reply (`secret`), so the client
-- can show it. The spawn plan itself (SpawnGen) stays seed-deterministic and unchanged: the secret is
-- one extra spawn with its own id (ID), outside every other id range:
--   SpawnGen ids < EventSpawns.ID_OFFSET (100000) < EventSpawns.MAX_ID (101000) < ID (150001)
--   < Rifts.ID_OFFSET (200000).
-- The server only accepts a catch of ID when it planned one for this run (canCatch), once.
--
--   roll(chapter, plan, events, at, luck, rng, force) -> (Secret?, rolled)
--   place(secret, plan)                               -> SpawnGen.Spawn? (nil: its zone left the plan)
--   canCatch(secret, plan, id, caught)                -> (Spawn?, reason?)
--   fromReply(value)                                  -> Secret? (client: a clean copy, else nil)
--   isSecretId(id)                                    -> boolean
--   rollAllowed(lastRollAt, now)                      -> boolean (ROLL_GAP between eligible rolls)

local Shared = script.Parent
local Secrets = require(Shared.Config.Secrets)
local SecretRules = require(Shared.SecretRules)
local SkyEventRules = require(Shared.SkyEventRules)
local SkyEventSchedule = require(Shared.SkyEventSchedule)
local SpawnGen = require(Shared.SpawnGen)

-- What the server keeps in the run and sends in the launch reply. The height is a fraction of the
-- zone's spawn band (`v`), so both sides place it inside the zone of their final plan even after the
-- launch grade or ascent debris changed the max altitude.
export type Secret = {
	id: number, -- always SecretSpawns.ID
	creature: string, -- Config/Secrets id (= Config/Creatures id)
	zone: string,
	x: number, -- studs on the flight plane (relative to origin), |x| <= X_RANGE
	v: number, -- 0..1 height inside the zone's spawn band
	phase: number, -- 0..2 pi
}

local SecretSpawns = {}

SecretSpawns.ID = 150001
-- the secret spawns within this many studs of the lane centre (the drone deploys at x = 0), so a
-- player who reaches its zone has a fair chance to see it (the flight band is +-170 studs wide)
SecretSpawns.X_RANGE = 80

local TWO_PI = math.pi * 2

local function finite(n: any): boolean
	return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function zoneOf(plan: any, zoneId: string): SpawnGen.ZonePlan?
	if type(plan) ~= "table" or type(plan.zones) ~= "table" then
		return nil
	end
	for _, zp in plan.zones do
		if type(zp) == "table" and zp.zone == zoneId then
			return zp
		end
	end
	return nil
end

-- one rng draw in [0, 1); a bad or throwing rng gives 0.5 (only used for the position)
local function unit(rng: () -> number): number
	local ok, v = pcall(rng)
	if ok and finite(v) and v >= 0 and v < 1 then
		return v
	end
	return 0.5
end

-- Seconds between two eligible rolls for one player (#606 review). The launch cooldown counts from
-- the launch, and a run can end at once, so without this a modified client could read the launch
-- reply, abort a run without a secret and reroll every 10-20 s. An honest flight that reaches the
-- secret's zone takes longer than this, so a normal player never notices it.
SecretSpawns.ROLL_GAP = 90

-- May this player roll again? `lastRollAt` = os.clock() of their last eligible roll (nil = none
-- yet), `now` = os.clock(). Junk lastRollAt counts as none.
function SecretSpawns.rollAllowed(lastRollAt: number?, now: number): boolean
	if type(lastRollAt) ~= "number" or lastRollAt ~= lastRollAt then
		return true
	end
	return now - lastRollAt >= SecretSpawns.ROLL_GAP
end

function SecretSpawns.isSecretId(id: any): boolean
	return id == SecretSpawns.ID
end

-- The run's secret roll. `chapter` = the run's chapter, `plan` = its SpawnGen plan at launch (the
-- planned route: a zone missing from it can't be reached, so there is no roll), `events` = the
-- server's sky-event snapshot (SkyEventRules.snapshot / SkyEventSchedule occurrences, plus QA
-- forced ones), `at` = os.time() at launch, `luck` = the run's server-side luck, `rng` = server
-- rng in [0, 1), `force` = QA: an eligible roll always hits.
-- Returns the secret on a hit (else nil) and `rolled` = an eligible roll happened (the caller
-- uses up a QA force only then). Never more than one secret: one roll for the chapter's one secret.
function SecretSpawns.roll(
	chapter: number,
	plan: SpawnGen.Plan,
	events: { SkyEventSchedule.Occurrence },
	at: number,
	luck: number?,
	rng: () -> number,
	force: boolean?
): (Secret?, boolean)
	local secret = Secrets.byChapter[chapter]
	if not secret or type(events) ~= "table" or type(rng) ~= "function" then
		return nil, false
	end
	if not zoneOf(plan, secret.zone) then
		return nil, false -- the route never reaches the secret's zone
	end
	local activeIds: { string } = {}
	for _, o in SkyEventRules.activeIn(events, secret.zone, at) do
		table.insert(activeIds, o.id)
	end
	local id = SecretRules.eligible(chapter, secret.zone, activeIds)
	if not id then
		return nil, false
	end
	if force ~= true and not SecretRules.roll(id, luck, rng) then
		return nil, true
	end
	local x = (unit(rng) * 2 - 1) * SecretSpawns.X_RANGE
	local v = unit(rng)
	local phase = unit(rng) * TWO_PI
	return { id = SecretSpawns.ID, creature = id, zone = secret.zone, x = x, v = v, phase = phase }, true
end

-- The secret as a spawn of `plan` (same shape as a SpawnGen spawn; index 0 = in no zone queue, so a
-- catch never refills one), or nil when there is none or its zone is not in this plan.
function SecretSpawns.place(secret: Secret?, plan: SpawnGen.Plan): SpawnGen.Spawn?
	if not secret then
		return nil
	end
	local zp = zoneOf(plan, secret.zone)
	if not zp then
		return nil
	end
	return {
		id = secret.id,
		creature = secret.creature,
		zone = secret.zone,
		index = 0,
		group = secret.id, -- never shared with another spawn (no swarm burst)
		slot = 1,
		x = secret.x,
		y = zp.from + (zp.to - zp.from) * math.clamp(secret.v, 0, 1),
		phase = secret.phase,
	}
end

-- Server check for a catch report of spawn `id`. `secret` = the run's own roll result (never client
-- data), `plan` = the run's current plan, `caught` = the run's caught set. Returns the spawn, or nil
-- and "gone": no secret planned this run, another id, already caught, or its zone left the plan.
-- The usual catch checks (reach, resist gap, cargo, ...) still apply after.
function SecretSpawns.canCatch(
	secret: Secret?,
	plan: SpawnGen.Plan,
	id: number,
	caught: { [number]: boolean }
): (SpawnGen.Spawn?, string?)
	if not secret or not SecretSpawns.isSecretId(id) or secret.id ~= id then
		return nil, "gone"
	end
	if caught[id] then
		return nil, "gone"
	end
	local spawn = SecretSpawns.place(secret, plan)
	if not spawn then
		return nil, "gone"
	end
	return spawn, nil
end

-- Client: a clean copy of the launch reply's `secret`, or nil for anything malformed. Display only:
-- the server checks every catch against its own copy.
function SecretSpawns.fromReply(value: any): Secret?
	if type(value) ~= "table" or not SecretSpawns.isSecretId(value.id) then
		return nil
	end
	local def = if type(value.creature) == "string" then Secrets.byId[value.creature] else nil
	if not def or value.zone ~= def.zone then
		return nil
	end
	if not finite(value.x) or math.abs(value.x) > SecretSpawns.X_RANGE then
		return nil
	end
	if not finite(value.v) or value.v < 0 or value.v > 1 or not finite(value.phase) then
		return nil
	end
	return {
		id = SecretSpawns.ID,
		creature = def.id,
		zone = def.zone,
		x = value.x,
		v = value.v,
		phase = value.phase,
	}
end

return SecretSpawns
