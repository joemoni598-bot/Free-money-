"""Live paper trading: the research rule applied to live data, forward in time.

Simulated only. Nothing here can place an order: there is no order code and no
API key anywhere in this project. Each window gets at most one paper trade, at
the live ask, charged Kalshi's fee, and settled on Kalshi's official result.
Forward paper results are the honest test of a backtest.
"""

from __future__ import annotations

import json
import math
import time
from pathlib import Path
from statistics import median

from .kalshi import Market
from .research import Obs, fee, predict
from .timeutil import hms

SCHEMA = """
CREATE TABLE IF NOT EXISTS paper_trades (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ticker TEXT NOT NULL UNIQUE,
    ts REAL NOT NULL, secs_left REAL, side TEXT NOT NULL, price REAL NOT NULL,
    contracts INTEGER NOT NULL, fee REAL NOT NULL,
    p_model REAL, p_market REAL, edge REAL, standin REAL, target REAL,
    result TEXT, pnl REAL, settled_at REAL
);
"""

DEFAULT_STRATEGY = {
    "k": 1.0, "half_life_min": 60.0, "blend_w": None,
    "rule": {"model": "rw", "edge": 0.05, "band": [60, 600]},
    "contracts": 10, "fee_rate": 0.07, "verdict": "untested",
    "verdict_text": "No research run yet: run `python research.py --download 60`. Using a default rule.",
}


PAPER_TABLES = ("paper_trades", "paper_final_minute")  # fixed names, never user input


def settle_trade(conn, table: str, ticker: str, result: str) -> tuple[bool, float] | None:
    """Settle the open paper trade for a window. Returns (won, pnl) or None."""
    assert table in PAPER_TABLES
    row = conn.execute(f"SELECT id, side, price, contracts, fee FROM {table} WHERE ticker=? AND result IS NULL",
                       (ticker,)).fetchone()
    if not row or result not in ("yes", "no"):
        return None
    won = row["side"] == result
    pnl = row["contracts"] * ((1.0 if won else 0.0) - row["price"]) - row["fee"]
    conn.execute(f"UPDATE {table} SET result=?, pnl=?, settled_at=? WHERE id=?", (result, pnl, time.time(), row["id"]))
    conn.commit()
    return won, pnl


def summarize_trades(conn, table: str) -> dict:
    assert table in PAPER_TABLES
    rows = [dict(r) for r in conn.execute(f"SELECT * FROM {table} ORDER BY ts")]
    done = [r for r in rows if r["result"]]
    eq, curve = 0.0, []
    for r in done:
        eq += r["pnl"]
        curve.append([r["settled_at"] or r["ts"], round(eq, 2)])
    contracts = sum(r["contracts"] for r in done)
    return {
        "trades": len(done),
        "open": len(rows) - len(done),
        "wins": sum(1 for r in done if r["side"] == r["result"]),
        "pnl": sum(r["pnl"] for r in done),
        "fees": sum(r["fee"] for r in done),
        "per_contract_c": 100 * sum(r["pnl"] for r in done) / contracts if contracts else None,
        "curve": curve[-500:],
        "recent": [{k: r[k] for k in ("ticker", "ts", "secs_left", "side", "price", "contracts", "p_model",
                                      "p_market", "edge", "result", "pnl")} for r in rows[-12:]][::-1],
    }


