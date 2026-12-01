# Breeze Fin: design note (Fable run)

Independent design for the model comparison. Nothing here is merged or imported into Studio.

How to build and where the shared settings are: see `README.md`. The parameter table is
`creatures/BreezeFin.py`.

## Silhouette idea
A flying fish read by three zones that do not overlap on screen:
- **top:** one big sail (dorsal fin), swept back, with pointed rays and concave webbing;
- **bottom / rear:** the pectoral "wings": rooted at the shoulder (mid flank), long, swept back
  to the tail base and angled 28° down;
- **rear:** a forked tail whose lower lobe is longer (the real flying-fish signature).

Why the wings are angled down: the flight camera sits on the creature's right side and looks
slightly from above (model pitch 10° + camera rise 3.4°). A wing that is level or raised projects
onto the body and reads as a dark stripe. Angled down, the camera-side wing shows its lit upper
face and crosses below the belly line, so it is part of the black silhouette. On screen it runs
about 30° below the body axis, from the shoulder to the tail base: a glider wing, not a belly
fin. At the top of a flap (16° up) it still shows 40 % of its span as a lit blade.

## Proportions (1 stud = 1 Blender unit)
- Stage 1 bounding box: 4.5 long, 2.9 tall, 4.4 wide (wing tip to wing tip).
- Body 3.8 long, 1.29 tall, 1.12 wide: a slim torpedo with a tapered snout and real thickness
  toward the camera.
- Sail 1.0 above the back. Wings 1.8 span each, tip 2 studs behind the shoulder. Tail fork 2.2 tall.
- Eye white 0.40 tall (about 30 % of the head height), centre 0.8 stud behind the nose tip;
  pupil pushed forward and up; Neon shine; peach cheek behind and below it; a short smile line.
- The belly colour is a cream throat under the head (the face stays teal), then rises to the
  middle of the flank. The camera-side wing covers part of it; the throat and the rear flank show.

## Colours (3 blocks, separated in greyscale)
| block | Color3 | note |
|---|---|---|
| Body | 140,220,216 | the config teal (159,227,224), same hue, one step deeper; see below |
| Belly | 243,240,216 | warm cream, clearly off-white |
| Fins (sail, wings, tail, rear sail, keel) | 70,162,178 | darker teal |
| Eye white / pupil / shine | 246,248,250 / 26,32,46 / Neon 255,255,255 | never recoloured |
| Cheek / mouth | 255,176,158 / 40,112,132 | |
| Stage 3 streamers / Glow | Neon 104,238,206 / Neon 150,250,226 | saturated mint, shows on sky and on cloud |

Body colour: `out/body_color_ab.jpg` (rendered on the first-round shape) shows both values, left
140,220,216 and right the exact config value. Both read as teal and both separate from the belly
in greyscale; the deeper one pops more against the sky. To use the exact config value, change
`COLORS["body"]` in `creatures/BreezeFin.py` or just set `Body.Color` in Studio.

## Stages (code scales 1 / 1.15 / 1.3; nothing is scaled in Blender)
1. **Stage 1:** body, belly, sail, two wings, forked tail, eyes, cheeks, mouth.
2. **Stage 2 extras:** `RearFin`, a second sail over the tail stalk (1.1 tall), and `KeelFin`
   under it. One sail becomes two and the thin tail stalk becomes a cross: the outline changes
   at the top and at the bottom.
3. **Stage 3 extras:** two long Neon tail streamers that start inside the tail stalk, run level
   through the notch of the tail fork and spread behind it (signature), and `Glow`, a Neon band
   around the tail stalk where the streamers leave the body (the lead puts the PointLight in it).

## Rounds
- **Round 1** (wings angled 32° down, short deep body, a second wing pair and a head crest for
  Stage 2, a flank stripe as Glow) was reviewed by an independent sub-agent: clearly better than
  the old model and Opus round 1, but "tropical fish, not flying fish", fins too dark and heavy,
  Stage 2 not readable, streamers like noodles. Not approved.
