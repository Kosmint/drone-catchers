--!strict
-- Unit tests for Shared/RiftHazardView (Stage 11 #572, run with lune).
-- Run from the repo root:  lune run scripts/tests/RiftHazardView.spec.luau

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local RiftHazards = mock.require(mock.Shared.RiftHazards)
local Timeline = mock.require(mock.Shared.RiftHazardTimeline)
local View = mock.require(mock.Shared.RiftHazardView)

local failures, passed = 0, 0
local function check(cond: boolean, msg: string)
	if cond then
		passed += 1
	else
		failures += 1
		print("FAIL: " .. msg)
	end
end

local nan = 0 / 0
local inf = math.huge

local function nearColor(a: any, b: any): boolean
	return math.abs(a.R - b.R) < 1e-4 and math.abs(a.G - b.G) < 1e-4 and math.abs(a.B - b.B) < 1e-4
end

local function inRange(f: any): boolean
	return type(f) == "table"
		and f.ringScale >= 1
		and f.ringScale <= 2
		and f.ringScale == f.ringScale
		and f.ringAlpha >= 0
		and f.ringAlpha <= 1
		and f.fillAlpha >= 0
		and f.fillAlpha <= 1
		and f.flash >= 0
		and f.flash <= 1
		and f.pulse >= 0
		and f.pulse <= 1
end

local function active(phase: string, progress: number): any
	return {
		hazard = { id = 1, kind = "glitch_bolt", at = 10, warn = 1, x = 0, y = 0, radius = 3 },
		phase = phase,
		progress = progress,
	}
end

-- style: the five kinds have distinct colours and non-empty labels; junk falls back (never nil)
do
	local kinds = { "glitch_bolt", "static_burst", "echo_shard", "mirage_wave", "void_tendril" }
	local labels = { "Glitch Bolt", "Static Burst", "Echo Shard", "Mirage Wave", "Void Tendril" }
	local seen: { [string]: boolean } = {}
	for i, kind in kinds do
		local s = View.style(kind)
		check(type(s) == "table", kind .. ": style is a table")
		check(typeof(s.color) == "Color3", kind .. ": color is a Color3")
		check(typeof(s.accent) == "Color3", kind .. ": accent is a Color3")
		check(type(s.label) == "string" and s.label ~= "", kind .. ": non-empty label")
		check(s.label == labels[i], kind .. ": label text")
		local key = string.format("%.4f,%.4f,%.4f", s.color.R, s.color.G, s.color.B)
		check(seen[key] ~= true, kind .. ": colour distinct from the earlier kinds")
		seen[key] = true
		check(not nearColor(s.color, s.accent), kind .. ": accent differs from color")
	end

	local fb = View.style("not_a_kind")
	check(
		type(fb) == "table" and typeof(fb.color) == "Color3" and typeof(fb.accent) == "Color3",
		"junk kind -> fallback style"
	)
	check(type(fb.label) == "string", "junk kind -> label is a string")
	for _, j in { nil, 42, {}, "" } do
		local s = View.style(j :: any)
		check(
			s ~= nil and typeof(s.color) == "Color3" and typeof(s.accent) == "Color3",
			"junk kind never errors / never nil"
		)
	end
end

-- warn: ring never grows, alphas never fall, end values match (sampled every 0.01)
do
	local prev: any = nil
	local p = 0
	while p <= 1.0001 do
		local f = View.frame(active("warn", p))
		check(inRange(f), "warn in range at p=" .. string.format("%.2f", p))
		if prev ~= nil then
			check(f.ringScale <= prev.ringScale + 1e-9, "warn ring never grows at p=" .. string.format("%.2f", p))
			check(f.ringAlpha >= prev.ringAlpha - 1e-9, "warn ringAlpha never falls")
			check(f.fillAlpha >= prev.fillAlpha - 1e-9, "warn fillAlpha never falls")
		end
		check(f.flash == 0, "warn flash is 0")
		prev = f
		p += 0.01
	end
	local start = View.frame(active("warn", 0))
	check(start.ringScale == 2 and start.ringAlpha == 0.35 and start.fillAlpha == 0.05, "warn start values")
	local fin = View.frame(active("warn", 1))
	check(fin.ringScale == 1 and fin.ringAlpha == 1 and fin.fillAlpha == 0.35, "warn end values")
end

-- hit: flash starts at 1, ends at 0, never rises
do
	local prev: any = nil
	local p = 0
	while p <= 1.0001 do
		local f = View.frame(active("hit", p))
		check(inRange(f), "hit in range at p=" .. string.format("%.2f", p))
		check(f.ringScale == 1, "hit ringScale is 1")
		check(f.pulse == 0, "hit pulse is 0")
		if prev ~= nil then
			check(f.flash <= prev.flash + 1e-9, "hit flash never rises")
			check(f.ringAlpha <= prev.ringAlpha + 1e-9, "hit ringAlpha never rises")
			check(f.fillAlpha <= prev.fillAlpha + 1e-9, "hit fillAlpha never rises")
		end
		prev = f
		p += 0.01
	end
	local start = View.frame(active("hit", 0))
	check(start.flash == 1 and start.ringAlpha == 1 and start.fillAlpha == 0.35, "hit start values")
	local fin = View.frame(active("hit", 1))
	check(fin.flash == 0 and fin.ringAlpha == 0 and fin.fillAlpha == 0, "hit end values")
end

-- hand-off: warn at progress 1 -> hit at progress 0 must not jump
do
	local w = View.frame(active("warn", 1))
	local h = View.frame(active("hit", 0))
	check(math.abs(w.ringScale - h.ringScale) < 0.01, "ringScale does not jump")
	check(math.abs(w.ringAlpha - h.ringAlpha) < 0.01, "ringAlpha does not jump")
	check(math.abs(w.fillAlpha - h.fillAlpha) < 0.01, "fillAlpha does not jump")
end

-- every output stays in range on a real schedule
do
	local real = RiftHazards.build(777, 4, 90)
	check(#real >= 2, "real schedule has hazards")
	local t = 0
	while t <= 92 do
		for _, a in Timeline.activeAt(real, t) do
			local f = View.frame(a)
			check(inRange(f), "frame in range at t=" .. string.format("%.2f", t) .. " phase=" .. a.phase)
		end
		t += 0.05
	end
end

-- junk input never errors, gives an all-zero frame with ringScale 1
do
	local ok, err = pcall(function()
		local zero = { ringScale = 1, ringAlpha = 0, fillAlpha = 0, flash = 0, pulse = 0 }
		local function isZero(f: any): boolean
			return f.ringScale == zero.ringScale
				and f.ringAlpha == zero.ringAlpha
				and f.fillAlpha == zero.fillAlpha
				and f.flash == zero.flash
				and f.pulse == zero.pulse
		end
		check(isZero(View.frame(nil)), "nil -> zero frame")
		check(isZero(View.frame("warn" :: any)), "string -> zero frame")
		check(isZero(View.frame(42 :: any)), "number -> zero frame")
		check(isZero(View.frame({} :: any)), "empty table -> zero frame")
		check(isZero(View.frame({ phase = "teleport", progress = 0.5 } :: any)), "unknown phase -> zero frame")
		check(isZero(View.frame({ phase = "warn", progress = nan } :: any)), "NaN progress -> zero frame")
		check(isZero(View.frame({ phase = "warn", progress = inf } :: any)), "inf progress -> zero frame")
		check(isZero(View.frame({ phase = "warn", progress = "0.5" } :: any)), "string progress -> zero frame")
		check(isZero(View.frame({ phase = nil, progress = 0.5 } :: any)), "nil phase -> zero frame")
		-- a finite progress outside 0..1 is clamped, not junk
		local over = View.frame({ phase = "warn", progress = 5 } :: any)
		check(over.ringScale == 1 and over.ringAlpha == 1, "progress above 1 clamps to 1")
		local under = View.frame({ phase = "warn", progress = -3 } :: any)
		check(under.ringScale == 2 and under.ringAlpha == 0.35, "progress below 0 clamps to 0")
	end)
	check(ok, "junk input never errors: " .. tostring(err))
end

-- preFrame (#580): the client-only pre-telegraph before the warn phase
do
	check(View.PRE_TIME > 0 and View.PRE_TIME <= 2, "PRE_TIME is a short lead-in")
	local prev = math.huge
	for i = 0, 10 do
		local p = i / 10
		local f = View.preFrame(p)
		check(f.ringScale <= prev, "pre ring closes as progress rises (p=" .. p .. ")")
		check(f.ringScale >= 2 and f.ringScale <= 2.6, "pre ring stays outside the warn ring (p=" .. p .. ")")
		check(f.flash == 0 and f.pulse == 0, "pre has no flash and no blink (p=" .. p .. ")")
		check(f.ringAlpha >= 0 and f.ringAlpha <= 0.35, "pre ring stays faint (p=" .. p .. ")")
		prev = f.ringScale
	end
	-- it hands over to the warn phase without a jump
	local last = View.preFrame(1)
	local warn0 = View.frame(active("warn", 0))
	check(math.abs(last.ringScale - warn0.ringScale) < 1e-9, "pre ends where warn starts (ring)")
	check(math.abs(last.ringAlpha - warn0.ringAlpha) < 1e-9, "pre ends where warn starts (alpha)")
	check(math.abs(last.fillAlpha - warn0.fillAlpha) < 1e-9, "pre ends where warn starts (fill)")
	local ok, err = pcall(function()
		for _, junk in { nan, inf, -inf, "0.5", {} } :: { any } do
			local f = View.preFrame(junk)
			check(f.ringScale == 1 and f.ringAlpha == 0 and f.fillAlpha == 0, "junk pre progress -> zero frame")
		end
		local fNil = View.preFrame(nil)
		check(fNil.ringScale == 1 and fNil.ringAlpha == 0, "nil pre progress -> zero frame")
		check(View.preFrame(7).ringScale == 2, "pre progress above 1 clamps")
		check(View.preFrame(-7).ringScale == 2.6, "pre progress below 0 clamps")
	end)
	check(ok, "preFrame junk never errors: " .. tostring(err))
end

print(string.format("RiftHazardView: %d passed, %d failed", passed, failures))
if failures > 0 then
	process.exit(1)
end
