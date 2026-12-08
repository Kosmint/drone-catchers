# Creatures, built procedurally in Blender (Fable pipeline)

The 18 Chapter 1 and 11 Chapter 2 (#340) creatures as meshes, built headless in Blender 5.3. `DuskManta` was added
last (2026-12-01), replacing the lead's part-built model; it is delivered as its own file.
The two Secret creatures (`HushLantern`, Chapter 1; `RedHollowMoth`, Chapter 2) were added on
2026-12-06; they are delivered as their own files too and are not in `all_creatures.fbx`.
The three Robux special pets (#668, "sky / space cubs": `PetNimbus` a storm-cloud bear cub,
`PetComet` a gold kitten with a comet tail, `PetLuna` a sleepy moon bunny) were added on
2026-12-08. They are delivered as their own files (`out/<Id>.fbx`, `out/<Id>.parts.json`), are
not in `all_creatures.fbx` and have no Stage 2 / Stage 3 extras (pets do not evolve; the empty
`Stage2` / `Stage3` nodes stay in the file). Pets have no rarity in `Config/Creatures`: their
`RARITY = "Legendary"` in the module only picks the triangle budget. Animated parts:
`TailBolt` (Nimbus) and `Tail` (Luna); Comet's comet tail and all ears are static (they carry
a second colour). They are in the build order, so an `--all` run with no Ids would include them
(as it would the Secrets). `make_sheets.py --pets-compare` writes `out/pets_vs_roster.png`, the
pets next to NimbusWink, CometFox and LunarJelly (it needs all six renders).

## Files
- `kit.py`: the shared style module. Body loft, fins, eyes, export, checks, renders. The FBX
  export settings are the `EXPORT` dict at its top and nowhere else; `TO_ROBLOX`,
  `ROBLOX_IMPORT_TURN` and `TO_FILE` next to it are the axis mapping. If a Studio test shows an
  axis, scale or normals problem, fix it there and rebuild.
- `creatures/<Id>.py`: one parameter table + a short `build(c)` per creature.
- `build_creatures.py`: the driver.
- `make_sheets.py`: review sheets (system Python + Pillow).
- `DESIGN.md`: the Breeze Fin design note and its three review rounds.
- `out/`: `<Id>.fbx`, `<Id>.parts.json`, `sheet_<Id>.png`, `batch_N_compare.png`, `render/<Id>/`.

## Run (from the repo root)
```
blender.exe --background --factory-startup --python art/creatures-fable/build_creatures.py -- [Ids...] [--no-render]
blender.exe --background --factory-startup --python art/creatures-fable/build_creatures.py -- [Ids...] --verify
blender.exe --background --factory-startup --python art/creatures-fable/build_creatures.py -- --all
python art/creatures-fable/make_sheets.py [Ids...] [--batch N] [--breeze-compare] [--roster] [--zone-check]
```
`build_creatures.py` with no Ids = every creature (`make_sheets.py` with no Ids makes no sheets).
A flag the script does not know is ignored, so check the spelling: a typo in `--verify` rebuilds
and overwrites the outputs. The preview renders come from `build_creatures.py` (without
`--no-render`); `make_sheets.py` only puts them together. `--batch`, `--breeze-compare` and the
DuskManta fallback read reference shots from the `origin/gate/stage-2-shots` branch. `--verify` re-imports each FBX and compares it, as Studio will show
it, with its part table (ScaleRef 1×1×1, names, folders, positions, triangle counts, no part
mirrored, no bones, no animation).
`--all` writes only `out/all_creatures.fbx` + `out/all.parts.json` (the per-creature files come
from a run without `--all`). `--all` with Ids puts only those creatures in the all-in-one file and
overwrites it, so run it with no Ids.

## What the build checks for every creature
- every part is a closed mesh (manifold edges, positive volume);
- the triangle budget of its rarity (`kit.BUDGETS`);
- animated parts (CreatureIdle prefixes): the hinge `CreatureIdleRunner.hingeOf` would pick is
  computed with the runner's own rule; turned ±20° around it, the root of the part (its 4
  vertices deepest inside the body) must stay inside the body;
- static parts must intersect another static part (nothing detached);
- part names are unique; the role `ModifierFx.classifyPart` gives each part is written to the
  part table (`eye` / `accent` / `body`).

## Axes and scale
- In Roblox, after the import: +X = head, +Y = up, +Z = the creature's right side, where the
  flight camera is (Blender +X, +Z, −Y). Every position and hinge in the part tables is in
  this space, relative to `Root`.
- Studio's 3D Importer turns an FBX half a turn about the up axis: the first import test
  (2026-11-30, Scale Unit Stud, scene position on, pivot to scene origin on) put every part at
  (−x, y, −z), with the right sizes. So the file is written turned half a turn the other way:
  Blender (x, y, z) goes into the file as (−x, z, y) (`kit.TO_FILE`), and comes out of the
  importer as (x, z, −y). It is two rotations, so nothing is mirrored: left/right names and
  face normals are unchanged.
