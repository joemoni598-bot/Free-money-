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

To find out whether there's an edge, this repo adds the Phase 2 step the original was heading
toward: a [backtest](#phase-2-backtest) that replays your recorded data, charges Kalshi's
fee, and tests on data the model never saw.

## Quick start

You need Python 3.10 or newer. There are no third-party packages; on Windows, `tzdata`
supplies the US/Eastern time zone.

```bash
pip install -r requirements.txt          # only installs tzdata, and only on Windows
python recorder.py --open                # record live data + open the dashboard
```

On Windows you can also double-click `start_recorder.bat`.

The dashboard runs at <http://127.0.0.1:8787>, on your machine only. Leave the recorder running.
The goal on the dashboard is 7 days (672 windows), so turn off sleep on that computer.

| Command | What it does |
|---|---|
| `python recorder.py --lan` | Also let your phone open the dashboard (see [On your phone](#on-your-phone)) |
| `python recorder.py --demo --open` | Preview the dashboard with a week of **simulated** data (clearly badged, kept in `data/demo/`) |
| `python recorder.py --backfill 7` | Before recording, import the last 7 days of official Kalshi results. These have no stand-in or quote data, so they fill the history panels but not the stand-in stats |
| `python recorder.py --dashboard-only` | Serve the dashboard from existing data without recording |
| `python recorder.py --no-dashboard` | Record only |
| `python backtest.py` | Phase 2: replay recorded data and look for an edge after fees |
| `python -m unittest discover -s tests` | Run the tests |

Data lives in `./data` (change it with `--data-dir`):

- `data/kalshi_brain.db`: SQLite, with one row per sample (`ticks`) and one per window (`windows`). It grows by about 40 MB per week.
- `data/vault/`: open this folder in Obsidian (*Open folder as vault*). It holds `Windows/2026-11-17 0000.md` (one note per window), `Days/2026-11-17.md`, and the hub notes `Up`, `Down`, `KXBTC15M` and `Recorder`. Anything you write **below the marker line** in a generated note is kept when the recorder updates it. Your own notes show up on the dashboard as "Your notes".

## On your phone

The dashboard has a phone layout. The recorder keeps running on your computer; the phone only views it.

**At home, on the same Wi-Fi:**

1. Start the recorder with `python recorder.py --lan` (on Windows, double-click `start_recorder_phone.bat`).
2. The console prints an address such as `on your phone (same Wi-Fi): http://192.168.1.23:8787`.
3. Type that address into your phone's browser. Add it to your home screen if you want an icon.

If Windows Firewall asks, allow Python on **Private networks**. Don't use `--lan` on public Wi-Fi:
anyone on the same network can view the dashboard. It's read-only, but it's still your data.

**Away from home:** install [Tailscale](https://tailscale.com) (free) on the computer and on your
phone, and sign in to both with the same account. Start the recorder with `--lan`, then open
`http://<the computer's Tailscale IP>:8787` on your phone. Only your own devices can reach it.
Avoid public tunnel services, which put the dashboard on the open internet.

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
recorder.py            entry point: record + serve the dashboard
backtest.py            entry point: Phase 2 replay
start_recorder.bat     Windows double-click launcher
start_recorder_phone.bat  same, with phone access on your Wi-Fi (--lan)
kalshi_brain/
  feeds.py             Coinbase / Kraken / Bitstamp + median stand-in
  kalshi.py            read-only Kalshi market-data client
  recorder.py          sampling loop, window close-out, settlement checks, backoff
  store.py             SQLite schema and queries
  vault.py             Obsidian notes + vault graph
  server.py            local dashboard server and JSON API
  backtest.py          calibration, model, fee-aware strategy replay
  demo.py              simulated market for --demo and the tests
  timeutil.py          US/Eastern helpers (with a fallback if tzdata is missing)
dashboard/             index.html, style.css, app.js (no external dependencies)
tests/                 unit + integration tests, fixtures from the live APIs
```

## Notes

- Kalshi and these exchanges may limit or change their public APIs. The parsers accept both Kalshi's current dollar-string prices (`yes_ask_dollars`) and the older cent fields.
- Check the current fee schedule and whether Kalshi is available where you live before you think about Phase 3. This project stops at research on purpose.
