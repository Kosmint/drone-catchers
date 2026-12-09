--!strict
-- PotionRules (Stage 7): pure potion maths shared by the server (PotionService, the run snapshot,
-- income) and the client (HUD row / panel). No instances; time is passed in (`now` = os.time()),
-- so it is covered by scripts/tests/PotionRules.spec.luau.
--
-- data.potions = { owned = { [id] = count }, active = { [id] = { endsAt: number?, runsLeft: number? } } }
--   * time potions: `endsAt` (unix seconds) so the clock keeps running offline;
--     using another one extends `endsAt` (stacks duration, never strength)
--   * run potions: `runsLeft`; each launch uses one run

local Shared = script.Parent
local Potions = require(Shared.Config.Potions)

export type Active = { endsAt: number?, runsLeft: number? }
export type PotionData = { owned: { [string]: number }, active: { [string]: Active } }
export type Effects = { [string]: number } -- stat -> multiplier (only stats with an active potion)
export type Entry = { id: string, secondsLeft: number?, runsLeft: number? }

local PotionRules = {}

local function validCount(v: any): number?
	if type(v) == "number" and v == v and v >= 1 and v < 1e9 then
		return math.floor(v)
	end
	return nil
end

local function maxSecondsOf(def: Potions.Def): number
	return (def :: any).maxStackSeconds or Potions.maxStackSeconds
end

local function maxRunsOf(def: Potions.Def): number
	return (def :: any).maxRuns or Potions.maxRuns
end

-- Make loaded data safe: converts old plain-number actives (= endsAt), drops unknown ids and junk.
function PotionRules.normalize(potions: any): PotionData
	local owned: { [string]: number } = {}
	local active: { [string]: Active } = {}
	if type(potions) == "table" then
		if type(potions.owned) == "table" then
			for id, n in potions.owned do
				local count = validCount(n)
				-- unknown ids stay: a potion removed from the config must not wipe stock
				if type(id) == "string" and count then
					owned[id] = count
				end
			end
		end
		if type(potions.active) == "table" then
			for id, a in potions.active do
				local def = if type(id) == "string" then Potions.byId[id] else nil
				if def then
					local e: any = a
					if type(a) == "number" then
						e = { endsAt = a }
					end
					if type(e) == "table" then
						if def.seconds and type(e.endsAt) == "number" and e.endsAt == e.endsAt then
							active[id] = { endsAt = e.endsAt }
						elseif def.runs and validCount(e.runsLeft) then
							active[id] = { runsLeft = math.min(validCount(e.runsLeft) :: number, maxRunsOf(def)) }
						end
					end
				end
			end
		end
	end
	return { owned = owned, active = active }
end

-- Replace the contents of `potions` with the normalized version (keeps the same table identity).
-- Time potions above the ceiling are clamped down to it (needs `now`; os.time() when omitted).
function PotionRules.normalizeInPlace(potions: any, now: number?)
	local clean = PotionRules.normalize(potions)
	local t = now or os.time()
	for id, a in clean.active do
		local def = Potions.byId[id]
		if def and def.seconds and a.endsAt then
			a.endsAt = math.min(a.endsAt, t + maxSecondsOf(def))
		end
	end
	for k in potions do
		potions[k] = nil
	end
	potions.owned = clean.owned
	potions.active = clean.active
end

local function expired(def: Potions.Def, a: any, now: number): boolean
	if type(a) ~= "table" then
		return true -- junk entry (old plain-number save): never index it
	end
	if def.seconds then
		return a.endsAt == nil or a.endsAt <= now
	end
	return (a.runsLeft or 0) <= 0
end

-- Remove expired buffs. True when something was removed.
function PotionRules.prune(potions: PotionData, now: number): boolean
	local changed = false
	for id, a in potions.active do
		local def = Potions.byId[id]
		if not def or expired(def, a, now) then
			potions.active[id] = nil
			changed = true
		end
	end
	return changed
end

-- The id of a running potion with the same stat as `id` but a different id (nil when none).
-- Only that other potion would count; the new one would burn out for nothing.
function PotionRules.otherRunning(potions: PotionData, id: string, now: number): string?
	local def = Potions.byId[id]
	if not def or def.once then
		return nil
	end
	for _, o in Potions.list do
		if o.id ~= id and o.stat == def.stat and not o.once and o.available then
			local a = potions.active[o.id]
			if a and not expired(o, a, now) then
				return o.id
			end
		end
	end
	return nil
end

-- Why using `id` now would be refused (ignores stock): "otherRunning", "max" or nil. Changes nothing,
-- so the panel can grey a button with the same answer the server will give.
function PotionRules.blockReason(potions: PotionData, id: string, now: number): string?
	local def = Potions.byId[id]
	if not def then
		return nil
	end
	if PotionRules.otherRunning(potions, id, now) then
		return "otherRunning"
	end
	local cur0: Active? = potions.active[id]
	if cur0 and expired(def, cur0, now) then
		cur0 = nil
	end
	if def.seconds then
		local base = if cur0 and cur0.endsAt and cur0.endsAt > now then cur0.endsAt else now
		if base + def.seconds - now > maxSecondsOf(def) then
			return "max"
		end
	elseif def.runs then
		if ((cur0 and cur0.runsLeft) or 0) + def.runs > maxRunsOf(def) then
			return "max"
		end
	end
	return nil
