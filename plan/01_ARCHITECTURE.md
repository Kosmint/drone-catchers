# 01 — Technical Architecture

## 1. Tooling & workflow
- Place file: `myrobloxgametestclaude.rbxl` (workspace root). Built directly in **Roblox Studio via the Roblox Studio MCP** (`multi_edit`, `execute_luau`, `script_read`, `search_game_tree`, `inspect_instance`, `start_stop_play`, `screen_capture`, `get_console_output`, `save_place`).
- All scripts use `--!strict` Luau where practical (load `roblox-dev:luau-strict-typing`).
- **ModuleScript architecture** (load `roblox-dev:roblox-architecture`): one Server bootstrap `Script`, one Client bootstrap `LocalScript`, everything else ModuleScripts. No `_G`.
- **Mirror source to disk:** after each session, export all script sources into `src/` (via `script_read`) so code is reviewable/diffable. (Optional upgrade: Rojo later.)
- Backups: `backups/stageXX_<date>.rbxl` at each gate.

## 2. Studio hierarchy
```
ReplicatedStorage
  Shared/
    Config/            -- pure data, no logic
      Chapters         -- chapters, zones, altitude ranges, sky presets, hazards
      Creatures        -- full roster (id, name, rarity, zone, behavior, value, income, boost, evolution)
      Rarities         -- full ladder (19 + rift rarities), colors/gradients, weights, resistance, value mult, celebration tier
      Modifiers        -- modifier list, weights, value mult, visual preset (material/color/particles), availability (chapter/rift-only)
      Upgrades         -- rocket / drone / base upgrade tables + cost formulas
      Boosts           -- boost families, stacking rules, caps
      Mood             -- intensity thresholds, effect values per state
      Audio            -- asset ids per zone/state, SFX ids
      Balance          -- global numbers (battery drain, offline cap, tow fee, etc.)
    Types              -- shared Luau types (PlayerData, CreatureInstance, RunResult...)
    Util/              -- Signal, Maid/Trove (cleanup), Spring, math helpers, NumberFormat (1.2K, 3.4M...)
    Net                -- remote definitions (single place to declare all remotes)
  Assets/
    Creatures/<Id>/Stage1..3 models
    Rockets/Tier1..N
    Drones/Tier1..N
    VFX/  (beam, catch pops, lightning, explosions, warp)
    Sky/  (parallax layer models/decals per zone)
    UI/   (image assets)
ServerScriptService
  ServerMain (Script)  -- bootstraps services in order
  Services/
    DataService        -- load/save, session lock, autosave, BindToClose, schema migration
    EconomyService     -- coins, income ticks, offline earnings, selling
    UpgradeService     -- validates & applies upgrades
    RunService_        -- (name: ExpeditionService) run lifecycle: start, seed, creature spawn list, catch validation, end/return, tow
    CreatureService    -- ownership, storage, habitat slots, evolution
    BoostService       -- computes active boosts from habitat → effective stats
    BaseService        -- player plot assignment, station unlocks, expansion, spawning base visuals
    ResearchService    -- timed research
    EventService       -- server-wide sky events / daily rare / market demand
    LuckService        -- computes total luck (upgrades × creatures × passes × potions × server boosts), cap
    RiftService        -- server-side rift roll per launch, rift run state, rift catch validation
    AnnounceService    -- server + cross-server (MessagingService) announcements, leaderboards (OrderedDataStore)
    MonetizationService-- gamepass ownership cache, ProcessReceipt (idempotent, purchase-id dedupe), PolicyService checks
    RetentionService   -- daily rewards, missions, codes, group reward
    AchievementService -- achievement tracks, progress counters, reward claims
    QuestService       -- NPC quests (rotating daily), quest chains
    PotionService      -- potion inventory, activation, timers, brewery
    FusionService      -- (part of CreatureService or separate) stage evolution + fusion timers and results
    SkinService        -- owned/equipped rocket & drone skins, cosmetic effect presets
    SkyEventService    -- zone-based sky events (schedule + random), spawn/modifier multipliers, Observatory data
StarterPlayerScripts
  ClientMain (LocalScript) -- bootstraps controllers
  Controllers/
    InputController    -- unified PC/mobile/gamepad (load rbx-input-action-system skill)
    CameraController   -- base camera, launch cinematic, side-view flight cam, shake
    LaunchController   -- console UI, countdown, timing mini-game, ascent
    FlightController   -- drone sim (X/Y), parallax, zone detection, hazards client-side
    BeamController     -- beam aim, pull progress, struggle, catch FX
    CreatureSimClient  -- spawns/animates creature visuals from server seed
    MoodController     -- calm/tension/danger state, audio crossfade, post-processing
    HUDController      -- altimeter, battery, cargo, scanner, toasts
    BaseUIController   -- station UIs (hangar, workshop, habitat, lab, book, observatory, research, market)
    TutorialController
    RiftController     -- per-tier entrance effects/cinematics, Drone Feed overlay
    AquariumController -- zero-g swim movement + creature wandering visuals
    SoundscapeController -- living-sky ambience, rare creature calls with direction hints, panning
    ShopController     -- shop UI, prompts purchases (never grants; server grants)
StarterGui
  (ScreenGuis built by code or as templates; one per major UI)
Workspace
  Map/ (shared world: terrain, background mountains, horizon)
  Plots/ (player base plots)
  FlightSpace/ (far-away region where flight happens; see §4)
Lighting
  Atmosphere, Sky, ColorCorrection, Bloom, SunRays, DepthOfField, Blur (driven by MoodController + zone presets)
SoundService
  SoundGroups: Music, Ambience, SFX, UI
```

