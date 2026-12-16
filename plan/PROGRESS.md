# PROGRESS

**Live:** the game is **public since 2026-12-09** (genre Simulation, max 6 players). Live place version **v784** (published by muhammet842 on 2026-12-16, between 06:51 and 07:14 UTC; v777-v783 are saves), code = `main` at 5f809b6 (#895; 287/287 scripts checked right after the publish); rollback point v784, the one before it v776 (2026-12-16, code 8379203), then v768 (2026-12-15) and v759 (#26). New in v784, all Studio-tested: #881 (#873 Daily text while today's reward is unclaimed), #882 (#877 tutorial step 7 says what to do without enough coins), #883 (#874 two price texts), #884 (#872 toasts wait while a panel is open, new `Shared/ToastQueue`), #886 (#876 flight-end fade covers the whole phone screen), #887 (#885 base toast fits between SHOP and the wallet), #889 (#869 gentle start ends after 10 saved flights, security-reviewed), ★#890 (#870 welcome creatures have fixed ids 90001-90003), #891 (#888 tech unlock bars reach the screen edges), #893 (#892 wallet and touch controls hidden during the tech unlock show), #895 (#894 aquarium SLOTS button left of LAUNCH, was hidden behind it). Known small findings left: none. Test results on #26. **On `main`, saved as v808 (2026-12-16, code afbd762, 294/294 scripts checked before the save), not published yet:** the first part of the UI pass (#904, #911-#915, #917, #918, #939, #941, #943, #946, #949, see "UI pass" below) and #900 (#404 the richer Low Orbit Earth: rounder curve, day/night edge, city lights, cloud swirls, thin atmosphere line, very slow drift; code 687ea24). New in v776 (code 8379203): ★#868 (#856 new players' first flights start next to creatures they can catch, chosen on the server), ★#871 (#862 the tutorial counts an upgrade or a placed creature that came early; when there is nothing to sell or place the card sends the player to catch one), #863 (#861 Hangar Hull row: 'next hit at Lv N', right singular / plural), #864 (#860 panel backdrops cover the whole screen); docs #866, ★#875, #878. Pre-publish test (2026-12-15) on #26. New in v768 (code a86622a): #843, #845, #846, #854, #858. Kids & Select fee paid (about 2026-12-14, review may be running). One real purchase on the live game passed (muhammet842, 2026-12-15: still there after a rejoin, product not named, #703); the other human tests (#703 A-F) are not done yet: overdue now that the game is live; the lead's Studio fake-purchase + new-player run of 2026-12-14 is on #703. After v756: merged #831 (#829 sky_events.py reproduces the committed PNGs, pixel-identical), #840 (#838 Luck Potion I / II tier badge); place saved as **v758** (not published), then published as v759 by muhammet842. 2026-12-14: #846 (#844 Chapter 1 zone calls filled); merged #843 (#841 phone toasts move above the tutorial card when it sits in their band) and #845 (#842 Skin Bay cards show a real in-game picture per skin, 2 Default + 7 skins uploaded by the lead, tap for a big preview; Sunset Stripes / Mint Scout blurbs no longer promise a body change), both Studio-tested PC + phone (live since v768). Later on 2026-12-14: independent review of #846 after its merge (APPROVE; follow-up #853, PR #854: zone calls cut at `maxDuration`); phone new-player run with real BEAM holds reaches tutorial 7/7, GentleStart hull 3/3 seen (#703); first flights sometimes have no creature in beam range for the first 30 s (3 of 7 flights, #856, fixed by #868); Aquarium Boost Slots list card cut on PC (#855, fixed by #858). Pending human decisions (sounds by ear, drone rotors, VIP crest) are collected on #703. Earlier: Stage 12 gate #703 (code done, only human tests left) + Stage 13-14 release prep (started 2026-12-08). Humans' decisions on #609 (prices as proposed, no Auto-Collect, Instant Recharge 25 R only on an empty battery, pets Nimbus / Comet / Luna, code LIFTOFF, luck items hidden for restricted accounts, 2x Coins above the boost cap); group **Droners** (106979416), 26 Roblox ids; VIP stays on sale (2026-12-08). Merged 2026-12-08: ★#729 8 products back on sale (Comet hidden for restricted accounts), ★#738 VIP cosmetics (tag, trail, base decor `Assets.Decor.VipDecor` at `Base.VipDecorSpot`), #741 trade UI phone layout, #742 human-test.md (A11-A13), #746 store icons (26 + game icon, drafts), #747 3 thumbnail drafts, #753 `plan/qa/release-checklist.md`, ★#754 new-player safety net (GentleStart: hull 3, battery x1.25, creatures x1.3 until the catch step / first 2 flights), #757 new-player copy (lifetime catches, plurals, percent upgrades, 0-cargo hint), #758 wallet glow under panels, #759 sound gaps (beam hum, coins, upgrade, recall, debrief, launch rumble, sky-event hum, rare call), #744 lock banners in studs, #762 no Daily panel over the tutorial, #756 tutorial card (device-aware beam hint, Caught N / 3, phone/PC placement), #763 shop cards use the uploaded icons (`Config/ShopIcons`), #764 checklist decisions (trade **off** at release) + pet texts match the models, #765 thumbnails retaken (phone, native size; pick on #703). #754 acceptance re-checked on phone: 5 catches in the first flight. Release test 2026-12-08 (phone + PC: flight, catches, sell, upgrade; console clean apart from the known 203785492 line) and place saved as **v678**; #768 (Welcome Back card only after 10+ min away, short absences get a toast) merged after it, place re-saved as **v681** for the private test (not published). Thumbnails retaken at 1920x1080 on the PC viewport (flight = the 1b framing, reward caption now COLLECT GLOWING CREATURES; pick on #703). Purchase feedback (advisor, 2026-12-08), verified in Studio with `receipt`: Pet1 / ServerLuck / PotionLuck1 / CoinPackSmall / SkinCometChaser all grant silently. Release blockers: #769 pet auto-equip + `PurchaseGranted` event + toast (Kosmint's Claude, sensitive), #770 Server Luck announcement + countdown chip (Kosmint's Claude), #771 buddy explanation (lead, PR #775); all three merged and Studio-tested PC + phone (★#774, #776, #775, plus #779 phone Storage row; purchase messages draw above panels via `PurchaseNoticeController.show`). After release blockers: #772 potion / coin pack / skin / group gift messages, #773 silent rewards outside the shop (achievement and sky-event skins, potion USE hint, promo code reward text, quest chain bonus) (both merged: ★#781, ★#782; place saved as v689, not published). Player-test findings (muhammet842, advisor-checked, 2026-12-08), all seen in Studio by the lead: merged #789 (#788 permanent land plaques removed, For Sale sign shows what the land gives), #791 (#784 quest card counter fits its text, tail clear of the portrait, next-quest countdown + chain step after a claim; buddy chip on two lines), #790 (#785 station panel badge grid 44 px cells with 8 px gaps, scrolls when it can't fit, panel 490 / 530 px; Sky Map row spacing; Potions scroll Y only). Studio (lead, place v693, then v695, not published): East Terrace crystals sit on rock bases, planter shrubs are round; Lab Wing redo (one focus: dome + hologram planet, far fewer neon parts and lights, dish / crates off the path); before/after on #703, waits for muhammet842's approval (old versions kept in `ServerStorage.StudioBackups`). Merged after them: #793 (#786 Fusion panel: Evolution hidden behind it, square slots, odds box, fixed Locked / status rows, compact two-column layout on short panels; Evolution EVOLVE no longer covers its boxes on phone) and #794 (#787 INVENTORY button under PLAYERS opens the Storage panel anywhere at the base, location filters All / Buddies / Aquarium / Storage with live counts), both Studio-tested PC + phone. Potions list drag verified on the phone simulator (real touches). East Terrace approved by muhammet842 (advisor decisions, 2026-12-08). Lab Wing round 2 (planters, crystals, patterned dome floor; neon 30, lights 8) saved as **v695**, waits for muhammet842's approval on #703. Lab Wing approved by muhammet842; backups deleted (v699). Plaza fixes (muhammet842's playtest, lead Studio work, v704): the VIP crown (`Base.VipDecorSpot`) moved off the Hangar-rocket path crossing to the plaza edge (-69, 0, 29) with its own VIP CROWN sign (template x1.25); Skin Bay / Shop / Achievements console boxes removed, the invisible `Prompt` part sits on the sign board so E shows on the sign (no script change). Merged: #797 (#796 Fusion odds box whole lines, reset + snap on scroll, 'more below' hint; Storage location/rarity filter groups; correct buddy status line), #799 (#798 Thunderstorm storm clouds are world cards at 205-355 studs with parallax, violet-grey, none in Edge of Space). Full flight + catch + sell + upgrade test on the phone simulator, console clean apart from 203785492; place saved as **v707** for muhammet842's private test publish (not published). Four-item request (2026-12-09): #804 (#802 aurora / sky events world-anchored), #808 (#806 telescope lens-frame opening), #807 (#805 shared DroneUpgradeKit on named mounts; Tier2 Root got CargoLeft/Right at 30/210 deg and ArmorFront/Right/Left/Back in Studio, backup `ServerStorage.StudioBackups.Tier2_before807mounts_20261209`), #803 (#801 launch camera: one fixed close frame, padY from the rocket bbox, framing picked before the cloud layer, nose kept in frame, blend starts at FOV 40; ASCENT_WIDE removed), #810 (#809 full-screen overlays use ScreenInsets None on phones); PC + phone tested, place saved as **v734** (not published). Player test of v734 (muhammet842, advisor-checked, 2026-12-09): merged #817 (#813 launch 3D cloud layer removed, framing + CloudTransition kept), #820 (Studio-only `DebugFlightTo` QA teleport), #821 (#816 drone rotors centred on their sockets in Studio, Tier1 + Tier2, plus `scripts/studio/drone_support_check.luau`, run after every drone change), #818 (#814 aurora smooth one-piece ribbon art 86438544115371, one-piece telescope strip, far events behind landmarks in the telescope), #819 (#812 sky events camera-locked at the pre-#804 depths with altitude parallax + zone band `Shared/SkyEventPlace`, aurora in the upper half of Edge of Space and visible at the 600 ceiling, SolarFlare clear of the chip); all PC + phone tested (Chapter 2 events flown), console clean apart from 203785492. StudioBackups: 15 approved-work backups deleted, 5 drone backups kept until muhammet842 approves the rotors (#703). Place saved as **v746** (not published). Audit of v746 (muhammet842, 2026-12-09): merged #827 (#825 one depth rule: atmosphere events (aurora, storm clouds, crystal hail, whales) in front of the space bodies, aurora OFFSET 4.2; space events (comet, nebula, solar flare, eclipse, blood moon) on the far layer; telescope aurora above the landmarks), #828 (#826 aurora as a northern-lights curtain: art 104998638184636 tiles seamlessly, new AuroraNight badge 80998299829691), #823 (#815 giant silhouettes slide with altitude and fade at inner zone borders; #822 closed as duplicate). Tested on PC + phone, flight and telescope, low quality tier included, plus a drone close-up on the phone; console clean apart from 203785492. The 5 drone backups are kept until muhammet842 approves the rotors in game (pending on #703). Place saved as **v747** (not published). Player test of v747 (muhammet842, 2026-12-09): merged #835 (#833 Storage rarity group starts with a counted All pill), #836 (#834 VIP decor is now a small gold crown + two VIP pennants on the Drone Hangar sign, Studio `Assets.Decor.VipDecor` + `Base.VipDecorSpot`; plots added after start wait for their VipDecorSpot), ★#837 (#832 per-potion bottle icons with effect glyphs in panel / HUD chips / Shop, running row with countdown and +time / WAIT / MAX / USE buttons, server refuses a second potion of the same effect (`otherRunning`, nothing spent)). PC + phone tested. muhammet842 approved the VIP crest for now but may change his mind: the old model stays in `ServerStorage.StudioBackups.VipDecor_preHangar_20261209` (+ old spot) until he decides (pending on #703). Place saved as **v756** (not published). Release state lives in `plan/qa/release-checklist.md`. Post-release: #404. Only helper: Kosmint's Claude (max 2 open Issues); Geminis and DeepSeek off.

**Stage 3:** closed 2026-11-29 (gate #183). **Stage 4:** closed 2026-11-29 (gate #186). **Stage 5:** closed 2026-11-29 (gate #204). Since 2026-11-29 the lead may merge PRs that touch no human files (AGENTS.md "Who merges", PR #182).

**Stage 2:** closed 2026-11-28 (gate #54; since PR #107 stages move on without a human vote, the lead's recommendations were taken as the gate decisions).

## Stage 1 gate feedback (user, 2026-11-24) — APPROVED, "continue with the second phase"
Liked: drone movement (lean, propellers, floor bounce), battery system, zones changing as you climb, launch/lounge flow.
Must change:
1. **UI** looks "AI-ish and simple" → real Mission Control HUD design (Stage 2).
2. **Clouds** look bad, especially in the distance → new cloud art; **each zone gets its own cloud types** (storm ≠ low sky).
3. **No green ground** → below the flight band is atmosphere/cloud sea, not an Earth-like field.
4. **Edge of Space: custom stars built into the scene** (not Roblox's skybox stars).
5. **Creatures must move/face in 3D**: pitch up when rising, down when sinking, turn left/right with movement.
6. Creature **models** too simple → Stage 6 (kept on list).
7. **Recall = player-controlled descent**, not an instant cut to base → Stage 3 re-entry (already planned).
8. Rocket launch into space → Stage 4 (already planned).

## Stage 3 checklist (started 2026-11-28; waves through helper Issues, contract #58 → PR #112)
- [x] Contract (#58 → PR #112): `Config/Hazards` + `Shared/HazardSchedule` (deterministic per run seed), `HazardHit` remote validated by `Shared/HazardRules` (window + slack, maxHits, hitGap), `Shared/Mood`, `Config/Audio`, `Shared/CatchRules`, `HazardEvents`/`HazardClient`, FlightController push/impulse/setHull, run hull = armor stat.
- [x] Audio foundation (#60 → PR #121): `AudioController` (music per mood with crossfade, SFX keys, 3D one-shots). Sound ids are placeholders until the humans pick them (#703).
- [x] Creature behaviours I (#68 → PR #113): Phaser (rhythmic phase-out, `Shared/PhaserRhythm`), Heavy (`resistMult`), Mimic (disguised, wiggle tell, reveal pop).
- [x] Cold (#65 → PR #122): Edge of Space 450–600, frost overlay from the corners with ice crystals, battery drain multiplier.
- [x] Hull 0 → explosion + emergency capsule (#66 → PR #123): `Shared/CapsuleRules`, cargo partly saved, results "Emergency capsule!".
- [x] MoodController (#59 → PR #125, finished by the lead): Calm/Tension/Danger/Triumph with hysteresis (up at once, down after 2.5 s), colour grade, vignette, slow red pulse, FOV −3°, golden triumph glow, music follows the mood; screen shake respects `settings.shake` (debug `setting shake <true|false>` until a settings UI exists).
- [x] Wind gusts (#61 → PR #126): Low Sky, 1 s streak warning, sideways push the player can fight.
- [x] Sky predators (#64 → PR #127): Cinder Snout (Sunset Heights, Rare, Aggressive): "!" + red glow telegraph, chase slower than the drone, bump = 1 hull via server-validated `PredatorHit` (Aggressive, active, not caught, 2 s cooldown per spawn, hull > 0), backs off 2 s, escapable.
- [x] Meteor showers client (#63 → PR #128): warning banner + side glow, bright meteors with trails, near-miss whoosh/shockwave/shake; balanced after review: a still drone takes ~1 hit per 30 s shower, none in the first 3 s, danger meteors get a 0.8 s sightline; hits counted on the server's confirmation.
- [x] Meteor reward server (#131 → PR #133): `Shared/HazardRewards`, Molten/Blazing ×3 while a shower is active at the catch altitude (server clock + spawn plan only), spec included.
- [x] Specs for HazardRules + CatchRules (#129 → PR #130).
- [x] Tense music relief (#134 → PR #135, lead): cold tension ends 15 studs below the band (calm music 10.3 s → 3.6 s after leaving), battery tension ends on Recall, a hull hit gives ~6 s Danger then Tension, music ducks during Triumph, `DevHooks.MoodState`.
- [x] Behaviours II (#69 → PR #136, finished by the lead while Çağan's PC was off): Puff Mole (Burrower, peeks from a flat cloud card behind the flight plane), Chime Lark (Caller, song rings gather its kind).
- [x] Workflow: the lead approves (`gh pr review --approve`) after a passed re-test (#137); the cloud helper falls back to GITHUB_TOKEN when the App secret is broken (#138).
- [x] Re-entry descent (#67 → PR #140, lead): steered ~25 s glide home with a heat trail, hazards stay live, no catching/battery drain; server `StartReturn` stops the battery clock at Recall (no tow fee after an in-time Recall).
- [x] Storm cells + lightning (#62 → PR #146, lead): dark cloud, kid-safe flicker (≤ 3 Hz), light-beam strike zone, bolt; a still drone takes ~1 hit per 5 strikes.
- [x] Client robustness + last strict type errors (#141, #92 → PR #143); CI strict type check (#92 → PR #145).
- [x] Placeholder sounds for the empty keys (PR #144). Sound choice by ear stays open (#703; #118 is closed), not a gate item.
- [x] Soundscape (#70 → PR #168, cloud helper): distant panned calls per zone + rare Epic+ call with an edge chevron; giant sky silhouettes (#162 → PR #169, lead): whale + ribbon fish behind the clouds, 1–2 per run from the seed. Settings panel (#139 → PR #166, Çağan's Gemini). Conditional meteor riders (#142 → PR #149).

## Stage 4 — Rocket & Launch Sequence (2026-11-29, gate #186)
- [x] Contract (#150 → PR #157): `Config/Rocket`, `Shared/LaunchRules` (+spec), `LaunchEvents`, server-graded `ReportLaunchTiming` (once, deadline, stored reply), run clock starts at deploy.
- [x] Studio (#151, lead): Rocket T1/T2 (Stage1–4 folders, UpperStage), launch pad + tower + console + RocketDisplay.
- [x] Countdown / ignition FX (#152 → PR #160), timing mini-game UI (#153 → PR #163), ascent camera + seamless blend to flight (#154 → PRs #159, #161), launch console + chapter selector (#156 → PR #165), ascent debris from Ch2 with server-validated hits (#155 → PR #164), pad rocket follows the engine level (#172 → PR #178), launch sound keys (PR #170).

## Stage 5 — Base Core (started 2026-11-29)
- [x] Contract (PR #171): `Config/Market` (High Demand board), `Config/Base` (plots, stations, `forSale`, overflow = auto-sell at full price), `Shared/EconomyRules` (+spec), `SellCreatures` / `BuyUpgrade` / `OfflineEarnings`, `BaseService` plot index, `BaseEvents`.
- [x] Station kiosks with `Prompt` terminals in `Workspace.Base` (lead, Studio v148; greybox).
- [x] Income, offline earnings, storage overflow (#176 → PR #184, cloud helper).
- [x] Hangar UI (#173 → PR #185) · Workshop UI (#174 → PR #191) · Market + High Demand (#175 → PR #194) · Storage UI (#177 → PR #188) · drone on the Hangar stand (#196 → PR #200) · purchase/sale animations (#193 → PR #195) · PlotLocator everywhere (#197 → PR #199).
- [x] Base ambience (#179 → PR #181).
- [x] Base environment (#180, lead, Studio, place v180): floating island + cloud sea, plaza/paths/decor, kiosk polish, spawn pad, day/night cycle (PR #192); per-player plots (#189 → PR #190, template built from Workspace.Base at runtime).
- [x] Launch fixes from a player report: rocket attachments on the right body axis + Studio AssetSanity check (PR #201), cloud transition hiding the sky switch (PR #202), Perfect/Good/Bad visuals (PR #203).
- **Social layer** (decided 2026-11-29 by the humans; written into the plan by design PR #214, open, waits for a human merge; built alongside Stage 6):
  - [x] Spawn leaderboards Richest / Highest Altitude / Rarest Find (#217 → PR #219, lead; OrderedDataStore; boards in `Workspace.Base.Leaderboards`, place v190). Live-server QA commands flag the profile (`stats.debugUsed`) so it never scores; `lbremove [userId]` cleans an entry.
  - [ ] Plot visits + preset reactions (#216 → PR #218, cloud helper; waits for a 2-player human test + human merge).
  - [ ] Other players' launches from the base (#215, Kosmint's Gemini, after #205).

## Stage 6 — Creatures, Galaxy Aquarium, Boosts, Modifiers, Collection (started 2026-11-29)
- [x] Contract (PR #198): `Config/Boosts`, `Shared/BoostRules` (+spec), `CreatureService` PlaceInHabitat/RemoveFromHabitat, QA `give` / `habitat`.
- [x] Collection Book (#206 → PR #210, Çağan's Gemini).
- [x] Aquarium creatures swim (boids) + tap info card with Remove (#211 → PR #213, Çağan's Gemini).
- [x] Galaxy Aquarium dome (lead, Studio): starry interior, nebula, floating rocks; exterior with gold ribs, glass shell (Transparency 0.15), entrance arch, "GALAXY AQUARIUM" sign, path + lamps from the plaza (place v194). `Center` moved to the sphere centre (0,0,50) (it was 11 studs high).
- [x] Modifier visual presets (#205 → PR #235). Boosts in income/runs (PR #209).
- [x] Zero-g swim (PR #224), boost slots UI (PR #225), Infuser + Luck Reactor (PR #239, Studio #237).
- [x] Final models for the 18 Ch1 creatures × 3 stages (#236, lead, Studio). Stage code `Shared/CreatureLook` (PR #242). Model-integrity check + detached-part fixes (PR #255). Idle animations (PR #258).
- [x] Free companion (PR #234) and other players' launches (PR #240): merged 2026-11-30 (humans).
- [x] Night fixes from the player (2026-11-30): panels close only with X/Esc/B (PR #249), catch-sound limiter (PR #251), calm temporary music (PR #253, candidates in #118), thin armor plates (PR #250), night shop lights (PR #252). Music volume 0.5 for new players (PR #254, human merge).
- Lead decisions (Stage 6, reversible, listed in #261): size roll stays as coded (option A of #238) until the humans decide. Roblox Cube creature meshes were stopped after the independent review rated the old models better (#248); the 3 Cube meshes are kept in `ServerStorage.CreaturePreview`.
- Lead decisions (Stage 5): storage overflow sells the cheapest extras at full price (never lose a creature); upgrades without an effect yet (fuel, heat shield, luck reactor, modifier infuser) are not for sale; first purchase of a 0-start upgrade costs the base price; 8 plots per server (server size must match).
- [x] Tooling: cloud helper installs stylua/selene/lune (#115), dispatch job removed (#120), cloud helper acts as the helper GitHub App (#124). First live test failed: `HELPER_APP_ID` secret has an invisible character, and the Claude step returns `is_error` in 0.6 s (subscription/OAuth); Kosmint to fix.
- Lead decisions (Stage 3):
  - meteor balance: a still drone takes ~1 hit / 30 s shower, a moving player can dodge all, no hits in the first 3 s;
  - predators chase at 30 studs/s vs drone 43, aggro 14, give up at 30 / 6 s;
  - lightning: the strike point is picked near the drone (every 3rd aims at it, others land to the side);
  - re-entry: no battery drain, 24 studs/s, hazards stay live, not skippable;
  - mood relief rules (#134);
  - a rare creature call doesn't change the mood;
  - gate videos are kept outside the repo (`drone-catchers-media/stage-3` on the lead PC).

## Stage 7 — Evolution Lab, Research, Potions, Persistence & Expansion (started 2026-11-30)
All merged on 2026-11-30. #260/#264/#267/#269/#271 were Studio-tested one by one; #274/#287/#289/#290/#292/#293 (+ #275/#282) together on `integration/stage7-evening` (place v267/v268, results on each PR). The gate needs one more Studio session.
- [x] Stage Evolution (#257 → PR #264), Fusion with a 1.25× value floor and a live preview that disables Fuse (#263 → PR #287).
- [x] Research Station tech tree (#266 → PR #267); Lab Wing adds a second parallel slot (#273 → PR #274).
- [x] PotionService (#259 → PR #260); Potion Brewery with essence (#265 → PR #292); potion ceiling 2 h / 10 runs (#288 → PR #290).
- [x] Base expansions East Terrace / Sky Garden / Lab Wing (#270 → PR #271). The lead built the three lands and put them live (place v267). East Terrace holds the Research Station; while it isn't owned, a hologram and the board "RESEARCH STATION — unlock East Terrace" show, and the deed sign says "Unlocks: Research Station" (PR #295).
- [x] Economy decisions (#277 → PR #290): overall ×4 cap on aquarium × research × Coin potion, High Demand on top; sold creatures don't boost their own sale; evolution time uses expansion slots and companions. The Market shows the price the server pays (#291 → PR #293).
- [x] Data: stress runner (#268 → PR #269, 27/0 at merge; 37/0/2 after #289); robustness (#276 → PR #289: per-player pcall in server loops, scalar repair with `UNION_FIELDS` for `research.active` / `brewery.job`, no double load).
- [x] Offline earnings + Welcome back (Stage 5), settings menu (Stage 3).
- [x] Fusion gives essence (#294).
- [x] Gate #303 (2026-11-30): playtest on merged main, PC screenshots. The phone check is with the humans.
- [x] Creatures: Fable's Blender models (all 18; Dusk Manta on 2026-12-01, place v296) replaced `Assets.Creatures` with the humans' approval (2026-11-30). The old models are kept in `ServerStorage.CreaturesOld` for a rollback. The Pebble rider reuses the model's own `Pebble` (PR #304). Checked: flight, Catch Card, aquarium, Collection Book and buddy.
- Phone performance: #299 merged (pooled lists); #301 (quality tiers) has changes requested.
- Audits (2026-11-30): remotes/data (no high findings → #276/#277/#278); phone performance → drafts #279/#280/#281.
- **Deploy note:** #274 changed the shape of `research.active`. Publish with "Migrate to Latest Update" so no old-version server loads (and wipes) the new shape.

## Stage 7.5 — Gifts & Trading (started 2026-11-30)
- [x] TradeRules: pure offer/gift validation + spec (#300 → PR #302).
- [ ] TradeService: journal, idempotent apply, crash recovery, policy gate (#306 → PR #307). Single-player `stress "trade"` 44/44 PASS. Two-player Studio test planned for the evening of 2026-12-01 (a human starts Test → Clients and Servers, the lead drives both clients): trade, gift, leaving mid-trade, the same creature in two trades, selling/evolving/placing an offered creature, 120 s cooldown. Human merge (trade + saving).
- [ ] Gift and trade UI (#231), dupe tests as the gate (#232).

## Stage 8 — Packs, Sky Events, Observatory (started 2026-11-30)
- [x] Pure modules + specs: Sky Events schedule/rules (PR #275), creature packs (PR #282).
- [x] Studio: Sky Event art + `Config/SkyEventArt` (PR #308). Observatory island and station (v283), plus an interior that players walk into: seats, lights, a starry ceiling, the sky-map wall (live calendar) and the Rare Sightings wall. The indoor telescope was removed on 2026-12-01; the camera shot uses the outer lens. Names are on #286.
- [x] #286 Observatory code (PR #315, +#322):
  - telescope camera shot;
  - Sky Map panel with tappable zones;
  - live wall calendar;
  - Rare Sightings wall of the player's rarest catches.
  Studio: the indoor telescope and the outside planet are removed; the wall prompt is "Sky Map" (v304).
- [x] #283 sky events in runs (PR #320, merged by muhammet842 on 2026-12-01).
- [x] #285 creature packs (PR #344, merged by muhammet842): SpawnGen packs, client roles (guards, herd, escort, ambush, symbiotes), server modifier chance from the server's plan. Studio-tested with `DevHooks.ShowPack`; the Guarded Giant core is ×1.5 and the symbiote tether glows. Catch reactions are for the humans to check in a real run.
- [x] #284 event visuals and audio in flight (Kosmint's Claude, PR #349, merged by the lead after two review rounds): a scene per event in its zone only, start sting and storm loop (sound audit clean), whales, storm clouds and bolt, rift above the mountains.
- [x] Music gain: the slider's 100% = the old 40%, ambience ungained (#351 → PR #370).
- [x] Edge blips avoid the Sky Event chip (PR #346).
- [x] #334 EVENT ACTIVE HUD chip + event toast (PR #335, Studio-tested): "Next: …" at the base, the active event in flight (top right), a tap card, a start toast and the Studio `SkyEventPreview` attribute.
- [x] Fusion in the Evolution Lab Chamber: input orbs close in while it runs; on claim the panels close, the orbs merge and the new creature pops with a name card (PR #333).
- [x] Fable creature kit source in `art/creatures-fable/` (PR #329).
- [x] Preload creature assets so the Collection Book opens without pop-in (#312 → PR #313, Studio-tested).
- [x] DeepSeek trial #310: `Shared/SkyEventFormat` + spec (PR #332, merged after the copy-back fix #311).
- [x] Playtest fixes (humans, 2026-12-01):
  - **Base layout** replanned (plan/03 §7, PR #318). Every station is visible from the spawn and the ramp, with ≥ 8 studs between stations; the scene check enforces both.
  - **Audio** (PR #317):
    - short SFX (≤ 2 s; celebrations ≤ 3 s) with maxDuration and fadeOut;
    - one continuous flight track (the mood only lowers it);
    - own claim sounds;
    - no footsteps in zero-g.
  - **Collection Book and Catch Card** use the flight pose, closer framing and brighter light (PR #319).
  - **Island rims** (Observatory, expansions, plaza): even, same-size stones.
  - **Standing rules** written for lead-loop (PR #316, merged).
- [x] Hardening #278: plot check on station remotes, best altitude bounded by server evidence (PR #323, merged by muhammet842). The panel text for the new reason is merged (PR #325).
- [x] Phone perf 1 #279 (PR #347, supersedes #301): low/mid/high quality tier, a shared Highlight budget kept under Roblox's 31, the phone stepper only after loading + 15 s and below 28 fps, other players' launches limited. Studio-tested. Phone check by the humans.
- [x] Phone perf 3 #281: done 2026-12-04 (Kosmint's Claude; see the 2026-12-04 line below).
- [x] Playtest fixes, round 3 (muhammet842, 2026-12-01), each Studio-tested:
  - **Fusion panel:** an active-job view with the melting creatures, a progress bar and the result (PR #350).
  - **Zero-g astronaut float** in the aquarium for R15 and R6 (#352 → PR #355).
  - **Rocket ascent:** a 7 s climb into a 3D cloud layer before the curtain, so the rocket no longer vanishes; `deployGrace` is 15 (#353 → PR #356).
  - **Flight exit** (#357 → PR #359):
    - Recall is a ~3.3 s exit: dive out of the frame, the launch clouds, back at the base with the pre-launch camera;
    - hazards end at Recall, and the server refuses hits after Recall + 0.3 s.
  - **Telescope shot** (#354 → PR #360):
    - through the tube to a night sky whose stars flare and settle;
    - look around with the cursor, touch drag or the right stick;
    - the return retraces the shot under a night veil in 0.5 s.
  - **Storage Vault** (#363 → PR #365):
    - creatures on the cards (pooled viewports; a token on the low tier);
    - the panel up to 1000×680 with 4 columns, side-by-side top cards and whole rows;
    - BUDDY is a 44 px row;
    - scrolling 356 entries holds 60 fps on average.
- [x] DeepSeek on `deepseek/deepseek-v4-pro` since 2026-12-01 (`vars.DEEPSEEK_MODEL`; limits unchanged, doc PR #367).
  - Specs: Spring (#362 → PR #364), Trove (#366 → PR #368).
  - The Util modules without specs are now covered. StateMachine and Signal need `task`, which lune doesn't have.
  - New DeepSeek jobs will come from new pure modules.
- [x] Pebble Surfer in flight: one pebble, with the glow and embers on it. The lead checked it in flight with the Studio dev hook `DevHooks.ShowRider` (#327 → PR #328); screenshot in the 2026-12-01 morning report on #26.
- [x] Playtest fixes, round 2 (humans, 2026-12-01; PR #330, Studio v322):
  - Brewery, Research and Sky Map panel countdowns tick (the loop started before the panel was on screen);
  - Sky Map can only be used inside the Observatory (outer console removed; the prompt needs line of sight, 6 studs, ≥ 6.65 studs from the outer wall);
  - status cards ("READY TO CLAIM!", LOCKED) sit 0.8 stud above the station sign at any distance (new `StationBillboard` module);
  - Evolution and Brewery turned 3.32° so their mats are on the path axis; the Infuser path is one straight part; the Research path reaches the mat; the Aquarium path starts inside the plaza;
  - Research shows both job slots, with "Free slot" / "Locked slot" cards;
  - scene check: new checks g (path axis ≤ 0.1 stud, path reaches the entrance) and h (every path starts ≥ 0.3 stud inside the plaza), obstacles measured by their real shape. 0 errors.
  - Evolution and Fusion countdowns were checked in the code only; the live "open, wait, changed?" test needs a running job.

## Stage 9 — Chapter 2: Near Space (started 2026-12-01, closed 2026-12-07, gate #637)
- [x] Contract #336: Chapter 2 data behind the chapter gate (PR #373, Ch1 golden fixtures from main).
- [x] Orbital Booster unlock, Rocket T3, cinematic, chapter picker (#337 → PR #374). Follow-up #376: reset warning + confirm step, charge after install.
- [x] #338 Chapter 2 sky: part 1 (2D, PR #375) merged; PC + phone screenshots posted on #338 (2026-12-02). Decision: Earth and Moon stay 2D (no 3D); the richer 2D Moon/Earth is #404 → PR #448, waiting for the image upload (directory approval or a manual upload, see #26). #338 closed 2026-12-04. The CH 2 tab is closed: it was the simulator's click offset, and the tab now has a 44 px pad (#417).
- [x] Chapter 2 events: art + visuals (#341 → PR #380), Ch2 pack kinds + Nebula drift (#381 → PR #383).
- [x] Chapter 2 hazards (#339 → PR #379).
- [x] #340 Chapter 2 creatures: 11 Fable meshes (PR #387). Imported through Open Cloud by the lead (2026-12-02, Model assets on muhammet842's account) and set up in `Assets.Creatures`; place v384.
- [x] #342 space music (PR #445), soundscape (PR #450), Drone T2 (PR #405). The humans still listen to the sound picks once. #342 closed 2026-12-04.
- [x] Phone test 2026-12-03 (#412), 5 PRs merged: #413, #414, #415, #416 and #417.
  - New `scripts/studio-checks/ui-overlap.luau`: the UI counterpart of the scene check.
  - Matrix: 667x375, 844x390, 932x430, 1024x768, 1920x1080. 0 errors in every state.
  - The left menu hides under windows. Fusion has a backdrop.
  - What still needs a real phone, plus the under-44 px list and the wallet-behind-windows question, is on #26 (comment 7391928200).
- [x] Night of 2026-12-03/04 (lead, unattended; morning report on #26):
  - Merged: #435, #436, #437, #432, #438, #433, #439, #444, #445, #405, #447, #449, #450, #455, #454, #453, #452, #456 (Infuser grid of all 14 modifiers, #425). In review: #434 (fusion setup cards), #442 (aquarium phone layout), #307 (TradeService).
  - #449 (#428): the four Ch2 boosts are live (research time, ascent speed, sunlight drain, creatures per zone). All Ch2 zones count as sunlit.
  - #450 (#403): Ch2 ambience loops and zone calls (picked by title; humans listen, see Placeholders).
  - #455 (#421): `modifiersFound` remembers every modifier owned from now on (owned ones backfilled in `DataService.sanitize`, additive, no version bump).
  - #452 (#451): the sky-event horizon uses the boosted (sunlit) run length, so late events aren't cut; a new spec checks that sunlight is all-or-none per chapter. Other players' rockets still use the base ascent time.
  - #457: sparse panels found in the survey (Workshop tech card, Potions card height, Book grid).
- [x] 2026-12-04 evening: #489 (#466 AchievementService + RetentionService, Kosmint's Claude; sensitive, security-reviewed), #490 (#471 quest NPC dialog), #492 (#491 retention/achievement hardening; sensitive, security-reviewed) and #494 (#470 Missions + Daily Reward panel, DAILY button in the HUD top row) merged. #493 (#467 QuestService) has changes requested (clock-skew re-roll, leak, chain reward shape, loop pcall).
- [x] 2026-12-04 day: #434 (fusion setup cards), #442 (aquarium phone layout), #458, #459 merged. Old gates #183, #186, #204, #261, #303, #371 closed; their phone items are on the single human list on #26. Start boost slots stay 2 (the Stage 10 balance simulation compares 2 and 3). (Changed to 3 by the 2026-12-04 balance decision.)
- [x] #281 phone perf 3 (Kosmint's Claude), closed 2026-12-04: flight lighting profile (#460, Ch1 flight GPU about -14 %), post FX off on low (#461, one owner: `PostFxController`), base low tier (#480: plot and night lights off on low, emitter rates, far SurfaceGuis) and sky cards (#484: off-screen cloud/Rock guis culled, gradient and stars only on real change). Ch2 Low Orbit flight GPU on this PC 5.02 → 3.92 ms (about -22 %, target was -40 %). The rest is not in the sky: all workspace SurfaceGuis together cost 0.36 ms, the HUD 0.58 ms, so the Earth card crop was dropped. Numbers on #281 and #484.
- [x] 2026-12-04 night to 2026-12-05 morning: #507 (RiftService + ExpeditionService rift integration + RiftSpawns, R1 end to end, Kosmint's Claude; sensitive, security-reviewed), #508 (Timeline), #512 (RiftOddsView), #516 (RiftCollectionView; all three DeepSeek), #511 (rift announcements R3+ server / R6+ global, two review rounds; sensitive), #517 (#497 achievement tab dot, Çağan's Gemini) and #518 (Gemini helper: `.agy-body.txt` kept out of git; Kosmint's Gemini had skipped every round on a leftover one) merged. Stage 10 gate #520.
- [x] 2026-12-04 evening: #496 (#473 first-run tutorial: 7 steps, hint card above the launch buttons, station arrows above the Signs (AlwaysOnTop billboards don't draw in this place), turn badge beside the card for an off-screen station, BEAM/RECALL glow; LAUNCH from anywhere finishes steps 1+2; sensitive, security-reviewed), #493 (#467 QuestService, Kosmint's Claude, after one review round; sensitive, security re-checked) and #498 (both Gemini helpers active again; rule files, sensitive) merged. Stage 10 is code-complete except #497 (Achievement tab dot, Çağan's Gemini); gate Issue next.
- [x] 2026-12-04 afternoon: #478 (Achievement Board panel), #480 (base low tier), #483 (MissionRules, QuestRules, TutorialRules), #485 (DeepSeek copyback: its own new modules can be fixed; sensitive, security-reviewed), #486 (balance decision, sensitive), #484 (sky cards) and #487 (#472 quest NPC homes + board station + NPC idle) merged.
- [x] 2026-12-04: #462 (plan Stage 9), #474 (balance simulation: with the current Config, Ch1 takes about 8 h 42 min to 10 h against the 45-75 min target; the suggested numbers are not applied, muhammet842 decides on #26, lead report 2026-12-04), #477 (Gemini paused) and #479 (Stage 10 contract) merged.
- Draft Issues #336–#342: contract (Ch2 data behind the chapter gate), Orbital Booster + Rocket T3, Ch2 sky + 3D Earth/Moon, Ch2 hazards, Ch2 creatures, Ch2 events, space music + Drone T2. They start after the Stage 8 gate.

## Stage 11 — Luck & Rift Ladder (started 2026-12-04, closed 2026-12-07, gate #632)
- [x] 2026-12-04: contract #502 and RiftRules #503 merged; the rest of 12-04 is in the Stage 9 list above (night to 12-05 morning).
- [x] 2026-12-05, first half: #515 (Rift Odds in the Luck Reactor), #519 (Drone Feed overlay), #522 (entrance effects R1-R5), #525 (rift look in flight), #533 (RiftDebriefView), #534 (R2-R5 creatures), #538 (R6-R9 cinematics), #539 (RiftSkyPalette), #542 (rift section in the Mission Debrief), #543 (RiftEconomy spec), #545 (Collection Book RIFTS tab) merged. Also: #537 (#535 Market phone layout shows 2+ rows) and #527 (#526 Daily Rewards auto-open never gets in the way, Stage 10 follow-up).
- [x] 2026-12-05, second half:
  - #550 (rift achievement tracks) and #556 (their spec) merged. #551 adds `rift <n> natural`, a Studio-only debug command that opens a rift the real rolled way.
  - #552: the pure RiftHazards schedule.
  - #554 / #564: the R6-R9 creatures, with their boosts capped like the rest. A colossal creature is rare: at most one per rift, weight 0.2.
  - #555 / #566 (#530 parts 1-2): rift skies.
    - The gradient and clouds blend into the tier's palette.
    - R1-R5 each have their own far landmark layer (`art/rift_sky.py`, `SkyArt.riftLandmarks`), 4 tiles, so screens up to 3.2:1 are covered.
  - #557 / #558 / #559: the debrief's rift header.
    - Recalling while the rift is still open now says "You left the rift".
    - The rows pop in.
  - #569 (#560): RiftHazardTimeline, the warn / hit phases per time and the server hit check. DeepSeek ran twice with no output, so the lead did it.
  - #565 (#562): the Collection Book is readable on phones. The smallest text is 11 px on screen, tabs and Close are 44 px; PC is unchanged.
  - #571 (#568): landmark config spec. #573 (#572): RiftHazardView, the telegraph look per hazard kind. #574 (#567): phone badges scale with the screen.
  - #575 (#563 part 1): the server checks rift hazard hits.
    - It counts each hazard once.
    - At the tier's maxHits it closes the rift with "ejected", and the drone keeps its catch.
    - There is no reach check inside a rift (decided, see `01_ARCHITECTURE` §4b).
  - #579 (#577): RiftHitPips, the hits-left row. #581 (#576): the debrief says "Too many hits! The rift threw you out."; #581 was tested on PC and at 667x375.
  - #585 (#582): the zone's giant silhouettes fade out (0.6 s) while a rift is open and come back after it.
  - #588 (#587): full-screen Catch Card for T6-T10 (Çağan's Gemini). T7 soft backdrop, T8-T9 darker backdrop with light rays, T10 Null black backdrop with an inverted card. Tested on PC and at 667x375.
  - #589 (#583): ColorContrast, WCAG contrast ratio and the best outline colour for a set of sky colours (DeepSeek), for the #580 ring fix.
- [x] 2026-12-06 night: #606 (#602): Secret creatures spawn in flight. The lead built it because Kosmint's Claude was out of tokens.
  - HushLantern (Ch1, Edge of Space) and RedHollowMoth (Ch2, Moon Approach).
  - The server rolls once per run at launch: its own sky-event snapshot, server luck, server Random. `SecretSpawns.ROLL_GAP` = 90 s between a player's eligible rolls, so abort-and-relaunch can't reroll.
  - A catch of id 150001 is accepted only when the server planned the secret for this run, and only once. A forged catch is refused (`gone`) and logged once.
  - A Secret has a "???" card in the book but doesn't count toward completion (lead decision): no companion-slot or Tech-unlock change for existing players.
  - Debug: `secret` / `secret 'clear'`.
  - Studio-tested: planned, seen in Edge of Space, caught (15B), duplicate and forged catches refused. The T9 card was not checked, because MCP can't hold the beam.
- [x] 2026-12-07: #580 (#578) rift hazards on the client merged after muhammet842's R1 + R9 test and a sub-agent security review (no new remote). #563 closed.
- [x] 2026-12-07: Stage 11 closed by muhammet842 (the Null entrance follows the designed order). Polish for Stage 14: #636 (recognisable drone pieces, giant on screen 2-3 s, title readable ≥2 s). Secret creature models merged (#612): the advisor imported the FBX through Open Cloud, the lead set up the templates and saw both in flight (place v596).
- [x] 2026-12-07: gate tour (#530 closed) → gate Issue #632. Findings fixed: #629 (#627) R8 Hollow entrance text was white on white; #633 (#631) the ring hint stays on screen on phones and scanner blips keep off the rift rows (tag `ScannerAvoid`). Also #630 (#628) mission counts shortened ("50K / 50K").
- [x] Also done on 2026-12-05: #590 (#586) rift catch celebrations T6-T10 (Kosmint's Gemini). #595 (#591) R6-R9 landmark art (Çağan's Gemini); the lead uploaded it and added the ids to `SkyArt.riftLandmarks`. #531: rift economy end-to-end test (lead, Studio).

## UI pass: one layout rule for every panel (started 2026-12-16: muhammet842 approved the plan; the look itself still waits for approval, see below)
Why: the panels had five different looks, no common spacing, small lists, text under 9 px on phones and colour dots or letters where a picture belongs. Design rules, prices and rewards do not change; only look and layout.
- [x] Rule: `03_ART_AND_AUDIO.md` section 4a (PR #904, more lines in #941). Shared pieces: `PanelKit`, `PanelRules`, `CreaturePicture` (#905 → PR #912). 16 new own icons in `Config/UiIcons` (PR #915, #941), on top of the first 10 (PR #904).
- [x] Audit script `scripts/studio/ui_layout_audit.luau` (PR #904, #941): every UI PR runs it on PC and on the phone simulator, in at least two profiles; it merges only at 0 findings. It does not replace looking at the picture.
- [x] Bugs found on the way: Players invite button (#908 → PR #911), one row per kind in the Evolution Lab (#909 → PR #913), quest NPC faces (#910 → PR #914), Launch Console closes like the other panels and the purchase toast sits above LAUNCH (#916 → PR #917).
- [x] Pilot 1: Aquarium Boost Slots (#906 → PR #918).
- [x] Pilot 2: Achievement Board (#907 → PR #939).
- [ ] muhammet842 approves the direction on #703 (asked 2026-12-16 with before/after pictures). Until then the panel Issues stay drafts (`taslak`, not assigned): #919-#938, #940 and #947.
- [ ] Panels after the approval: Market #919, Storage #920, Evolution #921, Fusion #922, Brewery #923, Potions #924, Hangar #925, Workshop #926, Shop #927, Skin Bay #928, Collection Book #929, Daily + Missions #930, Settings #931, Players #932, Quest dialog #933, land for sale #934, Welcome back + Battery empty #935, debrief #936, Luck Reactor + Infuser #937, Research #938, Observatory + catch card #940.
- [x] Tutorial card no longer covers a station prompt (#942 → PR #943).
- [x] Kit fixes before more panels move over (#944 → PR #946): tab touch pads meet in the gap, the message pill stays whole on a phone, a claimed card keeps its place and its flash + reward pill live their full time, "SLOTS FULL" is one line on PC.
- [x] Seen while testing it (#948 → PR #949): the potion hint waits until the window closes and shows once; the potion tier mark (I / II) is drawn as bars and no longer covers the sign on the bottle.
- Question for muhammet842 (#703): the Launch Console does the same job as LAUNCH + the chapter chip; keep it or remove it. Not looked at on screen: the Trade panel (its flag stays off); its draft #947 is written from the code.

## Stage 2 — RESET to the demo look (user, 2026-11-25) ← current direction
User: scrap the painted sky, the 3D clouds and the whole Storm Layer; copy the approved Stage 0.5 browser demo style (flat low-poly 2D) into the game. Keep the drone + creature models. Zones = **Low Sky / Sunset Heights / Edge of Space** (no storm: "not realistic, clouds end in Low Sky"). Later chapters will be much longer (Low Sky ~300 km+).
- [x] `SkyController` (client) rebuilds the demo sky every flight, 1:1 with the demo code: altitude sky gradient (demo keyframes), sun glow (fades by 35 km), 180 twinkling stars, ringed planet, moon (new), Earth curve with blue rim, far blue mountains (depth 0.3), **80 flat faceted 2D clouds** at depths 0.4/0.6/0.85/1/1.25 tinted per altitude like the demo (1.25 = half-transparent in front of the drone). World layers sit at real 3D depths so perspective = the demo's parallax; screen layers are camera-locked cards in demo screen units.
- [x] Art: `art/demo_sky.py` → `art/out/demo` (8 clouds, planet, moon, earth, sun glow, 4 mountain tiles), asset ids in `Config/SkyArt`.
- [x] Chapters: Storm Layer → **Sunset Heights**; km like the demo (0–35 / 35–70 / 70–105). Storm creatures replaced by demo ones: Dusk Moth, Ember Ray, Amber Kite (new Rare), Dusk Manta; Edge gets Star Krill (Common).
- [x] ZoneLighting: no atmosphere, CC sat +0.28 / contrast +0.12 (undoes tone-mapper wash-out so the flat art shows demo colours). Deploy altitude 30 → **165 studs** (demo drops the drone at 1650 units).
- [x] Deviation from the demo: depth-1 clouds sit 1 stud *behind* the drone plane (in the demo they could hide the drone).
- [x] StormController deleted. Old scenery (painted sky, Clouds3D, Storm3D, SkyFX) parked in `ServerStorage.OldScenery` (`*_scrapped2`) — delete after the user approves the new look.
- [x] Demo-style sky accepted at the Stage 2 gate (#54, 2026-11-28).
- [x] Earth redrawn (#30): faceted low-poly globe (ocean, original continents, polar ice, cloud streaks) in 2 tiles of 990×607 px instead of the demo wedges; colours pre-toned for the Edge of Space colour correction. Merged 2026-11-27 (muhammet842); confirm at the Stage 2 gate. Ground hills/base from the demo not ported (user earlier: no green ground).

## Stage 2 checklist (older items below the reset are superseded where they mention painted/3D clouds or the Storm Layer)
- [x] Creatures move in 3D: yaw follows travel (turns through a 3/4 view toward the camera), pitch up/down with climb/sink, bank into turns, strain away from the drone while beamed.
- [x] Clouds rebuilt per zone from the approved cloud mesh, tinted per zone via SpecialMesh.VertexColor (AI meshes + ellipsoid clouds tried and rejected: pillar/mushroom shapes, balloon look). Natural proportions, varied clusters:
  - Low Sky: soft white/peach cumulus clusters (sparse, lower half) + **cloud sea** below (green ground removed).
  - Storm Layer: slate storm towers with anvil tops, dark undercast shelves, broken storm puffs, **rain** (near streaks + distant curtains).
  - Edge of Space: violet cloud deck below (storm-tower tops poke through), high cirrus streaks, **custom twinkling stars + faint galaxy band** (camera-locked = no parallax, only above the deck horizon). Roblox skybox stars off (`Sky.StarCount = 0`).
- [x] Particle layers driven by the zone blend (`ZoneLighting.fxStars/fxRain`, emitters tagged `FxLayer`/`BaseRate`; camera-locked parts tagged `SkyLockY/Z/Roll`).
### Stage 2 — art direction change (user, 2026-11-25): "3D clouds look AI-made" → painted 2.5D sky
User showed two painted sunrise/sea-of-clouds references (style only — not copied; one is a film still, one a watermarked stock image).
- [x] **Painted parallax sky** (`art/paint_sky.py`, original procedural paintings → uploaded decals): sky gradient + glowing sun with light pillar/glare + high wisps; cloud sea in 3 tileable layers (far bands → mid rolls → near billowy rolls with silver linings, lilac shadows, painterly colour steps). Cards in `FlightSpace.Chapter1.Painted`, moved by the parallax rig (attributes SkyLockY/Z, ParallaxX/Y, AnchorAlt) — camera never rotates so flat cards are perfect.
- [x] Real sun placed behind the painted sun (Low Sky: clock 8.605, latitude −54.6) → warm back-light on drone/creatures. SunRays off where the sun is in frame (it washed the painting pink); Low Sky fog ≈ 0 (painting has its own haze); SurfaceGui Brightness 0.8 + CC contrast/saturation to beat tone-mapping wash-out.
- [x] Old 3D clouds parked in `ServerStorage.OldScenery` (delete once the painted look is approved).
- [x] Stars animated: twinkle pulses, slow rotation, size breathing, spinning glints, bright 4-point stars, shooting stars (painted sprites `star_glint`/`star_dot`).
- [x] Cloud sea rebuilt as 10 thin parallax bands (no visible layer seams when climbing).
- [x] Low Sky floating clouds = real 3D clusters (approved cloud mesh, cream tint) in `FlightSpace.Chapter1.Clouds3D` (user: must be 3D, not painted cards).
- [x] Storm Layer (user reference: dark grey storm clouds; sunset/orange version rejected): volumetric-style painted grey-teal layers + overhead ceiling (`PaintedStorm`), grey mist bands scrolling, rain; **StormController**: lightning flash every 4–10 s (double flicker, cards brighten, bolt sprite, small shake); 30% of flashes back-light a giant **sky-whale** silhouette gliding behind the clouds.
- [x] ~~Storm: sound + lightning strike hazard~~ → moved to Stage 3 (#62, storm cells in upper Sunset Heights); whale silhouette → Stage 3 soundscape (#70).
- [x] ~~Edge of Space painted set~~ superseded by the demo reset (demo sky + 2D Earth).
- [x] ~~Sun glow / lens flare / painted layers~~ superseded by the demo reset.
- [x] ~~3D low-poly Earth~~ superseded: 2D low-poly Earth (#30, #42).
### Stage 2 — catch presentation + polish (2026-11-27, through helper Issues; contract #21)
- [x] Catch contract (#21): `CatchEvents` (Caught / Landed / CardRequested / CardClosed), `Config/Celebrations`, `TimeScale`, Studio test hook `ReplicatedStorage.DevHooks.FakeCatch:Fire(<rarity>, {mods}, size)`.
- [x] Beam VFX (#22 → PR #25): rarity-tinted glow + bright core, intensity by pull progress, energy tether with flowing particles, struggle flicker, catch-snap flash, creature lean/wobble.
- [x] Catch animation (#27 → PR #34): corkscrew pull along the beam, squash & stretch, intake flash, drone gulp-hop; `Landed` fires once per catch.
- [x] Celebrations T0–T5 (#28 → PR #35): bursts, rings, light pulses, screen flash, edge glow, golden rays, T5 colour grade + particle storm; slow-mo via `TimeScale`. T3+ show the Catch Card instead of the toast.
- [x] Drone polish (#31 → PR #37): white outline, thruster glow/trail by speed, red/green blinking nav lights, rotor spin-up on deploy.
- [x] Earth redraw (#30 → PR #36), see above.
- [x] Mission Control HUD (#24 → PR #38, Çağan/Gemini): dark panels + cyan accents, battery states, hull pips, altimeter with zone bands + engine limit, cargo bay with pop, `warning(text, level)` banner, restyled toasts/base/results. Phone: touch targets ≥ 44 px, labels ≥ 10 px.
- [x] Catch Card (#23 → PR #41, Kosmint/Claude): spinning creature viewport, rarity gradient, modifier/size chips, T4 shine, T5 big card + glow, queue, 4 s auto-close; right side on PC, top-right on touch (clear of BEAM/RECALL).
- [x] Epic blink (#43 → PR #44, from Kosta's playtest): Epics teleport behind/left/right of the drone 1–2 times while pulled; deterministic from the run seed (`Shared/EpicBlink`), server minimum catch time updated, tunables in `Balance.epicBlink`.
- [x] Earth sinks as you climb (#42 → PR #46, bug from Kosta's playtest): bottom third at Edge of Space entry → bottom fifth at 600 studs (`SkyArt.earth` fill/scale).
- [x] Scanner (#29 → PR #49, Çağan/Gemini): range ring (sweep look), edge blips (rarity colour inside range, neutral `?` beyond, ×N merge, clear of HUD panels), rarity rings, Hidden reveal only when in range **and** on screen (lead night decision; ranges unchanged). Reveal shimmer not yet seen in a playtest (no Aurora Wisp spawned).
- [x] HUD polish: MAX LIMIT tag no longer overlaps zone names at any engine level (#47 → PR #78, Kosmint/Gemini).
- [x] Sky at low graphics quality (#51 → PR #53, lead): sky cards moved to ~332–350 studs (Roblox culled them beyond ~337–500 at low/automatic quality = phones), Roblox sun/moon hidden in flight, moon x 0.2 → 0.3 clear of the HUD.
- [x] Hollow celebration rings + lighter T5 colour shift (#50 → PR #52); Epic card header "GREAT CATCH!" (#55 → PR #56).
- [x] Catch validation fix (#71 → PR #79): server and client share `Shared/SpawnWindow` (whole swarm groups per catch); final rejections fly away instead of endless re-pulls; swarm multi-pull no longer refused as "fast". 14/14 real catches accepted in Studio.
- [x] Phone perf: cached input device, drone lights `Enabled` instead of brightness 0 (#80 → PR #82).
- [x] Luau unit tests run from `scripts/tests/Run-Tests.ps1` with lune (`rokit install`): SpawnWindow, EpicBlink, Stats specs (#81 → PR #83).
- [x] Night bug/perf sweep follow-ups merged 2026-11-28: battery drains on real time so slow phones are not towed (#72 → PR #93); queued Catch Cards cleared at run end (#74 → PR #86); anti-cheat: catch gap 0.85, zone reachability + peak clamp in `Shared/RunBounds`, Net bucket fix (#75 → PR #85).
- [x] T5 grade no longer cut early (#73 → PR #96); beam perf (#76 → PR #98); sky/creature perf, pools kept between runs (#77 → PR #99); touch BEAM button + thumbstick no longer flicker (#100 → PR #101).
- [ ] Carried into Stage 3 as side work: #92 luau-lsp strict type errors (Types I #102, Types II #103/PR #106, the rest after); more lune specs (#104/PR #105).
- [x] Tooling (2026-11-28): selene + stylua + pinned tools and formatted code (#87), `Checks` workflow on every PR (#94; #88 landed on the wrong branch), Checks dispatched for cloud-helper PRs (#97), cloud helper loads the roblox-dev plugin (#89). Local luau-lsp on the lead PC only (outside the repo).
- [x] Mobile check (#32): phone simulator (landscape 750×381, `TouchEnabled`) used for the PR tests of #98, #99 and #101 — HUD, beam, scanner blips, Edge sky, BEAM button and thumbstick.
- [x] Stage 2 gate (#54) closed 2026-11-28 with the lead's decisions (see #54). `ServerStorage.OldScenery` deleted in Studio (backup: place version 86; deletion saved as version 87).
- Gate decisions (#54): sky OK as is; drone size unchanged (~11% of the screen height); T5 colour shift OK as lightened in #52; Stage 3 lightning in the upper half of Sunset Heights; Recall descent not skippable.
- Scenery is ~1,150 static parts (no shadows). Watch mobile perf in Stage 14.
- [x] Rojo live-sync on (#12): Rojo 7.7.1 (`rokit.toml`), plugin 7.7.1, `servePlaceIds` locked to this place, `.luau` at LF. First connect changed nothing (33 scripts hash-identical before and after). From now on `src/` is the source of truth; only the lead syncs (see `AGENTS.md`).
**Last session:** 2026-11-28 (night, lead autonomous): gate #54 opened; PRs #49 #52 #53 #56 #57 #78 #79 #82 #83 tested (PC) and merged in the morning; bug/perf sweep → #71–#77; Stage 3 drafts #58–#70.

## Stage 1 checklist
- [x] Demo feel ported 1:1 at **0.1 studs per demo unit** (demo showed 620 units vertically = 62 studs on screen): accel 125, drag 2.6, max 43 studs/s, tilt, bob, thin air, soft walls, ceiling spring, floor. Zones are 200 studs tall (= 2000 demo units). *User must confirm it feels the same.*
- [x] FlightSpace (`Workspace.FlightSpace`, origin X=20000) + Scriptable side camera (FOV 35, distance so 62 studs fill the height, lead 0.35/0.25, smoothing 3.5, shake w/ settings toggle).
- [x] InputController on the **Input Action System** (`ReplicatedStorage.Inputs`: FlightContext Move/Beam/Aim/AimStick/Recall, BaseContext Launch). PC: WASD/arrows, mouse aim, LMB/Space beam, R recall. Gamepad: sticks, RT beam, B recall, Y launch. Touch: dynamic left thumbstick (Scriptable binding), BEAM button (auto-aim), RECALL button.
- [x] Drone sim + model: `Assets.Drones.Tier1` = the AI red quadcopter (user's pick) ×1.4, one anchored Root assembly, 4 rotors spun via Motor6D (faster when moving), tilted toward camera, catch bounce, nozzle light.
- [x] Virtual altitude → zone detection → "ENTERING <ZONE>" banner; per-zone lighting blend (`Config/ZoneLighting`: Low Sky = style baseline, Storm = slate, Edge = dark starry sky above the cloud deck), restored on return.
- [x] ExpeditionService: RequestLaunch (cooldown 20 s, seed, stats, maxAltitude from engine level) → deterministic `Shared/SpawnGen` plan (same on client + server, verified) → ReportCatch validation (spawn exists/not caught/active in its zone queue, cargo, plausible pull time) → server modifier + size roll → EndRun (cargo → inventory + collection + stats, tow fee when battery-dead). Leaving mid-run keeps cargo. Timeout safety net.
- [x] Creatures (`CreatureSimClient`): pooled per id, only rendered near the camera; Drifter, Skittish (darts away from a fast drone), Swarm (schools orbiting a moving centre, beam pulls up to 3 at once). Other behaviours fall back to Drifter until Stage 3.
- [x] Beam: aim, 0.38 rad cone, range 23 studs, pull = strength/resistance, decay off-beam, Rare+ struggle (jerk + shake), swarm multi-pull, spiral intake, progress tag above the target.
- [x] Battery (90 s idle, ×1.6 while beaming, low warning at 25%), cargo (5), Recall (dive + fade), Emergency Tow, results screen.
- [x] Temporary Mission-Control HUD (battery, hull, cargo pips, altimeter with zone bands + engine limit, toasts, wallet, launch/refuel button, results).
- [x] Debug commands (Studio/owner): `engine <1-30>`, `drone "<stat> <lvl>"`, `cooldown` (plus Stage 0 ones).
- [ ] **User playtest + feel approval** (gate).

## Stage 1 notes / decisions
- Battery base changed 60 s → **90 s** (demo was ~95 s); beam range 30 → **23 studs** (demo 230 units). Creature density raised to **12 per 100 studs** (demo-equivalent 7 felt empty in 3D). Swarm drift slowed to demo speeds.
- Engine level 1 reaches 260 studs (Low Sky + bottom of Storm Layer); level 30 reaches the top (600). Use `engine 30` to see Edge of Space now.
- This place has **no PlayerModule** in PlayerScripts → the character is frozen during flight by anchoring HRP + zeroing WalkSpeed/Jump.
- Studio only: a session lock left by a previous Studio playtest is ignored (stopping a playtest can cut the release save short → next playtest got kicked). Live servers keep the strict lock.
- Testing tips: `user_mouse_input` uses GUI coordinates (viewport y − 58 top inset). Studio's MCP HTTP allowlist blocks localhost (a local file server to sync `src/` would need the user to allow `localhost` under Assistant Settings → MCP Permissions).

## Stage 0 checklist
- [x] Hierarchy (Shared/Config, Shared/Util, Assets/*, Services, Controllers, Workspace Map/Plots/FlightSpace/RiftSpace)
- [x] Utils: Signal, Trove, Spring, StateMachine, WeightedRandom, NumberFormat, Guard (Cinematic timeline deferred to Stage 4 where it's first needed)
- [x] Net (single remote list, server-created, token-bucket rate limit + pcall per handler)
- [x] Config: Rarities (28), Modifiers (14), Chapters (Ch1+Ch2 zones), Creatures (12 Ch1), Upgrades, Balance
- [x] ServerMain / ClientMain two-phase bootstraps
- [x] DataService (UpdateAsync, retries, session lock, stale-lock recovery, autosave staggered, BindToClose, migrations + reconcile, kick on failed load; Studio uses separate store `PlayerData_v1_studio`)
- [x] DebugService (Studio/owner only): help, coins, reset, save, dump
- [x] DataController (client read-only copy + Changed signal)
- [x] Tests (via execute_luau): NumberFormat, WeightedRandom determinism + distribution, Signal/Trove, StateMachine, Spring, config cross-references, cost formula — ALL PASS
- [x] Playtests: data loads; NaN/inf/overspend/bad names rejected; rate limit (10 of 60 burst allowed); save → restart → coins persisted; fake foreign lock → save refused + player kicked + data untouched; join while locked → kicked; stale lock (>210s) → auto-recovered
- [x] StreamingEnabled = false (flight space is far from the character)
- [x] Scripts exported to `src/` (20 files, byte-size verified against Studio)
- [x] git initialized (branch `main`), first commit b47c428. `.rbxl` files ignored (place versions live on Roblox). Note: PowerShell needs PATH refresh in this session to find git.
- Note: Edit-mode DataStore WRITES are forbidden for the MCP tool (502 Access forbidden); reads work. Do data fixes from the Server datamodel during a playtest.
- Note: `[NEP...]` log lines come from a Studio plugin on the user's PC (not in the place). User asked to check Plugins → Manage Plugins.

## Stage status
| Stage | Status | Gate approved |
|---|---|---|
| 0 Foundations | ✅ built & tested | ✅ |
| 0.5 Style Test | ✅ built (scene `Workspace.StyleTest`), style guide in 03 §1a | ✅ 2026-11-24 |
| 1 Flight Prototype | ✅ built & tested | ✅ 2026-11-24 |
| 2 Flight Visuals Ch1 + Catch Presentation | ✅ | ✅ gate #54 |
| 3 Mood, Hazards, Return, Soundscape | ✅ | ✅ gate #183 |
| 4 Rocket & Launch | ✅ | ✅ gate #186 |
| 5 Base Core & Economy | ✅ | ✅ gate #204 |
| 6 Creatures, Aquarium, Boosts, Modifiers | ✅ | gate #261 |
| 7 Evolution/Fusion, Research, Potions, Persistence | ✅ | gate #303 (layout checked by the 2026-12-03 matrix; real-phone list on #26) |
| 7.5 Gifts & Trading | ✅ TradeRules + TradeService (#307, merged 2026-12-07) | dupe tests #232 + a fresh two-player test, planned in Stage 12 (before release) |
| 8 Packs, Sky Events, Observatory | ✅ | gate #371 (layout checked by the 2026-12-03 matrix; real-phone list on #26) |
| 9 Chapter 2 | ✅ closed 2026-12-07 (Moon art #448; Earth part of #404 → Stage 14) | gate #637 |
| 10 Achievements, Quests, Tutorial, Balance | ✅ | gate #520 |
| 11 Luck & Rift Ladder | 🔨 started 2026-12-04; see the Stage 11 section. Done: contract (#502), RiftRules (#503), RiftService R1-R9, creatures R2-R9, cinematics, entrance + Drone Feed, rift skies with R1-R5 landmarks, Collection Book RIFTS tab, debrief rift section, achievements, Rift Odds, server hazard checks, the eject debrief, silhouettes fade in rifts, full-screen T6-T10 catch card, Secret creatures in flight (#606). T6-T10 celebrations (#590), economy end-to-end test (#531), R6-R9 landmarks (#595), client hazards (#580). Gate #632, findings merged (#629, #633); closed 2026-12-07 | gate #632 (Null polish → #636, Stage 14) |
| 12 Monetization, Skins, Retention | ✅ code done and live (v784); passes / products / skins / pets / codes / Server Luck merged; trade ships **off** (#232 + two-player test before it is switched on) | gate #703: human tests open (overdue, game live) |
| 13 Buffer | ✅ used for release prep and player-test fixes (2026-12-08 to 12-09) | — |
| 14 Polish & Release | 🔨 released 2026-12-09 (public); post-release polish: #404 done (#900 on `main`, not published yet; #841, #842, #844 live since v768) | — |

## Decisions log
- 2026-12-04 (muhammet842): Gemini is not an active helper (#477). No `agent:gemini` Issues; UI work goes to Kosmint's Claude, pure modules to DeepSeek, and the lead takes work when a helper's queue is longer than 3. The lead merges every PR itself (AGENTS.md "Who merges"). Studio scripts are never patched by hand: Rojo (port 34873) or wait.
- 2026-12-04 (lead, reversible): the Achievement Board station goes on the south rim west of the launch pad (the plaza is full; plan/03 §7 row with #472).
- 2026-12-04 (muhammet842, balance decision from the #474 simulation): Engine and drone upgrade growth 1.4 / 1.35 → 1.2; Orbital Booster 2.5M → 250k; Chapter 2 Engine price multiplier x15 → x350 (Lv 1 = 35,000, Lv 1 → 30 = 34.4M); start boost slots 2 → 3 (saves below 3 are raised on load, nothing taken away, no data version bump). Simulated average player: Chapter 1 about 54–76 min, Chapter 2 about 2 h 30 – 2 h 47 min. This replaces the 2026-12-02 "Booster stays 2.5M" decision. Still true from it: no new release until Chapter 2 content and #376 are done; ask muhammet842 before any publish.
- 2026-12-01 (muhammet842, #357): Recall = a 3–4 s exit (dive out of frame + launch clouds + back at the base); no steering, hazards end at Recall, heat follows the dive. Replaces the steered re-entry and #54 decision 5. `plan/STAGES.md` Stage 3 "Re-entry descent" line is for the humans to update.
- 2026-11-30 (humans, #277/#287/#270): potion ceiling 2 h / 10 runs; overall ×4 cap on income/sell boosts with High Demand on top; no self-boost on sale; evolving creatures may stay in the aquarium / be a buddy; Fusion output ≥ 1.25× the real input value (modifier escalates first, then size; "too_valuable" disables Fuse); the Research Station stays on the East Terrace (research opens with the terrace, a hologram/board shows it before).
- 2026-11-30 (lead, reversible): Meteor Shower stays a per-run hazard (not a sky event); Thunderstorm happens in Sunset Heights (no Storm Layer); pack roles drive behaviour, members picked by rarity band (fitting behaviour 4× preferred); the Brewery unlocks at Edge of Space; Lab Wing at az 180, Sky Garden at az −45; expansion prices 15k / 60k / 200k.
- 2026-11-24: 2.5D (3D world, side-view flight camera, X/Y drone movement).
- 2026-11-24: Theme = realistic skies & space (not cute, not eerie); calm music normally, intense music + screen effects in danger.
- 2026-11-24: Solo game; competitive multiplayer is a maybe-later separate mode.
- 2026-11-24: Creatures earn money + give boosts in habitat slots; evolution via duplicates.
- 2026-11-24: Progression beyond Earth: 6 chapters to a black hole. Initial release = Ch1 + Ch2 polished.
- 2026-11-24: Soft penalties only (tow fee, drop one non-rarest creature) — never lose all cargo.
- 2026-11-29 (humans, answers given to the lead in chat by muhammet842 after talking with Kosmint and Çağan; design PR #214, open): flight stays solo, but a social layer comes to the base in Stage 5 (launches seen, plot visits, preset reactions only, spawn leaderboards; OrderedDataStore moved forward). Gifts & trading = Stage 7.5 right after Stage 7, not published before the dupe tests pass (5 gifts/day, no coins, Robux items not traded in v1). Companion pets: free part Stage 6, paid part Stage 12 (direct sale 99 Robux, +1 Pet Slot 199, Pet Trail 49, max 3 slots, bonus +1–3 % / +5 % within the boost caps). Design PR #214.
- 2026-11-29 (humans): local Gemini helper falls back to Opus on quota errors (`-FallbackModel`, PR #212); the exact agy model name comes later.
- 2026-11-24: No drone "size" upgrade (makes catching worse).
- 2026-11-24: Genre focus = collection/farm simulator for kids; online + offline earnings central.
- 2026-11-24: Art = stylized low-poly pastel, inspired by Astroneer's look (user screenshot). Original assets only. (Supersedes "realistic skies".)
- 2026-11-24: Normal flight stays 2.5D; full 3D free flight rejected (too big). 3D only inside Rifts.
- 2026-11-24: Rift ladder R1–R5: 1/500, 1/10k, 1/250k, 1/1M, 1/1B (Null Rift, name TBD). Escalating entrances.
- 2026-11-24: Monetization ON: luck gamepasses + luck potions + server luck + 2× coins/VIP/slots/etc. Odds shown; PolicyService respected; prices confirmed with user before publishing.
- 2026-11-24: Retention: daily rewards, missions, codes, group reward, leaderboards. Rebirth = future.

- 2026-11-24: Browser demo flight approved by user (movement, drone tilt, meteor showers, gameplay). Visuals of demo rejected (planets, Earth, base, blocky shapes) → must be proper 3D.
- 2026-11-24: Rarity ladder expanded to 19 normal rarities (Common → Secret) + rift rarities (Anomalous → Null, highest). Unlock progressively per chapter.
- 2026-11-24: Catch celebrations escalate per rarity tier (T0–T10), unique sound/effect/UI; Catch Card for Epic+.
- 2026-11-24: Modifiers/Enchantments on catches (Glossy → Nebula, rift-only Glitched/Null-touched) + Modifier Infuser base upgrade + Modifier Potion. Replaces "Shiny".
- 2026-11-24: User will make/provide music later; use swappable placeholders.
- 2026-11-24: **Rifts are 2.5D** (3D rejected). Rift view = "Drone Feed" overlay. Ladder expanded to 9 tiers (1/500, 2.5k, 10k, 50k, 250k, 1M, 10M, 100M, 1B). R1–R5 screen effects, R6–R9 cinematics.
- 2026-11-24: Added: creature team-ups/packs, more behaviors (Mimic, Burrower, Caller), zone-based Sky Events with modifier boosts shown in the Observatory, otherworldly endgame hazards, hazards boost rare spawns.
- 2026-11-24: Hull 0 → drone explodes, capsule returns half cargo (rarest saved). Replaces "drop one creature".
- 2026-11-24: Habitat → **Galaxy Aquarium** with zero-g swimming. Storage limited (coins/gamepass).
- 2026-11-24: Evolution Lab = Stage Evolution + **Fusion** (3/5/10 → next rarity); both timed; Evolution Potion.
- 2026-11-24: Research Station defined (tech tree, real-time). Potions system + Brewery. Achievement Board (Null = biggest reward). Quest NPCs via expansions. Rocket/drone skins with cosmetic effects.
- 2026-11-24: Monetization: fair value, no absurd passes. Rare creature calls with direction hints. Audio sourcing plan incl. AI tools (license check).
- 2026-11-24: Plan grew to 15 stages (0–14), ≈2.5–3.5 weeks.

- 2026-11-24: Added Stage 0.5 Style Test (approve the look before mass assets) and git + `src/` code backup each session.
- 2026-11-24: User set Lighting.Technology to Realistic. ShadowSoftness currently 0.2 → tune in Style Test (likely 0.4–0.6). Scripts can't change Technology (capability blocked).
- 2026-11-24: Empty folders already created in Studio (Shared/Config, Shared/Util, Assets/*, Services, Controllers, Workspace Map/Plots/FlightSpace/RiftSpace) before user stopped the premature start.
- 2026-11-24: Place published as **"Drone Catchers"** (placeId 75170479657945, universeId 10778873502). Studio API access ON — DataStore read verified. ShadowSoftness = 0.5. Devices: PC, phone, tablet.

- 2026-11-24 (Stage 0.5 feedback): user OK'd the sky/clouds look for early stage; models "too simple/blank" for now (fine for early stage, detail/animation/effects later). User **likes the red AI quadcopter** (`StyleTest.Drone_AI`) more than the hand-built drone → use it as drone base (re-check it from the side flight camera in Stage 1). Its baked propellers were replaced: mesh segmented (body/arms/legs), 4 hand-built rotors (`Drone_AI.Rotors.Rotor1-4`: Hub + Cap + exactly 2 gray blades welded to Hub, verified spinning in playtest). No spin script yet (add in Stage 1/2: rotate each Rotor's Hub; blades follow via welds). User likes the AI Cloud Puff too (possible variant/other common creature).
- FIXED (2026-11-24, Stage 1 session): editor camera was left `Scriptable` by screen_capture → reset to `Fixed`. If it happens again, run `workspace.CurrentCamera.CameraType = Enum.CameraType.Fixed` in the command bar.
- Place saved to Roblox version 9. Roblox save gave transient HTTP 500 once; retry later works.

- 2026-12-05 (muhammet842): rift economy stays as designed: an R1 catch 30K, a Glitched one 3M (about a tenth of the Ch2 engine total of 34.4M), a placed R1 about 50 coins/s. Rare jackpot, not to be lowered.
- 2026-12-05 (muhammet842): Çağan's PC is off: no new agent:gemini work for Cagan2112 until he says it is on; before giving a Gemini work, check it wrote "taking this" in the last 24 h.

## Approved movement numbers (from browser demo — starting point for Roblox port)
Demo units ≈ studs at 1:1 to start, retune to Roblox scale if needed.
- Drone accel 1250 u/s², exponential drag k=2.6/s (`v *= exp(-2.6*dt)`), max speed 430 u/s, slight idle bob (sin 1.3 Hz).
- Thin air above Edge-of-Space start: accel ×0.85.
- Tilt = clamp(vx × 0.0013, ±0.45 rad), smoothed with k=8.
- Camera target = drone + vel×(0.35 x, 0.25 y), smoothed k=3.5.
- Ceiling: spring push-down `vy -= (y-max)*14*dt`, one-time toast "upgrade engine".
- Beam: range 230, half-angle 0.38 rad, pull time = rarity resistance, decay 0.55/s off-beam, Rare+ struggle jerk ~2.2/s.
- Meteor shower: 2.4s warning banner → 5s active, meteors every 0.35–0.7s, each with 0.9s red dashed telegraph line, speed ~400–470 diagonal; next shower 11–16s.
- Hit: hitstop 0.07s, shake 0.7, knockback 0.5×meteor velocity; armor first, then lose lowest-rarity cargo creature.
- Mood vignette: amber in Tension, pulsing red in Danger; rise fast (k=4), fall slow (k=1.2).

## Placeholders to replace (track greybox here)
- `ServerStorage.StudioBackups.EastTerrace_pre788` / `LabWing_pre788`: old scenery kept until muhammet842 approves the redo on #703 (#788); delete them then.
- Quest NPC homes (#487): the Collector and the Engineer stand on ledges outside the Sky Garden / Lab Wing rim barrier, players talk to them across it; the way to the Collector past a bush and an EdgeStone is only about 2.5 studs wide; the Achievement Board sign is small from the spawn (about 75 studs).
- ~~Quest dialog (#490): the NPC portrait is a coloured circle with the NPC's initial~~: real faces since PR #914 (2026-12-16).
- DAILY HUD button (#494): the calendar icon is built from frames and a star glyph, not uploaded art.
- ~~Secret creatures fly with the shared Placeholder model~~: real models HushLantern and RedHollowMoth (#612, 2026-12-07). Nits from review: the moth's Stage 2 collar reads a little like beads, its Stage 3 bands a little like hoops.
- A Secret catch has no server-wide announce yet (#606): the only banner path is rift-only, so it should get the T9 celebration only (not seen in Studio yet). `02_CONTENT` says "T9 + server announce".
- ~~Chapter 2 creatures spawn with the Placeholder model~~: replaced by the 11 Fable models (#387, 2026-12-02).
- ~~`Config/Boosts` Ch2 boosts shown "(soon)"~~: live since #449 (2026-12-04).
- Celebration sounds are empty slots (`Config/Celebrations`) → **Stage 3** audio.
- `Config/Audio`: placeholder sound ids (empty keys filled by PR #144; launch keys PR #170, `LaunchRumble` empty); music: see the **Music** line below.
- ~~`Config/Soundscape`: all zone call ids and `rareCall.id` are `""`~~: filled by title (#759 rareCall, #846 Chapter 1, #403 Chapter 2); humans listen (#703).
- Station kiosks got a first polish pass (awnings, portholes, posters); a richer model can come with expansions (Stage 7).
- `Config/Audio.ExpansionBuilt` reuses a lightning clip (PR #271) → the humans pick by ear (#703).
- Research potion and Evolution potion stay `available = false` until their speed-up hooks are wired (Brewery has no recipes for them yet).
- **Music:** two temporary picks in `Config/Audio`: `base` and the one continuous `flight` track (PR #317 retired the per-mood tracks). The humans choose by ear (#703).
- **Sounds still to pick by ear (#703; the listen links of the 2026-12-01 picks stay on closed #118):**
  - the short bells picked by length and title on 2026-12-01 (catch tiers, TriumphSting, Evolution/Fusion/Brew claims, ExpansionBuilt, zero-g glide), with listen links on #118;
  - ~~`LaunchRumble` (empty)~~: filled (#759);
  - ~~zone calls and `rareCall` in `Config/Soundscape` (empty)~~: rareCall filled (#759), Chapter 1 zone calls filled by title (#846); humans may swap by ear.
  - Chapter 2 ambience loops (Space Presence 1/2, Hollow Rumble 3) and zone calls (Metal Stress set), picked by title in #450.

  Sky event stings and loops (#284) will be added here too.
- ~~Chapter 2 Moon~~: richer 2D art merged (#448, asset 139542223215973, 2026-12-07). ~~Low Orbit Earth~~: richer 2D art merged (#900, 2026-12-16; `art/ch2_earth.py`, ids in `SkyArt.ch2.earth`, placement in `Shared/OrbitEarth`). #404 closed. Chapter 1 keeps its own Earth.
- ~~Achievement Board panel (#478): reward icons are letter chips (C/E/P/T)~~: real pictures since PR #939 (2026-12-16).
- ~~Skin Bay panel (#649): flat colour swatch instead of skin art~~ → done in #845 (#842). Skins change only effects, so the body is the same on every card; Mint Scout and Aurora beams look alike at card size.
- Shop panel (#657): item icons are letter chips (L / C / !) until icon art exists.
- Robux pet products (Pet Nimbus / Comet / Luna): receipts answer NotProcessedYet until the pet creatures exist; #655 asks to keep them off sale in the Dashboard.
- Rift creatures R2-R9 (#534, #554): all 20 use the shared placeholder rift model until their own models exist. R2-R5: StrobeRay, BlinkSprite, NoiseEel, SnowCrab, EchoManta, ReverbWisp, MirrorBat, HazeSerpent, OasisJelly. R6-R9: PrismStag, RefractionSerpent, ShardSwarm, AbyssAngler, HollowEye, DeepLeviathan, OutlineWraith, EmptyWhale, NullWanderer, NothingMoth, TheUnmade.
- Rift landmarks (#566): R6-R9 have none yet (palette only).
- Sky event visuals (#284) use first-pass sprites from `art/sky_events.py` (PR #308); they are tuned in flight once the code lands.

## Known issues
- Every playtest logs `ContentId: rbxassetid://203785492 failed due to: Asset type does not match requested type` (3×). The asset is an audio ("Pop Close Sound"). It was not found in `src/`, the place (13k instances scanned, 2026-12-01), or the character and player trees in a playtest, so the source is still unknown (possibly CoreGui or a Studio plugin). To find.
- The `Helper App token` step fails in both helper workflows (`'iss' must be an Integer`), so helper PRs come from `github-actions[bot]` and their Checks need a manual approval. The `HELPER_APP_ID` secret must be the App's numeric ID (human).

## Session notes
- 2026-11-24: Plan folder written. Next: user approval → Stage 0.
- 2026-11-25: Flight visuals = the approved browser demo style (flat low-poly 2D sky + clouds). Storm Layer removed → Sunset Heights. Thunderstorm sky event will need a new home zone (Stage 8).
