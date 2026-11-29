--!strict
-- Unit tests for Shared/ReactionLimiter and Config/Social (run with lune).
-- Run from the repo root:  lune run scripts/tests/ReactionLimiter.spec.luau
-- Exits with code 1 if a test fails.

local process = require("@lune/process")
local MockShared = require("./lib/MockShared")

local mock = MockShared.create()
local Shared = mock.Shared
local Social = mock.require(Shared.Config.Social)
local ReactionLimiter = mock.require(Shared.ReactionLimiter)

local failures = 0

local function check(cond: boolean, msg: string)
	if not cond then
		failures += 1
		print("FAIL: " .. msg)
	end
end

-- config contract (#216)
check(Social.reactionCooldownSeconds == 3, "cooldown 3 s")
check(Social.sameTargetTypeSeconds == 600, "same target/type window 10 min")
check(Social.visitCooldownSeconds == 5, "visit cooldown 5 s")
check(#Social.reactions == 3, "three preset reactions")
for _, id in { "Heart", "Star", "Clap" } do
	local r = Social.reactionById[id]
	check(r ~= nil and r.attribute == "React" .. id, id .. " is known with attribute React" .. id)
end
check(Social.reactionById["Poop"] == nil, "unknown id is not a reaction")

local L = ReactionLimiter.new(Social.reactionCooldownSeconds, Social.sameTargetTypeSeconds)
local A, B, T1, T2 = 1, 2, 101, 102

-- first reaction is free
local ok = L:check(A, T1, "Heart", 0)
check(ok, "first heart allowed")
L:commit(A, T1, "Heart", 0)

-- per-sender cooldown, any target and any type
local ok2, reason2, wait2 = L:check(A, T2, "Star", 1)
check(not ok2 and reason2 == "cooldown", "cooldown blocks another target 1 s later")
check(wait2 ~= nil and math.abs((wait2 :: number) - 2) < 1e-9, "cooldown wait is 2 s")
check(not (L:check(A, T1, "Clap", 2.99)), "cooldown still active at 2.99 s")
check((L:check(A, T2, "Star", 3)), "cooldown over at 3 s")

-- same target + same type within 10 min
local ok3, reason3 = L:check(A, T1, "Heart", 10)
check(not ok3 and reason3 == "already", "same heart to same target refused at 10 s")
check(not (L:check(A, T1, "Heart", 599)), "same heart refused at 599 s")
check((L:check(A, T1, "Heart", 600)), "same heart allowed again at 600 s")
-- other types / other targets are fine after the cooldown
check((L:check(A, T1, "Star", 10)), "star to same target allowed")
check((L:check(A, T2, "Heart", 10)), "heart to other target allowed")
L:commit(A, T1, "Star", 10)
check(not (L:check(A, T1, "Star", 20)), "star now in its own window")
check((L:check(A, T1, "Clap", 20)), "clap still free")

-- senders are separate
check((L:check(B, T1, "Heart", 11)), "other sender is not on A's cooldown")
check((L:check(B, T1, "Heart", 11)), "other sender can heart the same target")
L:commit(B, T1, "Heart", 11)
check(not (L:check(B, T1, "Heart", 20)), "B now has its own window")
check(not (L:check(A, T1, "Star", 20)), "A unaffected by B")

-- a refused check changes nothing
local before = L:size(A)
L:check(A, T1, "Heart", 30)
check(L:size(A) == before, "check never records")

-- expired pairs are pruned on commit
check(L:size(A) == 2, "A remembers heart+star")
L:commit(A, T2, "Clap", 700) -- heart (0) and star (10) are older than 600 s
check(L:size(A) == 1, "expired pairs pruned")

-- cleanup on leave
L:forget(A)
check(L:size(A) == 0, "forget clears pairs")
check((L:check(A, T2, "Clap", 701)), "forgotten sender has no cooldown")
check(L.senders[A] == nil, "forget removes the sender entry")
check(L.senders[B] ~= nil, "forget leaves other senders")

-- prune: expired pairs and idle senders go, live windows stay (rejoin keeps the window)
local P = ReactionLimiter.new(3, 600)
P:commit(A, T1, "Heart", 0)
P:commit(B, T1, "Heart", 100)
P:prune(300)
check(P.senders[A] ~= nil and P:size(A) == 1, "live window survives prune")
check(not (P:check(A, T1, "Heart", 300)), "pruned limiter still refuses within the window")
P:prune(650)
check(P.senders[A] == nil, "idle sender with only expired pairs is dropped")
check(P.senders[B] ~= nil, "sender with a live pair is kept")
P:prune(700)
check(P.senders[B] == nil, "every sender gone once all windows expired")
P:commit(A, T1, "Star", 1000)
P:prune(1001)
check(P.senders[A] ~= nil, "sender inside the cooldown is kept")

if failures > 0 then
	print(("ReactionLimiter: %d failure(s)"):format(failures))
	process.exit(1)
end
print("ReactionLimiter: all tests passed")
