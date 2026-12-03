--!strict
-- Unit tests for Shared/Util/Spring (run with lune).
-- Run from the repo root:  lune run scripts/tests/Spring.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Spring = mock.require(mock.Shared.Util.Spring)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- damp
do
	check(Spring.damp(3, 10, 1, 0) == 3, "damp dt=0 returns current")
	check(math.abs(Spring.damp(0, 10, 1, 100) - 10) < 1e-6, "damp large dt reaches target")
	check(Spring.damp(3, 10, 0, 1) == 3, "damp k=0 returns current")

	local one = Spring.damp(0, 10, 3, 0.1)
	local two = Spring.damp(Spring.damp(0, 10, 3, 0.05), 10, 3, 0.05)
	check(math.abs(one - two) < 1e-9, "damp is frame-rate independent")

	for _, dt in { 0.016, 0.1, 1 } do
		local r = Spring.damp(0, 10, 5, dt)
		check(r >= 0 and r <= 10, ("damp never overshoots at dt=%g"):format(dt))
	end
end

-- new
do
	local s = Spring.new(5)
	check(s.position == 5, "new: position = initial")
	check(s.target == 5, "new: target = initial")
	check(s.velocity == 0, "new: velocity = 0")
	check(s.stiffness == 170, "new: default stiffness 170")
	check(s.damping == 26, "new: default damping 26")

	local c = Spring.new(5, 300, 5)
	check(c.stiffness == 300, "new: custom stiffness kept")
	check(c.damping == 5, "new: custom damping kept")
end

-- step
do
	local s = Spring.new(0)
	s.target = 1
	for _ = 1, 120 do
		s:step(1 / 60)
	end
	check(math.abs(s.position - 1) < 0.01, "step converges to target in 2s at 60fps")

	local a = Spring.new(0)
	a.target = 1
	local b = Spring.new(0)
	b.target = 1
	a:step(1)
	for _ = 1, 60 do
		b:step(1 / 60)
	end
	check(math.abs(a.position - b.position) < 1e-3, "step sub-stepping matches")

	local z = Spring.new(2)
	z.target = 10
	z:step(0)
	check(z.position == 2, "step(0) leaves position unchanged")

	local under = Spring.new(0, 300, 5)
	under.target = 10
	local over = Spring.new(0, 100, 40)
	over.target = 10
	local maxUnder, maxOver = 0, 0
	for _ = 1, 240 do
		under:step(1 / 60)
		over:step(1 / 60)
		if under.position > maxUnder then
			maxUnder = under.position
		end
		if over.position > maxOver then
			maxOver = over.position
		end
	end
	check(maxUnder > 10, "underdamped spring overshoots")
	check(maxOver <= 10, "heavily damped spring never overshoots")
end

-- impulse
do
	local s = Spring.new(0)
	s:impulse(5)
	check(s.velocity == 5, "impulse raises velocity by 5")
	local before = s.position
	s:step(1 / 60)
	check(s.position > before, "impulse then step moves position up")
end

if failures > 0 then
	print(("%d test(s) failed"):format(failures))
	process.exit(1)
end
print("Spring: all tests passed")
