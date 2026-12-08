# MY LUCKY DAY: Development Roadmap

A luxury neon **arcade lounge** with a casino-inspired look, built for Roblox. Read
[COMPLIANCE.md](COMPLIANCE.md) first. It explains why the three casino attractions are rebuilt as
skill games. The rebuild keeps the dealer, the cards, the reels and the wheel, and removes the
simulated gambling.

## Art direction

| Token | Value | Use |
|---|---|---|
| Void Black | `#0B0812` | Floors, UI backdrops |
| Neon Purple | `#9B30FF` | Primary glow, signage |
| Lux Gold | `#F5C542` | Trim, Glow currency, VIP |
| Electric Blue | `#22B8FF` | Interactables, highlights |
| Soft White | `#F3EEFF` | Text |

- Floors: dark glossy material (`SmoothPlastic` with Reflectance 0.15) with `Neon` inlay strips animated by `TweenService`.
- Lighting: `Lighting.Technology = Future`, plus `Bloom` (Intensity 0.6), `ColorCorrection` (Saturation 0.15) and `Atmosphere` with a purple haze.
- Signage: `SurfaceGui` signs with a pulsing `UIGradient` offset.
- Sound: low lounge music bed, UI "tick" on hover, rising synth arps on good scores. No coin-drop or jackpot sounds.

## World layout (16-player public server)

```
                [ VIP Sky Lounge ]  (Game Pass door)
                        |
[ Pet Atrium ] — [ Grand Lobby / Spawn ] — [ Reel Rush Arcade Row ]
                        |
[ Dealer's Challenge Hall ] — [ Orbit Drop Dome ] — [ Private Room Portals ]
```

## Phases

| Phase | Systems | Status |
|---|---|---|
| **0. Foundation** | Rojo layout, `Config`, `Remotes` registry with server-side validation and rate limits, session-locked `DataService`, `PolicyGate` | ✅ Implemented |
| **1. Progression core** | Glow currency, XP / Reputation levels, leaderstats, HUD | ✅ Implemented |
| **2. Reel Rush** (slot replacement) | Server-timed reels, tap-to-stop, accuracy scoring, cabinet prompts, client UI, weekly high scores | ✅ Implemented |
| **3. Leaderboards** | Global all-time, weekly (keyed by ISO week), friends (filters the global page by `IsFriendsWith`), physical SurfaceGui boards | ✅ Implemented |
| 4. Dealer's Challenge (blackjack replacement) | Table seats, `TableService` matchmaking, shared face-up card pool, sum-target rounds, dealer NPC animations (deal, gesture, reaction) | Next |
| 5. Orbit Drop (roulette replacement) | Rotating ring with deterministic zone pattern, aim UI, server-simulated trajectory, multiplayer rounds | Planned |
| 6. Pets | Egg shop (Glow only) with odds shown, weighted roll on the server, index, follow (`AlignPosition` / `AlignOrientation`), level and evolution | Planned |
| 7. Social | Profiles card, private rooms (`ReserveServer` and access codes), friend joins, VIP lounge | Planned |
| 8. Live ops | Daily challenges, weekly competitions, achievements, badges | Planned |
| 9. Monetization | VIP pass, cosmetics shop (outfits, trails, auras, cabinet skins, pet hats, room decor), `ProcessReceipt` with idempotent receipts | Planned |
| 10. Polish | Mobile layout pass, `StreamingEnabled`, LOD on neon parts, sound mix, analytics funnels | Planned |

## Architecture

```
my-lucky-day/
├── default.project.json             Rojo project → maps src/ into the DataModel
└── src/
    ├── ReplicatedStorage/Shared/    (ReplicatedStorage.Shared)
    │   ├── Config.luau              all tunables, colors, level curve, game rules
    │   ├── Remotes.luau             single source of remote names and argument schemas
    │   ├── ReelMath.luau            pure, deterministic reel math used by client and server
    │   └── Signal.luau              tiny event utility
    ├── ServerScriptService/Server/
    │   ├── Main.server.luau         boots services in order
    │   └── Services/
    │       ├── DataService.luau         session-locked profiles, autosave, BindToClose
    │       ├── RemoteGuard.luau         type checks, rate limits, anti-spam
    │       ├── PolicyGate.luau          PolicyService cache (paid random items etc.)
    │       ├── ProgressionService.luau  Glow, XP, levels, leaderstats
    │       ├── LeaderboardService.luau  ordered stores, weekly keys, boards
    │       ├── ReelRushService.luau     the Reel Rush game, run by the server
    │       └── WorldService.luau        lighting and placeholder cabinets for empty places
    └── StarterPlayer/StarterPlayerScripts/Client/
        ├── Main.client.luau
        ├── UI/Theme.luau            shared UI builders (scale-based, mobile-safe)
        └── Controllers/
            ├── HudController.luau
            ├── ReelRushController.luau
            └── LeaderboardController.luau
```

### Security model

1. **The server owns everything.** Clients send *intents* ("stop reel 2", "open board"), never
   results ("I scored 950"). The server computes every score, reward and balance.
2. **Every remote is declared once** in `Remotes.luau` with an argument schema. `RemoteGuard` rejects
   wrong types, NaN or inf numbers, oversized strings and out-of-range indices before any handler runs.
3. **Per-player token-bucket rate limits** on each remote. Repeated violations are logged, and above a threshold the player is kicked.
4. **Time is server-authoritative.** Reel Rush uses `workspace:GetServerTimeNow()` on both sides.
   A client's claimed stop time is accepted only inside `[serverNow − maxLag, serverNow]`, where maxLag is capped at 250 ms, so a client can't stop the reel in the future.
5. **DataStore** writes go through `UpdateAsync` with a session lock and retries with backoff.
   Saves on leave, every 120 s, and in `BindToClose`.

### Mobile and PC

- All UI uses Scale sizing with `UIAspectRatioConstraint`, `UITextSizeConstraint` and tap targets of
  48 px or more. Safe areas are respected through `ScreenGui.ScreenInsets = DeviceSafeInsets`.
- Reel Rush accepts tap, click, Space, and ButtonA on a gamepad.
- Neon lights are animated with a few `TweenService` tweens on shared parts, not per-frame loops.
  Turn on `StreamingEnabled` for the large world.

## Monetization plan (all cosmetic, nothing random for Robux)

| Product | Type | Notes |
|---|---|---|
| VIP Membership | Game Pass | Sky Lounge access, gold name tag, +10% **Glow from play** (not purchasable Glow), VIP-only cabinet skin |
| Dealer Outfits | Developer Product / Avatar shop | Tuxedo, neon vest, gold bow tie |
| Aura & Trail FX | Developer Product | "Neon Halo", "Gold Dust", "Electric Steps" |
| Cabinet Skins | Developer Product | Applies to Reel Rush cabinets you play on |
| Pet Cosmetics | Developer Product | Hats, glows, name plates |
| Private Room Decor | Developer Product | Wall art, lighting kits, furniture |

**Never sold for Robux:** Glow, eggs, "luck" boosts, extra rolls.