- **Round 2**: slimmer body, swept wings, lower sail, lighter fins, cream belly, a mouth, a
  two-sail Stage 2, Neon streamers from the tail base with a glow band. Second independent
  review: again clearly better than old and Opus round 1, but the wing still rooted at the belly
  line ("belly fin") and collapsed to a stripe at the top of the flap, Stage 1 and 2 too alike
  at game size, streamers too pale. Not approved.
- **Round 3** (this state): wings rooted at the shoulder with 28° anhedral, tapered snout,
  bigger rear sail plus a keel fin for Stage 2, saturated streamers routed through the tail
  notch. Third independent review: clearly better than old and Opus round 1, original, colour
  blocks separate, nothing detaches at ±20°; still not approved. Open points: the silhouette
  says "fish with a big fin" more than "flying fish" (only one wing shows from the game angle),
  the wing lies along the belly at the top of the flap, Stage 1 → 2 is subtle at phone size,
  the body could be slimmer still, fins are one flat colour. Iteration stopped here on purpose
  (three rounds); the wing question is a limit of a symmetric model seen from one side and
  slightly above, and is better judged in Studio with the real idle animation and outline.

## How it is built
- **Body + Belly:** one lofted torpedo (superellipse sections, boxier lower half) split along
  the colour edge into two closed meshes. No overlap, so no z-fighting and no wasted triangles.
- **Fins:** a 2D outline (rounded leading edge, pointed rays with concave webbing) triangulated
  with a constrained Delaunay around a "spine". The fin is thickest on the spine (0.18–0.22)
  and 0.085 at the rim; shaded fully smooth it reads as a soft blade, not a cardboard slab.
- **Eyes, cheeks:** low-poly lenses seated on the flank; the pupil sits on the white as a button.
- No textures, no vertex colours: every colour region is its own object.

## Code contract checks (printed by the build, stored in `out/BreezeFin.parts.json`)
- Every mesh watertight (manifold edges, positive volume); triangle budget enforced.
- Names: `DorsalFin` (Dorsal → Flap about Z), `Tail` (Sway), `WingR/L` (Flap about X, mirrored),
  `RibbonTailL/R` (Wave). `RearFin`, `KeelFin`, `Glow`, eyes, cheeks and mouth do not move.
- `ModifierFx.classifyPart`: EyeWhite*/Pupil*/EyeShine* = eye (never recoloured); fins, tail, wings,
  streamers, Glow = accent; Body, Belly, Cheek*, Mouth* = body.
- Hinges: the build repeats `CreatureIdleRunner.hingeOf` (bounding-box face nearest Root) for
  every animated part, turns the part ±20° around that hinge and requires the root of the fin
  (its 4 vertices deepest inside the body) to stay inside the body. The bottom row of
  `out/sheet_BreezeFin.png` shows both limits.
- `Root` is at mid length of the creature (nose 2.25 studs ahead, tail tips 2.25 behind). That keeps
  each wing "sideways" of Root, so the runner hinges it at the body, not at its front edge.
- `RearFin` and `KeelFin` are static on purpose: that far behind Root the runner would hinge
  them at their front face, in the air.
- No moving part is attached to another moving part.

## Blender → Roblox axes
- Blender +X = Roblox +X (head);
- Blender +Z = Roblox +Y (up);
- Blender −Y = Roblox +Z (the creature's right side, where the flight camera is).

The FBX is Y-up and the exporter adds no transform, so every node is identity at any depth
(Blender's "bake space transform" rotated the parts under `Stage2`/`Stage3` a second time; the
re-import check caught it). Studio's importer turns the file half a turn about the up axis
(found in the first import test), so the meshes are written turned the other way; see
`README.md`, "Axes and scale". `ScaleRef` (1×1×1) is there to check the scale after import.
