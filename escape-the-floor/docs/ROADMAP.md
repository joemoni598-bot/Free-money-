# ESCAPE THE FLOOR: Roadmap & Development Checklist

Legend: ✅ done and tested in Studio · 🧪 written, waiting for your Studio test · ⬜ not started

We don't start a phase until the one before it passes its tests in [TESTING.md](TESTING.md).

## Phase 0: Foundation
- 🧪 Remote registry with validation and rate limits (`Remotes`, `RemoteGuard`)
- 🧪 Session-locked saving (`DataService`)
- 🧪 Policy cache (`PolicyGate`)
- 🧪 Place-file builder (`tools/build_place.py`), so you don't need Rojo to start

## Phase 1: Lobby, spawning, personal bases (written, not yet tested in Studio)
- 🧪 Lobby: plaza, lighting, central elevator plinth (placeholder), signs
- 🧪 8 bases in a ring, assigned on join and freed on leave
- 🧪 Base sign with the owner's name, display pads, incubator spots, Egg Shelf, Cash Pad, door frame
- 🧪 Spawn at your own base, plus a HOME button that teleports you back
- 🧪 Cash saved, shown in the HUD, in leaderstats and on your Cash Pad
- 🧪 Cash Pad collects stored income (gets real income in Phase 7)
- 🧪 Welcome toast, plus an arrow pointing to your base on first join

## Phase 2: Shared elevator ← **current** (written, not yet tested in Studio)
- 🧪 Reusable cab: brass-and-velvet Art Deco cab, sliding doors, floor dial, flickering EXIT sign, handrails, lamp
- 🧪 Lobby elevator on the plaza plinth, boarding checks 5×/s, max 8 (extras moved back out)
- 🧪 Countdown 20 s → 5 s once 4 or more riders are aboard; the dial and the inside panel show the countdown and rider count
- 🧪 The doors close, and the party is whoever is inside at that moment
- 🧪 Ride FX: dimmed screen, spinning floor counter, camera shake, flickering cab lights
- 🧪 Arrival: riders keep their exact spot when moved into the floor's arrival cab; floor reveal card; danger warning screen
- 🧪 Placeholder floor "THE WAITING ROOM" with a pit, stepping stones and the Exit Lift
- 🧪 Collapse timer, escape detection (checked by the server), fall/knockout/HOME = fail, escape bonus Cash, first-out bonus
- 🧪 Return to the lobby; the floor is cleaned up; disconnects handled
- ⬜ Elevator skins (Phase 10, cosmetic)

## Phase 3: Floors and runs
- 🧪 RunManager: depth, runs chain floor to floor, Go Deeper / Go Home choice after escaping
- 🧪 Floor catalog with depth bands and weights; never the same floor twice in a row
- 🧪 Tutorial: your first run is always THE WAITING ROOM
- 🧪 THE MOLTEN WORKS (Lava Rise): spiral climb, rising lava, crumbling steps deeper down
- 🧪 THE GLASS GALLERY (Vanishing Tiles): tiles flash red, then vanish in waves
- 🧪 THE LASER CORRIDOR (Laser Hall, depth 2+): sweeping beams and hurdle bars
- 🧪 Modifiers from depth 4 (30%): Lights Out, Moon Jump, Heavy Boots, Rush
- 🧪 First escape starts a 15 s "Exit Lift leaving" rush for everyone else
- 🧪 Reward scales with depth (depth × $50, +50% for first out)

## Phase 4: Eggs (current)
- 🧪 Egg catalog: 8 eggs, one per rarity (Pebble, Moss, Tide, Ember, Sunburst, Void, Glitch, Starfall)
- 🧪 Spawn odds by depth band, rolled on the server; the EGGS panel shows the exact same numbers
- 🧪 Egg spots on every floor; hidden spots (dim, risky, off the main path) roll one band deeper
- 🧪 Hold E to pick up (server checks: on the floor, in range, free carry slot); eggs stack on your back
- 🧪 Weight slows you down (stacks with Heavy Boots through Lib/Movement)
- 🧪 DROP button / G key; dropped eggs can be grabbed by anyone on the floor
- 🧪 Fail a floor: carried eggs drop where you were (lost if you fell)
- 🧪 GO HOME after escaping: eggs are banked on your Egg Shelf and saved; GO DEEPER keeps them at risk
- 🧪 Egg Shelf shows your eggs at your base (12 slots; extras sell for their listed Cash value)
- 🧪 Leaving the game after escaping still banks your eggs

## Phase 5: Incubators and hatching
- ⬜ Incubators, timers, odds display
- ⬜ HatchService: weighted RNG and mutations
- ⬜ Reveal sequence

## Phase 6: Creatures and Index
- ⬜ 35 creatures (placeholder models first)
- ⬜ Display pads, idle animations, mutation FX
- ⬜ Index UI with silhouettes and completion %

## Phase 7: Economy
- ⬜ Creature income going to the Cash Pad, offline cap
- ⬜ Upgrade terminal: base level, carry, incubator speed

## Phase 8: Stealing and security
- ⬜ Lock-pick minigame, escrow carry, snap-back
- ⬜ Alarm, cameras, traps, protection rules

## Phase 9: Obstacle, boss and PvP floors
- ⬜ 8 or more obstacle floors with depth bands
- ⬜ 2 bosses (Forest Guardian, Magma Titan)
- ⬜ Egg Brawl PvP floor with temporary items

## Phase 10: UI, audio, animation polish
## Phase 11: Hardening (anti-exploit pass, load tests, mobile performance)
## Phase 12: Balancing, launch prep, first content update
