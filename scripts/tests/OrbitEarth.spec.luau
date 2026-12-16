--!strict
-- Unit tests for Shared/OrbitEarth and SkyArt.ch2.earth (#404, run with lune).
-- Run from the repo root:  lune run scripts/tests/OrbitEarth.spec.luau
--
-- The main promise: on every screen shape, at every altitude and turn, the part of the globe that is
-- on the screen lies inside its card, so no cut edge of the art ever shows.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local SkyArt = mock.require(mock.Shared.Config.SkyArt)
local OrbitEarth = mock.require(mock.Shared.OrbitEarth)
local Balance = mock.require(mock.Shared.Config.Balance)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local art = SkyArt.ch2.earth
local VIEW_H = 620 -- SkyController VIEW_UNITS

-- the art table
check(#art.images == 3 and #art.clouds == 2, "three ground tiles, two cloud tiles")
check(art.pxW / #art.images <= 1024 and art.pxH <= 1024, "ground tiles fit Roblox's 1024 px")
check(art.cloudsPxW / #art.clouds <= 1024 and art.cloudsPxH <= 1024, "cloud tiles fit Roblox's 1024 px")
local seen: { [string]: boolean } = {}
for _, list in { art.images, art.clouds } do
	for _, id in list do
		check(string.match(id, "^rbxassetid://%d+$") ~= nil, "asset id format: " .. id)
		check(not seen[id], "asset id used once: " .. id)
		seen[id] = true
	end
end
local want = art.unitsW / art.unitsH
check(math.abs(art.pxW / art.pxH / want - 1) < 0.005, "ground pixels keep the art's shape")
check(math.abs(art.cloudsPxW / art.cloudsPxH / want - 1) < 0.005, "cloud pixels keep the art's shape")

-- the pose: sinks and shrinks as the drone climbs, gone before it is faded out (2500 .. 3000)
local lastFill, lastScale = math.huge, math.huge
for alt = 0, 6000, 50 do
	local fill, scale = OrbitEarth.pose(alt)
	check(fill <= lastFill and scale <= lastScale, "never rises while climbing, alt " .. alt)
	check(fill >= 0 and fill < 0.6 and scale > 0.5 and scale < 1.5, "sane pose, alt " .. alt)
	lastFill, lastScale = fill, scale
end
local dropAlt = Balance.flight.deployAltitude * 10
check((OrbitEarth.pose(dropAlt)) > 0.3, "a third of the screen at the drop altitude")
check((OrbitEarth.pose(2750)) == 0, "below the screen at 2750")

-- the drift is very slow, and both layers drift (the clouds a little more)
local fastest, spanGround, spanClouds = 0, 0, 0
local g0, c0 = OrbitEarth.turns(0, 0)
for s = 1, 400 do
	local g1, c1 = OrbitEarth.turns(0, s)
	fastest = math.max(fastest, math.abs(g1 - g0), math.abs(c1 - c0))
	spanGround, spanClouds = math.max(spanGround, math.abs(g1)), math.max(spanClouds, math.abs(c1))
	g0, c0 = g1, c1
end
check(fastest * art.radius < 2, "under 2 units (a 300th of the screen) per second")
check(spanClouds > spanGround and spanGround > math.rad(2), "both drift, clouds more")

-- coverage: walk the screen, turn each globe point back into the card and look for a miss
-- `zoom` > 1 = a wider view than the flight's, around the middle of the screen
local ASPECTS = { 4 / 3, 16 / 9, 1.97, 2.165, 2.4, 3.2 }
local function worstMargin(aspect: number, alts: { number }, offsets: { number }, zoom: number): number
	local worst = math.huge
	local viewW = VIEW_H * aspect
	local bottom = VIEW_H / 2 + VIEW_H / 2 * zoom
	for _, alt in alts do
		local fill, scale = OrbitEarth.pose(alt)
		for _, cx in offsets do
			for s = 0, 400, 25 do
				for _, turn in { OrbitEarth.turns(cx, s) } do
					local sx, sy, w, h = OrbitEarth.card(art, fill, scale, turn, viewW, VIEW_H)
					local globeY = VIEW_H * (1 - fill) + art.radius * scale
					local cos, sin = math.cos(turn), math.sin(turn)
					for k = 0, 24 do
						-- the bottom row of the screen, and the globe's rim where it is on the screen
						local dx = viewW * zoom * (k / 24 - 0.5)
						local x = viewW / 2 + dx
						local r = art.radius * scale
						if math.abs(dx) < r then
							local rim = globeY - math.sqrt(r * r - dx * dx)
							if rim <= bottom then
								for _, y in { rim, bottom } do
									local px, py = x - sx, y - sy
									-- back into the card's own axes (a turn to the left on a y-down screen)
									local u = px * cos - py * sin
									local v = px * sin + py * cos
									worst = math.min(worst, w / 2 - math.abs(u), h / 2 - math.abs(v))
								end
							end
						end
					end
				end
			end
		end
	end
	return worst
end

local halfWidth = Balance.flight.halfWidth * 10
local alts: { number } = {}
for alt = 0, 3000, 250 do
	table.insert(alts, alt)
end
local worst, worstLaunch = math.huge, math.huge
-- the launch camera arrives with a 40 degree view, over the middle of the flight band; only this
-- moment is wider than the flight's 35 (at the far sideways ends a 40 degree view would not fit)
local LAUNCH_ZOOM = math.tan(math.rad(20)) / math.tan(math.rad(Balance.flight.fov / 2))
for _, aspect in ASPECTS do
	worst = math.min(worst, worstMargin(aspect, alts, { -halfWidth, 0, halfWidth }, 1))
	worstLaunch = math.min(worstLaunch, worstMargin(aspect, { dropAlt }, { -300, 0, 300 }, LAUNCH_ZOOM))
end
check(worst >= 2, string.format("the card always covers the screen part of the globe (worst %.1f units)", worst))
check(worstLaunch >= 2, string.format("the launch camera's wider view is covered too (worst %.1f units)", worstLaunch))

-- the rim stays put while the globe turns: the middle of the globe is the pivot
do
	local fill, scale = OrbitEarth.pose(dropAlt)
	local arm = (art.topU + art.radius - art.unitsH / 2) * scale
	local pivotY = VIEW_H * (1 - fill) + art.radius * scale
	for _, turn in { -0.15, 0, 0.08 } do
		local sx, sy = OrbitEarth.card(art, fill, scale, turn, 1200, VIEW_H)
		check(math.abs(math.sqrt((sx - 600) ^ 2 + (sy - pivotY) ^ 2) - arm) < 1e-6, "turns around the globe's middle")
		-- + = to the left, the same way SkyController turns the card; the other sign would slide the rim
		check(math.sign(600 - sx) == math.sign(turn), "a positive turn moves the card's middle to the left")
	end
end

print(
	string.format(
		"OrbitEarth: %d passed, %d failed (worst margin %.1f units, launch view %.1f)",
		passed,
		failures,
		worst,
		worstLaunch
	)
)
if failures > 0 then
	process.exit(1)
end
