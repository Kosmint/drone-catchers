# Store Listing Draft - Drone Catchers

Draft copy and visual capture guide for the Roblox Creator Dashboard (Stage 14). Humans review, edit, and publish this manually; no dashboard settings are changed by this file.

## 1. Title

- **Recommended store title:** `Drone Catchers` (14 / 50 characters)
- **Alternative 1:** `Drone Catchers: Sky & Space` (27 / 50 characters)
- **Alternative 2:** `Drone Catchers | Sky Collector` (30 / 50 characters)

All three stay well under the 50-character limit, avoid `[UPDATE]` tags and emoji spam, and describe the real game without misleading claims.

## 2. Game Page Description

**Length:** 859 characters including line breaks (851 characters excluding line breaks). Target range: 600-1,000 characters.

```text
Launch your rocket from your floating island base and pilot a drone across the skies and into near space!

Time your launch, climb through Low Sky, Sunset Heights, and the Edge of Space, and unlock Near Space with the Orbital Booster. Scan the clouds, lock on with your suction beam, and reel in sky creatures with unique behaviors, rare modifiers, and wild sky events.

Bring your catches home to your zero-gravity Galaxy Aquarium, where you can float right beside them. Creatures earn coins online and offline and grant helpful boosts. Upgrade your rocket and drone, brew potions, run research, and evolve or fuse creatures in the Evolution Lab to fill your Collection Book.

Every launch also has a tiny chance to open a mysterious Rift, switching your view to a glitchy Drone Feed with rare rift creatures to discover.

Everything can be reached for free.
```

**Policy & style check:**
- Kid-friendly English, no prices, no promises of Robux rewards, no asking for likes or favourites in exchange for rewards, and no em dashes.
- Ends with the exact line `Everything can be reached for free.`
- Covers only merged features (Chapters 1 and 2, no trading, no Chapters 3+).

## 3. Thumbnail Shot List (5 In-Game Captures)

Captured by the lead in Roblox Studio (1920x1080, 16:9).

### Shot 1: 2.5D Flight Catch (Sunset Heights or Edge of Space)
- **Camera:** Standard 2.5D side flight camera (FOV 35 at `Balance.flight.origin`), flying in Sunset Heights (200-400 studs, violet-to-orange pastel clouds) or Edge of Space (400-600 studs, deep blue sky with the 2D low-poly Earth curve and stars).
- **Must be in frame:** The drone leaning into flight with its cyan suction beam actively pulling a colourful Rare or Epic creature (such as Amber Kite, Dusk Manta, or Skyhorn) mid-spiral, layered low-poly clouds behind and in front, and at least one other creature nearby.
- **UI hidden:** Hide all flight HUD elements (altimeter, battery, cargo slots, Recall/Beam buttons, top buttons, chat, and Roblox CoreGui). Keep only in-world VFX (beam cone, particles, rarity glow).
- **Why it sells the game:** Shows the core gameplay loop and the flat low-poly 2.5D art direction immediately at thumbnail size.

### Shot 2: Floating Island Base and Rocket Launch Pad
- **Camera:** Elevated three-quarter angle on the base plateau (`Workspace.Base`), positioned near the south-west or south-east plaza rim looking across the Launch Pad `(0, -36)` toward the spawn plaza `(0, 0)` and the Galaxy Aquarium dome `(0, 50)` in bright daytime or warm sunset light.
- **Must be in frame:** An upgraded rocket (T2 or T3 Orbital Booster) standing on the Launch Pad with pad steam and lights, the lit paths leading to the Drone Hangar and Rocket Workshop, the glowing Galaxy Aquarium dome in the background, and a companion creature floating near the player.
- **UI hidden:** Hide the base HUD (coin wallet, left menu, DAILY button, ProximityPrompt labels, and Roblox CoreGui).
- **Why it sells the game:** Shows the cozy 3D hub players build and expand between flights, signaling long-term progression and scale.

### Shot 3: Inside the Galaxy Aquarium
- **Camera:** Inside the Galaxy Aquarium dome at `(0, 50)`, angled slightly upward from near the entrance arch looking across the starry interior, nebula glow, and gold exterior ribs.
- **Must be in frame:** Several evolved and modifier-tinted creatures (for example Glossy, Blazing, Starlit, or Prism) gliding around the floating rocks, with the player's avatar floating in zero-gravity beside them.
- **UI hidden:** Hide the creature info card, zero-g touch buttons, base HUD, and Roblox CoreGui.
- **Why it sells the game:** Highlights the collection payoff: caught creatures live in a walkable zero-gravity showcase room instead of sitting in a plain menu.

