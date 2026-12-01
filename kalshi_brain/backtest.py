"""Phase 2 starter: is there any edge in your recorded data, after fees?

This does NOT trade. It replays what the recorder saw and asks two questions:

1. Calibration - when the market priced Yes at X cents, how often did Up win?
   (If the market is well calibrated, there is little to exploit.)
2. A simple model - a random-walk estimate of P(Up) from the stand-in's distance
   to the target, with volatility fitted on the first half of the data. Would
   buying whichever side the model thinks is cheap have made money on the
   second half, after Kalshi's fee?

Fills are assumed at the recorded ask for a small size. Real fills, latency and
queue position will be worse, so treat a positive result as "worth a closer
look", never as "free money".
"""

from __future__ import annotations

import math
from dataclasses import dataclass

from .store import Store

AVG_WINDOW = 60.0  # Kalshi settles on the 60-second average before the close


def phi(x: float) -> float:
    return 0.5 * (1 + math.erf(x / math.sqrt(2)))


def kalshi_fee(price: float, contracts: int, rate: float = 0.07) -> float:
    """Taker fee in dollars for one order: round_up(rate * C * P * (1 - P)) to the cent."""
    raw = rate * contracts * price * (1 - price)
    return math.ceil(raw * 100 - 1e-9) / 100


@dataclass
class Sample:
    ticker: str
    close_ts: float
    secs_left: float
    standin: float
    target: float
    yes_bid: float
    yes_ask: float
    no_ask: float
    outcome: int  # 1 = Up (Yes won)

    @property
    def mid(self) -> float:
        return (self.yes_bid + self.yes_ask) / 2


def model_p_up(standin: float, target: float, secs_left: float, sigma: float) -> float:
    """P(60 s average at close >= target) if price is a driftless random walk.

    The variance of a 60-second average that ends `secs_left` from now is
    sigma^2 * (secs_left - 60) + sigma^2 * 60 / 3 = sigma^2 * (secs_left - 40).
    """
    var = sigma * sigma * max(secs_left - 40.0, 1.0)
    return phi((standin - target) / math.sqrt(var))


def load(store: Store, checkpoints: list[float], tolerance: float = 6.0):
    """Samples at each checkpoint (seconds before close) plus per-window tick paths."""
    windows = {
        w["ticker"]: w for w in store.all_windows()
        if w["source"] == "live" and w["kalshi_result"] in ("yes", "no") and w["target"] is not None
    }
    by_ticker: dict[str, list] = {}
    for r in store.conn.execute(
        "SELECT ts, ticker, standin, yes_bid, yes_ask, no_ask, secs_left FROM ticks "
        "WHERE yes_ask IS NOT NULL AND standin IS NOT NULL AND ticker IS NOT NULL ORDER BY ts"
    ):
        if r["ticker"] in windows:
            by_ticker.setdefault(r["ticker"], []).append(dict(r))

    samples: list[Sample] = []
    for tk, ticks in by_ticker.items():
        w = windows[tk]
        for cp in checkpoints:
            best = min(ticks, key=lambda t: abs(t["secs_left"] - cp))
            if abs(best["secs_left"] - cp) > tolerance or best["yes_bid"] is None:
                continue
            samples.append(Sample(tk, w["close_ts"], best["secs_left"], best["standin"], w["target"],
                                  best["yes_bid"], best["yes_ask"], best["no_ask"] if best["no_ask"] is not None else 1 - best["yes_bid"],
                                  1 if w["kalshi_result"] == "yes" else 0))
    samples.sort(key=lambda s: (s.close_ts, -s.secs_left))
    return samples, by_ticker, windows


def fit_sigma(paths: list[list[dict]], step: float = 30.0) -> float | None:
    """Volatility in $/sqrt(s) from stand-in changes sampled about every `step` seconds."""
    num = den = 0.0
    for ticks in paths:
        last = None
        for t in ticks:
            if last is None or t["ts"] - last["ts"] >= step:
                if last is not None and t["ts"] - last["ts"] <= 3 * step:
                    num += (t["standin"] - last["standin"]) ** 2
                    den += t["ts"] - last["ts"]
                last = t
    return math.sqrt(num / den) if den > 0 else None


def brier(pairs) -> float | None:
    pairs = list(pairs)
    return sum((p - y) ** 2 for p, y in pairs) / len(pairs) if pairs else None


def calibration(pairs, buckets: int = 10):
    rows = []
    for b in range(buckets):
        lo, hi = b / buckets, (b + 1) / buckets
        sel = [(p, y) for p, y in pairs if lo <= p < hi or (b == buckets - 1 and p == 1.0)]
        if sel:
            rows.append((lo, hi, len(sel), sum(p for p, _ in sel) / len(sel), sum(y for _, y in sel) / len(sel)))
    return rows


