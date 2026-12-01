"""Lag meter: how many seconds does Kalshi's price trail Bitcoin, and is the gap worth trading?

From the recorder's samples (every 2 s, every 1 s in the final 70 s) it rebuilds two series on a
one-second grid inside each window:
    F(t)  fair chance of Up from the stand-in price (fairvalue.p_up)
    M(t)  Kalshi's mid price
and measures
  1. lag: the shift k that best lines up changes in F with later changes in M (cross-correlation);
  2. catch-up: after F and M disagree by 3c or more, how much of the gap M closes 2-30 s later;
  3. a speed test: buy the side F favours when the gap beats Kalshi's fee by a threshold, filled
     1 s later (and 3 s later as a stress test), held to settlement. Threshold chosen on the earlier
     half of the windows, scored on the later half with a day-level bootstrap 95% range.

Sampling every 1-2 s over home internet sets the resolution: lags under a second can't be seen.
"""

from __future__ import annotations

import json
import math
import time
from pathlib import Path

from .fairvalue import bootstrap_trades, RecordedWindow, load_recorded, p_up, side_edges, verdict
from .research import fee, per_contract_cents

CONTRACTS = 10
SHIFTS = range(-6, 13)            # seconds; positive = Kalshi moves after the fair value
DIFF = 2                          # seconds between the samples a change is measured over
CATCHUP = (2, 5, 10, 20, 30)
GAP = 0.03
THRESHOLDS = (0.01, 0.02, 0.03, 0.05, 0.08)
MIN_WINDOWS = 100
MIN_TRAIN_TRADES = 20
STALE = 3.0                       # a grid point is valid only if both samples are this fresh


def grid(w: RecordedWindow) -> dict:
    """One-second grid of (F, M, bid, ask) for the window, None where data is missing or stale."""
    n = int(w.close_ts - w.open_ts)
    F, M, B, A = [None] * n, [None] * n, [None] * n, [None] * n
    series, quotes = w.series, w.quotes
    si = qi = 0
    fm_sum, fm_n, fj = 0.0, 0, 0
    final = [(t, v) for t, v in series if t >= w.close_ts - 60]
    for k in range(n):
        t = w.open_ts + k
        while si + 1 < len(series) and series[si + 1][0] <= t:
            si += 1
        while qi + 1 < len(quotes) and quotes[qi + 1].ts <= t:
            qi += 1
        if not series or not quotes or series[si][0] > t or quotes[qi].ts > t:
            continue
        if t - series[si][0] > STALE or t - quotes[qi].ts > STALE:
            continue
        L = w.close_ts - t
        obs = None
        if L < 60:
            while fj < len(final) and final[fj][0] <= t:
                fm_sum += final[fj][1]
                fm_n += 1
                fj += 1
            obs = fm_sum / fm_n if fm_n else None
        q = quotes[qi]
        F[k] = p_up(series[si][1], w.K, L, w.sigma, obs, w.bias, w.err)
        M[k], B[k], A[k] = q.mid, q.bid, q.ask
    return {"F": F, "M": M, "B": B, "A": A, "w": w}


def lag_curve(grids: list[dict]) -> dict[int, float | None]:
    """Pearson correlation of fair-value changes with Kalshi changes k seconds later (running sums)."""
    acc = {k: [0, 0.0, 0.0, 0.0, 0.0, 0.0] for k in SHIFTS}  # n, sx, sy, sxx, syy, sxy
    for g in grids:
        F, M = g["F"], g["M"]
        n = len(F)
        for t in range(DIFF, n):
            if F[t] is None or F[t - DIFF] is None or not 0.05 < F[t] < 0.95:
                continue
            x = F[t] - F[t - DIFF]
            for k in SHIFTS:
                a, b = t + k, t + k - DIFF
                if 0 <= b and a < n and M[a] is not None and M[b] is not None:
                    y = M[a] - M[b]
                    r = acc[k]
                    r[0] += 1
                    r[1] += x
                    r[2] += y
                    r[3] += x * x
                    r[4] += y * y
                    r[5] += x * y
    out = {}
    for k, (n, sx, sy, sxx, syy, sxy) in acc.items():
        if n < 30:
            out[k] = None
            continue
        vx, vy = sxx - sx * sx / n, syy - sy * sy / n
        out[k] = (sxy - sx * sy / n) / math.sqrt(vx * vy) if vx > 0 and vy > 0 else None
    return out


