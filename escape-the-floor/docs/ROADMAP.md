# ESCAPE THE FLOOR: Roadmap & Development Checklist

Legend: ✅ done and tested in Studio · 🧪 written, waiting for your Studio test · ⬜ not started

We don't start a phase until the one before it passes its tests in [TESTING.md](TESTING.md).

## Phase 0: Foundation
- 🧪 Remote registry with validation and rate limits (`Remotes`, `RemoteGuard`)
- 🧪 Session-locked saving (`DataService`)
- 🧪 Policy cache (`PolicyGate`)
- 🧪 Place-file builder (`tools/build_place.py`), so you don't need Rojo to start

## Phase 1: Lobby, spawning, personal bases ← **current**
- 🧪 Lobby: plaza, lighting, central elevator plinth (placeholder), signs
- 🧪 8 bases in a ring, assigned on join and freed on leave
- 🧪 Base sign with the owner's name, display pads, incubator spots, Egg Shelf, Cash Pad, door frame
- 🧪 Spawn at your own base, plus a HOME button that teleports you back
- 🧪 Cash saved, shown in the HUD, in leaderstats and on your Cash Pad
- 🧪 Cash Pad collects stored income (gets real income in Phase 7)
- 🧪 Welcome toast, plus an arrow pointing to your base on first join

## Phase 2: Shared elevator
- ⬜ Elevator model (Art Deco cab, doors, dial)
- ⬜ Boarding zone, max 8, countdown 20 s → 5 s
- ⬜ Doors tween shut, ride FX, floor dial
- ⬜ Party formed when the doors close; disconnects handled

## Phase 3: Floors and runs
- ⬜ RunManager (depth, party, Go Deeper / Go Home vote)
- ⬜ FloorService module interface and floor slots at Y = −1000
- ⬜ 3 starter floors: Lava Rise, Vanishing Tiles, Laser Hall
- ⬜ Collapse timer, Exit Lift, failure pull-back

## Phase 4: Eggs
- ⬜ Egg catalog, spawn points, hidden spawns
- ⬜ Pickup, carry on the back, weight and slowdown, drop, extraction to the Egg Shelf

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
