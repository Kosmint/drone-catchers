--!strict
-- UiLayers (phone test 2026-12-03, K1): the ONE table of ScreenGui DisplayOrders. Every ScreenGui
-- takes its number from here by name, never a literal, so a new window can't land under the HUD
-- by accident (Welcome Back and the Launch Console did: 6 and 5, under the HUD's 10).
--
-- Bands (a higher DisplayOrder draws on top):
--    1 -  6  world-over effects and HUD-side chips: under the HUD, never over a window
--   10 - 12  the HUD (LAUNCH, wallet, flight HUD) and its own menus
--   14 - 16  panels and modals (stations, Welcome Back, Launch Console)
--   20 - 30  popups and cards (celebrations, catch card, toasts)
--   40 - 50  cinematics (launch, explosion, tech unlock)
-- While a panel or modal is open the base HUD hides its LAUNCH group and chips (ModalState, K2).
-- Shared values are fine (two panels never open at the same time).

local UiLayers = {}

-- world-over effects and chips (under the HUD)
UiLayers.MoodVignette = 1
UiLayers.WorldFxBack = 1 -- radiation haze, wind streaks
UiLayers.TelescopeVeil = 1 -- the night veil the telescope return fades out (under everything)
UiLayers.WorldFx = 2 -- lightning flash
UiLayers.HudChips = 4 -- Buddy chip, Storage chip (top right, under the wallet)
UiLayers.TouchControls = 5
UiLayers.HudButtons = 5 -- the aquarium slots button
UiLayers.SkyEventChip = 5
UiLayers.CloudTransition = 5 -- the launch/landing cloud cover (above the world, under the HUD)
UiLayers.ScreenFx = 6 -- cold frost, meteor flash, soundscape, zero-g

-- HUD
UiLayers.Hud = 10
UiLayers.HudFeed = 11 -- other players' launches
UiLayers.HudMenus = 12 -- HUD buttons that carry their own panel (settings, potions)

-- panels and modals
UiLayers.PanelBackdrop = 14 -- the telescope shot, under the Observatory panel
UiLayers.Panel = 15
UiLayers.PanelTop = 16 -- a panel opened over another one (Fusion over the Evolution Lab)

-- popups and cards
UiLayers.Celebration = 20
UiLayers.Popup = 25 -- purchase bursts, aquarium creature tags
UiLayers.Card = 30 -- catch card, expansion toast, launch minigame bar

-- cinematics
UiLayers.Cinematic = 40 -- launch FX, ascent debris flash
UiLayers.CinematicTop = 50 -- explosion, Propulsion Tech unlock show

return UiLayers
