--!strict
-- TradeLocks (Stage 7.5 #306 review item 1): which creatures a player has in an open trade or gift.
-- No requires, so every mutating service (sell, evolve, fuse, place, equip, launch) can ask without a
-- require cycle through TradeService. TradeService.init binds the real answers; until then nothing is
-- locked. Every service refuses with the reason code "in_trade".

local TradeLocks = {}

TradeLocks.REASON = "in_trade"

local lockedFn: ((Player, string) -> boolean)? = nil
local committingFn: ((Player) -> boolean)? = nil

function TradeLocks.bind(locked: (Player, string) -> boolean, committing: (Player) -> boolean)
	lockedFn = locked
	committingFn = committing
end

-- true while uid is in this player's open offer (trade offer or gift being offered), from the first
-- offer until the trade / gift closes (including its commit)
function TradeLocks.isLocked(player: Player, uid: string): boolean
	local fn = lockedFn
	return fn ~= nil and fn(player, uid)
end

-- true if any of uids is locked
function TradeLocks.anyLocked(player: Player, uids: { string }): boolean
	for _, uid in uids do
		if TradeLocks.isLocked(player, uid) then
			return true
		end
	end
	return false
end

-- true while a trade / gift of this player is being written and applied
function TradeLocks.isCommitting(player: Player): boolean
	local fn = committingFn
	return fn ~= nil and fn(player)
end

return TradeLocks
