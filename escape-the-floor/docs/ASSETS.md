# ESCAPE THE FLOOR: Asset List

Every asset starts as a placeholder built by code, so the game is playable from day one.
Replace each placeholder with real art as it's made. Content is data-driven, so swapping an asset doesn't touch any logic.

## Models (ServerStorage/Assets)
| Asset | Phase | Notes |
|---|---|---|
| Lobby plaza, clover fountain, signage | 1 | Art Deco and clover-green identity |
| Base shell L1–L10 | 1 / 7 | One model per level (concrete → marble showroom) |
| Display pad, incubator, Egg Shelf, Cash Pad, upgrade terminal | 1 | |
| Lobby Elevator (cab, 2 doors, floor dial, interior lights) | 2 | The signature asset: spend the most time on it |
| Exit Lift | 3 | A smaller version of the Elevator |
| Floor kits ×12 at launch | 3 / 9 | Lava, Ice, Forest, Lab, Temple, Vault, Shadow, Celestial… |
| Eggs ×7 | 4 | Readable from 50 studs away; one glowing material each |
| Creatures ×35 | 6 | Low-poly (<2k tris), rigged for one shared idle style |
| Bosses ×5 | 9 | Rigged, with telegraph meshes |
| PvP items: Bonk Bat, Bubble Shield, Dash Boots | 9 | |
| Security: door locks L1–L5, alarm light, camera, trap pad, laser grid | 8 | |

## Animations
Carry (back, hands), drop, egg pickup, lock-pick, knocked out, victory, creature idle ×5 styles,
boss attacks, elevator door (TweenService, no animation asset needed).

## Sounds
Lobby music, elevator music (lounge jazz), door chime, ride rumble, floor sting ×4 categories,
danger alarm, collapse rumble, egg pickup ×rarity, carry footsteps, hatch shake, crack, reveal fanfare
×rarity, alarm siren, steal success/fail, UI click/hover, Cash collect.

## UI
Cash counter, depth/floor dial, countdown ring, warning screen, Exit Lift choice card,
egg inventory strip, incubator timers, hatch reveal, Index grid and card, upgrade terminal, security menu,
boss bar, PvP HP, toasts, leaderboard boards.
