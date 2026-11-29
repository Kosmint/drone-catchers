--!strict
-- BaseEvents (Stage 5 contract): client-side signals between the base station UIs, so each
-- station (Hangar, Workshop, Market, Storage) can be built in its own file without editing the
-- others. Fire from the owner listed; anyone may listen.
--
--   StationOpened(stationId)               station UI opened (the station's controller)
--   StationClosed(stationId)               station UI closed (the station's controller)
--   UpgradeBought(category, id, newLevel)  after BuyUpgrade said ok (Hangar / Workshop / Storage UI);
--                                          displays (drone stand, rocket on the pad) update from it
--   CreaturesSold(count, coins)            after SellCreatures said ok (Market UI); coin burst FX
--   IncomeTick(amount)                     coins from online income arrived (fired by the HUD when
--                                          coins rise outside a sale; used for the +coins popup)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Signal = require(ReplicatedStorage.Shared.Util.Signal)

local BaseEvents = {}

BaseEvents.StationOpened = Signal.new() -- (stationId: string)
BaseEvents.StationClosed = Signal.new() -- (stationId: string)
BaseEvents.UpgradeBought = Signal.new() -- (category: string, id: string, newLevel: number)
BaseEvents.CreaturesSold = Signal.new() -- (count: number, coins: number)
BaseEvents.IncomeTick = Signal.new() -- (amount: number)

return BaseEvents
