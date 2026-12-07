# Balance simulation (#468)

```
lune run scripts/sim/balance.luau [-- --seeds N --hours H --skill weak|average|good --events off|on|both
                                     --slots N --evolve off --set name=value]
```

Default: 2 seeds, 12 h cap, 3 skill levels, start slots 2 and 3, events off and on, evolution on
(about 20 s). `--slots 3` runs one start-slot count only. Prints markdown tables: chapter lengths
(Ch1 = start -> Orbital Booster, Ch2 = Booster -> Ch2 Engine Lv 30), milestone minutes, 2 vs 3 start slots, grind walls (longest waits between
purchases) and coins per minute over time. Milestones are medians over the seeds.

`--set` changes the loaded Config **in memory** to test a what-if (never writes files):
`engineGrowth`, `droneGrowth` (cost growth of the engine / the 7 drone stats), `techCost`,
`techEngineMult` (Engine price multiplier in Chapter 2), `incomeDivisor`, `collectionPct`.

## What is real, what is modelled
Real (the shared modules, not copies): `EconomyRules` (quotes, sell price, income, storage, High
Demand board), `Stats`, `BoostRules` (aquarium totals, luck, modifier chance), `EvolutionRules` (evolution quotes), `SpawnGen` (the same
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
- Chapter 2 is flown as soon as the booster is bought;
- evolution, one lab slot: when the lab is free it evolves the creature that adds the most income
  (Stage 2 x2.5 / Stage 3 x6 value, aquarium x2) if it has the stage-1 duplicates (not from the
  aquarium) and the coins, and the coins pay back within 30 min of the extra income; the creature
  in the lab is never sold. Evolutions count as purchases in the grind-wall table.

## Not modelled (the sim is a bit slow / pessimistic because of this)
Fusion, Research, potions, trade, Scanner / Hull / Fuel / Heat Shield,
hazards (meteors, tow fee), Skittish / Hidden behaviour, offline income, companions, Robux items.

## Last run (balance decision 2026-12-04)
`--slots 3 --seeds 8`, Config as merged (growth 1.2, Booster 250k, Ch2 Engine x350), medians:

| skill | Ch1 events off | Ch1 events on | Ch2 events off | Ch2 events on |
|---|---:|---:|---:|---:|
| weak | 107 min | 75 min | 3h10 | 3h04 |
| average | 76 min | 54 min | 2h47 | 2h30 |
| good | 64 min | 40 min | 2h08 | 2h18 |
