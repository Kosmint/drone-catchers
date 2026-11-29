--!strict
-- ReactionLimiter (#216): in-memory spam limits for preset reactions (pure, no Roblox APIs).
--   ReactionLimiter.new(cooldown, window) -> limiter
--   limiter:check(sender, target, reactionId, now) -> (ok, reason?, wait?)
--       reason "cooldown": the sender reacted less than `cooldown` seconds ago (any target)
--       reason "already":  the sender sent this reaction to this target less than `window` ago
--   limiter:commit(sender, target, reactionId, now)   record an accepted reaction
--   limiter:forget(sender)                            drop everything about a sender
--   limiter:prune(now)                                drop expired pairs and idle senders; on
--       leave SocialService prunes instead of forgetting, so rejoining never resets the window
--   limiter:size(sender) -> number                    remembered (target, reaction) pairs
-- Sender/target keys are any value (SocialService uses UserIds). Expired pairs are pruned on
-- commit, so a long session never grows the table past the live window.
-- Unit tests: scripts/tests/ReactionLimiter.spec.luau (run with lune).

export type Limiter = {
	cooldown: number,
	window: number,
	senders: { [any]: { last: number, sent: { [string]: number } } },
	check: (self: Limiter, sender: any, target: any, reactionId: string, now: number) -> (boolean, string?, number?),
	commit: (self: Limiter, sender: any, target: any, reactionId: string, now: number) -> (),
	forget: (self: Limiter, sender: any) -> (),
	prune: (self: Limiter, now: number) -> (),
	size: (self: Limiter, sender: any) -> number,
}

local ReactionLimiter = {}

local function pairKey(target: any, reactionId: string): string
	return tostring(target) .. "|" .. reactionId
end

local function check(
	self: Limiter,
	sender: any,
	target: any,
	reactionId: string,
	now: number
): (boolean, string?, number?)
	local s = self.senders[sender]
	if not s then
		return true, nil, nil
	end
	local since = now - s.last
	if since < self.cooldown then
		return false, "cooldown", math.max(0, self.cooldown - since)
	end
	local at = s.sent[pairKey(target, reactionId)]
	if at and now - at < self.window then
		return false, "already", math.max(0, self.window - (now - at))
	end
	return true, nil, nil
end

local function commit(self: Limiter, sender: any, target: any, reactionId: string, now: number)
	local s = self.senders[sender]
	if not s then
		s = { last = now, sent = {} }
		self.senders[sender] = s
	end
	s.last = now
	for k, at in s.sent do
		if now - at >= self.window then
			s.sent[k] = nil
		end
	end
	s.sent[pairKey(target, reactionId)] = now
end

local function forget(self: Limiter, sender: any)
	self.senders[sender] = nil
end

local function prune(self: Limiter, now: number)
	for sender, s in self.senders do
		for k, at in s.sent do
			if now - at >= self.window then
				s.sent[k] = nil
			end
		end
		if next(s.sent) == nil and now - s.last >= self.cooldown then
			self.senders[sender] = nil
		end
	end
end

local function size(self: Limiter, sender: any): number
	local s = self.senders[sender]
	local n = 0
	if s then
		for _ in s.sent do
			n += 1
		end
	end
	return n
end

function ReactionLimiter.new(cooldown: number, window: number): Limiter
	return {
		cooldown = cooldown,
		window = window,
		senders = {},
		check = check,
		commit = commit,
		forget = forget,
		prune = prune,
		size = size,
	}
end

return ReactionLimiter
