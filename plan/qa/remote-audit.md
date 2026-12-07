# Remote audit (Stage 14, Issue #687)

Scope: every **client→server** remote in `Shared/Net.luau` (an entry with `rate`): **49**. The other
12 entries are server→client events (no `rate`); `Net.init` connects an empty `OnServerEvent` to them,
so a client firing them does nothing. `scripts/tests/RemoteAudit.spec.luau` checks that this table
and `Net.luau` list the same remotes.

Common to all 49 (enforced in `Net.on`): per-player token bucket (`rate`/`burst`, over-limit calls are
dropped), handler wrapped in `pcall` (an error is logged and the client gets `nil`, no thread hangs),
`InvokeClient` is never used (`Net.invoke` asserts client-only). "Before profile" = what the handler
does while `DataService.get(player)` is nil: every handler below returns `no_data`/`loading`/`not_loaded`
(or does nothing) unless noted.

Columns: **Args** = type/range checks; **Own** = ownership / lock checks; **State** = at-home / in-flight / run id.

| # | Remote | Handler | Args | Own | State | Verdict |
|---|--------|---------|------|-----|-------|---------|
| 1 | RequestSnapshot | DataService.init | none | own profile | no profile → nothing | OK |
| 2 | DebugCommand | DebugService.init | `Guard.string(name,32)`, per-command arg checks | `isAllowed` | see "Debug path" | OK |
| 3 | RequestLaunch | ExpeditionService:onRequestLaunch | `Guard.int(chapter,1,#Chapters)` | chapter ≤ `Stats.maxChapter`; trade commit refused | one run per player, stale run finalized | OK |
| 4 | ReportCatch | ExpeditionService:onReportCatch | runId match, `Guard.int(spawnId,1,MAX_ID)` | spawn must be in the server's own plan | not launching / hull>0 / window checks / once per spawn | OK |
| 5 | EndRun | ExpeditionService:onEndRun | runId match, `reason` enum-folded, `Guard.number(peak,0,1e6)` | own run | peak clamped by `RunBounds.clampPeak` + evidence | OK |
| 6 | HazardHit | ExpeditionService:onHazardHit | runId, `Guard.int(hazardId, range)` | own run | not launching/destroyed/returning, rift only when open | OK |
| 7 | PredatorHit | ExpeditionService:onPredatorHit | runId, `Guard.int(spawnId,1,1e5)` | spawn from server plan, Aggressive only | spawn window + per-spawn cooldown | OK |
| 8 | StartReturn | ExpeditionService:onStartReturn | runId match (no other arg) | own run | server clock, set once | OK (note 1) |
| 9 | AscentDebrisHit | AscentService:onHit | runId, `Guard.int(index,1,count)` | own run, graded | time window, one hit per index, `maxHits` cap | OK |
| 10 | ReportLaunchTiming | ExpeditionService:onReportLaunchTiming | runId, `Guard.number(pressAt,0,60)` (else treated as no press) | own run | server grades with its own clock, one reply stored | OK |
| 11 | UpdateSetting | SettingsService:handleUpdateSetting | key whitelist, `Guard.boolean` / `Guard.number(0,1)` + rounding | own settings | – | OK |
| 12 | SellCreatures | EconomyService:onSellCreatures | array shape (no holes/extra keys), ≤ `maxPerSale`, strings ≤ 64, unique | owned, not equipped/habitat/evolving/robux/trade-locked | not in run, on own plot | OK |
| 13 | BuyUpgrade | UpgradeService:onBuyUpgrade | `Guard.oneOf(category)`, `Guard.string(id,32)`, amount ∈ {nil,1,10,"max"} | for-sale table + station unlock | not in run, on own plot, bounded loop | OK |
| 14 | BuyTech | TechService:onBuyTech | `Guard.string(id,32)` | `TechRules.quote` | not in run, on own plot, per-player in-flight lock | OK |
| 15 | BuyExpansion | ExpansionService:onBuy | `Guard.string(id,32)` + `Expansions.byId` | `ExpansionRules.validateBuy` | not in run, on own plot | OK |
| 16 | PlaceInHabitat | CreatureService:onPlace | `Guard.string(uid,64)` | owned, trade lock, slot limit, not already placed | – (free action, no coins) | OK |
| 17 | RemoveFromHabitat | CreatureService:onRemove | `Guard.string(uid,64)` | must be in own placed list | – | OK |
| 18 | EquipCompanion | CreatureService:onEquip | `Guard.string(uid,64)` | owned, trade lock, slot limit | – | OK |
| 19 | UnequipCompanion | CreatureService:onUnequip | `Guard.string(uid,64)` | must be in own equipped list | – | OK |
| 20 | UsePotion | PotionService:onUse | `Guard.string(id,32)` | `PotionRules.use` (owned count) | – | OK |
| 21 | StartResearch | ResearchService:onStart | `Guard.string(id,32)` | `ResearchRules.canStart`, station unlock | not in run, on own plot | OK |
| 22 | ClaimResearch | ResearchService:onClaim | `Guard.string(id,32)` | job must exist and be finished | – (collects own finished job) | OK |
| 23 | StartBrew | BreweryService:onStart | `Guard.string(id,32)` | `BreweryRules.validateStart` (recipe, coins, essence) | not in run; **on own plot added (#687)** | **gap → fixed** |
| 24 | ClaimBrew | BreweryService:onClaim | none | own finished job | – | OK |
| 25 | VisitPlot | SocialService:onVisitPlot | `Guard.int(userId,1,MAX)` | target must be a loaded player with a plot | not in run, move cooldown | OK |
| 26 | ReturnHome | SocialService:onReturnHome | none | own plot | not in run, move cooldown | OK |
| 27 | SendReaction | SocialService:onSendReaction | `Guard.oneOf(reactionId, preset ids)`, `Guard.int(userId)` | not self, both profiles loaded | per-pair limiter | OK |
| 28 | StartEvolution | EvolutionService:onStartEvolution | `Guard.string(uid,64)`, strict array (≤ `maxDuplicatesPerRequest`, strings ≤ 64) | `validateStart` (owned, count, distinct), trade locks | in-run check in rules, on own plot | OK |
| 29 | ClaimEvolution | EvolutionService:onClaimEvolution | none | own finished job | in-run check in rules | OK |
| 30 | StartFusion | FusionService:onStartFusion | strict array (1..`maxInputsPerRequest`, strings ≤ 64) | `validateStart` (owned, `duplicate_uid`), trade locks | in-run check in rules; **on own plot added (#687)** | **gap → fixed** |
| 31 | ClaimFusion | FusionService:onClaimFusion | none | own finished job | not in run | OK |
| 32 | TradeRequest | TradeService:onTradeRequest | `playerFrom` (`Guard.int`) | `pairCheck` (consent, cooldown, busy) | `readyReason` | OK |
| 33 | TradeRespond | TradeService:onTradeRespond | `Guard.string(id)`, `Guard.boolean` | must be the request's target | `readyReason` | OK |
| 34 | TradeSetOffer | TradeService:onTradeSetOffer | `uidList` (≤ `maxOfferItems`, no holes, strings) | `TradeRules.canOffer` (owned, distinct, locks) | not in run, not committing | OK |
| 35 | TradeConfirm | TradeService:onTradeConfirm | `Guard.string(id)` | session member | both sides non-empty | OK |
| 36 | TradeCancel | TradeService:onTradeCancel | `Guard.string(id)` | own activity | refused while committing | OK |
| 37 | GiftOffer | TradeService:onGiftOffer | `validUid`, `playerFrom` | `canOffer`, daily gift limit, receiver room | `pairCheck` | OK |
| 38 | GiftRespond | TradeService:onGiftRespond | `Guard.string(id)`, `Guard.boolean` | must be the gift's target | `committing` flag set before the yield | OK |
| 39 | ClaimAchievement | AchievementService:claim | `Guard.string(id,40)` + `Achievements.byId` | server-counted progress only | claimed marker set before grant | OK |
| 40 | EquipTitle | AchievementService:equipTitle | `Guard.string(id,40)` | must be owned ("" unequips) | – | OK |
| 41 | ClaimQuest | QuestService:claim | `Guard.string(id,32)` | server-counted progress | not in run, near own NPC | OK |
| 42 | ClaimMission | RetentionService:claimMission | kind whitelist, `Guard.int(index,1,3)` | server-counted progress | claimed marker set before grant | OK |
| 43 | ClaimDailyReward | RetentionService:claimDaily | none | UTC-day gate (`StreakRules.canClaim`) | day set before grant | OK |
| 44 | TutorialReport | TutorialService:report | `Guard.string(id,32)` | must equal the current step and be a client step | – | OK |
| 45 | SkipTutorial | TutorialService:skip | none | own tutorial | only while running | OK |
| 46 | EquipSkin | SkinService:onEquip | `Guard.oneOf(kind)`, `Guard.string(id,maxIdLength)` | `SkinRules.equip` (owned) | – | OK |
| 47 | BuySkin | SkinService:onBuy | `Guard.string(id,maxIdLength)` | `SkinRules.canBuy` (coin skins only) | no yield between check and grant | OK |
| 48 | RedeemCode | RetentionService:redeemCode | `CodeRules.normalize` (string ≤ MAX_LEN, A-Z0-9) | once per code per profile | fail tracker ("slow_down") | OK |
| 49 | CheckGroupReward | RetentionService:checkGroupReward | none | one-time gift flag, `groupBusy` guard | – | OK |

## Fixes in this PR
- **StartFusion** and **StartBrew** now require `BaseService.onOwnPlot` (reply `not_on_plot`), like
  Research / Evolution / Upgrade / Tech / Expansion / Market. Before, these two spent coins and
  creatures/essence from anywhere (e.g. while visiting another plot).

## Notes (no change needed / deferred)
1. **StartReturn** has no `launching()` check: a client can set `recallAt` during the ascent. The only effect is on
   the caller's own run (the launch mini-game report falls to its "Good" path). No gain, deferred.
2. Claim remotes (ClaimResearch, ClaimEvolution, ClaimBrew, ClaimFusion) are not tied to the plot: they only
   collect the caller's own finished job. Left as is on purpose.
3. **PlaceInHabitat / EquipCompanion** do not check "in run" or plot: free, reversible, no coins.
4. The client shows a generic message for the new `not_on_plot` reply on Fusion/Brewery (those controllers
   don't special-case it yet); a client text can follow as a small UI Issue.

## Debug path
`DebugCommand` is handled in `DebugService.init` (`Net.on("DebugCommand", ...)`):
- `DebugService.luau` `isAllowed(player)`: `true` in Studio; in a live server only
  `player.UserId == game.CreatorId` when the game is user-owned; **group-owned → `false`** for everyone.
- The handler returns `"not allowed"` before any command lookup when `isAllowed` is false.
- `name` is checked with `Guard.string(name, 32)` and looked up in the `commands` table (no dynamic code).
- In a live server any non-read-only command sets `stats.debugUsed`, which zeroes the player's
  leaderboard score (`LeaderboardRules.score`).
- Other services register commands by writing into `DebugService.commands`; they are only reachable
  through this single gated remote.
