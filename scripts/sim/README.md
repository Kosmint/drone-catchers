# Balance simulation (#468)

```
lune run scripts/sim/balance.luau [-- --seeds N --hours H --skill weak|average|good --events off|on|both --set name=value]
```

Default: 2 seeds, 12 h cap, 3 skill levels, start slots 2 and 3, events off and on (about 17 s).
Prints markdown tables: milestone minutes, 2 vs 3 start slots, grind walls (longest waits between
purchases) and coins per minute over time. Milestones are medians over the seeds.

`--set` changes the loaded Config **in memory** to test a what-if (never writes files):
`engineGrowth`, `droneGrowth` (cost growth of the engine / the 7 drone stats), `techCost`,
`techEngineMult` (Engine price multiplier in Chapter 2), `incomeDivisor`, `collectionPct`.

## What is real, what is modelled
Real (the shared modules, not copies): `EconomyRules` (quotes, sell price, income, storage, High
Demand board), `Stats`, `BoostRules` (aquarium totals, luck, modifier chance), `SpawnGen` (the same
spawn plan the server builds, with luck), `CatchRules` + `EpicBlink` (pull time), `TechRules`,
`ExpansionRules`, `SkyEventRules` (events on), and the Config tables.

Modelled (a greedy player, see `SKILLS` at the top of the script):
- a run = ascent + flight + re-entry + time on the base; flight picks the best value per second
  target, flies to it at `maxSpeed x speed x efficiency`, pulls for `resist / beamStrength x factor`;
  swarm and pack members of the last catch are pulled for 40 % of the time; it ends at full cargo
  or when no target fits the battery;
- the launch grade (Perfect +10 % altitude / +5 % battery, Bad -10 % altitude) by skill;
- keeps creatures (they earn `value / incomeDivisor` per second, aquarium x2) and sells the cheapest
  only to afford the next purchase or when storage is full; the best creatures go in the aquarium;
- buys the cheapest useful item: Battery, Speed, Beam Strength, Beam Range, Cargo, Engine, Luck
  Reactor, Modifier Infuser, Storage (when 80 % full), the next land deed, then the Orbital Booster
  (once the engine is maxed it saves for the booster and skips items above 10 % of its price);
- Chapter 2 is flown as soon as the booster is bought.

## Not modelled (the sim is a bit slow / pessimistic because of this)
Evolution (x2.5 / x6 income), Research, potions, trade, Scanner / Hull / Fuel / Heat Shield,
hazards (meteors, tow fee), Skittish / Hidden behaviour, offline income, companions, Robux items.
