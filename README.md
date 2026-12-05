# Kalshi Brain // KXBTC15M

A rebuild of the system in the video: a **read-only data recorder and live dashboard**
for Kalshi's 15-minute "Bitcoin up or down" markets (series `KXBTC15M`), with an
Obsidian vault that gets one note per window.

It places no orders and needs no API key or account. Every request is a public,
unauthenticated GET to Kalshi, Coinbase, Kraken and Bitstamp.

![Dashboard (demo mode, simulated data)](docs/dashboard-demo.jpg)

## What the video shows (and what it doesn't)

The dashboard in the video labels itself **"Phase 1 · Data recorder · Read-only · No orders"**.
Its scoreboard shows Up winning 47.1% of windows (coin flip = 50%) and says
*"A full week recorded. Ready for Phase 2: model + backtest."* In other words, the original
system has **no trading model yet**. It only records data, and that is what this repo
rebuilds, panel for panel.

The video also shows a Coinbase list of incoming USDC/SOL transfers. Nothing on screen links
those to this dashboard, and a recorder that places no orders can't earn anything. Treat that
part as unrelated.

This repo also adds the Phase 2 step the original was heading toward. It
[searches 63 days of real market history for an edge](#looking-for-an-edge), scored after fees
on days the rules never saw, and paper-trades the best rule live. **The answer so far is no
edge**: the market's own price is the best forecaster, and the only "edge" found was betting on
Bitcoin's downtrend continuing.

## Quick start

You need Python 3.10 or newer. There are no third-party packages; on Windows, `tzdata`
supplies the US/Eastern time zone.

```bash
pip install -r requirements.txt          # only installs tzdata, and only on Windows
python recorder.py --open                # record live data + open the dashboard
```

On Windows you can also double-click `start_recorder.bat`. To try it first with simulated data, double-click `start_demo.bat`.

The dashboard runs at <http://127.0.0.1:8787>, on your machine only. Leave the recorder running.
The goal on the dashboard is 7 days (672 windows), so turn off sleep on that computer.

| Command | What it does |
|---|---|
| `python recorder.py --lan` | Also let your phone open the dashboard with an access code (see [On your phone](#on-your-phone)) |
| `python research.py --download 60` | Download about 60 days of real market history and look for an edge (see [Looking for an edge](#looking-for-an-edge)) |
| `python edges.py` | After about a week of recording: final-minute analyzer + lag meter (see [below](#final-minute-analyzer-and-lag-meter)) |
| `python recorder.py --demo --open` | Preview the dashboard with a week of **simulated** data (clearly badged, kept in `data/demo/`) |
| `python recorder.py --backfill 7` | Before recording, import the last 7 days of official Kalshi results. These have no stand-in or quote data, so they fill the history panels but not the stand-in stats |
| `python recorder.py --dashboard-only` | Serve the dashboard from existing data without recording |
| `python recorder.py --no-dashboard` | Record only |
| `python backtest.py` | Phase 2: replay recorded data and look for an edge after fees |
| `python obsidian.py check` | Check that the Obsidian CLI can reach the vault (see [Obsidian CLI](#obsidian-cli)) |
| `python -m unittest discover -s tests` | Run the tests |

Data lives in `./data` (change it with `--data-dir`):

- `data/kalshi_brain.db`: SQLite, with one row per sample (`ticks`) and one per window (`windows`). It grows by about 40 MB per week.
- `data/vault/`: open this folder in Obsidian (*Open folder as vault*). It holds `Windows/2026-11-17 0000.md` (one note per window), `Days/2026-11-17.md`, and the hub notes `Up`, `Down`, `KXBTC15M` and `Recorder`. Anything you write **below the marker line** in a generated note is kept when the recorder updates it. Your own notes show up on the dashboard as "Your notes".

### Obsidian CLI

`obsidian.py` drives the vault through the official Obsidian command-line interface. It needs
Obsidian 1.12 or newer **running on the same computer**, with *Settings → General → Command line
interface* turned on, and `data/vault` opened once with *Open folder as vault*. The recorder
doesn't need any of this; it keeps writing plain files either way.

| Command | What it does |
|---|---|
| `python obsidian.py check` | Finds the CLI, checks that Obsidian answers and that it can read the vault |
| `python obsidian.py open` | Opens today's day note in Obsidian (`open latest` for the newest window, or `open "Windows/2026-12-05 0930"`) |
| `python obsidian.py journal "skipped 9:30, spread too wide"` | Adds a timestamped line to today's day note, below the marker line so the recorder keeps it |
| `python obsidian.py search "NO - stand-in missed"` | Searches the vault |
| `python obsidian.py report` | Saves `research_report.txt` and `edges_report.txt` as notes in `Reports/` |

On Windows, double-click `start_obsidian.bat` to check the CLI and open today's note. If you
renamed the vault in Obsidian, pass `--vault-name`. If `obsidian` isn't on your PATH, pass
`--obsidian-bin` or set `OBSIDIAN_CLI` to its path.

## On your phone

The dashboard has a phone layout. The recorder keeps running on your computer; the phone only views it.

**At home, on the same Wi-Fi:**

1. Start the recorder with `python recorder.py --lan` (on Windows, double-click `start_recorder_phone.bat`).
2. The console prints two lines:
   ```
   on your phone (same Wi-Fi): http://192.168.1.23:8787
   access code: 4821 0937   (phones must enter it once; change it with --new-code)
   ```
3. Open that address on your phone and enter the access code. The phone stays signed in for 30 days. Add the page to your home screen if you want an icon.

If Windows Firewall asks, allow Python on **Private networks**.

**What keeps it safe:**

- **The code is required.** Every device except the computer itself has to enter the 8-digit code. The code is stored in `data/access_code.txt`, which is never committed.
- **Guessing is blocked.** Five wrong codes lock that device out for 15 minutes, and 30 wrong codes in an hour pause all logins.
- **Sessions are secure.** Signing in sets a random 256-bit session cookie that page scripts can't read and other sites can't send. "Sign out this device" at the bottom of the page ends the session, and `--new-code` signs out every phone.
- **"This computer" means exactly this computer.** A request is only trusted without the code if it comes from the computer itself *and* addresses it as `localhost` or `127.0.0.1`. A website that tries the DNS-rebinding trick still gets the sign-in page.
- **The browser is locked down.** Strict headers block framing, outside scripts and referrer leaks. Phones never see file paths on your computer.
- **The phone can only look.** There are no trade buttons, because nothing in this project can place an order.

**Away from home:** install [Tailscale](https://tailscale.com) (free) on the computer and on your
phone, and sign in to both with the same account. Start the recorder with `--lan`, then open
`http://<the computer's Tailscale IP>:8787` on your phone and enter the code. Only your own devices
can reach it. Avoid public tunnel services, which put the dashboard on the open internet.

## How it works

**The market.** A new KXBTC15M market opens every 15 minutes. Yes pays $1 if the
60-second average of CF Benchmarks' BRTI before the close is at least the target. The target
is the same 60-second average taken at the open, which is also the previous window's settle
price.

**The stand-in.** BRTI isn't free to stream, so the recorder builds a proxy: the median of the
bid/ask midpoints on Coinbase, Kraken and Bitstamp, all of which are BRTI constituent exchanges.
It samples every 2 s, and every 1 s in the final 70 s of a window, when the settlement average
is forming.

**Each window:**

1. On first sight, the recorder stores the ticker, the target and the opening quote (if it saw the window within 60 s of its open).
2. At the close, it averages the stand-in over the last 60 s, calls Up or Down, and writes the note:
   `Saved note: Windows/2026-11-30 1915.md  (result: Down)`
3. A few seconds later, it fetches Kalshi's official result and settle value, updates the note, and logs whether the stand-in agreed:
   `Kalshi settled ...: DOWN  $59,523.81 -> $59,457.18  |  stand-in agreed (gap -$0.42)`

**The console** prints the same status line as the recorder window in the video:

```
19:22:24  BTC $59,330.01 (3/3 feeds)  |  KXBTC15M-26NOV301930-30  Yes 7.7c/7.8c  target $59,457.18  7:35 left  |  notes saved: 102
```

If Kalshi rate-limits the recorder (HTTP 429), it pauses Kalshi requests with exponential
backoff and keeps sampling the exchanges. Ticks recorded during the pause store no quotes
rather than stale ones.

## The dashboard

| Panel | Shows |
|---|---|
| Header | Stand-in price and its 15-minute change, countdown to the close, the Yes price (= the market's implied chance of Up), Eastern time, and recorder status |
| Ticker strip | Latest results, written as `open → settle` |
| Current window | Target, stand-in, distance to target, and Yes/No bid and ask |
| BTC line | The stand-in over the last 30 minutes, with each window's target as a dashed line |
| Scoreboard | Windows recorded, Up %, how often the stand-in agrees with Kalshi's official result, the average stand-in gap at open and close, and progress toward the 7-day goal |
| Brain | A torus with one spike per recorded window. Around the ring = time of day, around the tube = day, spike length = size of the move. Drag to rotate; click a spike to open its note |
| Results | The latest 35 windows, with the Yes price at open and the move |
| Vault spiral | Every note in the vault, one loop per day with midnight at the top, plus your own notes and their links. Click a dot to open the note |
| Fresh price | Uptime of each feed over the last hour |
| Settlement log | Target → settle for each window, with ✓ when the stand-in agreed, ✗ when it didn't, ○ when it missed the last minute |

## Looking for an edge

```bash
python research.py --download 60    # about 60 days of real history (resumable), then the research
python research.py                  # re-run on the history you already have
```

`research.py` downloads every settled KXBTC15M window Kalshi still lists (about 60 days):
Kalshi's one-minute Yes bid/ask, the official result, and Coinbase's one-minute BTC price. It
then tests three ways of pricing the contract against the market's own price:

| Model | Idea |
|---|---|
| `rw` | Random walk on BTC. Volatility is the recent one-minute movement, scaled by a factor fitted on training days, and the variance is adjusted for the 60-second settlement average |
| `blend` | Logistic regression on the model's odds, the market's odds and 5-minute momentum. Its weights show whether the model adds anything the price lacks |
| `calib` | The market price, corrected by how often each price bucket actually won (favorite-longshot bias). Corrections are shrunk toward zero when a bucket has little data |

Each rule buys the side that looks underpriced by at least a threshold after Kalshi's fee,
within a time band before the close, once per window, and holds to settlement. **Settings are
picked on earlier days only, then traded on the next week.** Only those unseen-day trades are
scored, with a day-level bootstrap 95% confidence interval. The same trades are scored again
with a fill one minute late, to test latency. The verdict is "possible edge" only if both
intervals stay above zero.

All models are trained **direction-neutral**: the blend has no intercept, and every training
example is added again as its mirror image, with up and down swapped. Without this, a model
learns "Down wins a little more often" during a falling market, and a one-week-at-a-time test
can't catch that while the trend lasts. The report still prints, as a labelled diagnostic, what
a direction-learning model would have done. The verdict can never be "possible edge" if almost
all trades are on one side.

### Result on 63 days of real history (Sep 29 – Nov 30, 2026)

The full report is in [`strategies/kxbtc15m_report.txt`](strategies/kxbtc15m_report.txt).

- **No edge.** On unseen days the best rules made 200 trades, split 99 YES / 101 NO, for
  **−2.40¢ per contract** after fees (95% range −9.3¢ to +5.1¢). Filled a minute late they made
  +0.77¢ (−2.6¢ to +4.9¢). Both are noise.
- **The market's price is the best forecaster.** Its log loss is 0.4927. The random-walk model
  scores 0.5012, and the blend 0.4928, because it ends up putting about 95% of its weight on the
  market price.
- **The price is honest.** In every price bucket, the Yes price and the share of windows Up
  actually won are within about 1–3¢ of each other.
- **The one "edge" was the trend.** A model allowed to learn direction made +10.7¢ per contract
  (95% range +2.5¢ to +17.2¢). But it bought NO in 115 of 120 trades, while BTC fell in all 7
  test weeks (from $84.5k to $59.5k). That's a bet on the downtrend continuing, not an edge in
  how the market prices contracts. The tests include this case as a regression test.

The rule in [`strategies/kxbtc15m.json`](strategies/kxbtc15m.json) is the best direction-neutral
rule on all 63 days: a blend, at least 2¢ of edge after fees, 60–300 s before close. It's shipped
so the paper trader has something to test forward, and its verdict says *no edge* on the
dashboard. Run `python research.py --download 60` to redo all of this on fresher data;
`data/strategy.json` then replaces the shipped file.

### Paper trading

The researched rule is written to `data/strategy.json`, which the recorder **paper-trades** live: it
records one simulated trade per window at the live ask, charges the fee, and settles it on
Kalshi's result. The dashboard's *Model* and *Paper trading* panels show that rule's fair value
against the market, its edge on each side, the backtest verdict, and the forward paper P&L.
Nothing here places real orders.

## Final-minute analyzer and lag meter

Two more places an edge could hide, which minute-level history can't show. Both run on
**your own recording**, so they need about a week of it (100+ settled windows) before they
give a verdict:

```bash
python edges.py           # on Windows: py edges.py
```

This writes `data/final_minute.json`, `data/lag_meter.json` and `data/edges_report.txt`.
Restart the recorder afterwards so the dashboard and the final-minute paper trader use the
results.

**Final-minute analyzer.** Kalshi settles on the average of the last 60 seconds. At 30 seconds
left, half of that average is already fixed, so the outcome is more certain than the spot price
suggests. Using the recorder's one-second samples, it:

1. Computes the fair chance of Up from the locked-in average plus the spot price. It also
   allows for the typical gap between the stand-in and Kalshi's official settle, measured
   from earlier windows.
2. Compares that with Kalshi's price, second by second, and shows which one reads each
   15-second slice of the final minute better.
3. Tests a rule: buy the first time inside a time band (for example 25–5 s before the close)
   that the fair value beats the ask by a threshold after Kalshi's fee. The band and threshold
   are picked on the earlier half of your windows and scored on the later half. It's scored
   again with the fill one second later, and reports whether enough contracts were offered at
   that price.

The recorder paper-trades this rule live, at most once per window. The *Final minute* panel
shows how much of the average is locked in, the projected settle, fair value vs market, and the
paper results.

**Lag meter.** It rebuilds, on a one-second grid, the fair value implied by Bitcoin and Kalshi's
own price, then reports:

1. **The lag:** the delay that best lines up Bitcoin-driven moves with Kalshi's moves.
2. **Catch-up:** how much of a 3¢ disagreement Kalshi closes within 2–30 seconds.
3. **A speed test:** buy when the gap beats the fee, filled 1 s later (and 3 s later as a
   stress test), held to settlement. Since luck from holding to settlement swamps a few-cent
   edge, it also prints the model's estimated edge at the moment of the fill.

The *Lag meter* panel draws fair value against Kalshi's price for the last five minutes. Sampling
every 1–2 s over home internet can't see lags under about a second.

**Both tools use the same honesty rules as the research.** Settings come from earlier windows
only and are scored on later ones. The 95% range resamples trades, so a short recording gets an
honestly wide range. The verdict can't be "possible edge" with fewer than 30 trades or when the
trades are almost all on one side. Tests run each tool against simulated markets:

| Simulated market | Required result |
|---|---|
| Fair | No edge |
| Ignores the locked-in average | Final-minute edge detected |
| Quotes 4 s behind Bitcoin | Lag measured as about 4 s, and the gap closes within seconds |

## Phase 2: backtest

```bash
python backtest.py                       # needs >= 40 settled, recorded windows
python backtest.py --edge 0.05 --checkpoints 600,300,120,60
```

It never trades. It answers two questions:

1. **Is the market's price calibrated?** When Yes cost X¢, how often did Up actually win? A well-calibrated market leaves little to exploit.
2. **Does a simple model beat the price after fees?** The model is a random walk on the stand-in. Volatility is fitted on the first half of your data, and the variance is adjusted for the 60-second settlement average. It buys whichever side looks at least 3¢ underpriced after Kalshi's fee, `round_up(0.07 × C × P × (1−P))` per order, at most once per window, and reports **out-of-sample** P&L on the second half.

The tests check the harness both ways on simulated markets. Against a fairly priced market it
finds nothing to trade across every seed tried. Against a market that misprices volatility it
finds the edge. A positive result on real data is a reason to look closer, not proof: fills are
assumed at the recorded ask with no slippage or latency, and one week is a small sample. Also
note what the original video itself shows: with 1:37 left, Yes already cost 99.8¢. By the time
the outcome is obvious, the price already reflects it.

## Layout

```
recorder.py            entry point: record + serve the dashboard + paper trade
research.py            entry point: download real history and look for an edge
backtest.py            entry point: replay your own recorded data
edges.py               entry point: final-minute analyzer + lag meter on your recording
strategies/            the researched rule the paper trader uses, and its full report
start_recorder.bat     Windows double-click launcher
start_recorder_phone.bat  same, with phone access on your Wi-Fi (--lan)
start_demo.bat         preview the dashboard with simulated data (--demo)
obsidian.py            entry point: open, journal, search and report through the Obsidian CLI
start_obsidian.bat     check the Obsidian CLI and open today's note
kalshi_brain/
  feeds.py             Coinbase / Kraken / Bitstamp + median stand-in
  kalshi.py            read-only Kalshi market-data client
  recorder.py          sampling loop, window close-out, settlement checks, backoff
  store.py             SQLite schema and queries
  vault.py             Obsidian notes + vault graph
  obsidian_cli.py      wrapper for the official `obsidian` command-line interface
  server.py            local dashboard server and JSON API
  backtest.py          calibration, model, fee-aware strategy replay (recorded data)
  history.py           downloader for Kalshi one-minute quotes + Coinbase candles
  research.py          models, walk-forward test, confidence intervals, strategy.json
  paper.py             live paper trading (simulated; no order code exists)
  fairvalue.py         fair value incl. the locked-in final-minute average; recorded-data loader
  finalminute.py       final-minute analyzer
  lagmeter.py          lag meter
  live_edges.py        live final-minute paper trading + fair-vs-market series
  auth.py              phone access code, sessions, lockouts
  demo.py              simulated market for --demo and the tests
  timeutil.py          US/Eastern helpers (with a fallback if tzdata is missing)
dashboard/             index.html, style.css, app.js (no external dependencies)
tests/                 unit + integration tests, fixtures from the live APIs
```

## Notes

- Kalshi and these exchanges may limit or change their public APIs. The parsers accept both Kalshi's current dollar-string prices (`yes_ask_dollars`) and the older cent fields.
- Check the current fee schedule and whether Kalshi is available where you live before you think about Phase 3. This project stops at research on purpose.