- The FBX is Y-up and every node in it is identity. Opened in Blender, the file therefore looks
  turned half a turn (head toward −X); that is intended.
- 1 file unit = 1 stud. Each file has a 1×1×1 cube `ScaleRef`.
- Size: the creature tables are drawn at about 4.5 studs for a Common; `kit.GLOBAL_SCALE` (1.35)
  scales every model about `Root` when it is assembled. It is the one size knob for the whole
  roster: flight, cards, aquarium and book change together, the relative sizes stay, and the
  part tables (positions, sizes, hinges, grid offsets) are written in the scaled space.
- `Root` is a 0.4 cube at the origin: make it the PrimaryPart (Transparency 1, Anchored) and
  weld every part to it. Stage extras are under the `Stage2` / `Stage3` nodes.
- Colours and materials are in `<Id>.parts.json` (no textures, no vertex colours).

Scale and pivots were confirmed in Studio on 2026-11-30. The half-turn fix is derived from
that test and checked by re-importing into Blender (`--verify` applies the measured rule); it
still needs one look in Studio. After the next import, open BreezeFin and check:
- the nose and the eyes are at +X of `Root`, the tail at −X;
- `EyeWhiteR` is at +Z of `Root` (the camera side), `EyeWhiteL` at −Z;
- `Root` has Orientation (0, 0, 0). If the importer leaves (0, 180, 0) on the parts, reset
  `Root`'s orientation to zero before welding (it is a symmetric cube): the game turns the
  creature through `Root`, so `Root`'s own +X must point at the head.

## The all-in-one file
`out/all_creatures.fbx` holds 17 of the 18 creatures (all but `DuskManta`, the 13th in the build
order), each under a top-level node named by
its Id, on a 6-wide grid 16 studs apart, with one `ScaleRef`. Blender object names must be
unique, so inside this file every object is named `<Id>__<Part>` (`CloudPuff__Body`,
`CloudPuff__Stage2`, `CloudPuff__Root`). `out/all.parts.json` lists, per creature, `fbx_name`
(the name in the file), `name` (the name the part must get: strip the prefix), `fbx_offset`
(where its `Root` sits in the file, Roblox axes), colour, material, folder and role.
The per-creature files `out/<Id>.fbx` have the plain names and no offset.

## Things the lead should know when setting the models up
- Neon parts are light: set `CastShadow` off on them. The PointLight goes in the Stage 3 part
  named `Glow`.
- A moving part cannot carry a second, differently coloured part: `CreatureIdleRunner` hinges
  every animated part on its own bounding box, so the two would drift apart. That is why wing
  eyespots, tail tips on swaying tails and bows on ribbons are either left out or the carrier
  is static.
- Parts that would hinge far from their root are static on purpose and are named without an
  idle prefix: curled or raised tails (`CurlTail`, `WhipTail`, `BalanceTail`), antennae that arc
  over the body (`FeelerR/L`), fins far behind `Root` (`RearFin`, `KeelFin`).
- `RedHollowMoth`'s wings are hollow: each `Wing*` / `Hindwing*` part is one Neon frame loop with
  its veins (`kit.band_bmesh`), so the sky shows through. The hindwings are static on purpose
  (with the swallowtail that far behind `Root` the runner would hinge them in the air).
- `HushLantern`'s lower half (`Belly`) is Neon: the lantern is lit from inside.
- `NimbusWink` has one shut eye (`EyeWinkR`) and one open eye on purpose.
- `PebbleSurfer` and `FrostDrifter` have `Root` above the lowest part (the pebble, the
  tentacles); the part table positions are relative to `Root` as always.
- Body colours are the config colours or one step deeper (noted per creature in its module).
- `DuskManta` is not in the committed all-in-one file: the other 17 were already imported from
  it, so the manta ships alone as `out/DuskManta.fbx` + `out/DuskManta.parts.json`. It is in
  the build order (13th), so the next `--all` run includes it and moves PebbleSurfer…Skyhorn one
  grid slot on: their `fbx_offset` values then differ from the models already in Studio.

## Design rules learned from the Studio test (2026-11-30)
- Never two symmetric upright parts side by side under the body: they read as legs. Hanging
  extras go toward the tail, slanted, staggered and in different sizes (Cloud Puff's rain
  trail), or there is only one (Nimbus Wink's bolt).
- Check each creature against its own zone sky, not only the neutral blue of the sheets:
  Sunset Heights is a mid magenta-violet, Edge of Space a deep navy. `make_sheets.py --zone-check` writes `out/zone_check.png` (not committed), which shows
  the weakest three (Dusk Moth, Ember Ray, Star Krill) on those colours.
- A ring round a body has to be wider than the body by a clear margin, or it lies on it.
