# MY LUCKY DAY: Policy Compliance Review

Checked against Roblox's published rules as of December 2026. **Before publishing, re-check the
live Community Standards and the Experience Guidelines questionnaire.** Roblox changes these pages, and
this document is a design review, not legal advice.

## The rule that shapes this game

Roblox's Rules of Conduct / Community Standards say:

> "we allow unplayable gambling content, such as references to gambling and related imagery.
> However, we prohibit both **simulated** and actual gambling activities on the platform."

Roblox announced the ban on simulated gambling in 2023, with enforcement from September 2023. The ban
applies **even when nothing is wagered** and **even in 17+ experiences**. Roblox has taken moderation
action against free-to-play slot and blackjack experiences. Non-casino games of luck, such as bingo
or arcade-style games, are still allowed. Paid random items, such as eggs and loot boxes, are covered by a
separate policy on paid random items, not the gambling policy.

**Consequence:** removing bets does **not** make playable blackjack, slots or roulette compliant.
"Score-based 21", "free slots" and "prediction roulette" are still simulated casino games. Renaming
them, for example calling Blackjack "Twenty-One" or the chips "points", would be disguising a
prohibited mechanic. The original brief forbids that, so this project does not do it.

## Feature-by-feature verdicts

| Requested feature | Verdict | Why | Compliant replacement (built in this project) |
|---|---|---|---|
| Casino-themed world: neon, gold, chandeliers, card and chip **decor** | ✅ Allowed | "Unplayable gambling content / imagery" is permitted. Disclose it in the Experience Questionnaire. | Kept as decoration. Decor is non-interactive: no playable tables, levers or wheels. |
| Blackjack (hit/stand vs dealer, score-based) | ❌ **Simulated gambling** | It is a casino card game, even with no bet. | **Dealer's Challenge – Card Sums**: every card is face-up and all players at the table see the same cards. Players race to pick cards that add up to a shown target (it changes each round, 15–45). The score is based on speed and accuracy. There are no hidden draws and no house opponent. The dealer NPC is the host and animator. |
| Slot machines (random reels, high scores) | ❌ **Simulated gambling** | A random-outcome reel machine is a slot machine, payout or not. | **Reel Rush**: an arcade **timing** cabinet. The reels spin at fixed, visible speeds and the player stops each reel with a tap. Results depend only on timing, and the server checks them. No lever, coin slot, "jackpot", 7/BAR/cherry symbols or random weighting. Cabinet skins stay as cosmetics. |
| Roulette prediction rounds | ❌ **Simulated gambling** | Predicting a random casino wheel is roulette without the bet. | **Orbit Drop**: a multiplayer physics **skill** game. Each player sets the angle and power of a launch onto a rotating ring, and the scoring zones move in a visible, deterministic pattern. Score comes from aim, not from guessing a random result. No red/black/number layout. |
| Pet eggs (fixed price, random pets) | ⚠️ Allowed with conditions | Random items are allowed. If eggs can be reached with **Robux**, directly or through currency bought with Robux, they become **paid random items**: odds must be shown, and some regions restrict them. | Eggs cost **Glow only**. Glow is earned by playing and is **never sold for Robux**. Odds are shown on every egg before purchase anyway, and the server and client read the same odds table. The `PolicyService` check is wired in for the future. |
| Pet leveling and evolution | ✅ Allowed | Deterministic progression | Evolution uses fixed, shown recipes (for example 5 duplicates → evolved). Nothing random. |
| VIP membership, outfits, effects, machine skins, pet cosmetics, room decor | ✅ Allowed | Cosmetics sold directly | Sold as Game Passes or Developer Products. **Nothing sold for Robux is random.** |
| Private rooms for friends | ✅ Allowed | Uses Roblox private / reserved servers | `TeleportService:ReserveServer`, plus Roblox's own private servers. |
| Leaderboards (global, friends, weekly) | ✅ Allowed | Scores from skill games | OrderedDataStore with weekly keys |
| Daily challenges and login rewards | ✅ Allowed | Fixed rewards | Fixed reward ladder. **No "daily spin wheel"**, which would bring the casino-wheel problem back. |
| Currency name | ⚠️ Watch wording | Chips or coins can read as casino money | Currency is **Glow ✦**. The UI never says "bet", "wager", "jackpot", "payout", "odds to win", "house" or "cash out". |

## Remaining risk and how we reduce it

1. **Theme risk.** A luxury casino setting is allowed as imagery. A moderator could still read a neon
   room full of card tables as casino gameplay. Mitigation: playable attractions are styled as an
   **arcade lounge** (cabinets, puzzle tables, a physics ring), and casino imagery stays in the
   décor. In the Experience Questionnaire, answer the gambling-imagery questions honestly.
2. **Name.** "MY LUCKY DAY" is a general phrase and fine to use. Don't add taglines such as
   "Win big" or "Try your luck at the tables".
3. **Paid random items.** If you ever sell Glow for Robux, or sell eggs or "luck boosts" for Robux:
   - show odds on every purchase screen (already done),
   - call `PolicyService:GetPolicyInfoForPlayerAsync(player).ArePaidRandomItemsRestricted` and hide
     the paid path where it returns true. `PolicyGate.luau` already does this.
   - **Recommendation: don't.** Sell cosmetics only.
4. **Age and content maturity.** Fill out the Maturity & Compliance questionnaire in Creator Hub.
   Gambling imagery can affect the rating.

## Sources

- [Roblox Rules of Conduct](https://en.help.roblox.com/hc/en-us/articles/203313410-Roblox-Rules-of-Conduct)
- [Roblox Community Standards](https://about.roblox.com/en-au/community-standards)
- [DevForum – Clarification on "Unplayable Gambling Content"](https://devforum.roblox.com/t/clarification-on-unplayable-gambling-content-in-roblox-community-standards/4167854)
- [DevForum – Playable/unplayable gambling in 17+ experiences](https://devforum.roblox.com/t/clarity-around-playableunplayable-gambling-in-17-experiences/3097203)
- [DevForum – Free to play slot machines allowed?](https://devforum.roblox.com/t/free-to-play-slot-machines-allowed/3909513)
- [DevForum – Are roulettes allowed?](https://devforum.roblox.com/t/are-roulettes-the-casino-ones-allowed-on-roblox/3229821)
