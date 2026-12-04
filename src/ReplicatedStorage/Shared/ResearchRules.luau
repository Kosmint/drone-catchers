--!strict
-- ResearchRules (Stage 7 #266): pure Research Station maths shared by the server (authority) and
-- the client (panel). No instances. Covered by scripts/tests/ResearchRules.spec.luau.
--   data.research = { done = { [nodeId] = true }, active = { { id, endsAt }, ... } } (os.time())
--   (#273: a list, max slots(data) jobs; old saves were false | { id, endsAt }, see Types.reconcile)
--   slots(data)            -> 1 + ExpansionRules.researchSlots (Lab Wing)
--   jobs(data) / job(data, id) -> running jobs (unknown ids / duplicates ignored)
--   status(data, id, now)  -> "done" | "active" | "ready" | "locked" | "pending"
--   canStart(data, id, now) -> { ok, reason?, cost?, seconds? }  (busy = all slots full, running = same node)
--   remaining(data, id, now) / isFinished(data, id, now) -> per job
--   effects(data)          -> totals, capped (Config/Research.caps)
--   droneStats / sellMult / incomeMult / offlineCapSeconds: how the effects feed the existing maths
--   speedUp(...)           -> hook for the Research potion (#260): halves the remaining time

local Shared = script.Parent
local BoostRules = require(Shared.BoostRules)
local Research = require(Shared.Config.Research)
local ExpansionRules = require(Shared.ExpansionRules)

export type Totals = { [string]: number }
export type Job = { id: string, endsAt: number }
export type StartResult = { ok: boolean, reason: string?, cost: number?, seconds: number? }

local ResearchRules = {}

local function num(v: any): number
	return if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then v else 0
end

local function doneOf(data: any): { [string]: boolean }
	local r = if type(data) == "table" then data.research else nil
	local d = if type(r) == "table" then r.done else nil
	return if type(d) == "table" then d else {}
end

-- Research slots: 1 + the Lab Wing bonus.
function ResearchRules.slots(data: any): number
	return 1 + ExpansionRules.researchSlots(data)
end

-- The running jobs, in order. Entries for unknown ids, junk entries and duplicates are skipped.
function ResearchRules.jobs(data: any): { Job }
	local r = if type(data) == "table" then data.research else nil
	local a = if type(r) == "table" then r.active else nil
	local out: { Job } = {}
	if type(a) ~= "table" then
		return out
	end
	local seen: { [string]: boolean } = {}
	for _, j in a do
		if type(j) == "table" and type(j.id) == "string" and Research.byId[j.id] ~= nil and not seen[j.id] then
			seen[j.id] = true
			table.insert(out, { id = j.id, endsAt = num(j.endsAt) })
		end
	end
	return out
end

function ResearchRules.job(data: any, id: string): Job?
	for _, j in ResearchRules.jobs(data) do
		if j.id == id then
			return j
		end
	end
	return nil
end

-- Seconds left on job `id` (0 when it isn't running or is finished).
function ResearchRules.remaining(data: any, id: string, now: number): number
	local j = ResearchRules.job(data, id)
	if not j then
		return 0
	end
	return math.max(0, j.endsAt - now)
end

function ResearchRules.isFinished(data: any, id: string, now: number): boolean
	local j = ResearchRules.job(data, id)
	return j ~= nil and j.endsAt <= now
end

function ResearchRules.status(data: any, id: string, _now: number?): string
	local node = Research.byId[id]
	if not node then
		return "locked"
	end
	if doneOf(data)[id] then
		return "done"
	end
	if ResearchRules.job(data, id) then
		return "active"
	end
	if node.pending then
		return "pending"
	end
	local done = doneOf(data)
	for _, req in node.requires do
		if not done[req] then
			return "locked"
		end
	end
	return "ready"
end

-- Job length with the researchTime boost (BoostRules.researchTimeMult): never below 1 s.
function ResearchRules.effectiveSeconds(baseSeconds: number, totals: BoostRules.Totals?): number
	local mult = if totals then BoostRules.researchTimeMult(totals) else 1
	return math.max(1, math.floor(baseSeconds * mult + 0.5))
end

function ResearchRules.canStart(data: any, id: string, now: number): StartResult
	local node = Research.byId[id]
	if not node then
		return { ok = false, reason = "unknown" }
	end
	local st = ResearchRules.status(data, id, now)
	if st == "done" then
		return { ok = false, reason = "done" }
	elseif st == "pending" then
		return { ok = false, reason = "soon" }
	elseif st == "locked" then
		return { ok = false, reason = "locked" }
	elseif st == "active" then
		return { ok = false, reason = "running" }
	end
	if #ResearchRules.jobs(data) >= ResearchRules.slots(data) then
		return { ok = false, reason = "busy" }
	end
	local coins = if type(data) == "table" then num(data.coins) else 0
	if coins < node.cost then
		return { ok = false, reason = "coins", cost = node.cost }
	end
	return { ok = true, cost = node.cost, seconds = node.seconds }
end

-- Totals of every finished research, each key capped (Config/Research.caps).
function ResearchRules.effects(data: any): Totals
	local out: Totals = {}
	local done = doneOf(data)
	for _, node in Research.nodes do
		if done[node.id] and not node.pending then
			out[node.effect.key] = (out[node.effect.key] or 0) + node.effect.value
		end
	end
	for key, v in out do
		local cap = Research.caps[key]
		if cap and v > cap then
			out[key] = cap
		end
	end
	return out
end

local function more(t: Totals, key: string): number
	return 1 + (t[key] or 0)
end

-- Effective drone stats with research applied (on top of Stats.drone / BoostRules.droneStats).
function ResearchRules.droneStats(base: { [string]: number }, t: Totals): { [string]: number }
	local out = table.clone(base)
	if out.battery then
		out.battery *= more(t, "battery")
	end
	if out.beamRange then
		out.beamRange *= more(t, "beamRange")
	end
	if out.scanner then
		out.scanner *= more(t, "scanner")
	end
	if out.armor then
		out.armor += math.floor(t.armor or 0)
	end
	return out
end

function ResearchRules.sellMult(t: Totals): number
	return more(t, "sellMult")
end

function ResearchRules.incomeMult(t: Totals): number
	return more(t, "incomeMult")
end

-- Seconds added to the offline earnings cap.
function ResearchRules.offlineCapAdd(t: Totals): number
	return t.offlineCap or 0
end

-- Evolution Lab / Potion Brewery hooks (those systems multiply their timers by these).
function ResearchRules.evolveTimeMult(data: any): number
	return math.max(0.1, 1 + (ResearchRules.rawEffect(data, "evolveTime")))
end

function ResearchRules.brewTimeMult(data: any): number
	return math.max(0.1, 1 + (ResearchRules.rawEffect(data, "brewTime")))
end

-- Sum of a key over finished nodes, including `pending` ones (their systems read it later).
function ResearchRules.rawEffect(data: any, key: string): number
	local done = doneOf(data)
	local sum = 0
	for _, node in Research.nodes do
		if done[node.id] and node.effect.key == key then
			sum += node.effect.value
		end
	end
	return sum
end

-- Research potion hook (#260): the running jobs with `fraction` of each one's remaining time
-- removed. Empty when nothing is running.
function ResearchRules.speedUp(data: any, now: number, fraction: number): { Job }
	local f = math.clamp(num(fraction), 0, 1)
	local out: { Job } = {}
	for _, j in ResearchRules.jobs(data) do
		local left = math.max(0, j.endsAt - now)
		table.insert(out, { id = j.id, endsAt = now + left * (1 - f) })
	end
	return out
end

return ResearchRules
