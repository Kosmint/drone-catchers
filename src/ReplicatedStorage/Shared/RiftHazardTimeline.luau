--!strict
-- RiftHazardTimeline (Stage 11 #560): which hazards of a rift's schedule (RiftHazards.build)
-- are telegraphing or hitting at a time inside the rift. Pure: the client uses it to animate
-- the warning and the hit, the server uses `hits` to decide whether a reported hit is real, so
-- both sides read the same windows. No game wiring here.
--
--   activeAt(list, t, from?)          -> { Active }  warning (at - warn <= t < at) or hitting
--                                                    (at <= t < at + HIT_TIME), in list order
--   hits(h, t, px, py, pad?)          -> boolean     t in h's hit window and (px, py) within
--                                                    h.radius + pad of (h.x, h.y); pad 0..2,
--                                                    a non-finite pad (NaN, inf) counts as 0
--   firstLive(list, t)                -> number      index of the first hazard not over yet
--                                                    (t < at + HIT_TIME); #list + 1 when all are
--                                                    over or t is not finite (a caller keeping a
--                                                    forward-only cursor must not store that one)
--
-- `list` is sorted by `at` (RiftHazards.build guarantees it), so the hit windows end in list
-- order: scanning from firstLive(list, t) finds exactly what scanning the whole list finds.
-- Junk input never errors: entries that are not tables or lack finite fields are skipped.
-- Unit tests: scripts/tests/RiftHazardTimeline.spec.luau.

export type Phase = "warn" | "hit"
export type Active = { hazard: any, phase: Phase, progress: number } -- progress 0..1 in its phase

local RiftHazardTimeline = {}

RiftHazardTimeline.HIT_TIME = 0.35 -- seconds a hazard stays "hit" after `at`
RiftHazardTimeline.MAX_PAD = 2 -- the largest extra reach `hits` accepts (studs)

local function finite(v: any): number?
	if type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge then
		return v
	end
	return nil
end

-- at and warn of a usable entry (warn > 0), or nil
local function timing(h: any): (number?, number?)
	if type(h) ~= "table" then
		return nil, nil
	end
	local at, warn = finite(h.at), finite(h.warn)
	if at == nil or warn == nil or warn <= 0 then
		return nil, nil
	end
	return at, warn
end

local function clamp01(v: number): number
	return math.clamp(v, 0, 1)
end

function RiftHazardTimeline.firstLive(list: { any }?, t: number?): number
	if type(list) ~= "table" then
		return 1
	end
	local time = finite(t)
	local n = #list
	if time == nil then
		return n + 1
	end
	local hitTime = RiftHazardTimeline.HIT_TIME
	for i = 1, n do
		local at = timing(list[i])
		if at ~= nil and time < at + hitTime then
			return i
		end
	end
	return n + 1
end

function RiftHazardTimeline.activeAt(list: { any }?, t: number?, from: number?): { Active }
	local out: { Active } = {}
	local time = finite(t)
	if type(list) ~= "table" or time == nil then
		return out
	end
	local start = finite(from)
	local first = if start ~= nil then math.max(1, math.floor(start)) else 1
	local hitTime = RiftHazardTimeline.HIT_TIME
	for i = first, #list do
		local h = list[i]
		local at, warn = timing(h)
		if at ~= nil and warn ~= nil then
			if time >= at - warn and time < at then
				table.insert(
					out,
					{ hazard = h, phase = "warn" :: Phase, progress = clamp01((time - (at - warn)) / warn) }
				)
			elseif time >= at and time < at + hitTime then
				table.insert(out, { hazard = h, phase = "hit" :: Phase, progress = clamp01((time - at) / hitTime) })
			end
		end
	end
	return out
end

function RiftHazardTimeline.hits(h: any, t: number?, px: number?, py: number?, pad: number?): boolean
	local at = timing(h)
	local time, x, y = finite(t), finite(px), finite(py)
	if at == nil or time == nil or x == nil or y == nil then
		return false
	end
	if time < at or time >= at + RiftHazardTimeline.HIT_TIME then
		return false
	end
	local hx, hy, radius = finite(h.x), finite(h.y), finite(h.radius)
	if hx == nil or hy == nil or radius == nil or radius <= 0 then
		return false
	end
	local reach = radius + math.clamp(finite(pad) or 0, 0, RiftHazardTimeline.MAX_PAD)
	local dx, dy = x - hx, y - hy
	return dx * dx + dy * dy <= reach * reach
end

return RiftHazardTimeline
