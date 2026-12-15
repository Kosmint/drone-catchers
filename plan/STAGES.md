# STAGES — Build Plan

Each stage ends at a **Gate**. A gate passes only when ALL are true:
1. Every task checked in `PROGRESS.md`.
2. Playtested in Studio (`start_stop_play`), console has **no errors/warnings from our code**.
3. Screenshots (`screen_capture`, `video_capture` for motion) of key moments, judged against the quality bar (`03_ART_AND_AUDIO.md` §1).
4. Works on PC + mobile emulation (from Stage 2 on).
5. Summary + screenshots in a gate Issue for the humans. No vote is needed: the next stage starts, and
   their feedback becomes Issues. A human can pause with `dur` (see `AGENTS.md`).
6. Place saved + backup in `backups/`.

Estimates are guides, not targets. Total ≈ **2.5–3.5 weeks** of focused work. Never rush a gate.

**Status (2026-12-15):** the game is public since 2026-12-09 (v768 live on 2026-12-15; the current
version is at the top of `PROGRESS.md`). Boxes below were ticked from
the work on `main` and `plan/PROGRESS.md`; open boxes carry a note. Gate history and details: `PROGRESS.md`.

---

## Stage 0 — Foundations (≈0.5 day)
- [x] Inspect the place (`search_game_tree`), clear default junk, Lighting = Future, decide StreamingEnabled (likely off; revisit in polish).
- [x] Hierarchy from `01_ARCHITECTURE.md` §2.
- [x] Shared utils: Signal, Trove, Spring, StateMachine, WeightedRandom, NumberFormat, Cinematic timeline, Types.
- [x] `Net` module: all remotes in one place, rate limiting + type validation.
- [x] Config modules stubbed with Chapter 1 data (rarities, modifiers, creatures, upgrades, balance).
- [x] ServerMain / ClientMain bootstraps with ordered init + error isolation.
- [x] DataService v1 (session lock, retries, autosave, BindToClose, migration hook; Studio fallback).
- [x] Debug command module (Studio/owner only).
- [x] Unit tests: NumberFormat, WeightedRandom, cost formulas.
- [x] **Code backup:** `git init` in the project folder (with `.gitignore` for backups/*.rbxl if large), export every script from Studio into `src/` (mirroring the Studio hierarchy, `.luau` files), first commit.
**Gate:** game runs, data persists, debug commands work, tests pass, code backed up in git.

## Stage 0.5 — Style Test (≈0.5 day) — protects the whole project
**Goal:** prove the Astroneer-inspired stylized low-poly look works in Roblox *before* mass-producing assets.
- [x] Lighting baseline: Technology Realistic/Future (set by user), ShadowSoftness (try ~0.4–0.6 for soft stylized shadows), Atmosphere, ColorCorrection, Bloom tuned to the pastel palette.
- [x] Build in final style: **1 creature** (e.g. Cloud Puff, with idle motion + rarity glow), **1 cloud cluster**, **the T1 drone**, **a slice of Low Sky** (sky gradient + parallax clouds) and a hint of the base ground.
- [x] Try both approaches and pick the better: hand-built faceted Parts/MeshParts vs. `generate_mesh`/`generate_procedural_model` refined by hand.
- [x] Screenshots from the side-view flight camera angle (how players will actually see it) + a close-up.
- [x] Write the chosen recipe (materials, colors, facet density, glow rules) into `03_ART_AND_AUDIO.md` as the style guide all later assets follow.
**Gate:** user approves the look. If not → iterate here, never move on with a look the user dislikes.

## Stage 1 — Flight Prototype (greybox, ≈1 day)
- [x] Port the **approved demo feel** (PROGRESS.md numbers); user confirms it feels the same in Roblox.
- [x] FlightSpace + side-view `Scriptable` camera (lead + smoothing).
- [x] InputController (PC / gamepad / mobile) — load `rbx-input-action-system`.
- [x] Drone sim: accel/drag, tilt, bounds, ceiling.
- [x] Virtual altitude + Ch1 zone detection + basic sky color change.
- [x] ExpeditionService: launch → runState with seed; deterministic spawn lists client & server.
- [x] Creature spawning (pooled) with Drifter / Skittish (fish-like darting) / Swarm.
- [x] Beam: aim, cone, pull, struggle; ReportCatch validation; server modifier/size roll.
- [x] Battery, cargo, Recall, basic return; temporary HUD.
**Gate:** user plays and it feels good. Greybox allowed only here.

## Stage 2 — Flight Visuals Ch1 + Catch Presentation (≈2 days → took longer after the sky reset)
Direction since 2026-11-25: the flight copies the **approved browser demo** (flat low-poly 2D sky). Zones: Low Sky / Sunset Heights / Edge of Space (no Storm Layer). Atmosphere/painted-sky/3D-cloud presets were tried and dropped.
- [x] Demo sky (`SkyController`, art from `art/demo_sky.py`, ids in `Config/SkyArt`): altitude gradient, sun glow, stars, ringed planet, moon, far mountains, 80 flat clouds at parallax depths; per-zone colour correction (`ZoneLighting`).
- [x] Sky works at low graphics quality (phones): sky cards close enough not to be culled; Roblox sun hidden in flight (#51 → PR #53).
- [x] 2D low-poly **Earth** rising at Edge of Space and sinking as you climb (#30, #42).
- [x] Drone T1 polish: outline, thruster glow/trail, nav lights, rotor spin-up (#31).
- [x] Beam VFX (rarity-tinted, intensity by progress, tether, struggle) + creature lean/wobble (#22).
- [x] Catch animation: corkscrew pull, squash & stretch, intake flash, drone gulp-hop, cargo pop (#27).
- [x] Celebration tiers T0–T5 (`Config/Celebrations`, `TimeScale` slow-mo) (#28); hollow rings + lighter T5 colour shift (#50 → PR #52).
- [x] **Catch Card** for T3+ (ViewportFrame, rarity gradient, modifier/size chips, queue) (#23); T3+ show the card instead of the toast. Epic header wording (#55).
- [x] Epic blink: Epics teleport around the drone while pulled, deterministic, server-checked (#43).
- [x] Mission Control HUD: battery, hull, altimeter with zone bands + engine limit, cargo bay, Recall, warning banner, results; phone rules (touch ≥ 44 px, labels ≥ 10 px) (#24). MAX LIMIT overlap (#47).
- [x] Scanner: range ring, `?` edge blips beyond range, rarity rings, Hidden reveal on screen (#29 → PR #49).
- [x] Mobile check in the Device Simulator (#32; phone tests in PRs #98, #99, #101).
- Moved out of Stage 2: active potions row on the HUD (Stage 7, PotionService), creature models second pass (Stage 6), hazards + sound (Stage 3).
**Gate (#54):** every zone screenshot is thumbnail-worthy; catches feel rewarding; HUD and sky checked on PC + phone; then delete `ServerStorage.OldScenery`. **Passed 2026-11-28** (decisions on #54; OldScenery deleted).

## Stage 3 — Mood, Hazards Ch1, Return Trip, Soundscape (≈1.5 days)
- [x] MoodController (Calm/Tension/Danger/Triumph) + post-processing, shake, vignette, FOV; shake accessibility toggle.
- [x] Audio foundation: SoundGroups, placeholder music layers (calm/tension/danger/base), crossfades, Config/Audio.
- [x] Ch1 hazards at high quality: wind gusts, storm + telegraphed lightning, meteor showers (close-pass whoosh/shockwave/shake even on misses), sky predators, thin air/cold.
- [x] Hazard rewards: boosted rare spawns/modifiers during hazards.
- [x] Hull system; **drone explodes at 0 hull → emergency capsule returns half the cargo** (rarest always saved).
- [x] Re-entry descent; battery death → Emergency Tow + fee. **Changed 2026-12-01 (#357, PR #359):** Recall no longer starts the steered ~24 s glide. The camera holds still, the drone dives fast (~2.4 s), the launch cloud curtain closes over the screen, the world switches behind it and the clouds part at the base (~3.3 s in all). This replaces the Stage 2 gate decision (#54) that the descent is not skippable.
- [x] Remaining behaviors: Phaser, Heavy, Hidden, Conditional, Aggressive, Mimic, Burrower, Caller.
- [x] SoundscapeController: living-sky ambience (growls, roars, creaks, whale calls, panned), giant background silhouettes, **rare creature calls + direction hint**.
**Gate:** a run goes calm → tense → intense → relief; hazards look and sound great; rare calls make the user want to hunt.

## Stage 4 — Rocket & Launch Sequence (≈1 day)
- [x] Rocket T1 (scrappy) + T2 (clean) at high quality; engine levels visibly add engines/exhausts/fins/lights.
- [x] Launch pad + console (ProximityPrompt), chapter selector.
- [x] Countdown, ignition VFX/SFX, pad steam, rumble.
- [x] Timing mini-game (Perfect/Good/Bad), server-clamped.
- [x] 3D rocket filmed side-on, ascent → smooth transition to flight view; separation; drone deploy.
- [x] Ascent debris steering (ready for Ch2); launch cooldown.
**Gate:** launch looks/sounds great, no camera pops.

## Stage 5 — Base Core: Plot, Hangar, Workshop, Market, Storage, Economy (≈2 days)
- [x] Base environment: plateau, terrain, paths, lighting, sky view, day/night, ambient life.
- [x] BaseService: plot assignment, station unlock flags, expansion framework.
- [x] Drone Hangar (model + UI): 7 drone upgrades, drone display updates.
- [x] Rocket Workshop: engine/fuel/heat shield; rocket on pad updates.
- [x] Market: sell UI + **High Demand board** (rotating, countdown, +50–200%).
- [x] Storage Vault: capacity + upgrades.
- [x] EconomyService (online income ticks), UpgradeService, purchase animations.
**Gate:** full loop playable: launch → catch → sell → upgrade → fly higher. Base looks finished.

**Social layer** (added 2026-11-29 after the Stage 5 gate; built alongside Stage 6, own checks; `00_GAME_DESIGN.md` §5c):
- [x] Other players' launches seen from the base: their rocket rises from their pad + short contrail; "<name> launched!" toast (rate-limited, can be turned off).
- [x] Players panel: **Visit** (server teleport to their plot) and **Return home**; visitors can't use the owner's stations. Aquarium visits once the Stage 6 aquarium is in.
- [x] Preset reactions only (heart / star / clap), server-validated with a spam limit; counts on the plot sign; totals saved.
- [x] Leaderboards at spawn: Richest, Highest Altitude, Rarest Find (OrderedDataStore, throttled writes, cached reads; moved from Stage 12).
**Check:** with 2+ players (Studio multi-client test): launches, visits and reactions work; no free text; spam is refused; boards fill and refresh.

## Stage 6 — Creatures, Galaxy Aquarium, Boosts, Modifiers, Collection (≈2.5 days)
- [x] Final models for 12 Ch1 creatures × 3 stages, idle animations, consistent style.
- [x] **Galaxy Aquarium**: beautiful starry zero-g dome, **zero-g swim controller** (PC/mobile/gamepad), creatures roam (boids), click for info card.
- [x] Boost slots UI + BoostService (5 families) + boost display.
- [x] Income per creature (×2 in boost slots).
- [x] **Modifiers**: 12 visual presets (flight + aquarium), multipliers, Catch Card tag.
- [x] **Modifier Infuser** + **Luck Reactor** stations (luck math hooked up; rifts come later).
- [x] Collection Book (silhouettes, stages, modifiers seen, completion rewards).
- [x] Size roll (decide with user).
- [x] **Companion (free, §5d):** equip a caught creature; it follows you at the base (others see it) and floats beside the drone in flight; small bonus within the boost caps; 1 slot (2nd from progress later); `origin` field on owned items.
**Gate:** creatures look great in flight AND aquarium; swimming among them feels magical.

## Stage 7 — Evolution Lab, Research, Potions, Persistence & Expansion (≈2 days)
- [x] Evolution Lab machine: **Stage Evolution** (duplicates, coins, time) and **Fusion** (3/5/10 same-rarity → next rarity) with animations and timers.
- [x] Research Station: tech tree (Drone Tech / Economy / Exploration / Lab), real-time timers.
- [x] PotionService: all potions (Luck, Modifier, Speed, Battery, Magnet, Coin, Evolution, Research), HUD timers, stacking rules; **Potion Brewery** (coins + essence).
- [x] Offline earnings + "Welcome back" popup.
- [x] Base expansions (build-in animation), more slots/storage/aquarium size.
- [x] Settings menu (music/SFX volume, shake toggle).
- [x] Data stress tests: rejoin, leave mid-run, rapid purchases, mid-timer leaves, shutdown.
**Gate:** no data loss; timers survive offline; returning feels rewarding.

## Stage 7.5 — Gifts & Trading (≈1.5 days; right after Stage 7, once its data gate passes; `00_GAME_DESIGN.md` §12d)
- [x] Re-read Roblox's current rules on in-experience trading/gifting; PolicyService checks (fail closed), hidden for accounts that may not trade.
- [x] Gift: same server, Accept/Decline, 5 gifts sent per day, storage check. Creatures and pets only (no coins).
- [x] Trade screen: both offers on one screen, any change resets both confirmations, 5 s countdown.
- [x] TradeService: offered items locked, one trade per player, journal (`TradeStore`) + idempotent apply, trade records in both profiles; Robux items (`origin = "robux"`) never offered.
- [ ] Dupe tests: leave mid-countdown / mid-commit, shutdown mid-commit, two trades with the same item, gift during trade/sell/place, rejoin elsewhere right after. **Open:** #232, before trade is switched on (trade ships off, B4).
**Gate:** every dupe test passes twice in a row; no item lost or doubled; kids can't send free text. **Trading is not published before the dupe tests pass.**

## Stage 8 — Creature Packs, Sky Events, Observatory (≈1.5 days)
- [x] Pack system: Guarded Giant, Herd + Leader, Escort, Bait & Ambush, Symbiotes.
- [x] SkyEventService: zone-based events (Thunderstorm, Meteor Shower, Star Shower, Aurora Night, Crystal Hail, Whale Migration, Rift Storm… Ch2 ones in Stage 9), schedules + random, spawn/modifier multipliers, server-wide timers.
- [x] Event visuals/audio + "EVENT ACTIVE" HUD indicator.
- [x] Observatory: telescope camera view with sky map showing **where** events are active, upcoming timers, rare sightings.
**Gate:** events make the user want to launch *now*; packs are challenging but fair.

## Stage 9 — Chapter 2: Near Space (≈2.5 days)
- [x] Orbital Booster tech unlock cinematic + Rocket T3 (#337 → PR #374; reset warning + confirm #376).
- [x] Zones 2.1/2.2/2.3 presets + parallax (PR #375). Earth and Moon stay **2D** at a high bar, no 3D (decided on #338/#404); richer Moon art #448 waits for its upload. Moon art merged (#448); Earth polish → #404 (post-release).
- [x] Hazards: debris, satellites, micrometeoroids, radiation belt, asteroid collisions; ascent debris dodging (#339 → PR #379).
- [x] Ch2 events: Nebula Bloom, Solar Flare, Comet Pass, Eclipse, Blood Moon (#341 → PR #380, #381 → PR #383).
- [x] 11 Ch2 creatures × 3 stages (Mythic, Celestial; Nebula modifier), Ch2 packs (#340 → PR #387, packs PR #383).
- [x] Space music set + space soundscape; Drone T2 (PR #445, PR #450, PR #405). Sound picks: the humans listen once.
**Gate:** reaching space feels like a big moment; Ch2 clearly a new world.

## Stage 10 — Achievements, Quest NPCs, Tutorial, Balancing (≈1.5 days)
- [x] Achievement Board (rocket levels, collection, rarities, rifts incl. huge Null reward, skill, economy).
- [x] Quest NPCs (Collector, Engineer, Astronomer, Merchant) with houses unlocked by expansions, rotating daily quests, chains.
- [x] Daily/weekly missions, daily login streak.
- [x] Onboarding tutorial (first 5 minutes).
- [x] Balancing pass with a simulation script: pacing Ch1 45–75 min, Ch2 2–3 h; luck/modifier/fusion economy; no grind walls.
**Gate:** fresh player goes from zero to space without confusion; always has a goal.

## Stage 11 — Luck & Rift Ladder (2.5D) (≈2.5 days)
- [x] RiftService: server roll per launch, 9 tiers (1/500 → 1/1B), odds ÷ luck, cap.
- [x] Drone Feed overlay (scanlines, noise, timestamp, glitchy HUD).
- [x] Rift zones R1–R9 (2.5D) with visuals, hazards (incl. otherworldly: Reality Tears, Echo Drone, Void Tendrils, Color Drain, Collapsing Space, Watcher Eyes, Singing Stars, Gravity Flip), exclusive creatures.
- [x] Entrances: screen effects R1–R5; cinematics R6–R9; Null full cinematic.
- [x] Rift rarities + celebration tiers T6–T10 + rift-only modifiers (Glitched, Null-touched).
- [x] One **Secret** creature each for Ch1 and Ch2.
- [x] Announcements (server R3+, global R6+ via MessagingService), Rarest Finds leaderboard, Rift Shrine/Odds Board, Collection Book rift page.
- [x] Debug: force rift tier.
**Gate:** every entrance recorded with `video_capture`; Null makes the user say "wow".

## Stage 12 — Monetization, Skins, Retention Extras (≈2 days)
- [x] Load `rbx-process-receipt-misuse`, `rbx-open-cloud-usage`, `roblox-dev:roblox-security`.
- [x] MonetizationService: pass ownership cache, idempotent ProcessReceipt with dedupe, PolicyService checks.
- [x] Create passes/products — **prices confirmed with user**, fair value, no absurd passes.
- [x] Gamepasses: Lucky Drone, Super Lucky Drone, 2× Coins, VIP, Extra Boost Slots, Bigger Storage, Auto-Collect, Fast Launch, Bigger Cargo. Auto-Collect dropped (#609).
- [x] Products: potions, Server Luck (announced), Coin Packs, Instant Recharge, premium skins.
- [x] **Skin Bay + SkinService**: rocket & drone skins with cosmetic effects (beam, trail, capture, flame, sound); coin / Robux / achievement / event sources.
- [x] **Companion pets, paid part (§5d):** 3 special sky/space-cub pets sold directly (99 Robux each, developer products, `origin = "robux"`), "+1 Pet Slot" gamepass (199 Robux, max 3 slots), "Pet Trail" gamepass (49 Robux); names chosen by the humans; Kosmint creates the IDs in the Creator Dashboard at the start of this stage, the lead puts them in config.
- [x] Shop Kiosk + HUD shop; odds displayed wherever luck is sold.
- [x] Codes, group reward, remaining leaderboards (Most Rifts, Collection %; the first three are built in Stage 5).
- [ ] Purchase tests incl. rejoin/duplicate receipts. **Open:** Studio fake receipts passed (every product type once, duplicate receipt, rejoin; 2026-12-14, #703); real purchases are human test A (#703).
**Gate:** purchases grant exactly once; restricted players see no paid random items; free path complete.

## Stage 13 — Buffer: Combos / Extra Content / Fixes (≈1 day)
- Combo bonuses, extra creatures/events, or fixes from earlier stages. Skip if not needed.

## Stage 14 — Polish, Performance, QA, Release (≈1.5 days)
- [ ] Perf profiling (`rbx-perf-profiling`), leak check (`rbx-luau-heap-profiling`), mobile 60 FPS. **Open.**
- [x] Device Simulator pass (phone/tablet/console). (phone/tablet matrix 2026-12-03, every PR since tested on the phone simulator)
- [x] Security review (`roblox-dev:roblox-reviewer`). (remote audit #687, `plan/qa/remote-audit.md`; sub-agent security review on every sensitive PR)
- [ ] Sound mix, UI consistency, typo pass; swap in user's music if ready. **Partly:** every sound slot filled (#759, #846); humans pick by ear on #118; user music not supplied.
- [x] Game icon/thumbnails captured in-game, title, description. (uploaded and live, release checklist B9-B11)
- [ ] Full playthrough Ch1→Ch2 + forced rift of every tier + every purchase + aquarium + lab; zero critical bugs. **Open:** Studio new-player run PC + phone and all purchase types done 2026-12-14; full Ch1→Ch2 + every rift tier not redone after release.
**Gate:** user is proud to publish it.

---

## Future (after release)
- Chapters 3–6 (Solar System → Deep Space → Another Galaxy → Black Hole), each ≈2–3 days, with new rarities, events, otherworldly hazards, rocket tiers T4–T7.
- More rift tiers and rarities.
- Rebirth / "Re-launch Program".
- Holiday events.
- Optional competitive multiplayer mode.
