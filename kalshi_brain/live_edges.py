"""Live side of the final-minute analyzer and the lag meter.

Every recorder sample computes the fair chance of Up (fairvalue.p_up) next to Kalshi's price.
In the final minute it also paper-trades the analyzer's rule: at most one simulated trade per
window, at the live price, charged Kalshi's fee, settled on the official result. It never sends
an order; there is no order code in this project.
"""

from __future__ import annotations

import json
import time
from collections import deque
from pathlib import Path

from .fairvalue import DEFAULT_ERR, p_up, settle_stats, side_edges
from .kalshi import Market
from .paper import settle_trade, summarize_trades
from .research import fee
from .timeutil import hms

SCHEMA = """
CREATE TABLE IF NOT EXISTS paper_final_minute (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ticker TEXT NOT NULL UNIQUE,
    ts REAL NOT NULL, secs_left REAL, side TEXT NOT NULL, price REAL NOT NULL,
    contracts INTEGER NOT NULL, fee REAL NOT NULL,
    p_model REAL, p_market REAL, edge REAL, standin REAL, target REAL,
    result TEXT, pnl REAL, settled_at REAL
);
"""
CONTRACTS = 10
DEFAULT_BAND, DEFAULT_THRESHOLD = (5, 25), 0.02


def _load(path: Path | None) -> dict | None:
    try:
        return json.loads(path.read_text(encoding="utf-8")) if path and path.exists() else None
    except (OSError, ValueError):
        return None


def _brief(r: dict | None, lag: bool = False) -> dict | None:
    if not r:
        return None
    t = r.get("test") or {}
    b = {"verdict": r.get("verdict"), "verdict_text": r.get("verdict_text"), "windows": r.get("windows"),
         "created": r.get("created"), "trades": t.get("trades"), "per_contract_c": t.get("per_contract_c"),
         "ci95_c": t.get("ci95_c"), "threshold": r.get("threshold"), "band": r.get("band")}
    if lag:
        five = next((x for x in r.get("catch_up") or [] if x.get("after_s") == 5), None)
        b.update(lag_s=r.get("lag_s"), share_closed_5s=five and five.get("share_closed"),
                 model_edge_c=t.get("model_edge_c"))
    return b


