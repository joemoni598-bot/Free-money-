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

## Later phases (summary)
- **Eggs:** two players grab the same egg in the same frame and only one gets it. Teleporting to an egg (client-side move) is rejected.
- **Hatch:** 10,000 simulated rolls in the command bar land within ±1% of the configured odds.
- **Steal:** the thief disconnects mid-carry and the creature returns. The victim leaves mid-steal and the creature returns. The same victim within the cooldown is refused.
