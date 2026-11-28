--!strict
-- Unit tests for Shared/Util/WeightedRandom (run with lune).
-- Run from the repo root:  lune run scripts/tests/WeightedRandom.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local WeightedRandom = mock.require(mock.Shared.Util.WeightedRandom)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- seeded RNG with NextNumber in [0, 1) (lune has no Roblox Random); MINSTD, exact in doubles
local function newRng(seed: number): any
	local r = { state = seed }
	function r.NextNumber(self: any): number
		self.state = (self.state * 48271) % 2147483647
		return (self.state - 1) / 2147483646
	end
	return r
end

-- empty / all-zero / negative weights give nil
do
	local rng = newRng(1)
	check(WeightedRandom.pick(rng, {}) == nil, "pick: empty list -> nil")
	check(
		WeightedRandom.pick(rng, { { item = "a", weight = 0 }, { item = "b", weight = 0 } }) == nil,
		"pick: all zero -> nil"
	)
	check(WeightedRandom.pick(rng, { { item = "a", weight = -3 } }) == nil, "pick: negative weight -> nil")
	check(WeightedRandom.pickMap(rng, {}) == nil, "pickMap: empty -> nil")
end

-- zero-weight entries are never picked; a single positive entry always wins
do
	local rng = newRng(7)
	local entries = {
		{ item = "zeroFirst", weight = 0 },
		{ item = "only", weight = 5 },
		{ item = "zeroLast", weight = 0 },
	}
	for i = 1, 2000 do
		local got = WeightedRandom.pick(rng, entries)
		if got ~= "only" then
			check(false, ("pick: zero-weight entry returned at roll %d (%s)"):format(i, tostring(got)))
			break
		end
	end
end

-- frequencies within +-3% of the weights over 10,000 picks
do
	local rng = newRng(12345)
	local entries = {
		{ item = "a", weight = 1 },
		{ item = "b", weight = 2 },
		{ item = "z", weight = 0 },
		{ item = "c", weight = 7 },
	}
	local counts: { [string]: number } = { a = 0, b = 0, c = 0, z = 0 }
	local N = 10000
	for _ = 1, N do
		local got = WeightedRandom.pick(rng, entries) :: string
		counts[got] += 1
	end
	check(counts.z == 0, "freq: zero weight never picked")
	check(math.abs(counts.a / N - 0.1) <= 0.03, ("freq: a ~10%% (got %.3f)"):format(counts.a / N))
	check(math.abs(counts.b / N - 0.2) <= 0.03, ("freq: b ~20%% (got %.3f)"):format(counts.b / N))
	check(math.abs(counts.c / N - 0.7) <= 0.03, ("freq: c ~70%% (got %.3f)"):format(counts.c / N))
end

-- same seed -> same sequence (client and server must agree)
do
	local entries = { { item = 1, weight = 3 }, { item = 2, weight = 1 }, { item = 3, weight = 6 } }
	local r1, r2 = newRng(99), newRng(99)
	local same = true
	for _ = 1, 200 do
		if WeightedRandom.pick(r1, entries) ~= WeightedRandom.pick(r2, entries) then
			same = false
		end
	end
	check(same, "pick: same seed gives same sequence")
end

-- pickMap: deterministic regardless of key insertion order, only positive weights
do
	local mapA = { rare = 1, common = 10, none = 0 }
	local mapB = { none = 0, common = 10, rare = 1 }
	local r1, r2 = newRng(5), newRng(5)
	for i = 1, 500 do
		local a = WeightedRandom.pickMap(r1, mapA)
		local b = WeightedRandom.pickMap(r2, mapB)
		check(a == b, ("pickMap: same result at pick %d"):format(i))
		check(a ~= "none", "pickMap: zero weight never picked")
	end
end

-- oneIn
do
	local rng = newRng(3)
	local always = true
	for _ = 1, 2000 do
		if not WeightedRandom.oneIn(rng, 1) then
			always = false
		end
	end
	check(always, "oneIn: n = 1 is always true")

	local luckyAlways = true
	for _ = 1, 2000 do
		if not WeightedRandom.oneIn(rng, 10, 100) then
			luckyAlways = false
		end
	end
	check(luckyAlways, "oneIn: chance is capped at 1 with a big luck multiplier")

	local hits, N = 0, 10000
	for _ = 1, N do
		if WeightedRandom.oneIn(rng, 4) then
			hits += 1
		end
	end
	check(math.abs(hits / N - 0.25) <= 0.03, ("oneIn: 1 in 4 ~25%% (got %.3f)"):format(hits / N))

	hits = 0
	for _ = 1, N do
		if WeightedRandom.oneIn(rng, 4, 2) then
			hits += 1
		end
	end
	check(math.abs(hits / N - 0.5) <= 0.03, ("oneIn: 1 in 4 with luck 2 ~50%% (got %.3f)"):format(hits / N))
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("WeightedRandom: all tests passed")
