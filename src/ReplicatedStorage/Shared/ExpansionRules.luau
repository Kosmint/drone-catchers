--!strict
-- ExpansionRules (Stage 7 #270): pure base-expansion helpers shared by the server
-- (ExpansionService, CreatureService / EconomyService slot + storage reads) and the client (deed
-- card). Everything is derived from the owned flags `data.base.expansions[id] == true`; stored
-- numbers are never trusted. Covered by scripts/tests/ExpansionRules.spec.luau.
--   * owned(data, id) / ownedList(data)
--   * nextId(data): the next expansion in order not owned yet (nil = all owned)
--   * validateBuy(data, id, bestAltitudeOk) -> ok, reason
--       reasons: unknown, owned, requires, locked, coins, busy (busy is the service's, see below)
--   * slotBonus(data) / slotsFor(data): boost slots (habitat.slots + bonus, clamped to Boosts max)
--   * raiseBaseSlots(data): lifts a saved habitat.slots below Boosts.slots.start up to it (load)
--   * storageBonus(data) (includes keptStorage), researchSlots(data), offlineCapBonus(data)
--   * keptStorage(data): the Sky Garden storage an owner from before #430 keeps (0..25)
--   * keepOnLoad(count, capWithoutKept): how much of it to keep, worked out once (#430)
--   * pendingCreatures(data): creatures on their way back (fusion results not claimed yet)

local Shared = script.Parent
local Boosts = require(Shared.Config.Boosts)
local Expansions = require(Shared.Config.Expansions)
local MonetizationRules = require(Shared.MonetizationRules)

local ExpansionRules = {}

local function num(v: any): number
	return if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then v else 0
end

function ExpansionRules.owned(data: any, id: string): boolean
	if type(data) ~= "table" or type(data.base) ~= "table" then
		return false
	end
	local ex = data.base.expansions
	return Expansions.byId[id] ~= nil and type(ex) == "table" and ex[id] == true
end

function ExpansionRules.ownedList(data: any): { string }
	local out: { string } = {}
	for _, id in Expansions.order do
		if ExpansionRules.owned(data, id) then
			table.insert(out, id)
		end
	end
	return out
end

function ExpansionRules.nextId(data: any): string?
	for _, id in Expansions.order do
		if not ExpansionRules.owned(data, id) then
			return id
		end
	end
	return nil
end

-- `busy` (mid-run) is checked by ExpansionService before this, because only the server knows.
function ExpansionRules.validateBuy(data: any, id: any, bestAltitudeOk: boolean): (boolean, string?)
	local e = if type(id) == "string" then Expansions.byId[id] else nil
	if not e then
		return false, "unknown"
	end
	if ExpansionRules.owned(data, e.id) then
		return false, "owned"
	end
	if e.requires and not ExpansionRules.owned(data, e.requires) then
		return false, "requires"
	end
	if e.needsEdgeOfSpace and not bestAltitudeOk then
		return false, "locked"
	end
	local coins = if type(data) == "table" then num(data.coins) else 0
	if coins < e.cost then
		return false, "coins"
	end
	return true, nil
end

local function sum(data: any, field: "boostSlots" | "storage" | "researchSlots" | "offlineCap"): number
	local n = 0
	for _, id in ExpansionRules.ownedList(data) do
		n += Expansions.byId[id][field]
	end
	return n
end

function ExpansionRules.slotBonus(data: any): number
	return sum(data, "boostSlots")
end

-- The kept Sky Garden storage (#430): only while Sky Garden is owned, a whole number 0..max.
function ExpansionRules.keptStorage(data: any): number
	if not ExpansionRules.owned(data, Expansions.keptStorageId) then
		return 0
	end
	local v = num(data.base.skyGardenStorageKept)
	return math.clamp(math.floor(v), 0, Expansions.keptStorageMax)
end

-- How much of the old +25 to keep: just enough that `count` creatures fit (never more than 25).
function ExpansionRules.keepOnLoad(count: number, capWithoutKept: number): number
	return math.clamp(math.floor(num(count) - num(capWithoutKept)), 0, Expansions.keptStorageMax)
end

-- A running or finished fusion has taken its inputs out of storage and gives one creature back on
-- claim (FusionService); count those so the kept storage covers them too (#430 review H1).
function ExpansionRules.pendingCreatures(data: any): number
	local lab = if type(data) == "table" then data.lab else nil
	local jobs = if type(lab) == "table" then lab.fusions else nil
	if type(jobs) ~= "table" then
		return 0
	end
	local n = 0
	for _, job in jobs do
		if type(job) == "table" then
			n += 1
		end
	end
	return math.min(n, Expansions.keptStorageMax)
end

function ExpansionRules.storageBonus(data: any): number
	return sum(data, "storage") + ExpansionRules.keptStorage(data)
end

-- Seconds the expansions add to the offline earnings cap (Sky Garden +1 h, #430).
function ExpansionRules.offlineCapBonus(data: any): number
	return sum(data, "offlineCap")
end

function ExpansionRules.researchSlots(data: any): number
	return sum(data, "researchSlots")
end

-- Boost slots the player has: the stored base (habitat.slots, default Boosts.slots.start) plus the
-- expansion bonus + owned passes (Stage 12 boostSlots), clamped to 0..Boosts.slots.max.
function ExpansionRules.slotsFor(data: any): number
	local habitat = if type(data) == "table" and type(data.habitat) == "table" then data.habitat else {}
	local s = habitat.slots
	local base = if type(s) == "number" and s == s then math.floor(s) else Boosts.slots.start
	local pass = math.floor(MonetizationRules.passTotal(data, "boostSlots"))
	return math.clamp(base + ExpansionRules.slotBonus(data) + pass, 0, Boosts.slots.max)
end

-- Saves from before the start went 2 -> 3 (balance decision 2026-12-04) get the new start. Only ever
-- raises: a stored value at or above the start is left alone. Returns true when it changed the save.
function ExpansionRules.raiseBaseSlots(data: any): boolean
	if type(data) ~= "table" or type(data.habitat) ~= "table" then
		return false
	end
	local s = data.habitat.slots
	if type(s) == "number" and s == s and s >= Boosts.slots.start then
		return false
	end
	data.habitat.slots = Boosts.slots.start
	return true
end

return ExpansionRules
