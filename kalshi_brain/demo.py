"""Demo mode: a simulated BTC price and a simulated KXBTC15M market.

Everything here is fake and labelled as such on the dashboard. It exists so you
can see the dashboard populated before a real week of recording, and so the
recorder's window/settlement logic can be exercised offline. The simulated
feeds and market plug into the real Recorder unchanged.
"""

from __future__ import annotations

import math
import random
import shutil
import time
from collections import deque
from pathlib import Path

from .feeds import FEED_NAMES
from .kalshi import Market, ticker_for
from .net import FetchError
from .store import Store
from .timeutil import day_key
from .vault import MARKER, Vault

WINDOW = 900.0
SIGMA = 4.2  # $ per sqrt(second): roughly 0.2 % per 15 minutes at $60k


def phi(x: float) -> float:
    return 0.5 * (1 + math.erf(x / math.sqrt(2)))


def fair_yes(price: float, target: float, secs_left: float, sigma: float = SIGMA,
             observed_avg: float | None = None) -> float:
    """P(60 s average at close >= target) for a driftless random walk.

    With more than 60 s left the average's variance is sigma^2 * (t - 40). Inside the
    final minute part of the average is already known (`observed_avg`).
    """
    if secs_left <= 0:
        return 1.0 if (observed_avg if observed_avg is not None else price) >= target else 0.0
    if secs_left >= 60 or observed_avg is None:
        mean, sd = price, sigma * math.sqrt(max(secs_left - 40.0, 1.0))
    else:
        w_future = secs_left / 60.0
        mean = (1 - w_future) * observed_avg + w_future * price
        sd = w_future * sigma * math.sqrt(secs_left / 3.0)
    return phi((mean - target) / max(sd, 1e-9))


def _tick(p: float) -> float:
    """Kalshi's 'tapered deci-cent' grid: 0.1c steps near 0/100, 1c in the middle."""
    p = min(0.999, max(0.001, p))
    if 0.1 <= p <= 0.9:
        return round(p, 2)
    return round(p, 3)


class SimWorld:
    def __init__(self, start_price: float, start_ts: float, rng: random.Random, market_sigma: float = SIGMA,
                 drift: float = 0.0, quote_lag: float = 0.0, naive_final: bool = False):
        self.rng = rng
        self.market_sigma = market_sigma  # the volatility the simulated market prices with
        self.drift = drift  # $ per second; the simulated market ignores it, like a market pricing no trend
        self.quote_lag = quote_lag  # seconds: quotes reflect the price this long ago (a slow market)
        self.naive_final = naive_final  # final minute priced from spot alone, ignoring the locked-in average
        self.price, self.ts = start_price, start_ts
        self.hist: deque[tuple[float, float]] = deque(maxlen=20000)
        self.hist.append((start_ts, start_price))
        self.targets: dict[float, float] = {}
        self.settles: dict[float, float] = {}  # window boundary -> 60 s average before it

    def advance(self, now: float) -> float:
        while self.ts < now:
            boundary = math.floor(self.ts / WINDOW) * WINDOW + WINDOW
            dt = min(1.0, now - self.ts, max(boundary - self.ts, 1e-6))
            self.price += self.drift * dt + self.rng.gauss(0, SIGMA * math.sqrt(dt))
            self.ts += dt
            self.hist.append((self.ts, self.price))
            if self.ts >= boundary and boundary not in self.settles:
                # like Kalshi: the close's 60 s average is also the next window's target
                self.settles[boundary] = round(self.avg60(boundary), 2)
        return self.price

    def avg60(self, end: float) -> float:
        vals = [p for t, p in self.hist if end - 60 <= t < end]
        return sum(vals) / len(vals) if vals else self.price

    def target_for(self, open_ts: float) -> float:
        if open_ts not in self.targets:
            self.targets[open_ts] = self.settles.get(open_ts, round(self.avg60(open_ts), 2))
        return self.targets[open_ts]

    def market_at(self, now: float) -> Market:
        p = self.advance(now)
        open_ts = math.floor(now / WINDOW) * WINDOW
        close_ts = open_ts + WINDOW
        target = self.target_for(open_ts)
        tq = now - self.quote_lag
        if self.quote_lag:
            p = next((q for t, q in reversed(self.hist) if t <= tq), p)
        left = close_ts - tq
        if self.naive_final and left < 60:
            fy = phi((p - target) / (self.market_sigma * math.sqrt(max(left, 0.5))))
        else:
            seen = [q for t, q in self.hist if close_ts - 60 <= t <= tq] if left < 60 else []
            obs = sum(seen) / len(seen) if seen else None
            fy = fair_yes(p, target, left, self.market_sigma, obs)
        # quote noise on the log-odds scale: about 1c around 50c, shrinking toward 0c and 100c the way
        # real quotes do (adding a flat 1c and clipping at 99.9c would make near-certain outcomes too cheap)
        fy = min(1 - 1e-9, max(1e-9, fy))
        fy = 1 / (1 + math.exp(-(math.log(fy / (1 - fy)) + self.rng.gauss(0, 0.04))))
        half = 0.005 if 0.1 <= fy <= 0.9 else 0.0005
        yb, ya = _tick(fy - half), _tick(fy + half)
        if ya <= yb:  # keep a one-tick spread, stepping the bid down near 99.9c
            step = 0.01 if 0.1 <= yb <= 0.9 else 0.001
            ya = _tick(yb + step)
            if ya <= yb:
                yb = _tick(ya - step)
        return Market(ticker_for(close_ts), ticker_for(close_ts).rsplit("-", 1)[0], "active", open_ts, close_ts,
                      target, yb, ya, _tick(1 - ya), _tick(1 - yb), yb, "", None)

    def settled_market(self, ticker: str, close_ts: float, now: float) -> Market:
        open_ts = close_ts - WINDOW
        target = self.target_for(open_ts)
        if now < close_ts + 3:
            m = self.market_at(min(now, close_ts - 0.001))
            m.status = "closed"
            return m
        self.advance(now)
        settle = self.settles.get(close_ts, round(self.avg60(close_ts), 2))
        return Market(ticker, ticker.rsplit("-", 1)[0], "finalized", open_ts, close_ts, target,
                      0, 1, 0, 1, None, "yes" if settle >= target else "no", settle)


