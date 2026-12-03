--!strict
-- FleeMotion (#431): how a Skittish creature (and a revealed Mimic) darts away from a close, fast
-- drone. Client-only look; the server never reads it.
--
-- One flee is a short animation, not a velocity kick:
--   1. wind-up (WINDUP s): it pulls back a little toward the drone and squashes (anticipation);
--   2. dash: it eases in and out along a slightly curved path, stretched while fast;
--   3. it lands where the old dart would have stopped (same distance), then a cooldown starts.
-- The old dart set full speed in one frame, re-fired every frame while the drone stayed close and
-- reversed in one frame when the drone flew past it (a robotic ping-pong).
--
-- Distance: the old dart moved at `dartSpeed` until it left `radius`, then decayed with
-- exp(-DECAY * t), a tail of dartSpeed / DECAY studs. A flee covers the same total distance
-- (Y scaled by Y_SCALE like before), so catching a Skittish creature is as hard as before.

export type Flee = {
	t: number, -- seconds since the flee started
	dur: number, -- dash seconds (after the wind-up)
	dirX: number, -- unit direction away from the drone
	dirY: number,
	dist: number, -- studs along the direction (Y is scaled by Y_SCALE when applied)
	side: number, -- +1 / -1: which way the path bends
	lastX: number, -- offset applied so far (callers add the per-frame delta)
	lastY: number,
}

local FleeMotion = {}

FleeMotion.WINDUP = 0.15 -- s of anticipation
FleeMotion.PULLBACK = 0.6 -- studs it pulls back toward the drone during the wind-up
FleeMotion.BEND = 0.16 -- sideways bend of the path, as a share of the distance
FleeMotion.COOLDOWN = 1.2 -- s after a flee before it can flee again
FleeMotion.DECAY = 2.2 -- the old dart's decay rate (tail = dartSpeed / DECAY)
FleeMotion.AVG_SHARE = 0.67 -- average dash speed as a share of dartSpeed (peak ~1.26x)
FleeMotion.Y_SCALE = 0.75 -- vertical moves are flatter, as before

local function smootherstep(u: number): number
	u = math.clamp(u, 0, 1)
	return u * u * u * (u * (u * 6 - 15) + 10)
end

-- Starts a flee for a creature `d` studs from the drone (dx, dy = creature - drone).
function FleeMotion.start(dx: number, dy: number, radius: number, dartSpeed: number, side: number): Flee
	local d = math.sqrt(dx * dx + dy * dy)
	local ux, uy = 1, 0
	if d > 1e-3 then
		ux, uy = dx / d, dy / d
	end
	-- the old dart moved at dartSpeed along (ux, uy * Y_SCALE): it needed (radius - d) / |that|
	-- of "unscaled" travel to leave the radius, then the decay tail
	local scaledLen = math.sqrt(ux * ux + (uy * FleeMotion.Y_SCALE) ^ 2)
	local dist = math.max(0, radius - d) / scaledLen + dartSpeed / FleeMotion.DECAY
	local avg = math.max(1, dartSpeed * FleeMotion.AVG_SHARE)
	return {
		t = 0,
		dur = dist / avg,
		dirX = ux,
		dirY = uy,
		dist = dist,
		side = if side < 0 then -1 else 1,
		lastX = 0,
		lastY = 0,
	}
end

-- Offset from the start point at time t, plus the body scale (1 = normal).
function FleeMotion.offset(f: Flee, t: number): (number, number, number)
	local along, across, scale
	if t < FleeMotion.WINDUP then
		local u = math.max(0, t) / FleeMotion.WINDUP
		local e = (1 - math.cos(u * math.pi)) * 0.5 -- eased: starts and ends at rest
		along = -FleeMotion.PULLBACK * e
		across = 0
		scale = 1 - 0.12 * e
	else
		local u = math.clamp((t - FleeMotion.WINDUP) / f.dur, 0, 1)
		local s = smootherstep(u)
		along = -FleeMotion.PULLBACK + (f.dist + FleeMotion.PULLBACK) * s
		across = FleeMotion.BEND * f.dist * math.sin(math.pi * s) * f.side
		-- squashed at the start of the dash, stretched at top speed, back to normal on landing
		local speed = 30 * u * u * (1 - u) * (1 - u) / 1.875 -- smootherstep' / its peak, 0..1
		local squashLeft = 0.12 * math.max(0, 1 - u * 6)
		scale = 1 + 0.1 * speed - squashLeft
	end
	-- perpendicular of the flee direction (left of it)
	local px, py = -f.dirY, f.dirX
	local x = f.dirX * along + px * across
	local y = (f.dirY * along + py * across) * FleeMotion.Y_SCALE
	return x, y, scale
end

-- Advances the flee by dt; returns the position change for this frame, the body scale and
-- whether the flee is over.
function FleeMotion.step(f: Flee, dt: number): (number, number, number, boolean)
	f.t += dt
	local x, y, scale = FleeMotion.offset(f, f.t)
	local ddx, ddy = x - f.lastX, y - f.lastY
	f.lastX, f.lastY = x, y
	return ddx, ddy, scale, f.t >= FleeMotion.WINDUP + f.dur
end

-- Total seconds of a flee (wind-up + dash).
function FleeMotion.duration(f: Flee): number
	return FleeMotion.WINDUP + f.dur
end

return FleeMotion