## 3. Client/server split (solo game, but economy is server-authoritative)
- **Server owns:** coins, owned creatures, upgrades, unlocks, run start/end, what creatures exist in a run, catch acceptance, rewards.
- **Client owns:** drone movement, camera, visuals, audio, beam feel (for zero-latency feel).
- **Run flow:**
  1. Client `RequestLaunch(timingQuality)` → server validates (not mid-run, cooldown, timing value clamped) → creates `RunState` {runId, seed, maxAltitude, effective stats, startTime} → returns it.
  2. Client generates creature spawns deterministically from `seed` + zone config (server generates same list). Each spawned creature has a `spawnId`.
  3. On catch: client `ReportCatch(runId, spawnId)` → server rolls **modifier + size** (server RNG, with luck/modifier chance) and returns them so the client plays the right celebration. Server checks: spawnId exists in its list, not already caught, cargo not full, zone reachable with maxAltitude, minimum time since run start / since last catch plausible (≥ creature min catch time), rate limit. Server adds to run cargo (not to inventory yet).
  4. `Recall` / `Landed(runId, hitsTaken)` → server finalizes: cargo → inventory, applies dropped-creature penalty (server picks which), tow fee if battery-dead (server also tracks expected battery from timings).
  5. Leaving mid-run → cargo is auto-returned (generous).
- Load `roblox-dev:roblox-security` before writing remotes. All remotes rate-limited and type-checked.

