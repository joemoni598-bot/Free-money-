# ESCAPE THE FLOOR: System Architecture

## Principles

1. **The server owns everything.** Clients send *intents* ("pick up egg 42", "I'm at the exit"). The server
   decides results for Cash, eggs, creatures, hatches, mutations, damage, thefts and rewards.
2. **One service per system.** No duplicate logic. Services talk to each other through module APIs and `Signal`s.
3. **Content is data.** Floors, eggs, creatures and upgrades live in `ReplicatedStorage/Shared/Content`.
   Adding a creature means adding a table row, not writing code.
4. **Every remote is declared once** in `Remotes.luau` with an argument schema. `RemoteGuard`
   checks types and ranges and rate-limits each player.

## Folder structure (Rojo → Studio)

```
escape-the-floor/
├── default.project.json
├── tools/build_place.py              builds build/EscapeTheFloor.rbxlx (no Rojo needed)
└── src/
    ├── ReplicatedStorage/Shared/
    │   ├── Config.luau               game-wide tunables (server size, timers, base layout, colors)
    │   ├── Remotes.luau              network registry with argument schemas
    │   ├── Signal.luau
    │   ├── Format.luau               number formatting ($1.2K, 3m 20s)
    │   └── Content/                  (Phase 3+) data-only catalogs
    │       ├── Floors.luau           floor list, depth bands, weights, modifiers
    │       ├── Eggs.luau             egg types, weights, looks, creature pools + odds
    │       ├── Creatures.luau        roster: name, rarity, income, model id, description
    │       ├── Mutations.luau
    │       └── Upgrades.luau
    ├── ServerScriptService/Server/
    │   ├── Main.server.luau          boots services in order (Init, then Start)
    │   ├── Services/
    │   │   ├── RemoteGuard.luau      ✅ validation, rate limits, kicks for abuse
    │   │   ├── DataService.luau      ✅ session-locked profiles, autosave, BindToClose
    │   │   ├── PolicyGate.luau       ✅ PolicyService cache
    │   │   ├── LobbyService.luau     ✅ P1 builds the lobby, lighting and spawn
    │   │   ├── BaseService.luau      ✅ P1 base assignment, signs, home teleport, Cash Pad
    │   │   ├── EconomyService.luau   ✅ P1 Cash add/spend, leaderstats, client sync
    │   │   ├── ElevatorService.luau     P2 boarding, countdown, ride, run party
    │   │   ├── RunManager.luau          P3 run state per party: depth, Go Deeper / Go Home
    │   │   ├── FloorService.luau        P3 picks, builds, ticks and cleans up floor modules
    │   │   ├── EggService.luau          P4 spawns, pickup, drop, carry, extraction
    │   │   ├── IncubatorService.luau    P5 incubation timers
    │   │   ├── HatchService.luau        P5 weighted RNG and mutations (the only place randomness happens)
    │   │   ├── CreatureService.luau     P6 inventory, display pads, models
    │   │   ├── IndexService.luau        P6 discoveries and milestones
    │   │   ├── UpgradeService.luau      P7
    │   │   ├── StealService.luau        P8 break-in, escrow, carry, rules
    │   │   ├── SecurityService.luau     P8 doors, alarms, traps
    │   │   ├── CombatService.luau       P9 hit validation, health, knockouts
    │   │   ├── BossService.luau         P9
    │   │   └── LeaderboardService.luau  P10
    │   └── Floors/                   P3+: one ModuleScript per floor (LavaRise, LaserHall, …)
    ├── ServerStorage/Assets/         models: Elevator, Floors/*, Eggs/*, Creatures/*
    └── StarterPlayer/StarterPlayerScripts/Client/
        ├── Main.client.luau
        ├── UI/Theme.luau             ✅ scale-based widgets for mobile, PC and console
        └── Controllers/
            ├── HudController.luau    ✅ P1 Cash, depth, toasts, action bar
            ├── BaseController.luau   ✅ P1 Home button, base arrow
            ├── ElevatorController       P2 countdown, ride FX, floor reveal
            ├── FloorController          P3 timers, warnings, Exit Lift choice
            ├── CarryController          P4
            ├── HatchController          P5 reveal sequence
            ├── IndexController          P6
            └── StealController          P8
```

