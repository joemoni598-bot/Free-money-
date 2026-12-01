"""Download real KXBTC15M history so strategies can be tested now, not after a week.

For every settled window in the last N days (Kalshi keeps roughly 60):
  * the official target, result and settle value,
  * Kalshi's one-minute Yes bid/ask closes,
  * Coinbase's one-minute BTC-USD candles (for the price path and volatility).

Stored in data/history.db. Re-running resumes where it stopped.
"""

from __future__ import annotations

import sqlite3
import time
from datetime import datetime, timezone
from pathlib import Path

from .kalshi import Kalshi
from .net import FetchError, get_json

SCHEMA = """
CREATE TABLE IF NOT EXISTS hist_windows (
    ticker TEXT PRIMARY KEY, open_ts REAL, close_ts REAL, target REAL,
    result TEXT, settle_value REAL, candles_done INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS ix_hw_close ON hist_windows(close_ts);
CREATE TABLE IF NOT EXISTS hist_quotes (
    ticker TEXT, ts REAL, yes_bid REAL, yes_ask REAL, price REAL, volume REAL,
    PRIMARY KEY (ticker, ts)
);
CREATE TABLE IF NOT EXISTS hist_btc (
    ts REAL PRIMARY KEY,      -- minute start (Coinbase convention)
    open REAL, high REAL, low REAL, close REAL, volume REAL
);
"""

COINBASE_CANDLES = "https://api.exchange.coinbase.com/products/BTC-USD/candles"


def connect(path: str | Path) -> sqlite3.Connection:
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    c = sqlite3.connect(path, timeout=30)
    c.row_factory = sqlite3.Row
    c.execute("PRAGMA journal_mode=WAL")
    c.executescript(SCHEMA)
    return c


class Pacer:
    """Keeps requests under a rate and backs off on HTTP 429."""

    def __init__(self, rate: float):
        self.rate, self.next_at, self.backoff = rate, 0.0, 0.0
        self.max_rate, self.ok_streak = rate, 0

    def wait(self):
        d = self.next_at - time.time()
        if d > 0:
            time.sleep(d)
        self.next_at = time.time() + 1.0 / self.rate

    def call(self, fn, *args, tries: int = 8, out=print):
        for _ in range(tries):
            self.wait()
            try:
                r = fn(*args)
                self.backoff = 0.0
                self.ok_streak += 1
                if self.ok_streak >= 25 and self.rate < self.max_rate:
                    self.rate, self.ok_streak = min(self.max_rate, self.rate * 1.15), 0
                return r
            except FetchError as e:
                if e.status == 429 or e.status is None or (e.status or 0) >= 500:
                    self.ok_streak = 0
                    self.backoff = min(120.0, max(3.0, self.backoff * 2))
                    wait = max(self.backoff, e.retry_after or 0)
                    if e.status == 429:
                        self.rate = max(0.5, self.rate * 0.7)
                    out(f"    {e} - waiting {wait:.0f}s (rate now {self.rate:.1f}/s)")
                    time.sleep(wait)
                    continue
                raise
        raise FetchError(f"giving up after {tries} tries")


