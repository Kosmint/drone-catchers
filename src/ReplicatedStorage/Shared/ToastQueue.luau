--!strict
-- ToastQueue (#872): pure timing for the base "Notify" toast, no Roblox services.
-- A toast that arrives while a window covers the base (the toast layer sits under the panels) waits
-- until nothing covers the base any more. Rules:
--   * first in, first out; a text already waiting or showing is not added again; at most `max`
--     wait, one more drops the oldest waiting one;
--   * nothing shows while `blocked`; after the last window closes, `settle` seconds of free time pass
--     first (Daily Rewards can open right after another panel);
--   * a toast shows for `seconds`; a window opening over it before `seenAfter` seconds were visible
--     sends it back to the front of the queue (full time again), after that it counts as seen.

export type Config = { seconds: number, seenAfter: number, settle: number, max: number }

local ToastQueue = {}
ToastQueue.__index = ToastQueue

export type Queue = typeof(setmetatable(
	{} :: {
		cfg: Config,
		waiting: { string },
		current: string?,
		shownFor: number,
		freeFor: number,
	},
	ToastQueue
))

function ToastQueue.new(cfg: Config): Queue
	return setmetatable({
		cfg = cfg,
		waiting = {},
		current = nil,
		shownFor = 0,
		freeFor = cfg.settle, -- nothing covers the base at start: no extra wait
	}, ToastQueue)
end

function ToastQueue.push(self: Queue, text: string)
	if text == self.current or table.find(self.waiting, text) then
		return
	end
	table.insert(self.waiting, text)
	while #self.waiting > self.cfg.max do
		table.remove(self.waiting, 1)
	end
end

-- the text to show now, or nil
function ToastQueue.step(self: Queue, dt: number, blocked: boolean): string?
	local cfg = self.cfg
	if blocked then
		self.freeFor = 0
		local cur = self.current
		if cur then
			if self.shownFor < cfg.seenAfter then
				table.insert(self.waiting, 1, cur) -- not seen yet: comes back, full time
			end
			self.current = nil
		end
		return nil
	end
	self.freeFor += dt
	if self.current then
		self.shownFor += dt
		if self.shownFor >= cfg.seconds then
			self.current = nil
		end
	end
	if not self.current and self.freeFor >= cfg.settle and #self.waiting > 0 then
		self.current = table.remove(self.waiting, 1)
		self.shownFor = 0
	end
	return self.current
end

return ToastQueue
