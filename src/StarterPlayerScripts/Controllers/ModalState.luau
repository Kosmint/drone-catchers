--!strict
-- ModalState (phone test 2026-12-03, K2): which windows cover the base right now, by reason.
-- The base HUD is "covered" while at least one reason is open; then it hides LAUNCH, the chapter
-- line, the CH picker and the HUD chips (Buddy, Storage). The wallet (Credits) stays visible, under
-- the panels (UiLayers), except under the Launch Console, the Observatory and the Tech unlock show (HUDController
-- WALLET_HIDING_REASONS, #443). Closing the last window brings everything back.
--   * Every station panel joins through BaseEvents.StationOpened / StationClosed (listened here,
--     once), reason "station:<id>".
--   * Windows that are not stations call cover/uncover themselves with their own reason:
--     "welcomeBack", "launchConsole", "techUnlock", "settings", "potions", "fusion", "expansion".
-- A reason is a set member, not a counter: covering twice and uncovering once uncovers. Two
-- different windows never fight (the old single setLaunchHidden boolean let one window's close
-- show LAUNCH under another one still open).
-- Every window uncovers on its own close path (stations fire StationClosed from close()); no
-- blanket reset on respawn, which would bring LAUNCH back under a window still showing
-- (Welcome Back stays up across the first spawn).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Signal = require(ReplicatedStorage.Shared.Util.Signal)
local BaseEvents = require(script.Parent.BaseEvents)

local ModalState = {}
ModalState.Changed = Signal.new() -- (covered: boolean)
ModalState.ReasonsChanged = Signal.new() -- () any reason opened or closed (#443: the wallet)

local open: { [string]: boolean } = {}
local covered = false

local function update()
	local now = next(open) ~= nil
	if now ~= covered then
		covered = now
		ModalState.Changed:Fire(covered)
	end
end

function ModalState.cover(reason: string)
	if type(reason) ~= "string" or reason == "" then
		return
	end
	local was = open[reason]
	open[reason] = true
	update()
	if not was then
		ModalState.ReasonsChanged:Fire()
	end
end

function ModalState.uncover(reason: string)
	if open[reason] then
		open[reason] = nil
		update()
		ModalState.ReasonsChanged:Fire()
	end
end

function ModalState.isCovered(): boolean
	return covered
end

-- the open reasons (tests, the UI overlap check)
function ModalState.reasons(): { string }
	local out: { string } = {}
	for r in open do
		table.insert(out, r)
	end
	table.sort(out)
	return out
end

function ModalState.clear()
	table.clear(open)
	update()
	ModalState.ReasonsChanged:Fire()
end

-- the reason a station panel covers with (one place for the "station:" prefix)
function ModalState.stationReason(stationId: string): string
	return "station:" .. tostring(stationId)
end

BaseEvents.StationOpened:Connect(function(stationId: string)
	ModalState.cover(ModalState.stationReason(stationId))
end)
BaseEvents.StationClosed:Connect(function(stationId: string)
	ModalState.uncover(ModalState.stationReason(stationId))
end)

return ModalState