## Dependency map

```
RemoteGuard ─┬─► DataService ─► EconomyService ─┬─► BaseService ─► CreatureService ─► StealService
             │                                  │                       ▲    ▲              ▲
PolicyGate   │                                  │                       │    │         SecurityService
             │                                  ▼                       │  IndexService
LobbyService ┴─► ElevatorService ─► RunManager ─► FloorService ─► EggService ─► IncubatorService ─► HatchService
                                                     │    ▲
                                                     ▼    │
                                         CombatService, BossService
```

Build order follows the arrows, and each phase only needs the phases to its left.

## Player data schema (v1)

```lua
{
  Version = 1,
  Cash = 0,
  StoredCash = 0,           -- income waiting at the Cash Pad
  LastIncomeAt = 0,         -- unix time, for offline income (capped)
  Stats = { FloorsEscaped, DeepestDepth, EggsFound, Hatches, Steals, TimesStolenFrom, PlaySeconds },
  Eggs = { [uid] = { Type, FoundAt } },                       -- secured, waiting for an incubator
  Incubators = { [slot] = { EggUid, Type, StartedAt, Duration } },
  Creatures = { [uid] = { Id, Mutation?, Pad?, HatchedAt, Vaulted? } },
  Index = { [creatureId] = { Count, Mutations = { [name] = true } } },
  Base = { Level = 1, Theme = "Default", Security = { Lock = 1, Alarm = 0, Cameras = 0, Traps = 0 } },
  Upgrades = { Carry = 2, IncubatorSpeed = 0 },
  Cosmetics = {}, Achievements = {}, Daily = {}, ProcessedReceipts = {},
  TutorialDone = false, FirstJoin = 0,
}
```

## Where floors live

Floors are built **in the same server**, far below the lobby (Y = −1000, one slot per active run).
They are not separate places, for three reasons:
- bases, stealing and the lobby stay live while you're on a floor
- there are no teleport loading screens
- the run's state stays in one server, so it can't be duplicated between servers

`StreamingEnabled` is on. The server calls `player:RequestStreamAroundAsync(floorSpawn)` before it moves players.

## Security checklist (applies to every phase)

| Threat | Defense |
|---|---|
| Remote spam / bad types | RemoteGuard schema checks and token buckets, kick after repeated violations |
| Teleporting to eggs or exits | The server checks distance from the root part to the target, and ignores the client's own position claims |
| Egg / creature duplication | Each item has one UID and one owner field. Transfers happen in one synchronous server step. Steals use escrow. |
| Fake hatch results | RNG runs only in HatchService. The client receives the result. |
| Speed hacks while carrying | The server checks distance travelled per second during a carry and drops the egg if it's impossible |
| Data loss on server hop | Session lock on load, UpdateAsync saves, BindToClose |
| Stealing from someone who left | Their base is removed when they leave, and escrow returns the creature |

## Technical risks

| Risk | Impact | Mitigation |
|---|---|---|
| Floor building lag (many parts) | Hitches on mobile | Prebuilt floor models in ServerStorage, cloned (not built part by part). Under 3k parts per floor. Streaming. |
| Physics-heavy hazards | Server CPU | Hazards are anchored parts moved with TweenService or `PivotTo` on Heartbeat. No unanchored physics hazards. |
| Players lagging behind during the ride | Players arrive late | The run waits for a stream request before the doors open, with a 5 s cap |
| Steal disconnect edge cases | Lost or duplicated creatures | Escrow plus a save of both profiles after each transfer |
| DataStore budget with 8 players | Throttling | Saves every 120 s and on events; leaderboard writes batched |
| Many creatures on display | Rendering cost | Low-poly models, shared animations, only within 120 studs |

## Balance risks

| Risk | Mitigation |
|---|---|
| Stealing feels unfair | Protection timers, Vaulted top 3, caps per victim, alarm, snap-back on tag |
| Idle income beats playing | Pad cap; floors give the eggs that matter |
| Early floors become pointless | Index completion needs Basic and Forest creatures and mutations |
| PvP floors dominated by veterans | Temporary items only, the same HP for everyone, and only carried eggs at risk |
| Endless Go Deeper with no risk | Collapse timers get shorter and eggs slow you down, so greed costs time |
