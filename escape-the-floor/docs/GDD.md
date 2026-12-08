# ESCAPE THE FLOOR: Game Design Document

**Genre:** multiplayer elevator escape, egg hunting, creature collecting, base defense and stealing
**Platform:** Roblox (mobile first, plus PC and console) · **Server size:** 8 players · **Session target:** 20–40 min

## 1. One-line pitch

> Ride a mysterious elevator to a random floor. **Escape before it collapses**, and grab every egg
> you dare on the way out. Hatch what you rescued, show it off in your base, and guard it from
> thieves.

## 2. Identity: "Escape the Floor"

Every floor is an **escape**. When the elevator doors open, a collapse timer starts. Lava rises,
platforms drop, lights die, or a boss wakes up. Somewhere on the floor is the **EXIT LIFT**.
Escaping is the goal. Eggs are the greed.

- **Escape with eggs:** you keep them, but they're "carried, not secured" until you go home.
- **Fail to escape** (timer runs out or you're knocked out): you're pulled back to the lobby, and the eggs you were carrying **drop on the floor**. Your collection and base are **never** at risk.
- **At the Exit Lift, each escaped player chooses one of two:**
  - **GO HOME:** secure your eggs and return to the lobby.
  - **GO DEEPER:** ride down to a harder floor with better eggs, but you carry everything you hold into it.

This one rule answers every question in the vision:

| Question | Answer |
|---|---|
| What is on the next floor? | Random floor and a random modifier, announced when the doors open |
| Is there a rare egg here? | Hidden spawns, secret rooms, boss drops |
| Should I risk going further? | Go Deeper vs Go Home at every Exit Lift |
| Can I escape with this egg? | Heavy eggs slow you, and the collapse timer is running |
| What will hatch? | Server-side weighted RNG, with the odds shown on every egg |
| Can I steal it? | Base raids while owners are out on floors |

## 3. Core loop

```
 LOBBY ──► ELEVATOR (countdown, up to 8) ──► FLOOR N: escape + grab eggs
   ▲                                              │
   │                                  escaped?  ──┴── failed → lobby, carried eggs dropped
   │                                      │
   │                 ┌──── GO DEEPER ◄────┤ (Exit Lift choice)
   │                 ▼                    │
   │            FLOOR N+1 (harder)      GO HOME
   │                                      │
   └── BASE: incubate → hatch (RNG + mutations) → display → earn Cash → upgrade
                         ▲                                         │
                         └──── raid other bases / defend yours ◄───┘
```

Run depth: a run starts at **Depth 1**. Each Go Deeper adds +1 depth. Depth sets difficulty and egg tables.
**The deepest depth you've escaped is your main bragging stat.**

## 4. The elevator

- One shared **Lobby Elevator** for up to 8 players. Anyone inside when the doors close goes on the run.
- **Countdown:** 20 s, cut to 5 s once 4 or more players are inside. The doors close with a warning chime.
- **Ride:** about 6 s with flickering lights, shaking and a floor counter that spins down. Then the name of the floor is revealed, for example **"FLOOR 7 · THE MOLTEN WORKS ⚠"**.
- **Danger floors** get a red warning screen with the modifier, for example "Lights Out" or "Heavy Gravity".
- **Exit Lift:** a smaller lift on every floor. It opens when the floor's exit condition is met: reach it, beat the boss, or survive the timer.
- **Recovery:** a player who leaves the game or falls out of the map is handled by the server. The run continues for everyone else.
- **Customization (cosmetic):** interior skins, floor-counter styles and door chimes.

**Identity:** a brass-and-velvet Art Deco cab with a glowing green floor dial that spins to "?", and an "EXIT" sign that flickers above the doors. It's recognizable from a thumbnail.

## 5. Floors

Each floor is a **module** that provides `Build`, `Start`, `Tick`, `ExitCondition` and `Cleanup`.
A floor is picked by depth band, weighted, and never the same floor twice in a row.

| Category | Depth | Examples | Exit condition |
|---|---|---|---|
| Obstacle | 1+ | Lava Rise, Vanishing Tiles, Laser Hall, Spinner Gauntlet, Collapsing Bridge, Flood Room, Moving Walls, Lights Out | Reach the Exit Lift before the timer ends |
| PvP | 3+ | Egg Brawl (limited eggs, temporary bats), Capture the Egg, Last One Standing | Survive or win, then reach the Exit Lift |
| Boss | 5, 10, 15… | Forest Guardian, Magma Titan, Frost Wyrm, Shadow Warden, Clockwork Colossus | Defeat the boss as a team |
| Secret | Rare roll (3%) | Abandoned Lab, Hidden Vault, Whispering Grove, Sunken Temple, Egg Chamber, Celestial Rift | Find the hidden exit |

**Difficulty scaling**
- Each depth band (1–4, 5–9, 10–14, 15+) unlocks **new mechanics**, not just faster ones. Examples: Lava Rise adds moving platforms at band 2 and falling debris at band 3.
- Deeper floors also mean less time, more hazards and stronger bosses.
- **Floor modifiers** start at depth 4, at a 30% chance: Lights Out, Low Gravity, Heavy Gravity, Double Eggs, Hunters (roaming enemies).

## 6. Eggs (earned only, never sold)

There is **no egg shop**. Eggs can't be bought with Cash, Robux or anything else.

| Egg | Found on | Depth | Look |
|---|---|---|---|
| Basic | Any floor | 1+ | Cream with green clover spots |
| Forest | Grove, vine and Forest Guardian floors | 2+ | Moss-wrapped, with leaves drifting off it |
| Ice | Frost floors, Frost Wyrm | 4+ | Translucent blue, frost particles |
| Lava | Molten floors, Magma Titan | 4+ | Cracked black shell with glowing orange seams |
| Golden | Hidden spots on any floor (rare), Hidden Vault | 6+ | Mirror gold with sparkles |
| Shadow | Lights Out floors, Shadow Warden | 8+ | Black with a purple glow that pulses |
| Celestial | Celestial Rift (secret), depth 15 or deeper | 12+ | Starfield inside, with a halo ring |

**Ways to find eggs:** visible spawns, hidden spawns (behind breakable walls, on hard-to-reach ledges), challenge rewards, boss drops, secret rooms and Double Eggs floors.

**Shared eggs:** on PvP floors there are fewer eggs than players, so players race for them.

**Every egg has a pickup ceremony:** a beam of light, a rarity-colored pop and a sound. Rare eggs also get a callout to everyone on the floor, for example "⚡ Sam found a GOLDEN EGG!".

## 7. Carrying and escape

- Eggs attach to the character's back (one egg) or are held in the hands (heavy eggs).
- **Carry capacity:** starts at 2 and can be upgraded to 6.
- **Weight:** Basic eggs weigh 1, Celestial eggs 3. Movement speed is `16 − 1.2 × totalWeight`, never below 10.
- Press **Drop** (or get hit on a PvP floor) to drop your top egg.
- **Dropped eggs:** anyone can pick them up after 1.5 s. Unclaimed eggs vanish when the floor ends.
- **The server owns every egg.** It checks the egg's state, that the player is close enough, the carry limit and pickup cooldowns. Eggs can't be duplicated: each egg has one UID and one holder.

## 8. Hatching (weighted RNG, on the server)

- Secured eggs go to the **Egg Shelf**. Place an egg in an **Incubator** to start a timer: Basic 60 s, Celestial 30 min. Incubator upgrades make it faster.
- The hatch result is rolled **on the server, at the moment of hatching**, using `Random.new()`. The client only sees the result.
- **Odds are shown on every egg tooltip and on every incubator.** Players can see exactly what can hatch.
- **Reveal sequence:** shake → cracks → light burst in the rarity color → creature turns to face the camera → rarity banner. Rarities from Legendary up get an announcement to the whole server.

Example pool, Forest Egg (starting balance):

| Creature | Rarity | Chance |
|---|---|---|
| Moss Blob | Common | 50% |
| Shroom Pal | Uncommon | 30% |
| Thornback | Rare | 15% |
| Elder Barkling | Legendary | 4.5% |
| Whisper Spirit | Secret | 0.5% |

## 9. Creatures

**Eight rarity tiers**, each with a color and an income multiplier:

| Tier | Color | Base income range |
|---|---|---|
| Common | Grey | $1–3 per second |
| Uncommon | Green | $4–8 |
| Rare | Blue | $10–20 |
| Epic | Purple | $25–50 |
| Legendary | Gold | $60–120 |
| Mythic | Red | $150–300 |
| Secret | Black and white | $400–800 |
| Celestial | Rainbow | $1,000+ |

The launch roster has **35 original creatures**, 5 per egg. Each has a name, a model, idle and interaction animations, income, an origin egg and a description for the Index.

Examples: Moss Blob, Toastie (a lava slime shaped like toast), Frostbit, Grumblecap, Puddle Ducky, Gloomwing, Starwhale.

## 10. Mutations

These are rolled separately on hatch. Only one mutation per creature.

| Mutation | Chance | Income | Visual |
|---|---|---|---|
| Golden | 4% | ×2 | Gold material and sparkles |
| Frozen | 2% | ×2.5 | Ice shell and frost mist |
| Shadow | 1% | ×3 | Black silhouette with purple eyes and a smoke trail |
| Rainbow | 0.3% | ×5 | Shifting hue and a rainbow aura |

Mutations also show on the creature's label, are tracked separately in the Index, and get a special hatch animation.

## 11. Bases

- **8 bases** in a ring around the central lobby elevator, one per player. The server assigns them.
- **A base contains:**
  - display pads (8 at the start, up to 30)
  - incubators (2 at the start, up to 6)
  - an Egg Shelf
  - a **Cash Pad** (step on it to collect income)
  - a security door
  - an upgrade terminal
  - a sign with the owner's name
- **Income** builds up in the base (up to 2 h offline) and is collected at the Cash Pad. Players have to come home, which gives others a chance to raid.
- **Base levels (1–10):** each level adds pads and incubators and gives a visual upgrade, from a plain concrete pad to a marble-and-neon showroom.

## 12. Stealing

- **Break in:** the security door has a lock level (L1–L5). Picking the lock is a short **skill challenge** at the door: a 3–8 s timing minigame that gets harder at higher lock levels. You can also hit the door with a temporary floor item.
- **Steal:** grab an eligible creature from a pad. You **carry it like an egg** (slowed) back to your own base's pad.
- **Defense:**
  - **Alarm:** alerts the owner wherever they are.
  - **Cameras:** show who is inside.
  - **Traps:** slow or knock back the thief.
  - **Laser Grid:** a timed wall.
- **If the owner tags the thief, or the thief is knocked out,** the creature snaps back to its pad.
- **Fairness rules:**

| Rule | Value |
|---|---|
| New creature protection | 10 minutes after hatching |
| Base lockdown after a theft | 3 minutes (victim's base) |
| Same victim cooldown per thief | 15 minutes |
| Max thefts from one victim per hour | 2 |
| Always-safe creatures | Your 3 most valuable are **Vaulted** (cannot be stolen) |
| New players | 30-minute shield; can't steal or be stolen from |
| Owner online | Bases can only be raided while their owner is in the server |

- **No duplication:** while a creature is being stolen it is in **escrow**. It belongs to neither player until the thief places it on their pad. If the thief disconnects or is tagged, it goes back to the victim.

## 13. Combat

- **Monster combat (boss floors):** bosses have phases, telegraphed attacks (ground slams, beams, adds), a shared health bar and team rewards for everyone who dealt damage.
- **Player combat (PvP floors only):**
  - temporary items picked up on the floor: Bonk Bat, Bubble Shield, Dash Boots
  - 100 HP, and a knock-out drops your carried eggs (never your collection)
  - hits are checked on the server (range, cooldown, line of sight)

  Nothing permanent changes PvP strength.

## 14. Economy

**Cash sources:**
- creature income (main source)
- escape bonuses (depth × $50, with more for being first out)
- boss rewards, achievements and Index milestones

**Cash sinks:**
- base levels
- carry capacity, incubator speed, security, elevator skins and base decor

| Upgrade | Levels | Cost curve |
|---|---|---|
| Base Level | 10 | $500 × 3^(level−1) |
| Carry Capacity | 2→6 | $1k, $8k, $50k, $250k |
| Incubator Speed | 5 | −10% time per level, $2k × 4^level |
| Door Lock | L1→L5 | $1k × 5^level |

**Anti-inflation:**
- income is capped by display pads
- upgrade costs grow faster than income
- deeper eggs are what really move progress, so playing floors always beats idling
- early floors still drop eggs that complete the Index, so they never become irrelevant

## 15. Index

- A grid of every creature, with silhouettes for ones not yet found.
- Each entry shows rarity, origin egg, odds, mutation badges (4 per creature) and times hatched.
- Shows completion % per egg and overall.
- **Milestones** at 25%, 50%, 75% and 100% per egg give Cash, titles and an egg-themed nameplate cosmetic.

## 16. Retention

- **Daily:** 3 challenges from a pool, for example "Escape depth 5" or "Hatch an Ice Egg".
- **Weekly:** competitions such as the Deepest Escape board.
- **Rotations:** a **Featured Floor** every hour, with double egg chance.
- **Limited events:** for example Shadow Week or the Celestial Eclipse.
- **Content:** a new egg with its creatures every content update.
- **Friends:**
  - party up so you board the elevator together
  - +10% escape bonus when you escape with friends

## 17. Monetization (cosmetic and fair)

- **For sale:**
  - Elevator skins
  - base decor and themes
  - display-pad effects
  - name tags and emotes
  - hatch animations
  - trails
  - a VIP lounge (cosmetic area plus a VIP tag)
  - extra cosmetic presets
- **Never sold:** eggs, hatch speed, luck, odds, creatures, Cash, security or anything else that affects PvP.

## 18. Compliance

See [COMPLIANCE.md](COMPLIANCE.md). In short:
- no gambling theme
- no paid random items
- odds shown anyway
- stealing is limited so no one can lose their collection
