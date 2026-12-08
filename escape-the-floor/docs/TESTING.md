# ESCAPE THE FLOOR: Testing Plan

## How we test every phase
1. **Solo Play** (Studio → Test → Play): the basics work and the Output window has no red errors.
2. **Local Server, 3 players** (Test → Clients and Servers → 3 players → Start): multiplayer behavior.
3. **Rejoin test** (published game, API access on): data saves and loads.
4. **Phone emulator** (Test → Device → iPhone SE / iPad): UI fits and buttons are tappable.
5. **Exploit pass:** try the bad inputs listed for the phase. The server must reject them.

## Phase 1 checklist
| # | Test | Expected |
|---|---|---|
| 1.1 | Press Play | Output shows `[ESCAPE THE FLOOR] server ready`. You spawn at a base with your name on the sign. |
| 1.2 | Look around | Lobby plaza with the elevator plinth in the middle and 8 bases in a ring |
| 1.3 | HUD | Cash shows `$100` top-right; there's a HOME button at the bottom; a green beam points to the Cash Pad on first join |
| 1.4 | Walk to the plaza, press HOME | You're teleported to your base |
| 1.5 | Wait 10 s, step on the green Cash Pad | Toast "Collected $10" (starter income is $1/s until creatures exist); Cash goes up |
| 1.6 | Stand on it | At most one collect per second, no error spam |
| 1.7 | Local Server, 3 players | Each player gets a different base, each sign shows that player's name |
| 1.8 | Close one client | That base's sign returns to "AVAILABLE" |
| 1.9 | Published, API on: earn Cash, leave, rejoin | Cash is the same |
| 1.10 | iPhone SE emulator | Cash and HOME fully visible and tappable |
| 1.11 | Exploit: with the command bar set to **Client** (during Play), run `game.ReplicatedStorage.Remotes.GoHome:FireServer("x", 1, 2)` 50 times | The server ignores it and warns `too many args` / `rate limited` |

## Phase 2 checklist
| # | Test | Expected |
|---|---|---|
| 2.1 | Look at the plaza | A brass-and-velvet elevator on a plinth, doors open, dial "▼ FLOOR ?", flickering red EXIT sign |
| 2.2 | Walk inside | Dial says "DEPARTS IN 20" and counts down; inside panel "1 / 8 RIDERS"; HUD panel "DEPARTS IN … · 1/8 RIDERS" |
| 2.3 | Walk out before 0 | Countdown stops, dial goes back to "▼ FLOOR ?" |
| 2.4 | Stay until 0 | Doors slide shut, screen dims, floor counter spins, camera shakes, lights flicker for ~6 s |
| 2.5 | Arrival | Same spot in a new cab; doors open; card "FLOOR 1 / THE WAITING ROOM" with the hint; top dial counts down from 1:00 |
| 2.6 | Cross the stepping stones, walk into the EXIT LIFT | "ESCAPED! +$75 · FIRST OUT!" (50 × 1.5), short ride effect, then you're standing outside the lobby elevator |
| 2.7 | Ride again, jump into the pit | "YOU DIDN'T ESCAPE · You fell!" and you're back at your base |
| 2.8 | Ride again, press HOME on the floor | "You gave up and went home." and you're at your base |
| 2.9 | Ride again, wait for 0:00 | "The floor collapsed!" and you're at your base |
| 2.10 | Local Server, 3 players: all board | The countdown drops to 5 s only with 4+ players (with 3 it stays 20 s); all 3 arrive together; the first one out gets +$75, the others +$50 |
| 2.11 | 3 players: one boards, then a second boards right after the doors close | The second player is NOT taken (the doors block them), and the next ride works |
| 2.12 | Close a client mid-floor | No errors; the others can still escape; the floor is removed after everyone is done |
| 2.13 | Leaderboard (Tab key) | "Deepest" shows 1 after an escape |

## Phase 3 checklist
Test with 2 players (Studio > Test > Clients and Servers > 2 Players) where it says so.

- [ ] 3.1 New profile: the first ride always goes to THE WAITING ROOM.
- [ ] 3.2 After escaping, a GO DEEPER / GO HOME panel appears with a countdown.
- [ ] 3.3 GO HOME puts you outside the lobby elevator with a SAFE! card and your reward.
- [ ] 3.4 GO DEEPER: stay in the Exit Lift, it rides to FLOOR 2 and you arrive on a new floor (not the same one).
- [ ] 3.5 THE MOLTEN WORKS: lava starts rising a few seconds after the doors open; touching it fails you; the summit has the Exit Lift.
- [ ] 3.6 THE GLASS GALLERY: tiles turn red, vanish, then come back; falling through fails you.
- [ ] 3.7 THE LASER CORRIDOR (floor 2+): beams move; touching one fails you with "Zapped by a laser!".
- [ ] 3.8 2 players: when one escapes, the other sees "Exit Lift leaves soon" and a shorter timer in the top dial.
- [ ] 3.9 The player left behind fails with "The Exit Lift left without you!" and returns to their base.
- [ ] 3.10 Reach floor 4 or deeper a few times: sometimes a modifier warning shows (Lights Out darkens the screen and gives a flashlight).
- [ ] 3.11 Pressing HOME during a floor fails you with "You gave up and went home."
- [ ] 3.12 Leaving the game mid-run causes no errors in Output; the floor is cleaned up.
- [ ] 3.13 Output (View > Output) shows no red errors during any of the above.

## Phase 4 checklist
- [ ] 4.1 Eggs glow on every floor with a name and rarity above them. Hidden ones are dimmer and off the path.
- [ ] 4.2 Hold E next to an egg: it appears on your back, the carry bar (bottom-left) fills one slot, and you walk slower.
- [ ] 4.3 With a full carry bar (2 eggs to start), picking up another says "Your hands are full!".
- [ ] 4.4 Press G (or DROP): the top egg lands in front of you and can be picked up again.
- [ ] 4.5 Escape, then GO HOME: "eggs secured" toast, and the eggs appear on the Egg Shelf at your base (label shows x/12).
- [ ] 4.6 Stop and replay (with Studio API access on): the shelf eggs are still there.
- [ ] 4.7 Escape with eggs, then GO DEEPER: the eggs stay on your back on the next floor.
- [ ] 4.8 Fail a floor while carrying (lasers or lava): "You dropped N eggs!". Falling off the Glass Gallery loses them.
- [ ] 4.9 2 players: one fails while carrying, the other can pick up the dropped eggs.
- [ ] 4.10 2 players: both hold E on the same egg; only one of them gets it.
- [ ] 4.11 EGGS button: the odds panel shows 5 tabs, and the % column in each tab adds up to about 100%.
- [ ] 4.12 Heavy Boots modifier plus carrying: you are slower, but never below walking speed 8.
- [ ] 4.13 Output shows no red errors.

## Later phases (summary)
- **Eggs:** two players grab the same egg in the same frame and only one gets it. Teleporting to an egg (client-side move) is rejected.
- **Hatch:** 10,000 simulated rolls in the command bar land within ±1% of the configured odds.
- **Steal:** the thief disconnects mid-carry and the creature returns. The victim leaves mid-steal and the creature returns. The same victim within the cooldown is refused.
