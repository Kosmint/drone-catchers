# 03 — Art, VFX, UI & Audio Direction

## 1. Overall visual style
- **Stylized low-poly, smooth and appealing** — *inspired by* the look of Astroneer (user's reference screenshot, 2026-11-24): faceted low-poly shapes with soft flat shading, **warm pastel gradient skies** (peach, coral, lavender, mint, teal), painterly layered clouds, chunky rounded tech, small cheerful details, strong silhouettes, high color harmony. **Style inspiration only — no copied assets, characters or logos.**
- Not cute-baby, not eerie: friendly, wondrous, clean. Natural sky progression (blue day sky → sunset-pastel high sky → deep violet/teal space) rendered in that stylized palette.
- Implementation in Roblox: low-poly MeshParts/Parts with `SmoothPlastic`/flat materials (avoid noisy realistic textures), color gradients via vertex-colored meshes / `SurfaceAppearance` color maps / layered transparent parts, `Atmosphere` for haze, Neon only for energy accents. Generated meshes (`generate_mesh`, `generate_procedural_model`, `generate_texture`) must be prompted for "stylized low-poly, soft flat shading, pastel" and refined to match.
- Creatures: rounded, faceted, readable silhouettes, glowing accents in rarity colors, gentle idle motion. Planets: big faceted spheres with banded pastel colors, low-poly craters/rings.
- Lighting: `Future` technology, `Atmosphere` heavily used, `Bloom` subtle, `SunRays` in Earth zones, `ColorCorrection` per zone, `DepthOfField` on base camera.
- One consistent material language: smooth surfaces, metal + glass for tech, Neon for energy (beam, engines, creature accents), never random colors.
- **Quality bar check (every visual gate):** take `screen_capture` of the scene, honestly judge: Would this look good as a Roblox game thumbnail? If not → iterate before showing the user.

## 1a. STYLE GUIDE — the recipe from the Style Test (Stage 0.5)
Reference scene: `Workspace.StyleTest` (camera at side, FOV 35, ~60 studs from the flight plane).

**Lighting baseline (Low Sky):** ClockTime 15.2, Brightness 2.6, Ambient (120,110,140), OutdoorAmbient (175,160,190), EnvironmentDiffuse 1, EnvironmentSpecular 0.4, ShadowSoftness 0.5, Exposure +0.1. Atmosphere: Density 0.24, Offset 0.15, Color (255,220,205) peach, Decay (170,160,220) lavender, Glare 0.35, Haze 1.0. ColorCorrection: Sat +0.12, Contrast +0.06, Bright +0.02, Tint (255,250,245). Bloom: Intensity 0.4, Size 24, Threshold 1.35. SunRays 0.06. DepthOfField off in flight.

**Models — who makes what:**
- **Hand-built from parts** (ellipsoids via SpecialMesh Sphere, balls, cylinders, SmoothPlastic + Neon accents + Glass visors) for **creatures, drone, rocket, stations**: full control, consistent style, easy recolor for modifiers/rarity, animation-friendly, ~20–35 parts each.
- **AI-generated meshes** (`generate_mesh`) for **organic environment pieces**: clouds (template `ReplicatedStorage.Assets.Sky.CloudMesh`, peach→lavender underside), later rocks, asteroids, planet bases. Always judged in-scene; reject anything that reads "plushie" or generic.
- The AI creature/drone tests were rejected: AI creature too plushie-cute with legs, AI drone too thin/generic.

**Readability rules (2.5D side view):**
1. Models are posed **tilted toward the camera** (~10–18° pitch, ~12–22° yaw) so tops/faces are visible, never a flat profile.
2. **Creatures get a soft outline** (Highlight, FillTransparency 1, OutlineTransparency ~0.45, outline tinted darker version of body color, DepthMode Occluded) + a tinted body (never pure white) so they pop on white clouds. Use Highlights only on nearby creatures (Roblox limit ~31 active).
3. Creature size ≈ drone size (Cloud Puff ~5×4 studs at scale 1.3); rarer = slightly bigger + glow.
4. Faces: modest natural eyes (white ellipse + dark pupil + tiny Neon shine), small peach cheek. Not giant kawaii eyes, no legs on flyers.
5. Drone: white hull, peach accents, dark glass visor with cyan Neon "eye", ducted fans with visible blades, cyan beam nozzle with PointLight.

**Composition rules (flight scene):**
1. Keep the **flight band clear**: no clouds directly behind the action line; clouds above (high, scattered, stretched 1.2–1.8× wide) and below.
2. Depth layers: framing cloud near one edge → low clouds rising from the sea → **dense continuous cloud sea** (flattened 0.45–0.6, overlapping, rows receding) → **hazy horizon bank** (huge, Transparency ~0.35) just below the action line to hide the horizon seam.
3. Cloud yaw near 0°/180° (wide side to camera) ± 20°, random stretch for variety.

## 1b. Lessons from the browser demo (user feedback 2026-11-24)
The 2D demo (https://claude.ai/artifact/L686j8cTiyJqbvFYGpZy5U) **movement and gameplay are approved**. Its visuals are explicitly NOT the target:
- **Planets** (the ringed planet) looked "AI-ish" → in Roblox: real 3D low-poly planet models with hand-tuned facet colors, soft atmosphere rim glow (Highlight/transparent shell), proper ring with shadow and particles, slow rotation.
- **Earth at Edge of Space** was flat color stripes → in Roblox: a large 3D low-poly Earth with continents, oceans, cloud layer (separate slightly larger rotating mesh), atmospheric glow shell, city lights on the night side; seen at a curve below the drone.
- **Clouds, creatures, drone** looked blocky/flat → smooth faceted 3D models with soft lighting, not 2D polygons.
- **Rocket launch** liked → must be 3D rocket filmed from the side (3D in a 2D perspective), with real smoke volumes, light from the flame, pad shaking.
- **Base** looked bad → fully modeled 3D base (Stage 5 quality bar is high).
- **Catch** felt like a "slide into inventory" → replaced by spiral pull + intake + rarity celebration tiers (`02_CONTENT.md` §1b) + Catch Card UI.
- Kept from the demo: drone weight/drift/tilt, camera lead, parallax depth layers, telegraphed meteor lines, red/amber mood vignette, zone "ENTERING" banner, altimeter with zone bands and engine-limit line.

## 2. Zone visual presets (lerped in flight)
| Zone | Sky / Atmosphere | ColorCorrection | Parallax layers | Particles |
|---|---|---|---|---|
| 1.1 Low Sky | soft pastel blue → peach near horizon, sun high, haze low | warm, sat +0.1 | distant mountains/horizon, big cumulus, mid clouds | soft cloud wisps, occasional birds far |
| 1.2 Storm | dark slate, dense haze | cool, contrast +0.15, sat −0.2 | dark anvil clouds, rain curtains | rain streaks, lightning flash lights |
| 1.3 Edge | deep blue→black gradient, thin blue horizon band | cool, slight purple | Earth curve, aurora ribbons, stars | cold sparkles |
| 2.1 Orbit | black, starfield | neutral, contrast up | big Earth, satellites, station | small debris specks |
| 2.2 Moon | black | slightly desaturated | big Moon, crater detail | dust |
| 2.3 Belt | black w/ dust glow | warm dust tint | layered asteroids | rock dust, tiny pebbles |
(Ch3–6 presets defined when built.)

## 3. Key VFX list
- Rocket: ignition smoke (big rolling), flame (Beam + particles + light), launch pad steam, shockwave ring, booster separation, contrails.
- Drone: thrusters reacting to movement, idle hover, damage sparks, low battery blinking, deploy animation.
- **Suction beam**: cone of light (Beams + particles flowing toward drone), color tinted by target's rarity, intensity grows with pull progress; creature stretches toward drone, struggle jerks.
- Catch: spiral pull + squash/stretch + intake flash, then the rarity **celebration tier** T0–T10 (`02_CONTENT.md` §1b). Each high rarity (T6+) gets its **own** look and sting, not a recolor.
- Modifier visuals: each modifier = a reusable preset (material/color override, particle emitter, light, aura) applied to any creature model, in flight and on base.
- Hazards: lightning (telegraph flicker → bolt Beam + flash + thunder), debris trails, solar flare wave, gravity well distortion (rings), black hole lensing (sky warp via rotating layers + blur).
- Evolution machine: energy charging, glass chamber glow, reveal burst.
- **Rift entrances (escalating, all 2.5D):** screen effects for R1–R5 (glitch flicker → strobe/static → signal lost & reconnect → screen tears/echo → melting/inverted mirage), cinematics for R6–R9 (rainbow shatter + mirror drones → darkness pulse + giant eyes → outline world + whispers → Null: full black → drone disassembly/reassembly → creatures crawling from screen edges → colossal reveal → title). Inside rifts the **Drone Feed** overlay (scanlines, noise, timestamp, glitchy HUD) is always on. Built with ScreenGui overlays, post-processing, camera choreography and particles.
- **Rift skies (#530):** inside a rift the 2.5D sky says "you are somewhere else".
  - Done (part 1, #555): the gradient and the clouds blend into the tier's `RiftSkyPalette` over 2.5 s, and back over the last 2 s.
  - Part 2: one far **rift landmark** layer per tier, flat low-poly like the approved demo, built by `art/rift_sky.py` (same helpers as `art/demo_sky.py`), uploaded, ids in `Config/SkyArt.riftLandmarks[index]`. It fades in with the rift weight. The zone's own landmarks (mountains, planet, moon, Earth, sky-event silhouettes) fade out at the same time; the clouds stay (tinted).
  - R1 Anomaly: broken cubes floating at odd angles, green and magenta faces, a few with a missing face.
  - R2 Flicker: thin zig-zag spires; their tips pulse slowly (fade, never a flash).
  - R3 Static: tall slabs with grey "static" bands, slowly scrolling.
  - R4 Echo: one mountain silhouette repeated three times, each copy offset and fainter.
  - R5 Mirage: upside-down dunes and pyramids hanging from the top, with a wavy reflection.
  - R6–R9 after R1–R5: R6 prism crystals, R7 giant distant eyes opening slowly, R8 outline-only mountains, R9 nothing (the white void is the point).
  - Motion: the same slow parallax as the normal layers plus one gentle per-tier motion (bob, slow turn, scroll). Nothing flashes faster than 3 Hz.
  - Check: PC and phone screenshots per tier, a short tour video, and "would a child find this cool?"
- **Galaxy Aquarium:** dark-blue starry dome interior, soft nebula glow, floating rocks/plants, creatures gliding; it should be the most beautiful room on the base.
- **Skins:** each skin = preset bundle (materials/colors + beam effect + trail + capture effect + flame/smoke color + sound accent).
- Rarest-find **announcement banner** (server/global) with tier color and shimmer.
- Warp / new chapter cinematic: star streaks, FOV punch, white flash, title card.

## 4. UI style — "Mission Control"
- Clean, semi-transparent dark panels (#0B1220 @ 80%), thin accent lines, rounded 8px, icons + numbers, one accent color (cyan #39D5FF) + rarity colors. Font: GothamSSm/Montserrat-like via `Font.new` (Builder Sans / Gotham).
- Flight HUD styled like a drone operator monitor: altimeter (left vertical bar with zone marks), battery (top-left with % and drain animation), cargo slots (bottom icons filling up with creature icons), scanner ring around the drone, Recall button, warning banner area (top center).
- Base UIs: station panels slide in with tweens, hover/press feedback, satisfying purchase animation (button squish + coin burst + stat bar fill).
- Toasts for catches, unlocks, achievements. Popups minimal.
- Responsive: `UIScale` + `UIAspectRatioConstraint`, safe areas on mobile, large touch targets (≥44px). Load `roblox-dev:roblox-ui` and test with `rbx-device-simulator-lua`.

## 4a. Panel layout rule (one rule for every panel, #903)
Every panel is built with `Controllers/PanelKit` (#905) and follows this section. No panel did on 2026-12-16; they move over one by one (index on #703). Before laying out a panel, answer one question: **what is the one thing the player comes here to do?** That thing gets the most room; everything else becomes a single line or a small column. All sizes are logical px (before the UIScale of `PanelLayout`, 0.65 on phones). The numbers live in `PanelKit` and `Shared/PanelRules`, never in a panel.

**Panel size**
| Kind | Panels | Size |
|---|---|---|
| `list` | Market, Storage, Aquarium, Shop, Book, Evolution, Hangar, Workshop, Missions, Skin Bay, Achievements, Fusion, Brewery, Research | height: 90 % of the safe height, at least 560 when there is that much (a phone gets everything but 8 px above and below). Width: 80 % of the safe width, at least 1080, at most 94 % and at most 2.2 x the height |
| `small` | Potions, Settings, Expansion, Recharge offer, debrief, quest dialog | fixed width, height follows the content; no empty area |

**Spacing**
| What | px |
|---|---|
| panel edge to anything, all four sides | 20 |
| between sections (header / body / footer, left / right column) | 14 |
| between cards | 10 |
| between pills, tabs, small buttons | 8 |
| card edge to its content | 12 |
| pill or button edge to its text | 10 |

Strokes are drawn **inside** their box (`BorderStrokePosition.Inner`), so no list or frame can cut them. Nothing touches the frame or a neighbour.

**Lists:** at least 2 whole rows are visible when the panel opens, on PC and on a phone. Doesn't fit? Shrink or merge the summary boxes above, or put them in a column next to the list (a phone in landscape has width to spare and no height). A list that goes on **shows it**: the next row peeks out 15-30 px, because a phone hides the scroll bar until you scroll and a list that ends exactly on a row looks finished. Columns line up: the same thing starts at the same x in every row.

**Text roles** (never under 14, which is 9 real px on a phone)
| Role | Font, size | Use |
|---|---|---|
| title | Black 26 | panel title |
| section | Black 18 | column and group headings, prices |
| name | Black 17 | creature, item, upgrade |
| button | Black 16 | always smaller than the name next to it |
| body | Bold 15 | what it does, values |
| note | Medium 14 | rarity line, hints, small print |
| eyebrow | Bold 14, accent colour | the line above the title |

A text that can be long wraps to a second line or gets more room. It never ends in "..." and never shrinks below its role.

**One look:** one header (eyebrow + title on the left; wallet or counter and the close button on the right), one X button (52 px, touch area 68), one tab style (filled accent = active), one scroll bar (8 px, beside the list and never over it), one card (inset colour, 12 px corners, 1.5 px stroke in the rarity or accent colour). Main action = filled accent button, taking something away = quiet button with red text, not possible = grey button that says why ("SLOTS FULL", "NEED 1.2K"). Messages ("Placed!") float as a small pill at the panel's bottom edge and take no room.

**Pictures**
- A creature is always shown as its 3D picture (`Controllers/CreaturePicture`), a potion as its bottle (`PotionIcon`), a shop product as its store icon (`Config/ShopIcons`), coins / essence / titles / boost families as `Config/UiIcons`, a person as their face.
- A coloured dot, a letter, an emoji or a flat colour box is not a picture.
- The picture is the biggest thing on its card (at least 64 px on a list card).
- An empty list is a picture too: one big icon, one line that says what is missing, one that says how to get it. New players see it first.

**Checks for every UI pull request:** `scripts/studio/ui_layout_audit.luau` says 0 findings with the panel open on PC and on a phone, in at least two player profiles (new / middle / everything maxed); before and after pictures on both; and a separate look at the pictures only: would a player like this, is anything stuck together or cut off? The audit does not replace looking.

## 5. Audio
### Where the sounds and music come from (user asked: how, when making the game with AI?)
1. **Roblox Creator Store audio (start here):** thousands of free, licensed tracks and sound effects that are safe to use in Roblox games (Claude can search them with `search_asset`). Great for ambience beds (wind, space hum, rain), SFX (whooshes, explosions, chimes) and placeholder music.
2. **Layering:** Claude builds richer sounds by combining several library sounds in code (e.g. roar = low growl + pitched-down whale call + reverb; meteor = whoosh + bass hit + debris crackle), with random pitch/volume so they don't repeat.
3. **AI music/SFX tools (user's choice):** AI music generators and AI sound-effect generators can create original tracks and effects. **Check each tool's license allows commercial use** (paid plans usually do), export, then upload to Roblox (audio upload needs a verified account; uploads are moderated).
4. **Roblox's built-in effects:** `ReverbSoundEffect`, `PitchShiftSoundEffect`, `EqualizerSoundEffect`, `DistortionSoundEffect`, `EchoSoundEffect` let Claude make space/rift sounds feel distinct from the same source files.
All ids live in `Config/Audio` so music/sfx can be swapped any time.

- Source: Roblox Creator Store licensed audio (`search_asset`) + user-provided uploads. Record chosen asset ids in `Config/Audio` with names.
- **Music layers per chapter:**
  - Calm: ambient, airy pads (Earth), spacious synths (Space).
  - Tension: same key/tempo-compatible track with pulse/percussion (or a separate tense track crossfaded).
  - Danger: intense, fast percussion/strings/synth.
  - Base theme: relaxing, warm.
  - Stingers: Legendary catch, Chapter unlock, Perfect Launch.
- Crossfade 1.5 s via TweenService on `Volume`; danger in 0.5 s, back to calm slow (3 s) with 4 s hysteresis.
- **Ambience:** wind (strength by zone), rain/thunder (storm), near-silence + soft hum (space), radio chatter on base (subtle).
- **Rare creature calls:** each rare+ creature (and every T6+ rarity) has a distinctive call that plays when it spawns in your zone, panned toward it; after ~3 s an edge arrow hints the direction. Players learn the sounds ("that's a Skyhorn!").
- **Hazard audio quality bar:** meteors = whoosh doppler + shockwave boom + bass thump + debris crackle; lightning = rising crackle → crack → rolling thunder; explosions with sub-bass; every hazard paired with camera shake/nudge.
- **Living-sky ambience events** (random, positional/panned): distant growls & roars of unseen giants (with a huge silhouette passing far behind clouds), **meteors** whooshing past with shockwave ring + bass thump + camera nudge, whale-like calls in space, eerie low drones near anomalies, crackling energy. Kept atmospheric, not horror.
- **Catch sounds per tier:** pop (Common) → chime (Rare) → stinger (Epic) → fanfare (Legendary) → choir hit (Mythic/Celestial) → unique sting per rarity from T6 up. Modifier adds a layered accent sound (sizzle for Blazing, crack for Glass, zap for Electric...).
- **Music:** the user plans to make/provide music; until then use licensed placeholders and keep all ids in `Config/Audio` so they're easy to swap.
- **Rift audio:** each tier has its own entrance sting, ambience bed and arena music; rarer = longer, deeper, louder. Null Rift: total silence → single heartbeat → huge low swell.
- **SFX:** launch countdown beeps, ignition roar, rumble, separation clunk, drone thrusters (pitch by speed), beam hum (pitch by pull progress), creature struggle squeaks, catch pops (per rarity), lightning crack, debris impact, alarm (low battery), heartbeat (danger), UI clicks/hover, coin collect, upgrade purchase, evolution charge + reveal.
- SoundGroups with user volume settings (Music/SFX sliders in settings).

## 6. Camera & game feel
- Springs for all camera movement; shake via noise with amplitude from MoodController.
- FOV punch on boosts/catches; slight tilt of drone with velocity.
- Hit-stop (0.05–0.1 s) on damage; slow-mo for big catches.
- Option to reduce screen shake (accessibility).

## 7. Base layout (plot template `Workspace.Base`; humans' rule 2026-12-01)
The plot is one round plateau (walkable to r ≈ 86 studs) with the spawn in the middle.
Coordinates: **+X = east, +Z = north** (the Galaxy Aquarium is north). Every station turns its
entrance (and its sign) toward the spawn, and a lit path runs straight from the plaza to it.

```
                                N (+Z)
              EvolutionLab        Aquarium        PotionBrewery
               (-47, 55)      (0, 50, dome r23)     (47, 55)
                       \     [Richest] [Rarest+High]   /
                        \   (-12,27)    (12,27)      /  Merchant (40,30)
   LabWing      Storage  \         |                /  Market       EastTerrace
   bridge W ==  (-44, 17) ----------SPAWN(0,0)------- (44, 17)  == bridge E
   (expansion,  Hangar   /        plaza r13       \    Workshop    (expansion,
   Engineer)   (-44,-20)/              |           \   (44,-20)    Research Stn)
                       /          LaunchPad          \
   Observatory   ModifierInfuser   (0,-36)    LuckReactor   SkyGarden
   island SW  ==   (-32,-64)    ramp eye (0,-25)  (38,-60)   == bridge SE
   (free,             Achievements                          (expansion,
   Astronomer)         (-16,-75)                             Collector)
                                S (-Z)
```

| Station | Footprint centre (x, z) | Notes |
|---|---|---|
| Aquarium | (0, 50) | fixed, the north anchor; entrance faces the spawn |
| LaunchPad | (0, -36) | fixed, the south anchor; its entrance at (0, -28) is the **ramp** eye point |
| Hangar / Workshop | (∓44, -20) | inner ring, drone and rocket upgrades next to the launch |
| Storage / Market | (∓44, 17) | inner ring |
| EvolutionLab / PotionBrewery | (∓47, 55) | north corners, either side of the aquarium, in full view |
| ModifierInfuser / LuckReactor | (-32, -64) / (38, -60) | south corners. The Infuser path bends at (-22, -36) around the launch ring. The Reactor sits a little off-mirror so the launch gantry doesn't hide it from the ramp |
| Observatory | island SW (-88, -89) | free island; its line of sight from the spawn and the ramp stays clear |
| Research Station | East Terrace (expansion) | checked from its own path only (the land is bought) |
| AchievementBoard | (-16, -75) | free-standing kiosk (sign "ACHIEVEMENTS", prompt tag `AchievementBoard`), faces the spawn; its short lit path branches off the Infuser path at (-20, -41). (-12, -66) was planned but failed: from the ramp the rocket body hides the sign's right end, and it sat 7.3 studs from the Infuser |
| SkinBay (Stage 12, #622) | (-60, -48) | free-standing kiosk, the AchievementBoard's sibling (sign "SKIN BAY", pink; display rocket on top; ProximityPrompt `SkinBayPrompt` on its `Prompt` part), west of the Hangar. Its path branches off the Infuser path at (-17.7, -35.3) and runs west between the Hangar and the Infuser. (-36, -43.5) was tried first and failed: its board hid the Observatory sign from the spawn and the ramp |
| ShopKiosk (Stage 12, #625) | (60, -48) | the Skin Bay's mirror east of the Workshop (sign "SHOP", purple; gift box on top; ProximityPrompt `ShopPrompt` on its `Prompt` part). Its path branches off the LuckReactor path at (21.1, -33.4); one LuckReactor path-light pair moved 7 studs toward the spawn to clear it. (14, -72) was tried first and failed: the launch gantry hid it from the spawn and the ramp |
| MerchantStall (quest NPC) | (40, 30) | the Merchant's cart beside the Market, turned to the spawn |
| AstronomerNook (quest NPC) | (-89, -75) | on the Observatory island, beside its entrance, facing the Observatory path |
| CollectorHome (quest NPC) | Sky Garden, (112, -96) | cottage on a new rock ledge outside the garden rim at -21°; the rim barrier stays, the Talk prompt sits on the garden side of it. Inside the expansion model: only there when the land is owned |
| EngineerShed (quest NPC) | Lab Wing, (-125, -27) | open workshop on a new tech ledge outside the Lab Wing rim at -101° (between its two south EdgeStones); same barrier rule as the Collector. Inside the expansion model |

**Leaderboards:** Richest at (-12, 27), and a two-screen tower (RarestFind with HighestAltitude on top) at (12, 27). Both flank the aquarium door and face the spawn; nothing stands behind them.

**Lights:** low path lights (1.3 studs, below every sight line) on both sides of each station path. There are no tall lamp posts on the plaza: from the ramp, rays cross the whole plaza, so any post there hides a sign.

**Free and reserved space:**
- Bridge mouths E, W, SW and SE at r ≈ 86 lead to the islands. Walking routes reach them through the ≥ 8-stud gaps between stations.
- **The plaza is full** for buildings. A new building goes on a free island (like the Observatory) or on an expansion, and gets a row in this table first. Small free-standing kiosks (AchievementBoard, SkinBay, ShopKiosk: 8 × 3 footprint) fit in small gaps such as the south corner by the Infuser and west of the Hangar / east of the Workshop; the scene check decides.

**Rules (checked by `scripts/studio-checks/scene.luau`):**
- every station's sign (centre and both ends) and doorway is visible at eye height from the spawn **and** from the ramp;
- station footprints are ≥ 8 studs apart;
- nothing stands on a path or in front of an entrance;
- leaderboard screens are visible from the spawn.

New buildings are added here before they go into Studio.
