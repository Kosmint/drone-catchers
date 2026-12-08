# Trade dupe QA: manual two-client script (#669, part of #232)

Trading stays unpublished until `stress "trade"` passes twice in a row **and** this script passes
once on a fresh run. Studio: Test → Clients and Servers, 2 players (call them **A** and **B**).
Use `coins`, `dump` and the trade UI. Never use real player data.

## Coverage (#232 bullet -> spec or manual step)
| #232 bullet | Spec (lune, `scripts/tests/`) | Manual |
|---|---|---|
| Leave during the countdown | `TradeCommitRun` (a refusal such as `left` keeps its reason, `committing` is always cleared, finish still runs) | M9 (the leave event itself needs real clients) |
| Leave during the commit | `TradeDupe` 11 (journal committed/prepared, either side recovers once), `TradeCommitRun` (commit error = failed, closed) | M10 |
| Server shutdown during the commit (BindToClose + journal recovery) | `TradeDupe` 9 and 11 (replay applies once, prepared entry is cancelled, half-applied entry finishes once), `TradeJournal` (recovery, claim, cancel, markSide) | M12 (BindToClose itself) |
| Two trades at once with the same item | `TradeDupe` 1 (second trade refused, uid collision, same uid twice in one offer, offered uid locked) | M1 |
| Gift during a trade / sale / aquarium placement | `TradeDupe` 2 + 3 (companion, evolving, habitat = aquarium, cargo locked at offer and at commit), 10 (sold or gifted away after the offer, offered uid refused for a gift, habitat + offered) | M1, M2, M3 (the `in_trade` refusal in sell / aquarium / gift services, `TradeLocks`, needs a running server) |
| Rejoin on another server right after a trade | `TradeDupe` 9 and 11 (replay and late recovery apply nothing twice, `appliedTrades` guard, one trade record per side) | M11 (cross-server timing) |

## What the automated parts cover (no clicking)
- `lune run scripts/tests/TradeDupe.spec.luau` (rules): same uid in two trades, locked creatures
  (evolving / companion / habitat / cargo), full receiver incl. kept expansion storage, stage-3
  creature unchanged, Robux pet refused, journal entry replayed.
- `stress "trade"` (Studio, store `PlayerData_stress_studio`): journal commit, crash and replay paths,
  plus the "dupe" cases at the end.

These need real clients, so they are manual (steps below): the remote handler (`TradeSetOffer` /
`TradeConfirm` rate limit, `in_trade` on gift / sale / aquarium, Robux pet through the remote),
potions during a trade, leaving mid-trade, BindToClose.

## Setup
1. A and B each own 3+ creatures. Give A one **stage-3 creature with modifiers** (note its uid via `dump`)
   and one **Robux pet** (`origin = "robux"`, if you have one; else skip M7).
2. Note each side's creature count with `dump`.

## Steps (each: do → must be true)
**M1 Offer the same creature twice.** A opens a trade with B, offers creature X. A tries to gift X to B
in the gift UI. → Gift refused (`in_trade` / offered); X is in the trade only.

**M2 Sell / aquarium during a trade.** With X offered, A tries to sell X, place it in the aquarium,
equip it as companion, start its evolution. → Each refused or, if the action goes through first, the
confirmations reset, X leaves the offer, and the commit does not move X.

**M3 Other-tab change.** A and B both confirm, then before the countdown ends A equips X as companion
(or the change happens during the countdown). → Countdown cancels or the commit refuses; X stays with A; B
gets nothing. Count creatures on both: total unchanged.

**M4 Potions.** A drinks a Coin potion, B a Research potion, then trade 1 for 1. → Trade completes; both
potions keep their remaining time; coins unchanged except normal earning.

**M5 Full receiver.** Fill B to exactly the storage cap (with Sky Garden kept storage if B has it). A gifts
one creature. → Refused with the storage reason; both counts unchanged. Then trade 1 for 1: → works.

**M6 Stage-3 with modifiers.** Trade the stage-3 creature to B. → On B: same stage, size and modifiers
(`dump`); A no longer has it. Total across A + B unchanged.

**M7 Robux pet.** A tries to offer the Robux pet. → Refused (`robux`). Try again after a refusal: still refused.

**M8 Spam.** A clicks Confirm / changes the offer very fast (autoclicker or 30+ clicks in a second).
→ No error spam in the output beyond rate-limit drops; the final state is consistent (one offer, one
confirmation state, no duplicate trade).

**M9 Leave during the countdown.** Both confirm; A leaves (Stop the A client) during the countdown. →
Trade cancelled; B keeps their creature and sees a cancelled notice; A rejoins and has everything.

**M10 Leave during the commit.** Both confirm; A leaves the instant the countdown reaches 0 (repeat 5+
times, the window is short). → Afterwards, A + B hold each creature **exactly once** between them
(`dump` on both after A rejoins; recovery runs at A's join). Either the trade happened for both or for
nobody.

**M11 Rejoin right after a trade.** Complete a trade, then A leaves and rejoins at once (and B too, in a
second run). → B sees the creature A gave; A does not still have it. No creature appears twice.

**M12 Shutdown during the commit.** Both confirm; stop the whole test (Stop button) as the countdown ends,
start it again with the same stress/test profiles. → Same check as M10.

## Report
Paste PASS / FAIL per step into the PR or the gate Issue. Any FAIL where a creature exists twice or
disappears is a release blocker: keep trading unpublished and file an Issue with the exact click order.