class SimFeeds:
    def __init__(self, world: SimWorld, rng: random.Random):
        self.world, self.rng, self.last_error = world, rng, {}

    def submit(self):
        p = self.world.advance(time.time())
        out = {}
        for name, noise in zip(FEED_NAMES, (1.2, 2.5, 2.0)):
            out[name] = None if self.rng.random() < 0.004 else round(p + self.rng.gauss(0, noise), 2)
        return lambda: out

    def close(self):
        pass


class SimKalshi:
    def __init__(self, world: SimWorld):
        self.world = world
        self.closes: dict[str, float] = {}

    def open_markets(self) -> list[Market]:
        m = self.world.market_at(time.time())
        self.closes[m.ticker] = m.close_ts
        return [m]

    def market(self, ticker: str) -> Market:
        if ticker not in self.closes:
            raise FetchError(f"demo: unknown market {ticker}")
        return self.world.settled_market(ticker, self.closes[ticker], time.time())


def build_demo(data_dir: Path, days: int = 7, seed: int = 7, out=print):
    """Create a fresh demo database + vault and return (store, vault, feeds, kalshi)."""
    if data_dir.exists():
        shutil.rmtree(data_dir)
    rng = random.Random(seed)
    store = Store(data_dir / "kalshi_brain.db")
    vault = Vault(data_dir / "vault")
    store.set_meta("demo", "1")

    now = time.time()
    cur_open = math.floor(now / WINDOW) * WINDOW
    live_start = cur_open - 3 * WINDOW  # second-by-second history for the last ~50 minutes
    n_coarse = days * 96 - 3

    # 1) coarse history: one settle price per window
    price = 60000.0 + rng.gauss(0, 1500)
    first_open = live_start - n_coarse * WINDOW
    coarse = []
    for k in range(n_coarse):
        o = first_open + k * WINDOW
        target = round(price, 2)
        price += rng.gauss(0, SIGMA * math.sqrt(WINDOW))
        settle = round(price, 2)
        missed = rng.random() < 0.004
        sc = None if missed else settle + rng.gauss(0, 3.5)
        so = target + rng.gauss(0, 3.5)
        coarse.append((o, target, settle, sc, so))

    # 2) fine history: simulated seconds feeding the real tick table
    world = SimWorld(price, live_start - 120, rng)
    world.advance(live_start)
    t = live_start
    while t < now:
        world.advance(t)
        m = world.market_at(t)
        prices = {n: round(world.price + rng.gauss(0, 2), 2) for n in FEED_NAMES}
        vals = sorted(prices.values())
        store.insert_tick(t, prices, vals[1], 3, m, commit=False)
        store.see_window(m, t)
        t += 2.0
    store.conn.commit()
    for w in store.windows_to_finalize(now):
        w = store.finalize_window(w["ticker"], now)
        s = world.settled_market(w["ticker"], w["close_ts"], now)
        store.set_settlement(w["ticker"], s.result, s.settle_value, now)

    # 3) windows table + notes for the coarse history
    c = store.conn
    for o, target, settle, sc, so in coarse:
        tk = ticker_for(o + WINDOW)
        sr = None if sc is None else ("up" if sc >= target else "down")
        drift = (settle - target) / (SIGMA * math.sqrt(WINDOW))
        ya = _tick(min(0.7, max(0.3, 0.5 + rng.gauss(0, 0.05) + 0.03 * drift)))
        c.execute(
            "INSERT INTO windows(ticker, open_ts, close_ts, target, first_seen_ts, yes_bid_open, yes_ask_open,"
            " standin_open, standin_close, standin_result, samples, last_min_samples, kalshi_result, settle_value,"
            " source, finalized_at, settled_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?, 'live', ?, ?)",
            (tk, o, o + WINDOW, target, o + 1, ya - 0.01, ya, so, sc, sr, 450, 0 if sc is None else 60,
             "yes" if settle >= target else "no", settle, o + WINDOW + 1, o + WINDOW + 6),
        )
    c.commit()
    for w in store.all_windows():
        store.set_note_path(w["ticker"], vault.write_window(w))
    by_day: dict[str, list] = {}
    for w in store.all_windows():
        by_day.setdefault(day_key(w["open_ts"]), []).append(w)
    for d, ws in by_day.items():
        vault.write_day(d, ws)
    ideas = vault.root / "Your notes" / "Strategy ideas.md"
    ideas.parent.mkdir(exist_ok=True)
    sample = [w for w in store.all_windows() if w.get("note_path")][-5:]
    ideas.write_text(
        "# Strategy ideas (demo)\n\nA note of your own. It links to a few windows:\n\n"
        + "\n".join(f"- [[{w['note_path'][:-3]}]]" for w in sample) + "\n\n" + MARKER + "\n",
        encoding="utf-8",
    )
    vault.notes_saved = vault.count_notes()
    out(f"Demo data: {len(coarse)} simulated windows + live simulation in {data_dir}")
    return store, vault, SimFeeds(world, rng), SimKalshi(world)
