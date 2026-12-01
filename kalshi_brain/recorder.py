"""The recording loop: sample feeds + Kalshi, store ticks, close out windows, write notes."""

from __future__ import annotations

import threading
import time
import traceback
from typing import Callable

from .feeds import FEED_NAMES, standin
from .kalshi import Market, pick_current
from .net import FetchError
from .store import Store, official_result
from .timeutil import day_key, hms, mmss
from .vault import Vault, cents, usd

FINAL_STRETCH = 70.0  # sample faster when the 60 s settlement average is being formed


class Recorder:
    def __init__(self, store: Store, vault: Vault, kalshi, feeds, *, interval: float = 2.0,
                 final_interval: float = 1.0, print_every: float = 30.0,
                 out: Callable[[str], None] = print, clock: Callable[[], float] = time.time, paper=None,
                 edges=None):
        self.store, self.vault, self.kalshi, self.feeds = store, vault, kalshi, feeds
        self.paper, self.edges = paper, edges
        self.interval, self.final_interval, self.print_every = interval, final_interval, print_every
        self.out, self.clock = out, clock
        self.last_market: Market | None = None
        self._last_settle_check = 0.0
        self._last_print = 0.0
        self._warned: dict[str, float] = {}
        self._backoff = 0.0
        self._pause_until = 0.0

    def _kalshi(self, fn, *args):
        """Call Kalshi, backing off exponentially (5 s .. 2 min) when rate limited."""
        now = self.clock()
        if now < self._pause_until:
            return None
        try:
            result = fn(*args)
            self._backoff = 0.0
            return result
        except FetchError as e:
            if getattr(e, "status", None) == 429:
                self._backoff = min(120.0, max(5.0, self._backoff * 2))
                wait = max(self._backoff, e.retry_after or 0)
                self._pause_until = now + wait
                self._warn("kalshi429", f"Kalshi rate limit (HTTP 429): pausing Kalshi requests for {wait:.0f}s",
                           every=30)
            else:
                self._warn("kalshi", f"Kalshi unreachable: {e}")
            return None

    def _warn(self, key: str, msg: str, every: float = 60.0) -> None:
        now = self.clock()
        if now - self._warned.get(key, 0) >= every:
            self._warned[key] = now
            self.out(f"{hms(now)}   ! {msg}")

    # ------------------------------------------------------------------ step
    def step(self) -> float:
        t0 = self.clock()
        get_prices = self.feeds.submit()
        fresh = True
        markets = self._kalshi(self.kalshi.open_markets)
        market = pick_current(markets, t0) if markets else None
        prices = get_prices()
        ts = (t0 + self.clock()) / 2

        if market is None and self.last_market and (self.last_market.close_ts or 0) > ts:
            market, fresh = self.last_market, False  # keep the window, but don't record stale quotes
        elif market is not None:
            self.last_market = market

        si = standin(prices)
        ok = sum(p is not None for p in prices.values())
        for name in FEED_NAMES:
            if prices.get(name) is None:
                err = getattr(self.feeds, "last_error", {}).get(name, "no price")
                self._warn(name, f"{name} feed missing: {err}")

        self.store.insert_tick(ts, prices, si, ok, market, quotes_fresh=fresh)
        if market is not None:
            self.store.see_window(market, ts, quotes_fresh=fresh)
        for name, hook in (("paper", self.paper), ("edges", self.edges)):
            if hook is not None:
                try:
                    hook.on_tick(ts, market, fresh, si)
                except Exception:  # paper trading must never stop the recording
                    self._warn(name, f"{name} error (recording continues):\n" + traceback.format_exc(), every=300)

        for w in self.store.windows_to_finalize(ts):
            self._finalize(w["ticker"], ts)
        if ts - self._last_settle_check >= 10:
            self._check_settlements(ts)
        if ts - self._last_print >= self.print_every:
            self._last_print = ts
            self.out(self.status_line(ts, si, ok, market, fresh))
        return ts

    def status_line(self, ts: float, si, ok: int, market: Market | None, fresh: bool) -> str:
        s = f"{hms(ts)}  BTC {usd(si)} ({ok}/{len(FEED_NAMES)} feeds)"
        if market is None:
            s += "  |  no open KXBTC15M market"
        else:
            left = market.secs_left(ts) or 0
            quote = f"Yes {cents(market.yes_bid)}/{cents(market.yes_ask)}" if fresh else "Yes (stale)"
            when = f"{mmss(left)} left" if left > 0 else "closed, settling"
            s += f"  |  {market.ticker}  {quote}  target {usd(market.target)}  {when}"
        return s + f"  |  notes saved: {self.vault.notes_saved}"

    # ------------------------------------------------------- window lifecycle
    def _write_day(self, w: dict) -> None:
        day = day_key(w["open_ts"])
        ws = self.store.windows_between(w["open_ts"] - 26 * 3600, w["open_ts"] + 26 * 3600)
        self.vault.write_day(day, ws)

    def _finalize(self, ticker: str, now: float) -> None:
        w = self.store.finalize_window(ticker, now)
        rel = self.vault.write_window(w)
        self.store.set_note_path(ticker, rel)
        self._write_day(w)
        res = official_result(w)
        self.out(f"{hms(now)}   Saved note: {rel}  (result: {(res or 'stand-in missed').capitalize()})")

    def _check_settlements(self, now: float) -> None:
        self._last_settle_check = now
        for w in self.store.windows_awaiting_settlement(now):
            m = self._kalshi(self.kalshi.market, w["ticker"])
            if m is None:
                return
            if not m.settled:
                continue
            w = self.store.set_settlement(w["ticker"], m.result, m.settle_value, now)
            self.vault.write_window(w)
            self._write_day(w)
            for hook in (self.paper, self.edges):
                if hook is not None:
                    hook.settle(m.ticker, m.result)
            official = official_result({"kalshi_result": m.result})
            if w.get("standin_result") is None:
                verdict = "stand-in missed (no last-minute samples)"
            elif w["standin_result"] == official:
                gap = (w["standin_close"] - m.settle_value) if m.settle_value is not None else None
                verdict = f"stand-in agreed (gap {usd(gap, signed=True)})"
            else:
                verdict = "stand-in DISAGREED"
            self.out(
                f"{hms(now)}   Kalshi settled {m.ticker}: {official.upper()}  "
                f"{usd(w.get('target'))} -> {usd(m.settle_value)}  |  {verdict}"
            )

    # ------------------------------------------------------------------- run
    def next_interval(self, ts: float) -> float:
        left = self.last_market.secs_left(ts) if self.last_market else None
        if left is not None and 0 < left <= FINAL_STRETCH:
            return self.final_interval
        return self.interval

    def run(self, stop: threading.Event) -> None:
        while not stop.is_set():
            start = self.clock()
            ts = start
            try:
                ts = self.step()
            except Exception:  # keep recording through unexpected errors
                self._warn("crash", "recorder error (continuing):\n" + traceback.format_exc(), every=300)
            stop.wait(max(0.05, self.next_interval(ts) - (self.clock() - start)))


def backfill(store: Store, vault: Vault, kalshi, days: float, out=print) -> int:
    """Import official results for windows we did not record (no stand-in data for them)."""
    now = time.time()
    added = []
    for m in kalshi.settled(min_close_ts=now - days * 86400):
        if store.insert_backfill(m, now):
            added.append(m.ticker)
    store.conn.commit()
    days_touched: dict[str, dict] = {}
    for t in added:
        w = store.window(t)
        store.set_note_path(t, vault.write_window(w))
        days_touched[day_key(w["open_ts"])] = w
    for w in days_touched.values():
        vault.write_day(day_key(w["open_ts"]), store.windows_between(w["open_ts"] - 26 * 3600, w["open_ts"] + 26 * 3600))
    out(f"Backfilled {len(added)} settled windows from the last {days:g} days (official results only).")
    return len(added)