end

-- Use one owned potion: (true) or (false, reason). Reasons: "unknown", "none", "unavailable",
-- "otherRunning" (another potion of the same stat is running), "max" (would pass the stacking
-- ceiling: nothing is spent). Nothing changes on a refusal.
function PotionRules.use(potions: PotionData, id: string, now: number): (boolean, string?)
	local def = Potions.byId[id]
	if not def then
		return false, "unknown"
	end
	if (potions.owned[id] or 0) < 1 then
		return false, "none"
	end
	if not def.available then
		return false, "unavailable"
	end
	PotionRules.prune(potions, now)
	local blocked = PotionRules.blockReason(potions, id, now)
	if blocked then
		return false, blocked
	end
	local left = (potions.owned[id] or 0) - 1
	if left > 0 then
		potions.owned[id] = left
	else
		potions.owned[id] = nil
	end
	if def.seconds then
		local cur = potions.active[id]
		local base = if cur and cur.endsAt and cur.endsAt > now then cur.endsAt else now
		potions.active[id] = { endsAt = base + def.seconds }
	elseif def.runs then
		local cur = potions.active[id]
		potions.active[id] = { runsLeft = ((cur and cur.runsLeft) or 0) + def.runs }
	end
	return true, nil
end

function PotionRules.give(potions: PotionData, id: string, count: number): boolean
	if not Potions.byId[id] or not validCount(count) then
		return false
	end
	potions.owned[id] = math.min((potions.owned[id] or 0) + math.floor(count), 1e9)
	return true
end

-- Multiplier per stat from the buffs running at `now`. Two potions of one stat do not stack:
-- the strongest counts.
function PotionRules.effects(potions: PotionData?, now: number): Effects
	local out: Effects = {}
	if not potions then
		return out
	end
	for id, a in potions.active do
		local def = Potions.byId[id]
		if def and def.available and not def.once and not expired(def, a, now) then
			out[def.stat] = math.max(out[def.stat] or 1, def.mult)
		end
	end
	return out
end

-- Ids of the run-based buffs a launch is about to use (call before consumeRun).
function PotionRules.runIds(potions: PotionData): { string }
	local out = {}
	for id, a in potions.active do
		local def = Potions.byId[id]
		if def and def.runs and type(a) == "table" then
			table.insert(out, id)
		end
	end
	return out
end

-- Give back one run of each id (a launch that never flew).
function PotionRules.refundRuns(potions: PotionData, ids: { string })
	for _, id in ids do
		local def = Potions.byId[id]
		if def and def.runs then
			local cur = potions.active[id]
			potions.active[id] = { runsLeft = ((cur and cur.runsLeft) or 0) + 1 }
		end
	end
end

-- A launch uses one run of every run-based buff (call after snapshotting `effects`).
-- True when something changed.
function PotionRules.consumeRun(potions: PotionData): boolean
	local changed = false
	for id, a in potions.active do
		local def = Potions.byId[id]
		if def and def.runs and type(a) == "table" then
			local left = (a.runsLeft or 0) - 1
			if left > 0 then
				potions.active[id] = { runsLeft = left }
			else
				potions.active[id] = nil
			end
			changed = true
		end
	end
	return changed
end

-- The running time buff of `stat` with the strongest multiplier: (mult, endsAt); (1, nil) when
-- none. For offline income: the clock may run out while the player is away.
function PotionRules.timedBoost(potions: any, stat: string, now: number): (number, number?)
	local bestMult: number, bestEnds: number? = 1, nil
	if type(potions) ~= "table" or type(potions.active) ~= "table" then
		return bestMult, bestEnds
	end
	for id, a in potions.active do
		local def = if type(id) == "string" then Potions.byId[id] else nil
		if def and def.available and def.seconds and def.stat == stat and not expired(def, a, now) then
			if def.mult > bestMult then
				bestMult, bestEnds = def.mult, a.endsAt
			end
		end
	end
	return bestMult, bestEnds
end

-- Running buffs for the HUD row, in config order.
function PotionRules.entries(potions: PotionData?, now: number): { Entry }
	local out: { Entry } = {}
	if not potions then
		return out
	end
	for _, def in Potions.list do
		local a = potions.active[def.id]
		if a and not expired(def, a, now) then
			table.insert(out, {
				id = def.id,
				secondsLeft = if def.seconds and a.endsAt then a.endsAt - now else nil,
				runsLeft = if def.runs then a.runsLeft else nil,
			})
		end
	end
	return out
end

-- Owned potions for the panel, in config order.
function PotionRules.ownedList(potions: PotionData?): { { id: string, count: number } }
	local out = {}
	if potions then
		for _, def in Potions.list do
			local n = potions.owned[def.id]
			if n and n > 0 then
				table.insert(out, { id = def.id, count = n })
			end
		end
	end
	return out
end

-- multiplier for one stat (1 when no potion)
function PotionRules.mult(effects: Effects, stat: string): number
	return effects[stat] or 1
end

return PotionRules
