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

## Later phases (summary)
- **Elevator:** 8 players board, the 9th is refused; leaving mid-countdown frees the spot; a disconnect mid-ride is cleaned up.
- **Eggs:** two players grab the same egg in the same frame and only one gets it. Teleporting to an egg (client-side move) is rejected.
- **Hatch:** 10,000 simulated rolls in the command bar land within ±1% of the configured odds.
- **Steal:** the thief disconnects mid-carry and the creature returns. The victim leaves mid-steal and the creature returns. The same victim within the cooldown is refused.