def simulate(samples: list[Sample], sigma: float, edge: float, contracts: int, fee_rate: float):
    """At most one trade per window: the first checkpoint where the model sees `edge` after fees."""
    trades, seen = [], set()
    for s in samples:
        if s.ticker in seen:
            continue
        p = model_p_up(s.standin, s.target, s.secs_left, sigma)
        options = []
        for side, price, win_prob, won in (("yes", s.yes_ask, p, s.outcome == 1), ("no", s.no_ask, 1 - p, s.outcome == 0)):
            if not 0 < price < 1:
                continue
            fee = kalshi_fee(price, contracts, fee_rate) / contracts
            options.append((win_prob - price - fee, side, price, fee, won))
        if not options:
            continue
        best = max(options)
        if best[0] < edge:
            continue
        ev, side, price, fee, won = best
        seen.add(s.ticker)
        pnl = contracts * ((1.0 if won else 0.0) - price - fee)
        trades.append({"ticker": s.ticker, "secs_left": s.secs_left, "side": side, "price": price,
                       "model": p if side == "yes" else 1 - p, "fee": fee * contracts, "won": won, "pnl": pnl})
    return trades


def summarize(trades: list[dict]) -> dict:
    if not trades:
        return {"trades": 0}
    pnl = [t["pnl"] for t in trades]
    eq = peak = dd = 0.0
    for x in pnl:
        eq += x
        peak = max(peak, eq)
        dd = max(dd, peak - eq)
    cost = sum(t["price"] for t in trades)
    return {
        "trades": len(trades),
        "win_rate": sum(t["won"] for t in trades) / len(trades),
        "avg_price": cost / len(trades),
        "fees": sum(t["fee"] for t in trades),
        "pnl": sum(pnl),
        "pnl_per_trade": sum(pnl) / len(trades),
        "max_drawdown": dd,
    }


def run(store: Store, checkpoints=(600, 300, 180, 120, 60), edge: float = 0.03, contracts: int = 10,
        fee_rate: float = 0.07, out=print) -> dict:
    samples, paths, windows = load(store, list(checkpoints))
    n_windows = len({s.ticker for s in samples})
    out(f"Kalshi Brain - Phase 2 backtest  (read-only replay of {store.path})")
    out(f"  settled live windows with quotes: {n_windows}   samples: {len(samples)}   checkpoints (s before close): {list(checkpoints)}")
    if n_windows < 40:
        out("  Not enough recorded windows yet (need at least 40 settled ones). Keep the recorder running.")
        return {"windows": n_windows}

    tickers = sorted({s.ticker for s in samples}, key=lambda t: windows[t]["close_ts"])
    split = tickers[len(tickers) // 2]
    split_ts = windows[split]["close_ts"]
    train = [s for s in samples if s.close_ts < split_ts]
    test = [s for s in samples if s.close_ts >= split_ts]
    sigma = fit_sigma([paths[t] for t in tickers if windows[t]["close_ts"] < split_ts])
    if not sigma:
        out("  Could not estimate volatility from the first half of the data.")
        return {"windows": n_windows}
    out(f"  fitted on first half: {len({s.ticker for s in train})} windows, sigma = ${sigma:.2f}/sqrt(s) "
        f"(~${sigma * 30:.0f} per 15 min)")
    out(f"  evaluated on second half: {len({s.ticker for s in test})} windows (out of sample)\n")

    mkt = [(s.mid, s.outcome) for s in test]
    mdl = [(model_p_up(s.standin, s.target, s.secs_left, sigma), s.outcome) for s in test]
    out("  Brier score (lower is better; 0.25 = coin flip):")
    out(f"    market price : {brier(mkt):.4f}")
    out(f"    simple model : {brier(mdl):.4f}")
    for cp in checkpoints:
        sub = [s for s in test if abs(s.secs_left - cp) <= 6]
        if sub:
            bm = brier((s.mid, s.outcome) for s in sub)
            bo = brier((model_p_up(s.standin, s.target, s.secs_left, sigma), s.outcome) for s in sub)
            out(f"      {int(cp):>4}s left: market {bm:.4f}  model {bo:.4f}  (n={len(sub)})")

    out("\n  Market calibration (out of sample): when Yes cost X, how often did Up win?")
    out("    price bucket     n   avg price   Up won")
    for lo, hi, n, avg, freq in calibration(mkt):
        out(f"    {lo * 100:>3.0f}-{hi * 100:<3.0f}c   {n:>5}   {avg * 100:>7.1f}c   {freq * 100:>5.1f}%")

    res = {}
    for name, part in (("in-sample (first half)", train), ("OUT-OF-SAMPLE (second half)", test)):
        s = summarize(simulate(part, sigma, edge, contracts, fee_rate))
        res[name] = s
        out(f"\n  Strategy: buy the side the model thinks is >= {edge * 100:.0f}c underpriced after fees, "
            f"{contracts} contracts, max one trade per window - {name}")
        if not s["trades"]:
            out("    no trades")
            continue
        out(f"    trades {s['trades']}   win rate {s['win_rate'] * 100:.1f}%   avg price {s['avg_price'] * 100:.1f}c")
        out(f"    fees ${s['fees']:.2f}   P&L ${s['pnl']:+.2f}   per trade ${s['pnl_per_trade']:+.3f}   "
            f"max drawdown ${s['max_drawdown']:.2f}")
    out("\n  Caveats: fills assumed at the recorded ask with no slippage or latency; one week is a small sample;")
    out("  the stand-in is not BRTI. Only the out-of-sample line means anything, and even that is optimistic.")
    return {"windows": n_windows, "sigma": sigma, "results": res}