class PaperTrader:
    def __init__(self, store, strategy_path: Path | None, demo: bool = False, out=print):
        self.store, self.out, self.demo = store, out, demo
        self.path = Path(strategy_path) if strategy_path else None
        store.conn.executescript(SCHEMA)
        store.conn.commit()
        self.cfg = dict(DEFAULT_STRATEGY)
        if self.path and self.path.exists():
            try:
                self.cfg.update(json.loads(self.path.read_text(encoding="utf-8")))
            except (OSError, ValueError):
                pass
        model = self.cfg.get("rule", {}).get("model")
        if (model == "blend" and not self.cfg.get("blend_w")) or (model == "calib" and not self.cfg.get("calib")):
            self.cfg["rule"] = dict(DEFAULT_STRATEGY["rule"])
        self.signal: dict | None = None
        self._sigma = (0.0, None)
        self._basis = (0.0, 0.0)
        self._summary = (0.0, None)
        self.settle_pending()

    # ------------------------------------------------------------- inputs
    def describe(self) -> str:
        r = self.cfg["rule"]
        return (f"Paper trader (simulated, no orders): {r['model']} model, edge >= {r['edge'] * 100:.0f}c after fees, "
                f"{r['band'][0]}-{r['band'][1]} s before close, {self.cfg['contracts']} contracts. "
                f"Backtest verdict: {self.cfg['verdict'].replace('_', ' ').upper()}.")

    def sigma(self, now: float) -> float | None:
        """EWMA volatility of one-minute stand-in moves, $/sqrt(s). Recomputed every 30 s."""
        if now - self._sigma[0] < 30 and self._sigma[1] is not None:
            return self._sigma[1]
        rows = self.store.conn.execute(
            "SELECT ts, standin FROM ticks WHERE ts >= ? AND standin IS NOT NULL ORDER BY ts", (now - 6 * 3600,)
        ).fetchall()
        closes: dict[int, float] = {}
        for ts, s in rows:
            closes[int(ts // 60)] = s
        mins = sorted(closes)
        if len(mins) < 20:
            self._sigma = (now, None)
            return None
        lam = 0.5 ** (1 / float(self.cfg.get("half_life_min", 60)))
        v = None
        for a, b in zip(mins, mins[1:]):
            gap = max(1, b - a)
            d2 = (closes[b] - closes[a]) ** 2 / gap
            v = d2 if v is None else lam * v + (1 - lam) * d2
        sig = math.sqrt(v / 60.0) if v else None
        self._sigma = (now, sig)
        return sig

    def basis(self, now: float) -> float:
        """Target minus stand-in at the open, median of recent windows (BRTI vs our proxy)."""
        if now - self._basis[0] < 60:
            return self._basis[1]
        rows = self.store.conn.execute(
            "SELECT target - standin_open FROM windows WHERE target IS NOT NULL AND standin_open IS NOT NULL"
            " ORDER BY open_ts DESC LIMIT 8").fetchall()
        b = median(r[0] for r in rows) if rows else 0.0
        self._basis = (now, b)
        return b

    def momentum(self, now: float, s: float) -> float:
        r = self.store.conn.execute(
            "SELECT standin FROM ticks WHERE ts <= ? AND standin IS NOT NULL ORDER BY ts DESC LIMIT 1", (now - 300,)
        ).fetchone()
        return s - r[0] if r else 0.0

    # ------------------------------------------------------------ trading
    def on_tick(self, ts: float, m: Market | None, fresh: bool, standin: float | None) -> dict | None:
        rule, C = self.cfg["rule"], int(self.cfg["contracts"])
        sig = {"ts": ts, "rule": rule, "status": "no_data"}
        self.signal = sig
        if not (m and fresh and standin and m.target and m.close_ts and m.yes_bid is not None and m.yes_ask):
            return sig
        L = m.close_ts - ts
        sigma = self.sigma(ts)
        sig.update(ticker=m.ticker, L=L, p_market=(m.yes_bid + m.yes_ask) / 2, sigma=sigma)
        if sigma is None or L < 60 or not (0 <= m.yes_bid < m.yes_ask <= 1):
            sig["status"] = "warming_up" if sigma is None else "final_minute"
            return sig
        o = Obs(day="", ticker=m.ticker, close_ts=m.close_ts, L=L, S=standin, K=m.target, bid=m.yes_bid,
                ask=m.yes_ask, next_bid=None, next_ask=None, sig=sigma, mom=self.momentum(ts, standin),
                basis=self.basis(ts), y=0)
        p = predict(o, rule["model"], self.cfg)
        ya, na = m.yes_ask, 1 - m.yes_bid
        ev_y = p - ya - fee(ya, C, self.cfg["fee_rate"]) / C
        ev_n = (1 - p) - na - fee(na, C, self.cfg["fee_rate"]) / C
        side, ev = ("yes", ev_y) if ev_y >= ev_n else ("no", ev_n)
        in_band = rule["band"][0] <= L <= rule["band"][1]
        sig.update(p_model=p, ev_yes=ev_y, ev_no=ev_n, best_side=side, best_ev=ev, in_band=in_band)
        traded = self.store.conn.execute("SELECT side, price FROM paper_trades WHERE ticker=?", (m.ticker,)).fetchone()
        if traded:
            sig.update(status="traded", traded_side=traded[0], traded_price=traded[1])
            return sig
        if not in_band:
            sig["status"] = "waiting"
            return sig
        if ev < rule["edge"] or not 0.005 < (ya if side == "yes" else na) < 0.995:
            sig["status"] = "no_edge"
            return sig
        price = ya if side == "yes" else na
        f = fee(price, C, self.cfg["fee_rate"])
        self.store.conn.execute(
            "INSERT OR IGNORE INTO paper_trades(ticker, ts, secs_left, side, price, contracts, fee, p_model, p_market,"
            " edge, standin, target) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",
            (m.ticker, ts, L, side, price, C, f, p, sig["p_market"], ev, standin, m.target))
        self.store.conn.commit()
        self._summary = (0.0, None)
        sig.update(status="traded", traded_side=side, traded_price=price)
        self.out(f"{hms(ts)}   PAPER BUY {side.upper()} x{C} @ {price * 100:.1f}c  {m.ticker}  "
                 f"(model {p * 100:.1f}% vs market {sig['p_market'] * 100:.1f}%, edge {ev * 100:+.1f}c)"
                 "  - simulated, no order sent")
        return sig

    def settle(self, ticker: str, result: str) -> None:
        done = settle_trade(self.store.conn, "paper_trades", ticker, result)
        if done:
            self._summary = (0.0, None)
            won, pnl = done
            self.out(f"{hms(time.time())}   PAPER {'WIN ' if won else 'LOSS'} {ticker}: {pnl:+.2f} "
                     f"(paper total {self.summary()['pnl']:+.2f})")

    def settle_pending(self) -> None:
        for r in self.store.conn.execute(
            "SELECT p.ticker, w.kalshi_result FROM paper_trades p JOIN windows w ON w.ticker = p.ticker"
            " WHERE p.result IS NULL AND w.kalshi_result IS NOT NULL").fetchall():
            self.settle(r[0], r[1])

    # ------------------------------------------------------------ reporting
    def summary(self) -> dict:
        if time.time() - self._summary[0] < 5 and self._summary[1]:
            return self._summary[1]
        s = summarize_trades(self.store.conn, "paper_trades")
        self._summary = (time.time(), s)
        return s

    def strategy_info(self) -> dict:
        wf = (self.cfg.get("walk_forward") or {}).get("at the quoted ask") or {}
        st = (self.cfg.get("walk_forward") or {}).get("one-minute-late fill") or {}
        return {"verdict": self.cfg.get("verdict"), "verdict_text": self.cfg.get("verdict_text"),
                "rule": self.cfg.get("rule"), "data": self.cfg.get("data"), "demo": self.demo,
                "wf": {"trades": wf.get("trades"), "per_contract_c": wf.get("per_contract_c"),
                       "ci95_c": wf.get("ci95_c"), "stress_c": st.get("per_contract_c"),
                       "stress_ci95_c": st.get("ci95_c")}}