### Shot 4: Rift Entrance / Flight (Drone Feed Look)
- **Camera:** 2.5D side flight camera inside an active Rift (such as R1 Anomaly with floating broken cubes or R6 Prism with rainbow crystals, triggered in Studio with `rift <n>`), once the rift sky palette and landmark layer are fully visible.
- **Must be in frame:** The drone flying across the tinted rift sky with the tier's flat low-poly rift landmarks in the background and an exclusive rift creature glowing ahead of the beam.
- **UI hidden:** Keep the **Drone Feed** overlay visible (scanlines, signal noise, timestamp, glitch frame) since it defines the rift look; hide standard flight buttons, chat, and Roblox CoreGui.
- **Why it sells the game:** Adds mystery and chase excitement by showing the rare, dramatic rift dimension players can discover on any launch.

### Shot 5: Collection Book
- **Camera:** Base backdrop dimmed behind the open Collection Book panel on a populated Chapter 1 or Chapter 2 page (captured at 1920x1080).
- **Must be in frame:** A grid of unlocked 3D creature cards in bright flight poses next to a few dark silhouettes, showing rarity colours, discovered modifier badges, and zone or chapter completion progress.
- **UI hidden:** Hide the underlying base HUD buttons, wallet, chat, and Roblox CoreGui so only the Collection Book panel is visible.
- **Why it sells the game:** Speaks directly to collector-game players by showcasing creature variety, rarity tiers, and clear completion goals.

## 4. Icon Ideas (512x512)

Two concepts for a human or the lead to render or compose from the game's palette (`plan/03_ART_AND_AUDIO.md` §1, §1a, §4):

### Concept A: Beam Catch in the Pastel Sky
- **What is in it:** Tight, chunky close-up of the player's drone angled toward the viewer in the upper-left corner, firing a glowing suction beam diagonally down to the lower-right where a bright sky creature (such as a golden Skyhorn or smiling Cloud Puff with a sparkle accent) is being pulled in. Layered low-poly clouds hug the bottom edge.
- **Colours:** Warm pastel sky gradient from soft blue at the top to peach `(255, 220, 205)` and lavender `(170, 160, 220)` near the bottom; white drone hull with peach accents, dark glass visor, and bright cyan (`#39D5FF`) eye and beam; warm gold rarity glow around the creature for strong contrast at small icon sizes.

### Concept B: Rocket Liftoff into Space
- **What is in it:** Bold centered silhouette of the stylized rocket (T2 white rocket or T3 Orbital Booster) blasting diagonally upward out of a low-poly cloud ring, with the small drone hovering beside the nose cone and a curved blue atmospheric horizon with crisp stars in the upper corner.
- **Colours:** Deep violet and dark navy (`#0B1220`) upper sky transitioning into teal, coral, and peach along the horizon; crisp white and coral-accented rocket body; cyan (`#39D5FF`) drone glow and warm orange-gold exhaust flame so the icon reads cleanly on both light and dark Roblox pages.

## 5. Facts Used

Every claim in the description above maps to the plan and merged stages:

| Claim in description | Plan reference | Merged status (`plan/PROGRESS.md`) |
|---|---|---|
| Floating island base and rocket launch | `plan/00_GAME_DESIGN.md` §3, §5 | Stage 4 (#150-#178), Stage 5 (#180) |
| Timing mini-game on launch | `plan/00_GAME_DESIGN.md` §3 | Stage 4 (#153) |
| Low Sky, Sunset Heights, Edge of Space (Chapter 1) | `plan/00_GAME_DESIGN.md` §4, `plan/02_CONTENT.md` §2 | Stage 2 (demo reset, #54) |
| Unlock Near Space with the Orbital Booster (Chapter 2) | `plan/00_GAME_DESIGN.md` §7, `plan/02_CONTENT.md` §2, §4 | Stage 9 (#336, #337) |
| Scanner, suction beam, creature behaviors, modifiers, sky events | `plan/00_GAME_DESIGN.md` §4, §4b | Stages 2, 3, 6, 8 |
| Zero-gravity Galaxy Aquarium where you float beside creatures | `plan/00_GAME_DESIGN.md` §5 | Stage 6 (#211, #224), Stage 8 (#352) |
| Creatures earn coins online and offline and grant boosts | `plan/00_GAME_DESIGN.md` §6 | Stage 5 (#176), Stage 6 (#209) |
| Rocket and drone upgrades (Workshop and Hangar) | `plan/00_GAME_DESIGN.md` §4, §5 | Stage 5 (#173, #174) |
| Brew potions, run research, evolve and fuse in Evolution Lab | `plan/00_GAME_DESIGN.md` §5, §6, §6b, §11b | Stage 7 (#257, #263, #265, #266) |
| Collection Book | `plan/00_GAME_DESIGN.md` §5 | Stage 6 (#206) |
| Rare Rifts with Drone Feed overlay and rift creatures | `plan/00_GAME_DESIGN.md` §9 | Stage 11 (#507, #519, #534, #554) |
| Everything can be reached for free | `plan/00_GAME_DESIGN.md` §11 | Confirmed fair-play rule |
