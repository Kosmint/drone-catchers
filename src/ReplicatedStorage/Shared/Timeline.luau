--!strict
-- Timeline (Stage 11 #506): a small reusable cinematic step player, pure (no Roblox services).
-- The caller drives the clock with advance/seek; `run` steps fire once at their `at`, and
-- `update` steps report their 0..1 alpha while `at <= t < untilT`, finishing with a final 1.
-- A step whose run/update errors is caught and listed by errors(), without stopping the play.
-- (The step field is named `untilT` because `until` is a reserved Luau keyword; the codebase
-- already uses `untilT` for the same concept in Mood and FlightController.)
-- Unit tests: scripts/tests/Timeline.spec.luau (run with lune).
--
--   Timeline.new(steps) -> timeline
--   timeline:advance(dt)    move the clock; bad dt (NaN, < 0, inf) is ignored
--   timeline:seek(t)        run everything between now and t (backwards does nothing)
--   timeline:skip()         seek to the end
--   timeline:isDone()       past the last step's at/untilT
--   timeline:time()         current clock
--   timeline:length()       total length (latest at/untilT)
--   timeline:onDone(fn)     called exactly once
--   timeline:errors()       { string } error messages from run/update pcalls

export type Step = {
	at: number,
	name: string?,
	run: ((t: number) -> ())?,
	untilT: number?,
	update: ((alpha: number) -> ())?,
}

export type Timeline = {
	advance: (self: Timeline, dt: number) -> (),
	seek: (self: Timeline, t: number) -> (),
	skip: (self: Timeline) -> (),
	isDone: (self: Timeline) -> boolean,
	time: (self: Timeline) -> number,
	length: (self: Timeline) -> number,
	onDone: (self: Timeline, fn: () -> ()) -> (),
	errors: (self: Timeline) -> { string },
	_time: number,
	_length: number,
	_sorted: { Step },
	_next: number,
	_errors: { string },
	_doneFired: boolean,
	_onDone: (() -> ())?,
}

local Timeline = {}

type Wrapped = { s: Step, order: number, at: number }

-- A finite number (nil, NaN and ±inf are junk).
local function validAt(n: number?): boolean
	return n ~= nil and n == n and n ~= math.huge and n ~= -math.huge
end

-- The latest time a step is active: untilT when it is a valid end past at, otherwise at.
local function stepEnd(step: Step): number
	local fin = step.untilT
	if type(fin) ~= "number" then
		return step.at
	end
	if not validAt(fin) or fin <= step.at then
		return step.at
	end
	return fin
end

local function runStep(self: Timeline, step: Step)
	if step.run == nil then
		return
	end
	local result = table.pack(pcall(step.run, step.at))
	if not result[1] then
		table.insert(self._errors, tostring(result[2]))
	end
end

local function updateStep(self: Timeline, step: Step, from: number, to: number)
	if step.update == nil then
		return
	end
	local fin = step.untilT
	if type(fin) ~= "number" then
		return
	end
	if not validAt(fin) or fin <= step.at then
		return
	end
	if to < step.at or from >= fin then
		return
	end
	local alpha = if to >= fin then 1 else (to - step.at) / (fin - step.at)
	local result = table.pack(pcall(step.update, alpha))
	if not result[1] then
		table.insert(self._errors, tostring(result[2]))
	end
end

local function maybeDone(self: Timeline)
	if self._time >= self._length and not self._doneFired then
		self._doneFired = true
		if self._onDone ~= nil then
			self._onDone()
		end
	end
end

local function move(self: Timeline, to: number)
	local from = self._time
	while self._next <= #self._sorted do
		local step = self._sorted[self._next]
		if step.at <= to then
			self._next += 1
			runStep(self, step)
		else
			break
		end
	end
	for _, step in self._sorted do
		updateStep(self, step, from, to)
	end
	self._time = to
	maybeDone(self)
end

local function advance(self: Timeline, dt: number)
	if type(dt) ~= "number" or not validAt(dt) or dt < 0 then
		return
	end
	move(self, self._time + dt)
end

local function seek(self: Timeline, t: number)
	if type(t) == "number" and validAt(t) and t > self._time then
		move(self, t)
	end
end

local function skip(self: Timeline)
	if self._length > self._time then
		move(self, self._length)
	end
end

local function isDone(self: Timeline): boolean
	return self._time >= self._length
end

local function getTime(self: Timeline): number
	return self._time
end

local function getLength(self: Timeline): number
	return self._length
end

local function onDone(self: Timeline, fn: () -> ())
	self._onDone = fn
	if self._time >= self._length and not self._doneFired then
		self._doneFired = true
		fn()
	end
end

local function getErrors(self: Timeline): { string }
	return self._errors
end

function Timeline.new(steps: { Step }): Timeline
	local wrapped: { Wrapped } = {}
	if type(steps) == "table" then
		for i, step in steps do
			if type(step) == "table" and type(step.at) == "number" and validAt(step.at) then
				table.insert(wrapped, { s = step, order = i, at = step.at })
			end
		end
	end
	table.sort(wrapped, function(a: Wrapped, b: Wrapped): boolean
		if a.at ~= b.at then
			return a.at < b.at
		end
		return a.order < b.order
	end)

	local sorted: { Step } = {}
	local length = 0
	for _, w in wrapped do
		table.insert(sorted, w.s)
		local e = stepEnd(w.s)
		if e > length then
			length = e
		end
	end

	local self: Timeline = {
		_time = 0,
		_length = length,
		_sorted = sorted,
		_next = 1,
		_errors = {},
		_doneFired = false,
		_onDone = nil,
		advance = advance,
		seek = seek,
		skip = skip,
		isDone = isDone,
		time = getTime,
		length = getLength,
		onDone = onDone,
		errors = getErrors,
	}
	return self
end

return Timeline
