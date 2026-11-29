--!strict
-- CreatureIdle (#256): pure motion table for creature idle animation.
-- Parts of a creature model are matched by name (Fin, Wing, TailTop, Ribbon, ...).
-- The client runner (Controllers/CreatureIdleRunner) turns kind + time + phase into a
-- rotation around the part's hinge. Unknown part names never move.

export type Kind = "Flap" | "Sway" | "Wave"

type Motion = {
	kind: Kind,
	amp: number, -- radians, peak angle
	freq: number, -- Hz
	axis: Vector3, -- rotation axis in Root space (head = +X, side camera looks along Z)
	mirror: boolean, -- flip the sign for parts on the -Z side (paired wings / flippers)
}

local DEG = math.pi / 180
local X = Vector3.new(1, 0, 0)
local Z = Vector3.new(0, 0, 1)

local FLAP: Motion = { kind = "Flap", amp = 16 * DEG, freq = 1.8, axis = X, mirror = true }
local FIN: Motion = { kind = "Flap", amp = 14 * DEG, freq = 2.0, axis = Z, mirror = false }
local SWAY: Motion = { kind = "Sway", amp = 10 * DEG, freq = 1.2, axis = Z, mirror = false }
local WAVE: Motion = { kind = "Wave", amp = 9 * DEG, freq = 0.7, axis = Z, mirror = false }

-- prefix -> motion. A name matches when what follows the prefix is empty, a digit,
-- an underscore or an uppercase letter ("TailTop", "Wing2"; not "Finale").
local PREFIXES: { { string | Motion } } = {
	{ "Wing", FLAP },
	{ "Flipper", FLAP },
	{ "Fin", FIN },
	{ "Dorsal", FIN },
	{ "TailFan", SWAY },
	{ "Tail", SWAY },
	{ "Fluke", SWAY },
	{ "Ribbon", WAVE },
	{ "Tendril", WAVE },
	{ "Antenna", WAVE },
}

local CreatureIdle = {}

CreatureIdle.MAX_ANGLE = 20 * DEG -- no motion ever exceeds this (spec checks it)

local function motionOf(name: string): Motion?
	for _, entry in PREFIXES do
		local prefix = entry[1] :: string
		if name:sub(1, #prefix) == prefix then
			local rest = name:sub(#prefix + 1)
			if rest == "" or rest:match("^[%dA-Z_]") then
				return entry[2] :: Motion
			end
		end
	end
	return nil
end

-- Kind of motion for a part name, or nil when the part stays still.
function CreatureIdle.kindOf(name: string): Kind?
	local m = motionOf(name)
	return if m then m.kind else nil
end

-- Rotation axis (Root space) for a part name.
function CreatureIdle.axisOf(name: string): Vector3?
	local m = motionOf(name)
	return if m then m.axis else nil
end

-- True when the part mirrors across the Z side (paired wings / flippers).
function CreatureIdle.mirrors(name: string): boolean
	local m = motionOf(name)
	return m ~= nil and m.mirror
end

-- Deterministic phase 0..2pi from any uid (string or number): a school never moves in sync.
function CreatureIdle.phaseFor(uid: string | number): number
	local h = 5381
	local s = tostring(uid)
	for i = 1, #s do
		h = (h * 33 + s:byte(i)) % 2147483647
	end
	return (h % 6283) / 1000
end

-- Angle (radians) for a part name at time t (seconds) with a model phase.
-- Unknown names return 0.
function CreatureIdle.angleAt(name: string, t: number, phase: number): number
	local m = motionOf(name)
	if not m then
		return 0
	end
	if t ~= t or phase ~= phase then
		return 0
	end
	local w = t * m.freq * 2 * math.pi + phase
	if m.kind == "Wave" then
		-- slow wave with a second harmonic so ribbons look loose, not mechanical
		return m.amp * (0.75 * math.sin(w) + 0.25 * math.sin(2 * w + 1.3))
	end
	return m.amp * math.sin(w)
end

return CreatureIdle