def catch_up(grids: list[dict]) -> list[dict]:
    """After a gap of >= GAP between fair value and market: average move of each toward the other."""
    acc = {d: [0.0, 0.0, 0] for d in CATCHUP}
    gap_sum = n_events = 0
    for g in grids:
        F, M = g["F"], g["M"]
        last = -999
        for t in range(len(F)):
            if F[t] is None or M[t] is None or t - last < 10 or not 0.05 < M[t] < 0.95:
                continue
            gap = F[t] - M[t]
            if abs(gap) < GAP:
                continue
            last, s = t, (1 if gap > 0 else -1)
            gap_sum += abs(gap)
            n_events += 1
            for d in CATCHUP:
                if t + d < len(F) and M[t + d] is not None and F[t + d] is not None:
                    acc[d][0] += s * (M[t + d] - M[t])
                    acc[d][1] += s * (F[t + d] - F[t])
                    acc[d][2] += 1
    avg_gap = gap_sum / n_events if n_events else 0.0
    return [{"after_s": d, "events": c, "market_move_c": 100 * m / c if c else None,
             "fair_move_c": 100 * f / c if c else None,
             "share_closed": (m / c) / avg_gap if c and avg_gap else None, "avg_gap_c": 100 * avg_gap}
            for d, (m, f, c) in acc.items()]


def simulate(grids: list[dict], threshold: float, delay: int = 1, contracts: int = CONTRACTS) -> list[dict]:
    trades = []
    for g in grids:
        F, B, A, w = g["F"], g["B"], g["A"], g["w"]
        n = len(F)
        for t in range(n):
            if F[t] is None or w.close_ts - (w.open_ts + t) < 5:
                continue
            side, ev, _ = side_edges(F[t], B[t], A[t], contracts, fee)
            if ev < threshold:
                continue
            k = t + delay
            if k >= n or A[k] is None:
                break
            price = A[k] if side == "yes" else 1 - B[k]
            if not 0.005 < price < 0.995:
                break
            won = (w.y == 1) if side == "yes" else (w.y == 0)
            f = fee(price, contracts)
            fair_at_fill = F[k] if F[k] is not None else F[t]
            trades.append({"day": w.day, "ticker": w.ticker, "side": side, "price": price, "won": won, "fee": f,
                           "pnl": contracts * ((1.0 if won else 0.0) - price) - f,
                           "model_edge": (fair_at_fill if side == "yes" else 1 - fair_at_fill) - price - f / contracts})
            break
    return trades


def _stats(tr: list[dict]) -> dict:
    lo, hi = bootstrap_trades(tr, CONTRACTS)
    return {"trades": len(tr), "win_rate": sum(t["won"] for t in tr) / len(tr) if tr else None,
            "pnl": sum(t["pnl"] for t in tr), "per_contract_c": per_contract_cents(tr), "ci95_c": [lo, hi],
            "model_edge_c": 100 * sum(t["model_edge"] for t in tr) / len(tr) if tr else None,
            "yes_no": [sum(t["side"] == "yes" for t in tr), sum(t["side"] == "no" for t in tr)]}


