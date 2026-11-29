--!strict
-- SfxLimiter (#244): pure per-key SFX rate limiter + multi-catch pitch ramp (no Roblox APIs).
--   SfxLimiter.new(config?) -> limiter
--   limiter:request(key, now) -> (allowed: boolean, pitchMult: number)
--   limiter:release(key)           free one active copy when a voice finishes or times out
--   limiter:activeCount(key) -> n  currently playing copies in key's bucket
--   limiter:reset()                clear all tracking state
--
-- Per key: blocks restarts within `cooldown` (default 0.25 s) and caps active copies at
-- `maxConcurrent` (default 2). Multi-catch keys (default CatchT0..CatchT2) share one bucket
-- with a wider window (`multiCatchWindow`, default 0.4 s) so a swarm plays one soft sound per
-- window, raising pitch by `pitchStep` (0.04) per catch in the burst up to `maxPitch` (1.2).
-- Unit tests: scripts/tests/SfxLimiter.spec.luau (run with lune).

export type Config = {
	cooldown: number?,
	maxConcurrent: number?,
	multiCatchKeys: { [string]: boolean }?,
	multiCatchWindow: number?,
	multiCatchReset: number?,
	pitchStep: number?,
	maxPitch: number?,
}

type BucketState = {
	active: number,
	lastPlay: number,
}

type MultiCatchState = {
	count: number,
	lastCatch: number,
}

export type Limiter = {
	cooldown: number,
	maxConcurrent: number,
	multiCatchKeys: { [string]: boolean },
	multiCatchWindow: number,
	multiCatchReset: number,
	pitchStep: number,
	maxPitch: number,
	buckets: { [string]: BucketState },
	multiCatch: MultiCatchState,
	request: (self: Limiter, key: string, now: number) -> (boolean, number),
	release: (self: Limiter, key: string) -> (),
	activeCount: (self: Limiter, key: string) -> number,
	reset: (self: Limiter) -> (),
}

local EPS = 1e-9
local MULTI_CATCH_BUCKET = "__multi_catch__"

local DEFAULT_MULTI_CATCH_KEYS: { [string]: boolean } = {
	CatchT0 = true,
	CatchT1 = true,
	CatchT2 = true,
}

local SfxLimiter = {}

SfxLimiter.DEFAULTS = {
	cooldown = 0.25,
	maxConcurrent = 2,
	multiCatchWindow = 0.4,
	multiCatchReset = 1.0,
	pitchStep = 0.04,
	maxPitch = 1.2,
}

local function copyKeys(src: { [string]: boolean }): { [string]: boolean }
	local out: { [string]: boolean } = {}
	for k, v in src do
		if v then
			out[k] = true
		end
	end
	return out
end

local function bucketKey(self: Limiter, key: string): string
	if self.multiCatchKeys[key] then
		return MULTI_CATCH_BUCKET
	end
	return key
end

local function request(self: Limiter, key: string, now: number): (boolean, number)
	if key == "" or now ~= now then
		return false, 1
	end
	local isMulti = self.multiCatchKeys[key] == true
	local bKey = if isMulti then MULTI_CATCH_BUCKET else key
	local existing = self.buckets[bKey]
	local bucket: BucketState
	if existing then
		bucket = existing
	else
		bucket = { active = 0, lastPlay = -math.huge }
		self.buckets[bKey] = bucket
	end

	if isMulti then
		local mc = self.multiCatch
		local sinceCatch = now - mc.lastCatch
		if sinceCatch >= -EPS and sinceCatch <= self.multiCatchReset + EPS then
			mc.count += 1
		else
			mc.count = 1
		end
		mc.lastCatch = now

		if now - bucket.lastPlay < self.multiCatchWindow - EPS then
			return false, 1
		end
		if bucket.active >= self.maxConcurrent then
			return false, 1
		end
		bucket.lastPlay = now
		bucket.active += 1
		local pitch = math.min(self.maxPitch, 1 + self.pitchStep * (mc.count - 1))
		return true, pitch
	end

	if now - bucket.lastPlay < self.cooldown - EPS then
		return false, 1
	end
	if bucket.active >= self.maxConcurrent then
		return false, 1
	end
	bucket.lastPlay = now
	bucket.active += 1
	return true, 1
end

local function release(self: Limiter, key: string)
	if key == "" then
		return
	end
	local bucket = self.buckets[bucketKey(self, key)]
	if bucket and bucket.active > 0 then
		bucket.active -= 1
	end
end

local function activeCount(self: Limiter, key: string): number
	if key == "" then
		return 0
	end
	local bucket = self.buckets[bucketKey(self, key)]
	return if bucket then bucket.active else 0
end

local function reset(self: Limiter)
	table.clear(self.buckets)
	self.multiCatch.count = 0
	self.multiCatch.lastCatch = -math.huge
end

function SfxLimiter.new(config: Config?): Limiter
	local cfg: Config = config or {}
	local d = SfxLimiter.DEFAULTS
	local rawCooldown = if cfg.cooldown ~= nil then cfg.cooldown else d.cooldown
	local rawMax = if cfg.maxConcurrent ~= nil then cfg.maxConcurrent else d.maxConcurrent
	local rawWin = if cfg.multiCatchWindow ~= nil then cfg.multiCatchWindow else d.multiCatchWindow
	local rawReset = if cfg.multiCatchReset ~= nil then cfg.multiCatchReset else d.multiCatchReset
	local rawStep = if cfg.pitchStep ~= nil then cfg.pitchStep else d.pitchStep
	local rawMaxPitch = if cfg.maxPitch ~= nil then cfg.maxPitch else d.maxPitch
	local rawKeys = if cfg.multiCatchKeys ~= nil then cfg.multiCatchKeys else DEFAULT_MULTI_CATCH_KEYS
	local multiCatchWindow = math.max(0, rawWin)

	return {
		cooldown = math.max(0, rawCooldown),
		maxConcurrent = math.max(1, math.floor(rawMax)),
		multiCatchKeys = copyKeys(rawKeys),
		multiCatchWindow = multiCatchWindow,
		multiCatchReset = math.max(multiCatchWindow, rawReset),
		pitchStep = math.max(0, rawStep),
		maxPitch = math.max(1, rawMaxPitch),
		buckets = {},
		multiCatch = { count = 0, lastCatch = -math.huge },
		request = request,
		release = release,
		activeCount = activeCount,
		reset = reset,
	}
end

return SfxLimiter