## 4. Flight space & coordinates
- Roblox float precision degrades far from origin → flight space must stay within ~±20k studs.
- **Design:** flight happens in `Workspace.FlightSpace` at a far X offset (e.g. X = 20000) so the base isn't visible. The drone plane is Z = const.
- **Altitude is virtual.** Each zone is a vertical **segment** of ~1500 studs in world space. Displayed altitude (km) is mapped per zone (e.g. Low Sky 0–10 km, Storm 10–25 km, Edge of Space 25–100 km, Orbit 100–2000 km, … black hole = "∞" style).
- **Chapter streaming:** only the current chapter's zones are built in FlightSpace (each chapter ≤ ~5000 studs tall). Changing chapter mid-run isn't possible (chapter determined by rocket's max altitude); one run = one chapter's zones up to max altitude. Lower chapters still reachable by choosing a "target chapter" at the Launch console (so players can farm earlier zones).
- **Parallax:** background layers are parented to a camera-anchored folder and offset at fractions of drone movement (far 0.05, mid 0.2, near 0.5); foreground particles at 1.2.
- **Sky/Lighting blending:** zone presets (Atmosphere density/color/haze, Sky skybox, ColorCorrection, ambient) are lerped based on drone Y within transition bands.

## 4b. Rift zones (2.5D)
- Rifts are **2.5D** like normal flight (user decision). Each rift tier is a special zone built in `Workspace.RiftSpace` (separate far offset, e.g. X = −20000) from a prebuilt model in `ReplicatedStorage.Assets.Rifts`, cloned on entry and cleaned up after.
- Same drone sim, camera, beam and creature systems; rifts only swap the zone preset, parallax layers, creature table, hazards, and add the **"Drone Feed" overlay** (scanlines, noise, glitch, timestamp, distorted HUD).
- Entrances: R1–R5 = screen-effect overlays (ScreenGui + post-processing); R6–R9 = scripted cinematics (camera choreography + VFX + audio timeline), built with a small reusable **Cinematic timeline** utility.
- Rift roll: `RiftService` rolls server-side at launch with server `Random.new()`; result sent to the client only when the entrance starts.

### Rift run contract (Stage 11, decided by the lead 2026-12-04)
- **Data:** `Config/Rifts` (9 tiers: id, odds, rarity, entrance, duration, maxHits, creatures) and `Shared/RiftRules` (pure math). Profile: `data.rifts = { seen = { [riftId] = count }, best = riftId? }` (already in Types).
- **Roll (at `RequestLaunch`):**
  - ExpeditionService calls `RiftService.rollFor(player, run)`.
  - That runs `RiftRules.roll(tiers, run.luck, rng, Rifts.MIN_ODDS)` with a server `Random`, over **only the tiers whose `creatures` list is not empty**. Until rift creatures exist, nothing rolls.
  - QA: debug `rift <1-9>` forces the player's next launch. It refuses a tier with no creatures. The forced tier is used up by that launch.
  - The result is stored in the run as `run.rift = { id, index, seed, forced }` and is **not** in the launch reply.
- **Open:**
  - The rift opens at the run's flight start: `run.startedAt` once the launch is graded (if that time is still ahead, RiftService waits for it), or, when `run.graded` is false, `minigameAt + minigame.timeout + clock slack + 1 + ascentSeconds` (the same flight start ExpeditionService already assumes for an ungraded run).
  - The server then fires `RiftOpened(runId, { id, index, name, seed, duration, maxHits })` and stores `run.rift.openAt`.
  - `duration` counts from `openAt` and **includes** the entrance (screen effects ≤ 3 s, cinematics ≤ 8 s).
  - If the run ends before the open time, the rift is lost: no open, no progress.
- **Inside (`openAt` .. `closeAt`):**
  - **Client:** plays the entrance (R1–R5 `RiftEntranceController`, R6–R9 cinematics), shows `DroneFeedController`, and flies the rift zone at `Workspace.RiftSpace`.
  - **Spawns:** `Shared/RiftSpawns.build(seed, rift)` (pure, run on both sides) returns spawns `{ id = Rifts.ID_OFFSET + n, creatureId, appearAt, lifetime, x, y }`, where `appearAt` is in seconds after `openAt`. Only the rift's `creatures` spawn there, all of the rift's rarity.
  - **Catch checks:** ExpeditionService checks rift ids **before** `EventSpawns.isEventId`. It raises the `ReportCatch` id bound to `Rifts.ID_OFFSET + 10000`, and accepts a rift catch only:
    - while this run's rift is open (`openAt + appearAt - slack` .. `min(closeAt, openAt + appearAt + lifetime) + slack`);
    - once per id;
    - with the usual catch gap (CatchRules), plus the usual cargo-full, hull, recall and EpicBlink checks.
    - A rift catch does **not** call `noteEvidence` (its RiftSpace y is no altitude). It gets no sky-event or hazard multipliers, and its `catch` progress info has `zone = nil` plus `riftId`.
  - While the rift is open, catches from the normal plan are refused, and so are normal hazard and predator hits.
  - **Modifiers:** catches roll with `riftOnly` modifiers allowed when the rift's index is at least that modifier's rift index.
  - **Hazards (#563):**
    - Both sides build the schedule from the rift's seed: `Shared/RiftHazards.build(seed, index, duration)`. Ids are above `RiftHazards.ID_OFFSET` (300000).
    - The client draws the telegraph and hit (`RiftHazardTimeline`, `RiftHazardView`), detects a hit with `RiftHazardTimeline.hits`, and reports it through `HazardHit(runId, hazardId)`.
    - The server (`RiftService.hit` → `Shared/RiftHazardRules.canHit`) accepts a hit only:
      - while this run's rift is open;
      - for a hazard in its own list;
      - once per hazard;
      - with the server clock inside `[at - 0.5, at + HIT_TIME + 3]` (the normal hazards' latency slack).
    - A rift hit costs **no hull**. At `maxHits` (`Config/Rifts`) the rift closes with `RiftClosed(runId, "ejected")` and the drone keeps its catch.
  - **Reach (decided 2026-12-05, #563):** there is no position check inside a rift.
    - The server has no drone position, and the arena is 120×40 studs, which the drone crosses in about 1-2 s.
    - The catch gap (`RunBounds.minCatchGap`: resist / beamStrength × 0.85, from 1.46 s for R1 to 4.4 s for Null at the max beam) is already a tighter limit.
    - Rift creatures also drift and flee away from their seed position on the client.
    - The limits are the catch gap, each spawn's window, cargo and the rift duration.
  - **Run clock:** keeps running on both sides (hazard schedule, sky events); only the battery pauses.
  - **Battery:** it does not drain inside. The server adds the measured `closeAt - openAt`, not `duration`, to every run deadline: finalize, the in-flight check, the timeout loop and the battery refill cap.
- **Close:**
  - The server fires `RiftClosed(runId, reason)`: `"time"` when `duration` is over, `"ejected"` at `maxHits` rift hazard hits, or `"ended"` for a recall (`StartReturn`), hull 0, `EndRun`, a run replaced by a new launch, or the player leaving.
  - ExpeditionService calls `RiftService.onRunEnded(player, runId)` from every run-ending path. RiftService clears its per-player state on PlayerRemoving.
  - After `"time"`, the drone goes back to the normal sky at the altitude it left and the run goes on. What was caught stays in the cargo.
- **Progress:** on open (not for a forced rift), `data.rifts.seen[id] += 1`, `best` is raised, and `ProgressEvents.fire(player, "rift", 1, { riftId, index })` fires. Announcements (R3+ server banner, R6+ global) and the leaderboard are later Stage 11 Issues.
- **Never trusted from the client:** whether a rift happened, its tier, seed or open/close times, what spawns in it, and when it ends. Hull hits stay client-reported, as in normal flight (accepted risk: a modified client never takes a hit).

## 4c. Galaxy Aquarium (zero-g habitat)
- An interior space on the base. On entering, the client switches the character to a **zero-g swim controller** (custom movement: Humanoid PlatformStand/physics-off + LinearVelocity, or a custom character mover), camera follows; leaving restores normal walking.
- Creatures roam using lightweight boid-style wandering (client-side visuals; ownership/income are server data).
- Instance budget: cap visible creatures (e.g. 40), LOD distant ones, pool models.

## 4d. Monetization, skins, retention extras (Stage 12 contract, decided by the lead 2026-12-06)
Load `roblox-dev:roblox-security` and `roblox-dev:roblox-datastores` before writing any of this.
Plan text: `plan/00_GAME_DESIGN.md` §11 (monetization), §11b (potions), §5b (skins), §5d (companion pets), §12 (codes, group, leaderboards).

- **Data:**
  - `Config/Monetization`: every gamepass and developer product. Each has a stable `key`, `kind` (pass / product), Roblox `id` (0 until Kosmint creates it), `priceProposal`, `priceConfirmed`, `effects`, `random`, `showsOdds`, `announce`, `onSale` and `waitsFor`.
    - `EFFECTS` says where each effect kind plugs in. `COSMETICS` lists the looks a pass gives. `ATTR` names the attributes the server sets.
    - **Prices are confirmed** (the humans, 2026-12-07, #609; list in `00_GAME_DESIGN` §11). Auto-Collect is dropped. A visibility flag `hideWhenRestricted` marks the luck items (#638).
    - The shop shows the live price from `MarketplaceService:GetProductInfo`; `priceProposal` is only a fallback label.
  - `Config/Skins` (rocket / drone skins, effect slots, presets, sources) and `Shared/SkinRules` (pure ownership, equip, buy and grant checks).
  - Profile: `passes = { [passKey] = os.time() }` is new (Types, replicated). The rest is already in `Types.DEFAULT_PROFILE`: `purchases.processedReceiptIds` (server-only), `skins`, `retention.redeemedCodes`, `retention.groupRewardClaimed`.
  - **No schema version bump.** Every addition is a new field with a default, and `Types.reconcile` fills it on load, as in Stage 10 (#463). A bump to v2 (a `MIGRATIONS[1]` step in DataService) is only needed if a field changes shape, for example `skins.owned` split per kind. This contract changes no shape.
- **MonetizationService (server, new):** the only code that grants anything paid.
  - **Gamepass ownership:**
    - On `DataService.Loaded`, for every pass with `id ~= 0`, call `UserOwnsGamePassAsync(userId, id)` in a pcall. On a failure, retry 3 times with backoff (2, 4, 8 s).
    - On server-side `PromptGamePassPurchaseFinished(player, passId, wasPurchased)` with `wasPurchased == true`, the pass counts as owned at once. That event fires on the server from the engine, so it can be trusted there. Never trust the client's copy of it.
    - Confirmed ownership is written once to `data.passes[key] = os.time()`, then `DataService.changed(player, "passes")`.
    - **Sticky:** a pass is never removed from `data.passes`. A check that fails or says "not owned" changes nothing. So an API outage can never shrink storage, which would make `EconomyService.enforceStorage` auto-sell creatures. A refunded pass stays (accepted).
    - For passes other players must see (VIP, Pet Trail), the server also sets the Player attribute `Pass_<key> = true`.
  - **ProcessReceipt (idempotent):**
    - It is set once, in `MonetizationService.init`; no other script sets it.
    - For each receipt (`PlayerId`, `ProductId`, `PurchaseId`, `CurrencySpent`):
      1. Find the product with `Monetization.productById[ProductId]`. Unknown → `NotProcessedYet` + warn. Never `PurchaseGranted` for a product we don't know, so fixing the config later still grants it.
      2. Find the player with `Players:GetPlayerByUserId`. Not in this server → `NotProcessedYet` (Roblox retries when they join).
      3. Get the profile with `DataService.waitFor(player, 30)`. Nil (still loading, or left) → `NotProcessedYet`.
      4. Take a per-player lock keyed by UserId: one receipt at a time per player (Roblox may call the callback concurrently). Release it on every path, inside the pcall. After the lock is taken, fetch `DataService.get(player)` again: nil (the player left while waiting) → `NotProcessedYet`. This matters for server state like Server Luck, which must never apply live and then again on the retry.
      5. If `purchases.processedReceiptIds[PurchaseId]` is already there → call `DataService.saveNow(player)`. `true` → `PurchaseGranted`, `false` → `NotProcessedYet`. This covers a grant whose save failed earlier.
      6. Check that the grant can be applied (pet / skin / potion exists, etc.). If not → `NotProcessedYet`, and nothing is recorded.
      7. **Grant, then record, with no yield in between:** apply the effect in memory, then set `processedReceiptIds[PurchaseId] = os.time()`. The session lock (DataService) makes this in-memory profile the only live copy.
      8. Call `DataService.saveNow(player)`. `PurchaseGranted` only when it returns `true`; anything else → `NotProcessedYet`. If the lock was stolen, our save never landed, so the other server grants it once from its own copy.
      9. Any error in steps 1-8 (pcall around all of it) → `NotProcessedYet`.
    - **Never grant from client data:** what is granted comes only from `Config/Monetization` via the receipt's `ProductId`. No remote ever grants or changes anything paid.
    - **Journal pruning:** on load, drop journal entries older than `Monetization.receiptsKeepDays` (90), and only while more than `receiptsKeepMin` (200) remain.
  - **Grants per effect kind** (all in memory, then the saveNow above):
    - `potion`: `PotionRules.give`.
    - `coinPack`: `max(minCoins, base income/s × incomeSeconds)`. The base income/s is computed by the server: the online income of the placed creatures with the aquarium/research boosts after `EconomyRules.capBoost`, **without** `coinMult` (2x Coins, VIP), timed potions or events. So a pass owner or a freshly drunk Coin potion can't double a pack. A pure function in MonetizationRules covers this, with a spec. Bought coins are paid through a `DataService.addCoins` variant that does **not** count as coins earned: no `stats.coinsEarned`, no `coinsEarned` event, so nothing on the Richest board or coin achievements.
    - `pet`: a new creature `{ id = creatureId, stage = 1, origin = "robux", ... }` in `data.creatures` under a fresh GUID (CreatureService). It is granted even when storage is full.
    - `skin`: `SkinRules.grant(data.skins, id, "robux")`.
    - `serverLuck`: see below.
    - `recharge` (Instant Recharge, decided 2026-12-07): refills the current run's battery on the server. Offered only when the run's battery is empty, next to the free Emergency Tow, at most once per run (`MonetizationRules.rechargeOffer`); the client never opens the prompt by itself (#639).
  - **Server Luck:**
    - It is server state, not profile data: `{ mult, endsAt }` in MonetizationService.
    - Another purchase adds `seconds` to the time left, at most `maxSeconds` (2 h) ahead of now. The server can't refuse after payment, so it clamps and logs. To keep anyone from paying for nothing, the shop disables Server Luck while `endsAt - now > maxSeconds - seconds` (it shows "Server Luck is full").
    - The server sets the ReplicatedStorage attributes `ServerLuckMult` / `ServerLuckEndsAt` (late joiners read them) and fires `ServerLuckStarted({ name, mult, seconds, endsAt })` to everyone for the banner (`announce = true`).
    - It ends with the server; the shop text says "this server". It counts at launch, like potions (snapshotted into `run.luck`).
- **PolicyService:**
  - On join, call `PolicyService:GetPolicyInfoForPlayerAsync(player)` in a pcall with 3 retries.
  - **Paid random items:**
    - The Player attribute `PaidRandomRestricted` = `ArePaidRandomItemsRestricted`, or `true` when the call failed (**fail closed**). Until the attribute exists (the call is still retrying), the client treats nil as restricted.
    - Entries with `random = true` **or `hideWhenRestricted = true`** (every luck item: luck passes, luck potions, Server Luck; human decision 2026-12-07) are hidden in the shop for a restricted player (`MonetizationRules.visibleFor`). Prompts come from the client, so a modified client could still buy one: the server then grants what was paid for (it can't refuse after payment) and logs it.
    - The first catalogue has **no** random item: pets are direct sales (§5d option A), and luck passes and potions sell odds, not an item. They still show the odds they change (`showsOdds`).
    - **Coin sinks must stay non-random.** Coins can be bought (Coin Packs), so any future coin purchase with a random outcome (an egg, a mystery box) becomes a paid random item: gate it, or don't build it (§5d option C).
  - **Trading:** `IsPaidItemTradingAllowed` stays as in `TradeRules.policyAllows`. Robux items (`origin = "robux"`, Robux skins) are never offered in v1 (§12d).
- **Where each effect plugs in.** A pass changes server-side numbers only; the client shows the same numbers through the same pure rules. A new pure `Shared/MonetizationRules` reads `data.passes` (only keys that are passes in Config, only number values):
  - `owns(data, key)`, `passTotal(data, effectKind)` (sum of `amount`), `luckMult(data)` = 1 + passTotal(luck), `coinMult(data)` = 1 + passTotal(coins), `cosmetics(data)`.
  - It requires only `Config/Monetization`, so the modules below can require it without a cycle.

  | Effect | Hook (pure) | Applied by | Rule |
  |---|---|---|---|
  | luck | `BoostRules.luck(..., extraMult)` (new optional arg, default 1) | ExpeditionService launch, Luck Reactor display | `min(reactor × creatures × potion × luckMult(data) × serverLuck × group, Balance.luck.cap)`. The categories multiply (§10): Lucky + Super Lucky = ×2.5. `run.luck` feeds spawns, the Secret roll and rift odds |
  | coins | after `EconomyRules.capBoost` | EconomyService (income online + offline, sales), Market preview | `× coinMult(data)` on top of the capped boost, like High Demand. 2x + VIP = ×2.1. Not on rewards, codes or coin packs |
  | boostSlots | `ExpansionRules.slotsFor(data)` | CreatureService, aquarium UI | `+ passTotal`, still clamped to `Boosts.slots.max` (3 + 3 expansions + 3 = 9 ≤ 10) |
  | storage | `EconomyRules.storageCap(data)` | EconomyService, StorageController | `+ passTotal` (+100) |
  | cargo | `Stats.drone(data).cargo` | ExpeditionService (`run.stats.cargo`), HUD | `+ passTotal` (+3) |
  | launchCooldown | `BoostRules.launchCooldown` | ExpeditionService | `× max(0.25, 1 − passTotal)`, after the boost cap (20 s → 10 s, 5 s with full boosts). The floor keeps the server's launch timing check meaningful; the spec also checks the launchCooldown passes add up to less than 1 |
  | petSlots | `BoostRules.companionSlots(collection, extra)` | CreatureService, `EconomyRules.equippedOf` | `extra = passTotal`; max stays 3 |
  | cosmetic | none (no number) | CompanionController, nametag, base decor | VIP tag / trail / decor, Pet Trail |

- **Robux pets (§5d):**
  - Three Config/Creatures entries with `pet = true` and a pseudo-zone that is not in Chapters. So they never spawn, never count in the Collection Book, collection % or Chapter 1 completion (the 2nd pet slot), and never show on Rarest Find.
  - Their companion bonus is `Companions.robuxBonus` (+5 %, inside the boost caps).
  - **Not sellable, not fusable, not evolvable, never auto-sold** (`EconomyService.enforceStorage` and auto-sell skip `origin = "robux"`), and not tradable (TradeRules already). Fusion with a paid input would be a paid random outcome; selling would turn Robux into coins.
  - Buying a pet you already own gives a second copy. The shop shows "owned" so this only happens on purpose.
- **SkinService (server, stub in this contract):**
  - Ownership lives in `data.skins.owned`; `SkinRules.normalize` runs on load.
  - `EquipSkin(kind, skinId)`: Guard the arguments, then `SkinRules.equip`, then `DataService.changed("skins")`. The Player attributes `SkinRocket` / `SkinDrone` let every client draw the look: the launch is seen by others, the flight is local.
  - `BuySkin(skinId)`: `SkinRules.canBuy` → `DataService.addCoins(-cost)` → `SkinRules.grant(..., "coins")`, with no yield in between.
  - Other sources go through `SkinService.grant(player, id, via)` → `SkinRules.grant`, which accepts a skin only from its own source kind:
    - MonetizationService (`"robux"`);
    - Rewards with a new `skin` reward key (`"achievement"`, Config/Achievements tiers);
    - the `catch` ProgressEvent with `skyEvent` (`"event"`, `SkinRules.skinsFromEvent`).
  - Cosmetics are drawn from `SkinRules.effectsFor(kind, id)`; a slot the skin leaves out uses Default.
- **Codes (RetentionService, stub in this contract):**
  - The code list is **server-only**, in a module under `ServerScriptService.Services` (e.g. `CodeList.luau`), never in ReplicatedStorage: clients could read unreleased codes there. Each entry: `{ code, reward (Rewards format), expires? (unix) }`.
  - `RedeemCode(code)`:
    1. `Guard.string(code, 20)`, then trim and uppercase, then only `A-Z0-9`. Empty after trimming, or anything else → `"bad"`.
    2. Unknown → `"unknown"`; past `expires` → `"expired"`; already in `retention.redeemedCodes[CODE]` → `"used"`.
    3. Mark `redeemedCodes[CODE] = os.time()`, then `Rewards.grant`, with no yield in between. A refused grant undoes the mark.
  - Rate limit: Net (0.5/s), plus a server cooldown of 5 failed tries per minute per player (no brute force).
  - First code (decided 2026-12-07): `LIFTOFF` → 1 Luck Potion I + coins worth 30 min of the player's income, at least 500 (the decision). Implementation: the coinPack formula with incomeSeconds 1800, minCoins 500 (#623).
- **Group reward:**
  - +5 % luck while the player is in the game's group. The group id is a human decision (`Config/Social.group = { id = 0, luck = 0.05 }` until then).
  - It is checked on join with `player:IsInGroup(id)` in a pcall (fails to "not a member"), and again on `CheckGroupReward()` (Net 0.2/s), then cached per session. It is not saved.
  - It is the `group` factor in the luck formula above.
  - One-time join gift: 1 Luck Potion I, recorded in `retention.groupRewardClaimed` (decided 2026-12-07). The group id comes from Kosmint (#609).
- **Leaderboards (the last two, §12):** `LeaderboardRules.BOARDS` gains `MostRifts` and `CollectionPct`. LeaderboardService writes and reads them like the Stage 5 boards.
  - Most Rifts: the sum of `data.rifts.seen` (QA-forced rifts never count there).
  - Collection %: `floor(caught species / species the Collection Book counts × 10000)`, an integer in basis points, computed with CollectionRules. Pets never count.
  - Two more board screens at the spawn plaza are Studio work (the lead).
- **Shop (Shop Kiosk + HUD shop, ShopController):**
  - The client prompts `PromptGamePassPurchase` / `PromptProductPurchase` itself, and never grants.
  - It shows the live price, "Owned" for passes in `data.passes`, and the odds wherever luck is sold (`showsOdds`: base vs. boosted chance, from the same RiftRules / BoostRules numbers).
  - It hides entries with `onSale = false` or `id = 0`, and hides `random` / `hideWhenRestricted` entries when `PaidRandomRestricted` (one function: `MonetizationRules.visibleFor`).
  - Honest copy: what it does, how long, "this server" for Server Luck. Free path untouched (§11).
- **Never trusted from the client:** a purchase, pass ownership, what a product grants, the coin pack amount, Server Luck, skin ownership, which skins are buyable, code rewards and group membership. Remotes carry only ids, and the server re-checks every one.
- **Gate tests (STAGES Stage 12):**
  - Buy each product, then rejoin: granted once.
  - Simulate a failed save (Studio: make `saveNow` return false once): `NotProcessedYet`, then on the retry `PurchaseGranted` with no second grant.
  - A duplicate receipt (same `PurchaseId` twice): granted once.
  - Leave during ProcessReceipt.
  - Pass bought in game: works at once, and after a rejoin.
  - Ownership API failure on join: no storage shrink, no auto-sell.
  - Restricted account (`PaidRandomRestricted` forced in Studio): no random item and no luck item visible.
  - Free path complete without any purchase.
  - Debug `reset` (`DataService.resetForDebug`) must keep `passes` and the receipt journal, or a retried receipt after a reset grants twice. If it can't, test receipts only before a reset.

## 5. Data schema (v1)
```lua
PlayerData = {
  version = 1,
  coins = 0,
  stats = { totalRuns, totalCatches, bestAltitude, perfectLaunches, playTime },
  rocket = { engine = 1, fuel = 1, heatShield = 0, gravityShield = 0, tech = "Chemical" },
  drone = { battery = 1, speed = 1, beamStrength = 1, beamRange = 1, cargo = 1, scanner = 1, armor = 1 },
  creatures = { [uid] = { id = "CloudPuff", stage = 1, caughtAt = os.time(), modifiers = { "Blazing" }, size = "Normal" } },
  modifierInfuserLevel = 0,
  habitat = { slots = 3, placed = { uid1, uid2 } }, -- start 3 (Config/Boosts) since 2026-12-04
  collection = { [creatureId] = { caught = n, maxStage = s, firstCaughtAt = t } },
  base = { unlockedStations = {...}, expansions = {...} },
  research = { active = { id, endsAt }, done = { ... } },
  tutorial = { step = 0, done = false },
  luck = { reactorLevel = 0 },
  rifts = { seen = { [riftId] = count }, best = riftId },
  purchases = { processedReceiptIds = { [purchaseId] = time } },  -- ProcessReceipt journal, server-only (§4d)
  passes = { [passKey] = time },  -- gamepasses the server confirmed; sticky (§4d)
  retention = { loginStreak, lastLoginDay, missions = {...}, redeemedCodes = {...}, groupRewardClaimed },
  storage = { cap = 50 },
  lab = { evolutions = { { uid, targetStage, endsAt } }, fusions = { { inputs = {uids}, endsAt, resultSeed } } },
  potions = { owned = { [kind] = count }, active = { [kind] = endsAt } },
  achievements = { [trackId] = { progress, claimedTier } },
  quests = { active = { ... }, completedChains = { ... }, lastRefreshDay },
  skins = { owned = { ... }, equipped = { rocket = "Default", drone = "Default" } },
  settings = { musicVol, sfxVol, shake = true },
  lastOnline = os.time(),
}
```
- Load `roblox-dev:roblox-datastores`: session locking, retries with backoff, autosave every 60–120s, `BindToClose`, migration via `version`.
- Offline earnings on join: `min(now - lastOnline, offlineCap) * incomePerSec * offlineRate(0.5 base)`, shown in a "Welcome back" popup.

## 6. Shared utilities to write once
- `Signal`, `Trove` (cleanup of connections/instances — mandatory for every controller to avoid leaks), `Spring` (camera & UI smoothing), `Tween helpers`, `NumberFormat`, `WeightedRandom` (seeded with `Random.new(seed)`), `StateMachine` (used by Mood, Run, Tutorial).

## 7. Performance rules (load `roblox-dev:roblox-performance`)
- Pool creature models and VFX; never create/destroy per frame.
- Single `RenderStepped`/`PreRender` loop per controller; no per-frame table allocations in hot paths.
- Limit active creatures to what's near the camera (spawn ring); despawn far ones to pool.
- Parallax layers: low part counts, use decals/textures/billboards for distant layers.
- Target 60 FPS on mid phones; profile with `rbx-perf-profiling` at polish stages.

## 8. Testing approach
- Pure-logic modules (economy formulas, boost stacking, evolution costs, spawn tables, data migration) get unit tests (`rbx-unit-test` skill).
- Gated **debug commands** (only in Studio / for owner): give coins, set altitude, spawn creature, force mood state, unlock all — for fast QA (load `roblox-dev:roblox-testing`).
- Every stage gate: playtest via `start_stop_play`, `screen_capture` key moments, `get_console_output` must be free of errors/warnings from our code.
- After big systems: run `roblox-dev:roblox-reviewer` agent for security/leak review.
