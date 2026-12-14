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

**Approved and live (2026-12-14, advisor):** `art/out/store-icons/GameIcon_v3_creature.png` (512x512: the
Scout drone beaming a blue sky fox over clouds, coin pile, sparkles). Alternatives kept next to it:
`GameIcon_v3_avatar.png` (same scene with a player avatar) and the older `GameIcon.png` / `GameIcon_v2.png`.
Droners group cover: `art/out/store-icons/DronersCover.png` (1920x640). The two concepts below are the
original briefs.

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

## 6. Pass and Product Descriptions (draft, not entered in the Dashboard)

Short English text for the Creator Dashboard "Description" field of each item. Kid-friendly, no em dashes,
no promises beyond what the item does in `Config/Monetization` (effects checked 2026-12-08). Prices are
the confirmed ones (#609). Humans enter these by hand; the lead does not touch the Dashboard.

### Passes (10)

| Key | Name | R$ | Description |
|---|---|---|---|
| LuckyDrone | Lucky Drone | 149 | Your drone gets +50% luck on every flight, so rare creatures show up more often. |
| SuperLuckyDrone | Super Lucky Drone | 349 | +100% luck on every flight. Stacks with Lucky Drone for the luckiest catches. |
| DoubleCoins | 2x Coins | 249 | Double the coins from your creatures' income and from every sale at the Market. |
| VIP | VIP | 199 | A VIP tag, a special plot decoration, a VIP trail at your base and +10% coins. **Hold this text: today only the +10% coins works (#737).** |
| ExtraBoostSlots | Extra Boost Slots | 249 | Up to three more boost slots in your Galaxy Aquarium for even more creature boosts. |
| BiggerStorage | Bigger Storage | 99 | Keep 100 more creatures in your storage vault. |
| FastLaunch | Fast Launch | 99 | Your rocket is ready to launch again in half the time. **Hold this text until #736 is merged and published: the pass had no effect before (#735).** |
| BiggerCargo | Bigger Cargo | 149 | Three more cargo slots, so your drone brings more creatures home per flight. |
| PetSlot | +1 Pet Slot | 199 | Bring one more buddy along with you. |
| PetTrail | Pet Trail | 49 | A sparkly trail follows your buddies wherever they fly. |

### Developer products (16)

| Key | Name | R$ | Description |
|---|---|---|---|
| PotionLuck1 | Luck Potion I | 29 | +100% luck for 60 minutes. |
| PotionLuck2 | Luck Potion II | 79 | +1000% luck for 10 minutes. Perfect for a big hunt. |
| PotionModifier | Modifier Potion | 29 | Creatures are twice as likely to have a special modifier for 30 minutes. |
| PotionSpeed | Speed Potion | 19 | Your drone flies 30% faster for 30 minutes. |
| PotionEvolution | Evolution Potion | 29 | Cuts the remaining time of your running evolutions in half. (Fusions are not sped up; matches #733.) |
| PotionResearch | Research Potion | 29 | Cuts the remaining time of your running research in half. |
| ServerLuck | Server Luck | 99 | Double luck for everyone in your server for 15 minutes. Share the luck! |
| CoinPackSmall | Coin Pack | 39 | Get coins equal to 1 hour of your income, right now. |
| CoinPackMedium | Coin Crate | 99 | Get coins equal to 3 hours of your income, right now. |
| CoinPackLarge | Coin Vault | 299 | Get coins equal to 10 hours of your income, right now. |
| InstantRecharge | Instant Recharge | 25 | Battery empty mid-flight? Refill it and keep flying. Only offered when your battery runs out. |
| Pet1 | Nimbus | 99 | Nimbus, a fluffy cloud cub with a lightning-bolt tail, joins you as a companion and gives +5% coin income. |
| Pet2 | Comet | 99 | Comet, a golden kitten with a blazing comet tail, joins you as a companion and gives +5% luck. |
| Pet3 | Luna | 99 | Luna, a sleepy moon bunny, joins you as a companion and gives +5% battery back on every catch. |
| SkinCometChaser | Comet Chaser Rocket | 99 | A rocket skin with a blue comet flame, a ribbon trail and its own launch sound. |
| SkinStarlight | Starlight Drone | 99 | A drone skin with a starry beam, a sparkle trail and a sparkling catch. |

Notes for the humans: Evolution Potion, Research Potion, the three pets, Instant Recharge and both skins
are off sale in the Dashboard since #655. Only enter the description now; turn them on sale per the
lead's "Dashboard'da açılacaklar" list (Daily report #26).

## 7. Droners Group Description (draft)

> The official group for Drone Catchers! Join the Droners to get +5% luck on every flight and a free Luck Potion, and be the first to hear about new sky events and updates.

(Matches the in-game reward in `Config/Social`: +5% luck while a member, one free Luck Potion I once.)

## 8. Icon Suggestions from Existing Art

The Dashboard wants a 512x512 image per pass and product. These already exist in the game (drawn by
`art/sky_events.py`, PNGs in `art/out/sky_events/`). The round `icon_*.png` badges are 128 px: re-export them
at 512 px from the same script instead of upscaling. Items with no matching art are listed honestly.

| Item(s) | Existing art | Why it fits |
|---|---|---|
| Lucky Drone, Luck Potion I | `icon_StarShower.png` (Star Shower badge) | Falling stars read as "luck". |
| Super Lucky Drone, Luck Potion II | `icon_AuroraNight.png` (Aurora Night badge) | Brighter, rarer look for the stronger luck item. |
| Server Luck | `icon_NebulaBloom.png` (Nebula Bloom badge) | A wide glowing cloud reads as "for everyone". |
| Modifier Potion | `icon_CrystalHail.png` (Crystal Hail badge) | Crystals match the shiny modifier look. |
| Speed Potion, Fast Launch | `icon_SolarFlare.png` (Solar Flare badge) | Fast, fiery energy. |
| Instant Recharge | `bolt.png` (Thunderstorm bolt sprite) on the `icon_Thunderstorm.png` badge | A lightning bolt says "power back". |
| Comet Chaser Rocket | `comet.png` (Comet Pass sprite) or `icon_CometPass.png` | It is the comet flame. |
| Starlight Drone, Pet Trail | `icon_StarShower.png` with the sparkle palette | Starry sparkle like the skin and the trail. |
| Research Potion | `icon_Eclipse.png` (Eclipse badge) | The Observatory / sky-science look. |
| Evolution Potion | `icon_RiftStorm.png` (Rift Storm swirl) | A swirl reads as "change / transform". |
| Nimbus, Comet, Luna | none as 2D art | Render each pet model (`ReplicatedStorage.Assets.Creatures.PetNimbus/PetComet/PetLuna`) in Studio on a flat sky-blue background, like the #703 companion screenshots. |
| 2x Coins, Coin Pack, Coin Crate, Coin Vault | none | Needs new coin art (a coin stack, crate, vault) in the same flat low-poly style. |
| VIP, Extra Boost Slots, Bigger Storage, Bigger Cargo, +1 Pet Slot | none | Needs new art; a Studio capture of the matching station (Aquarium, Storage vault, Hangar drone) is a quick stand-in. |