def run(store, out=print, result_path: Path | None = None) -> dict:
    t0 = time.time()
    windows = [w for w in load_recorded(store) if len(w.quotes) >= 100]
    grids = [grid(w) for w in windows]
    out("Lag meter - how far does Kalshi's price trail Bitcoin? (no trading)")
    out(f"  windows with enough samples: {len(grids)} (need {MIN_WINDOWS}+ for a verdict)")
    res: dict = {"created": time.time(), "windows": len(grids), "contracts": CONTRACTS}
    if not grids:
        v, text = verdict({}, {}, 0, 0, enough_data=False)
        res.update(verdict=v, verdict_text=text)
        out(f"  VERDICT: {v.upper().replace('_', ' ')} - {text}")
        if result_path:
            result_path.write_text(json.dumps(res, indent=1))
        return res

    curve = lag_curve(grids)
    valid = {k: c for k, c in curve.items() if c is not None}
    lag = max(valid, key=valid.get) if valid else None
    res["lag_s"], res["lag_curve"] = lag, [[k, c] for k, c in curve.items()]
    out("\n  1. lag: correlation of fair-value changes with Kalshi's changes k seconds later")
    for k, c in curve.items():
        if c is not None:
            out(f"    {k:+3d} s  {c:+.3f}  {'#' * int(max(c, 0) * 40)}")
    if lag is not None:
        note = "(Kalshi moves after Bitcoin)" if lag > 0 else "(no measurable delay at this sampling rate)"
        if len(grids) < MIN_WINDOWS:
            note += " - too little data to trust yet"
        out(f"    -> best match at {lag:+d} s {note}")

    cu = catch_up(grids)
    res["catch_up"] = cu
    out(f"\n  2. catch-up after a gap of {GAP * 100:.0f}c or more (average gap {cu[0]['avg_gap_c']:.1f}c):")
    out("    after   events   market moved toward fair   fair value moved   share of gap closed")
    for r in cu:
        if r["events"]:
            out(f"    {r['after_s']:>3} s   {r['events']:>6}   {r['market_move_c']:+8.2f}c"
                f"               {r['fair_move_c']:+7.2f}c          {r['share_closed'] * 100:5.0f}%")

    half = len(grids) // 2
    train, test = grids[:half], grids[half:]
    out(f"\n  3. speed test, thresholds on the earlier {len(train)} windows (in-sample, filled 1 s later):")
    best = None
    for th in THRESHOLDS:
        tr = simulate(train, th)
        pc = per_contract_cents(tr)
        out(f"    gap >= {th * 100:>3.0f}c after fee   {len(tr):>4} trades   {pc:+6.2f}c/contract")
        if len(tr) >= MIN_TRAIN_TRADES and (best is None or pc > best[0]):
            best = (pc, th)
    chosen = best[1] if best and best[0] > 0 else None
    res["threshold"] = chosen if chosen is not None else (best[1] if best else THRESHOLDS[1])
    if chosen is None:
        out("    nothing made money on the earlier windows -> sits out on the later ones")
        base, stress = _stats([]), _stats([])
    else:
        base = _stats(simulate(test, chosen, delay=1))
        stress = _stats(simulate(test, chosen, delay=3))
        for name, s in (("filled 1 s later", base), ("filled 3 s later", stress)):
            out(f"\n  LATER {len(test)} WINDOWS (not used for choosing), gap >= {chosen * 100:.0f}c, {name}:")
            if not s["trades"]:
                out("    no trades")
                continue
            out(f"    trades {s['trades']}   win rate {s['win_rate'] * 100:.1f}%   YES/NO {s['yes_no'][0]}/{s['yes_no'][1]}")
            out(f"    P&L ${s['pnl']:+.2f}  =  {s['per_contract_c']:+.2f}c per contract   "
                f"95% range [{s['ci95_c'][0]:+.2f}c, {s['ci95_c'][1]:+.2f}c]")
            out(f"    model-estimated edge at the fill: {s['model_edge_c']:+.2f}c per contract "
                "(fair value when filled minus price and fee; low-noise, but only as good as the model)")
        out("    Holding to settlement adds about +-50c of luck per trade, so confirming a few-cent speed edge"
            " takes hundreds of trades.")
    v, text = verdict(base, stress, *base["yes_no"], enough_data=len(grids) >= MIN_WINDOWS)
    res.update(test=base, test_late_fill=stress, verdict=v, verdict_text=text)
    out(f"\n  VERDICT: {v.upper().replace('_', ' ')} - {text}  ({time.time() - t0:.0f}s)")
    if result_path:
        result_path.write_text(json.dumps(res, indent=1))
        out(f"  wrote {result_path}")
    return res