def _iso(ts: float) -> str:
    return datetime.fromtimestamp(ts, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _batches(windows, max_markets: int = 25, max_candles: int = 9500) -> list[list]:
    """Group windows so that markets x minutes-spanned stays under Kalshi's 10,000 cap."""
    out, cur = [], []
    for w in windows:
        trial = cur + [w]
        span = (max(x["close_ts"] for x in trial) - min(x["open_ts"] for x in trial)) / 60 + 1
        if cur and (len(trial) > max_markets or len(trial) * span > max_candles):
            out.append(cur)
            cur = [w]
        else:
            cur = trial
    if cur:
        out.append(cur)
    return out


def download_btc(c: sqlite3.Connection, lo: float, hi: float, out=print) -> None:
    """Fill Coinbase one-minute candles for [lo, hi], skipping chunks already stored."""
    have = {r[0] for r in c.execute("SELECT ts FROM hist_btc WHERE ts >= ? AND ts <= ?", (lo, hi))}
    cb = Pacer(3.0)
    chunk = 300 * 60
    t = lo - lo % 60
    while t < hi:
        end = min(t + chunk, hi)
        need = int((end - t) // 60)
        got = sum(1 for m in range(int(t), int(end), 60) if m in have)
        if got < need * 0.98:
            rows = cb.call(lambda a=t, b=end: get_json(
                f"{COINBASE_CANDLES}?granularity=60&start={_iso(a)}&end={_iso(b)}", timeout=20), out=out)
            c.executemany("INSERT OR REPLACE INTO hist_btc(ts, low, high, open, close, volume) VALUES(?,?,?,?,?,?)",
                          [tuple(map(float, r[:6])) for r in rows if len(r) >= 6])
            c.commit()
        t = end


def download(path: str | Path, days: float = 30, rate: float = 4.0, out=print, kalshi: Kalshi | None = None) -> dict:
    c = connect(path)
    k = kalshi or Kalshi(timeout=20)
    pacer = Pacer(rate)
    now = time.time()

    out(f"1/3  listing settled KXBTC15M windows from the last {days:g} days ...")
    n_new, cursor = 0, None
    for _ in range(100):  # page by page, so a rate-limit retry repeats one page only
        page, cursor = pacer.call(k.settled_page, now - days * 86400, cursor, out=out)
        for m in page:
            if m.open_ts is None or m.close_ts is None or m.result not in ("yes", "no"):
                continue
            cur = c.execute(
                "INSERT OR IGNORE INTO hist_windows(ticker, open_ts, close_ts, target, result, settle_value)"
                " VALUES(?,?,?,?,?,?)", (m.ticker, m.open_ts, m.close_ts, m.target, m.result, m.settle_value))
            n_new += cur.rowcount
        c.commit()
        if not cursor or not page:
            break
    total = c.execute("SELECT COUNT(*) FROM hist_windows").fetchone()[0]
    out(f"     {total} windows known ({n_new} new)")

    todo = c.execute("SELECT ticker, open_ts, close_ts FROM hist_windows WHERE candles_done=0"
                     " ORDER BY close_ts DESC").fetchall()
    batches = _batches(todo)
    out(f"2/3  Kalshi one-minute quotes for {len(todo)} windows in {len(batches)} batched requests ...")
    t0, done = time.time(), 0
    for i, batch in enumerate(batches, 1):
        got = pacer.call(k.candlesticks_batch, [w["ticker"] for w in batch],
                         min(w["open_ts"] for w in batch), max(w["close_ts"] for w in batch), out=out)
        for w in batch:
            candles = [x for x in got.get(w["ticker"], []) if w["open_ts"] < x["ts"] <= w["close_ts"]]
            c.executemany(
                "INSERT OR REPLACE INTO hist_quotes(ticker, ts, yes_bid, yes_ask, price, volume) VALUES(?,?,?,?,?,?)",
                [(w["ticker"], x["ts"], x["yes_bid"], x["yes_ask"], x["price"], x["volume"]) for x in candles])
            c.execute("UPDATE hist_windows SET candles_done=1 WHERE ticker=?", (w["ticker"],))
        c.commit()
        done += len(batch)
        if i % 10 == 0 or i == len(batches):
            el = time.time() - t0
            out(f"     {done}/{len(todo)} windows  ({el / done * (len(todo) - done) / 60:.1f} min left)")

    lo, hi = c.execute("SELECT MIN(open_ts), MAX(close_ts) FROM hist_windows").fetchone()
    if lo is None:
        return {"windows": 0}
    out("3/3  Coinbase one-minute BTC candles ...")
    download_btc(c, lo - 4 * 3600, hi, out=out)  # 4 h warm-up for volatility estimates
    nq = c.execute("SELECT COUNT(*) FROM hist_quotes").fetchone()[0]
    nb = c.execute("SELECT COUNT(*) FROM hist_btc").fetchone()[0]
    out(f"done: {total} windows, {nq} Kalshi quote-minutes, {nb} BTC minutes -> {path}")
    return {"windows": total, "quotes": nq, "btc": nb}
