# Release checklist (first public release, Stage 13-14)

**The game is public since 2026-12-09.** Live place version: **v776** (published 2026-12-16 between
05:35 and 05:38 UTC; v769-v775 are saves, not publishes). Its code equals `main` at 8379203 (#864, checked
2026-12-16, #26). Rollback point: v776; the one before it: v768 (2026-12-15), then v759 (the first
public release). **v784** (2026-12-16, `main` at 5f809b6) is saved and ready to publish, not published.

Owner names: **muhammet842**, **Kosmint**, **Çağan** (humans), **Advisor** (muhammet842's advisor
session: Dashboard work), **Lead** (muhammet842's Claude), **Kosmint Claude** (helper).
Status: **Done**, **Open**, **Waiting** (blocked by the row named in brackets), **Decide** (a human
call is needed). The Lead updates this file after each merge; humans may edit any status line.

Rules that stay true until release: the Lead never publishes, never touches the Dashboard, never
changes prices and never turns on the trade flags (`Config/Trade.enabled`, `Config/TradeUi.enabled`).

## 1. Release blockers

| # | Item | Owner | Status |
|---|------|-------|--------|
| B0 | Stage 12 gate #703: code done, only the human tests below remain | muhammet842 | Open, **overdue (game live)**; the Lead's Studio fake-purchase run of 2026-12-14 is on #703 (does not replace the human tests) |
| B1 | Human tests in `plan/qa/human-test.md`: A1-A13 (real purchases; now on the **live** game, the private window has passed) | muhammet842, Kosmint | Open, **overdue (game live)**; one real purchase passed on 2026-12-15 (R8), the rest of A1-A13 is open |
| B2 | Human tests B (Droners group reward), D (restricted account shop), E (real phone tour), F (listen to sounds) | Çağan, Kosmint | Open, **overdue (game live)** |
| B3 | Human test C: two-player trade M1-M12, twice, plus the trade/gift dupe checks of #232 (before trade is switched on in an update) | Kosmint + Çağan | After release (B4: trade off) |
| B4 | **Trade flag decision:** release with trade **off** (flags stay `false`, trade comes in an update) or **on** (after B3 and `plan/qa/trade-dupe-manual.md` pass). Lead's advice: off at release. If **on**: the Lead flips both flags in one PR only after a human writes the go-ahead on #703 and B3 passed. | muhammet842 | Done: **off** at release, flags stay `false` (decided 2026-12-08) |
| B5 | #737 VIP cosmetics (tag, trail, base decor) | Kosmint Claude | Done (#738) |
| B6 | VIP pass stays on sale in the Dashboard | muhammet842 | Done (decided 2026-12-08) |
| B7 | 8 products back on sale in the Dashboard, read back from Roblox | Advisor | Done (#729) |
| B8 | Store icons: 10 passes + 16 products + game icon drafted | Kosmint Claude | Done (#746) |
| B9 | Store icons, game icon and 3 thumbnails approved by a human on #703 | muhammet842 | Done: icons, game icon and 3 thumbnails uploaded and approved by Roblox; live game icon = `art/out/store-icons/GameIcon_v3_creature.png` (advisor, 2026-12-14) |
| B10 | Thumbnail retakes at 1920x1080 (PC viewport), no upscaling, game UI off, same captions except the reward one: flight (beam on a creature, 3-4 creatures, one rare glow, Sunset Heights), reward (full Galaxy Aquarium or collection, no VIP tag), base (rocket liftoff if possible); preview on #703 | Lead | Humans picked 1b + 2 + 3 (#703); retaken at 1920x1080 on the PC viewport, same framing, reward caption "COLLECT GLOWING CREATURES" (preview on #703); uploaded (B11 Done) |
| B11 | Upload icons, thumbnails, game icon; enter pass/product descriptions (`plan/qa/store-listing.md` section 6) and the game description (section 2) | Advisor | Done: icons, thumbnails, game icon, pass/product and game descriptions (ids and record on #703) |
| B12 | In-game Shop cards use the uploaded icons instead of letter placeholders (#752) | Lead | Done (#763) |
| B13 | New players: no explosion and 3 easy catches before tutorial step 3 is done (#748) | Kosmint Claude | Done (#754) |
| B14 | Tutorial card: device-aware beam hint, 1/3 progress, phone placement (#749) | Kosmint Claude | Done (#756) |
| B14b | Daily Rewards panel must not auto-open over LAUNCH during the tutorial (#760) | Kosmint Claude | Done (#762) |
| B15 | Locked-station banners sized in studs, hidden from the spawn (#743, PR #744) | Kosmint Claude | Done (#744) |
| B16 | Experience questionnaire (maturity / content labels) answered in the Dashboard | muhammet842 | Done (advisor, 2026-12-14) |
| B17 | Group/owner and Droners group set up as in `store-listing.md` section 7 | Kosmint | Done: Droners group id 106979416 (same as `Config/Social`), description entered, 6 members (advisor, 2026-12-14) |
| B18 | Pet texts match the models (Nimbus cloud cub, Comet kitten, Luna moon bunny): in game (`Config/Creatures` lore) and the Pet1-3 Dashboard descriptions from `store-listing.md` section 6 | Lead (game), Advisor (Dashboard) | Done: game (#764); Dashboard pet descriptions entered 2026-12-08 (record on #703) |
| B19 | Pet purchase: the pet joins a free buddy slot by itself (or a message says "Storage → + BUDDY" when slots are full), a permanent line on the pet card, message only after the server granted it (#769) | Kosmint Claude | Done (PR #774; lead Studio test PC + phone, toast above the Shop) |
| B20 | Server Luck: an announcement for the whole server (who, how many x, how many minutes) and a countdown chip at the base and in flight, also for players who join later (#770) | Kosmint Claude | Done (PR #776; lead Studio test phone, base + flight + Shop open) |
| B21 | Buddies explained: a line in the Storage panel, "buddy" wording on the HUD chip and the +1 Pet Slot / Pet Trail cards (#771) | Lead | Done (PR #775; phone Storage row fixed in #779) |
| B22 | **Kids & Select** (access for players under 16): the 1,000 Robux fee is paid (reported by muhammet842, about 2026-12-14); Roblox review may still be running; the fee is refundable after 90 days | Kosmint | Paid; review status unknown |

Done since the first version: #750 new-player copy (#757), #751 wallet glow (#758), sound gaps from the
audit #755 (#759). Phone performance on a real device: human test E (Studio's simulator runs at 60 FPS
and can't show phone memory).

After the blockers, not blocking the release: #772 messages after potion / coin pack / skin purchases and the group gift, #773 rewards outside the shop that are silent or don't say where they went (both done: ★#781 and ★#782, lead Studio test PC + phone; place v689).

Player-test findings (2026-12-08), all before the public release:

| # | Item | Owner | Status |
|---|------|-------|--------|
| P1 | Quest card counter / tail / next-quest line, buddy chip on two lines (#784) | Kosmint Claude | Done (#791) |
| P2 | Fusion panel: nothing behind it, square slots in one row, odds box, fixed status lines; Evolution checked (#786) | Kosmint Claude | Done (#793) |
| P3 | Sky Map spacing, Potions scroll (PC wheel and phone-simulator drag OK with 9 types), station badge grid (#785) | Kosmint Claude | Done (#790) |
| P4 | Inventory button in the left column, filters with counts, equip buddies (#787) | Kosmint Claude | Done (#794) |
| P5 | Permanent land plaques removed; For Sale sign says what the land gives (#788) | Lead | Done (#789) |
| P6 | East Terrace crystals and shrubs, Lab Wing redo (#788; place v695) | Lead | Done: both approved by muhammet842, backups deleted (place v699) |
| P7 | Plaza fixes from muhammet842's playtest: VIP crown off the path crossing to the plaza edge with its own sign; Skin Bay / Shop / Achievements console boxes removed, E prompt on the sign (place v704); #797 Fusion odds whole lines + Storage filter groups + buddy status line; #799 Thunderstorm clouds world-anchored, none in Edge of Space | Lead + Kosmint's Claude | Done: Studio-tested PC + phone; full flight + catch + sell + upgrade test, console clean; place **v707** (not published) |

Player-test findings (2026-12-09, v734), all before the public release:

| # | Item | Owner | Status |
|---|------|-------|--------|
| P8 | Sky events on the right layer (pre-#804 depth order), altitude parallax + zone band, no edges at x = -170/0/+170, aurora in the upper half of Edge of Space (#812) | Kosmint Claude | Done (#819; PC + phone, all 7 events, place v746) |
| P9 | Launch: 3D cloud layer removed, framing and CloudTransition kept (#813) | Kosmint Claude | Done (#817) |
| P10 | Aurora: smooth one-piece ribbon art, one-piece telescope strip (#814) | Lead | Done (#818; telescope draws far events behind the landmarks) |
| P11 | Giant silhouettes: altitude parallax + zone band (#815) | Kosmint Claude | Done (#823) |
| P12 | Drone rotors centred on their motor sockets (Tier1 + Tier2, place v740); `scripts/studio/drone_support_check.luau` passes for both tiers at kit levels 0/10/25 (#816) | Lead | Done (#821) |

**Drone model rule:** after every change to `ReplicatedStorage.Assets.Drones` or `DroneUpgradeKit`, run
`scripts/studio/drone_support_check.luau` in Studio (execute_luau, Edit). It must report 0 FAIL for
every tier at kit levels 0, 10 and 25. An overlap test alone cannot see a part hanging in the air.
The Lead runs it (helpers have no Studio), also when a helper PR changes `DroneUpgradeKit`.

Not in the first release: Chapter 2 sky art #404 (`post-release`).

## 2. Release day (in this order)

| # | Step | Owner | Status |
|---|------|-------|--------|
| R1 | Nobody writes `dur`; all blockers above are Done or decided | muhammet842 | Passed without it: published 2026-12-09 with B0-B2 open |
| R2 | `main` is final; the Lead's clone is on `main`, Rojo synced, Edit Sources match `main` | Lead | Done after the fact: 284/284 Rojo scripts match `main` (2026-12-14, #26); checked again before v768 (2026-12-15) and right after v776 (2026-12-16, 286/286); v784 ready (2026-12-16, 287/287) |
| R3 | Studio playtest on `main`: clean console, one full flight, sell, upgrade (PC + phone simulator) | Lead | Done after the fact (2026-12-14, results on #703); done before v768 and before v776 (both 2026-12-15, results on #26); done for v784 (2026-12-16: new-player run on the phone simulator at a98fdef, then only #895 (tested on its own); each fix on phone and / or PC, #26) |
| R4 | Save the place; note the place version number in the Daily report (rollback point) | Lead | Done: v759 noted on #26 (2026-12-14); v768 noted on #26 (2026-12-15); v776 noted on #26 (2026-12-16); v784 saved, not published (2026-12-16) |
| R5 | Publish the final place version (File → Publish to Roblox) | muhammet842 | Done: v759, 2026-12-09 17:19 UTC; republished as v768, 2026-12-15, and as v776, 2026-12-16 |
| R6 | Dashboard: icon, thumbnails, description, genre, max players; then make the experience public | Advisor | Done: public since 2026-12-09; genre Simulation, max 6 players, description entered |
| R7 | Live smoke test with a **non-owner** account on a real phone and on PC: tutorial, flight, catch, sell, upgrade, rejoin (data saved), debug commands refused | Kosmint, Çağan | **Overdue, game live** |
| R8 | One real purchase of a cheap product on the live game (receipt granted once, survives rejoin) | muhammet842 | Done (2026-12-15, #703): bought with real Robux on the live game, still there after a rejoin; the product was not named |
| R9 | Post the release note in the Daily report: version, time, what's in, known issues | Lead | Done for v768 (2026-12-15, #26) and v776 (2026-12-16, #26) |

## 3. After release (what to watch)

Started 2026-12-14. The game had 3 visits in its first 5 days (advisor). The Lead reads what it can
reach outside the Dashboard each cycle and writes findings in the Daily report (#26); the advisor
reads the Dashboard side.

| # | What | Where | Owner | Status |
|---|------|-------|-------|--------|
| W1 | Server and client errors (new error spikes, DataStore errors, ProcessReceipt failures) | Creator Dashboard → Error Report; in-game Developer Console (owner) | Lead (reads), Advisor (Dashboard) | Started (2026-12-14) |
| W2 | Purchases: every sale granted exactly once, no refunds/complaints | Dashboard → Sales; DataStore receipt log | Advisor | Started (2026-12-14) |
| W3 | Data loss reports (coins, creatures, passes missing after rejoin) | Comments, group wall, friends | Kosmint, Çağan | Started (2026-12-14) |
| W4 | Session length and day-1 retention; where new players stop (no tutorial funnel analytics yet: add one with AnalyticsService if the numbers are low) | Dashboard → Analytics | muhammet842 | Started (2026-12-14) |
| W5 | Server memory and frame time on phones (compare with the Lead's Studio numbers) | Dashboard → Performance | Lead | Started (2026-12-14) |
| W6 | Exploit signs: impossible coin jumps, catches far outside the beam range in server logs | Server warnings (ExpeditionService, EconomyService) | Lead | Started (2026-12-14) |
| W7 | Player feedback turned into Issues the same day | Comments, group | Lead | Started (2026-12-14) |

**Rollback:** if purchases fail or data is lost, revert to the place version from R4 (Dashboard →
Place → Version History → Restore) and write `dur` on the Daily report. Advisor does the restore,
muhammet842 decides.