class LiveEdges:
    def __init__(self, store, data_dir: Path | None, sigma_fn=None, out=print):
        self.store, self.out, self.sigma_fn = store, out, sigma_fn
        store.conn.executescript(SCHEMA)
        store.conn.commit()
        d = Path(data_dir) if data_dir else None
        self.fm = _load(d / "final_minute.json" if d else None)
        self.lag = _load(d / "lag_meter.json" if d else None)
        tuned = self.fm and self.fm.get("band") and self.fm.get("verdict") not in (None, "not_enough_data")
        self.band = tuple(self.fm["band"]) if tuned else DEFAULT_BAND
        self.threshold = float(self.fm.get("threshold") or DEFAULT_THRESHOLD) if tuned else DEFAULT_THRESHOLD
        self.series: deque = deque(maxlen=400)       # (ts, fair, market mid): the lag meter's live chart
        self.signal: dict | None = None
        self._stats = (0.0, (0.0, DEFAULT_ERR))
        self._summary = (0.0, None)
        for r in store.conn.execute(
                "SELECT p.ticker, w.kalshi_result FROM paper_final_minute p JOIN windows w ON w.ticker = p.ticker"
                " WHERE p.result IS NULL AND w.kalshi_result IS NOT NULL").fetchall():
            settle_trade(store.conn, "paper_final_minute", r[0], r[1])

    def bias_err(self, now: float) -> tuple[float, float]:
        if now - self._stats[0] < 60:
            return self._stats[1]
        gaps = [r[0] for r in self.store.conn.execute(
            "SELECT settle_value - standin_close FROM windows WHERE source='live' AND settle_value IS NOT NULL"
            " AND standin_close IS NOT NULL ORDER BY close_ts DESC LIMIT 50")]
        self._stats = (now, settle_stats(gaps))
        return self._stats[1]

    def on_tick(self, ts: float, m: Market | None, fresh: bool, standin: float | None) -> dict:
        sig = {"ts": ts, "status": "no_data", "band": list(self.band), "threshold": self.threshold}
        self.signal = sig
        if not (m and fresh and standin and m.target and m.close_ts and m.yes_bid is not None and m.yes_ask):
            return sig
        sigma = self.sigma_fn(ts) if self.sigma_fn else None
        if not sigma:
            sig["status"] = "warming_up"
            return sig
        L = m.close_ts - ts
        obs = None
        if L < 60:
            obs, _ = self.store.avg_standin(m.close_ts - 60, ts + 1e-6)
        bias, err = self.bias_err(ts)
        F = p_up(standin, m.target, L, sigma, obs, bias, err)
        mid = (m.yes_bid + m.yes_ask) / 2
        self.series.append((round(ts, 1), round(F, 4), round(mid, 4)))
        side, ev, price = side_edges(F, m.yes_bid, m.yes_ask, CONTRACTS, fee)
        f = max(L, 0) / 60
        projected = ((1 - f) * obs + f * standin if obs is not None else standin) + bias
        sig.update(ticker=m.ticker, L=L, fair=F, market=mid, gap=F - mid, best_side=side, best_ev=ev,
                   locked=min(1.0, max(0.0, (60 - L) / 60)), locked_avg=obs, projected=projected,
                   target=m.target, err=err)
        if L > 60:
            sig["status"] = "before_final_minute"
            return sig
        traded = self.store.conn.execute("SELECT side, price FROM paper_final_minute WHERE ticker=?",
                                         (m.ticker,)).fetchone()
        if traded:
            sig.update(status="traded", traded_side=traded[0], traded_price=traded[1])
            return sig
        if not self.band[0] <= L <= self.band[1]:
            sig["status"] = "closing" if L < self.band[0] else "outside_band"
            return sig
        if ev < self.threshold or not 0.005 < price < 0.995:
            sig["status"] = "no_gap"
            return sig
        size = m.yes_ask_size if side == "yes" else m.yes_bid_size
        fe = fee(price, CONTRACTS)
        self.store.conn.execute(
            "INSERT OR IGNORE INTO paper_final_minute(ticker, ts, secs_left, side, price, contracts, fee, p_model,"
            " p_market, edge, standin, target) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
            (m.ticker, ts, L, side, price, CONTRACTS, fe, F, mid, ev, standin, m.target))
        self.store.conn.commit()
        self._summary = (0.0, None)
        sig.update(status="traded", traded_side=side, traded_price=price)
        self.out(f"{hms(ts)}   FINAL-MINUTE PAPER BUY {side.upper()} x{CONTRACTS} @ {price * 100:.1f}c  {m.ticker}  "
                 f"({L:.0f}s left, fair {F * 100:.1f}% vs market {mid * 100:.1f}%, edge {ev * 100:+.1f}c"
                 f"{'' if size is None or size >= CONTRACTS else ', thin book'})  - simulated, no order sent")
        return sig

    def settle(self, ticker: str, result: str) -> None:
        done = settle_trade(self.store.conn, "paper_final_minute", ticker, result)
        if done:
            self._summary = (0.0, None)
            self.out(f"{hms(time.time())}   FINAL-MINUTE PAPER {'WIN ' if done[0] else 'LOSS'} {ticker}: {done[1]:+.2f}")

    def summary(self) -> dict:
        if time.time() - self._summary[0] < 5 and self._summary[1]:
            return self._summary[1]
        s = summarize_trades(self.store.conn, "paper_final_minute")
        self._summary = (time.time(), s)
        return s

    def state(self) -> dict:
        pts = list(self.series)
        cut = (pts[-1][0] - 300) if pts else 0
        return {"signal": self.signal, "series": [p for p in pts if p[0] >= cut], "paper": self.summary(),
                "final_minute": _brief(self.fm), "lag": _brief(self.lag, lag=True)}
