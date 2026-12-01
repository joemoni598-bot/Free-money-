"""Final-minute analyzer: does Kalshi's price lag the locked-in part of the settlement average?

Uses the recorder's own one-second samples from the last 60 seconds of each window. For every
sample it computes the fair chance of Up from the average so far plus the spot price (see
fairvalue.p_up), and compares it with Kalshi's bid/ask at that moment.

Test: in each window, buy the first time inside a time band (e.g. 25 to 5 seconds before the
close) that the fair value beats the ask by a threshold after Kalshi's fee; hold to settlement.
The band and threshold are chosen on the earlier half of the windows and scored on the later half
only, with a day-level bootstrap 95% range, and again with the fill one sample (about a second) later.
"""

from __future__ import annotations

import json
import time
from dataclasses import dataclass
from pathlib import Path

from .fairvalue import bootstrap_trades, RecordedWindow, Quote, load_recorded, p_up, side_edges, verdict
from .research import brier, fee, log_loss, per_contract_cents

CONTRACTS = 10
THRESHOLDS = (0.005, 0.01, 0.02, 0.03, 0.05)
BANDS = ((5, 55), (5, 40), (5, 25), (5, 15), (25, 55))   # seconds before close
MIN_FINAL_QUOTES = 20       # samples needed in a window's last minute
MIN_WINDOWS = 100           # about a day of good coverage before any verdict
MIN_TRAIN_TRADES = 20


@dataclass
class Row:
    w: RecordedWindow
    L: float
    p: float
    q: Quote
    nxt: Quote | None
    locked: float            # share of the settlement average already fixed (0..1)


def final_rows(windows: list[RecordedWindow]) -> list[list[Row]]:
    out = []
    for w in windows:
        qs = [q for q in w.quotes if w.close_ts - 60 <= q.ts < w.close_ts]
        if len(qs) < MIN_FINAL_QUOTES:
            continue
        fs = [(t, v) for t, v in w.series if w.close_ts - 60 <= t < w.close_ts]
        rows, j, total = [], 0, 0.0
        for i, q in enumerate(qs):
            while j < len(fs) and fs[j][0] <= q.ts:  # running locked-in average
                total += fs[j][1]
                j += 1
            L = w.close_ts - q.ts
            obs = total / j if j else None
            p = p_up(q.S, w.K, L, w.sigma, obs, w.bias, w.err)
            rows.append(Row(w, L, p, q, qs[i + 1] if i + 1 < len(qs) else None, (60 - L) / 60))
        out.append(rows)
    return out


def simulate(windows_rows: list[list[Row]], threshold: float, band=(5, 55), stress: bool = False,
             contracts: int = CONTRACTS) -> list[dict]:
    trades = []
    for rows in windows_rows:
        for r in rows:
            if not band[0] <= r.L <= band[1]:
                continue
            side, ev, price = side_edges(r.p, r.q.bid, r.q.ask, contracts, fee)
            if ev < threshold or not 0.005 < price < 0.995:
                continue
            size = r.q.ask_size if side == "yes" else r.q.bid_size
            if stress:  # the order lands one sample later
                if r.nxt is None:
                    break
                price = r.nxt.ask if side == "yes" else 1 - r.nxt.bid
                size = r.nxt.ask_size if side == "yes" else r.nxt.bid_size
                if not 0 < price < 1:
                    break
            won = (r.w.y == 1) if side == "yes" else (r.w.y == 0)
            f = fee(price, contracts)
            trades.append({"day": r.w.day, "ticker": r.w.ticker, "L": r.L, "side": side, "price": price,
                           "p": r.p if side == "yes" else 1 - r.p, "won": won, "fee": f,
                           "size_ok": size is None or size >= contracts,
                           "pnl": contracts * ((1.0 if won else 0.0) - price) - f})
            break
    return trades


def _stats(tr: list[dict]) -> dict:
    lo, hi = bootstrap_trades(tr, CONTRACTS)
    return {"trades": len(tr), "win_rate": sum(t["won"] for t in tr) / len(tr) if tr else None,
            "avg_price": sum(t["price"] for t in tr) / len(tr) if tr else None,
            "pnl": sum(t["pnl"] for t in tr), "per_contract_c": per_contract_cents(tr), "ci95_c": [lo, hi],
            "size_ok_pct": sum(t["size_ok"] for t in tr) / len(tr) if tr else None,
            "yes_no": [sum(t["side"] == "yes" for t in tr), sum(t["side"] == "no" for t in tr)]}


def run(store, out=print, result_path: Path | None = None) -> dict:
    t0 = time.time()
    wr = final_rows(load_recorded(store))
    out("Final-minute analyzer - does Kalshi lag the locked-in settlement average? (no trading)")
    out(f"  windows with a well-recorded final minute: {len(wr)} (need {MIN_WINDOWS}+ for a verdict)")
    res: dict = {"created": time.time(), "windows": len(wr), "contracts": CONTRACTS}
    if not wr:
        v, text = verdict({}, {}, 0, 0, enough_data=False)
        res.update(verdict=v, verdict_text=text)
        out(f"  VERDICT: {v.upper().replace('_', ' ')} - {text}")
        if result_path:
            result_path.write_text(json.dumps(res, indent=1))
        return res

    rows = [r for rs in wr for r in rs]
    out("\n  how well does each side read the final minute? (log loss, lower is better)")
    out("    seconds left   samples   market    fair value (locked-in average + spot)")
    quality = []
    for lo, hi in ((45, 60), (30, 45), (15, 30), (0, 15)):
        sel = [r for r in rows if lo <= r.L < hi]
        if sel:
            m = log_loss((r.q.mid, r.w.y) for r in sel)
            f = log_loss((r.p, r.w.y) for r in sel)
            quality.append({"band": [lo, hi], "n": len(sel), "market": m, "fair": f})
            out(f"    {hi:>3}-{lo:<3}s      {len(sel):>7}   {m:.4f}    {f:.4f}")
    out(f"    all            {len(rows):>7}   Brier market {brier((r.q.mid, r.w.y) for r in rows):.4f}"
        f"   fair {brier((r.p, r.w.y) for r in rows):.4f}")
    res["quality"] = quality

    half = len(wr) // 2
    train, test = wr[:half], wr[half:]
    out(f"\n  best time bands x thresholds on the earlier {len(train)} windows (in-sample, for choosing only):")
    tried = []
    for band in BANDS:
        for th in THRESHOLDS:
            tr = simulate(train, th, band)
            if len(tr) >= MIN_TRAIN_TRADES:
                tried.append((per_contract_cents(tr), th, band, len(tr)))
    tried.sort(reverse=True)
    for pc, th, band, n in tried[:5]:
        out(f"    {band[1]:>2}-{band[0]:<2}s left, edge >= {th * 100:>3.1f}c   {n:>4} trades   {pc:+6.2f}c/contract")
    best = tried[0] if tried else None
    chosen = best if best and best[0] > 0 else None
    pick = chosen or best or (0, THRESHOLDS[2], (5, 25), 0)
    res["threshold"], res["band"] = pick[1], list(pick[2])
    if chosen is None:
        out("    nothing made money on the earlier windows -> the rule sits out on the later ones")
        base, stress = _stats([]), _stats([])
    else:
        _, th, band, _ = chosen
        base = _stats(simulate(test, th, band))
        stress = _stats(simulate(test, th, band, stress=True))
        for name, s in (("at the quoted price", base), ("filled one sample later", stress)):
            out(f"\n  LATER {len(test)} WINDOWS (not used for choosing), {band[1]}-{band[0]} s left, "
                f"edge >= {th * 100:.1f}c, {name}:")
            if not s["trades"]:
                out("    no trades")
                continue
            out(f"    trades {s['trades']}   win rate {s['win_rate'] * 100:.1f}%   avg price {s['avg_price'] * 100:.1f}c"
                f"   YES/NO {s['yes_no'][0]}/{s['yes_no'][1]}   enough size at the price {s['size_ok_pct'] * 100:.0f}%")
            out(f"    P&L ${s['pnl']:+.2f}  =  {s['per_contract_c']:+.2f}c per contract   "
                f"95% range [{s['ci95_c'][0]:+.2f}c, {s['ci95_c'][1]:+.2f}c]")
    v, text = verdict(base, stress, *base["yes_no"], enough_data=len(wr) >= MIN_WINDOWS)
    res.update(test=base, test_late_fill=stress, verdict=v, verdict_text=text)
    out(f"\n  VERDICT: {v.upper().replace('_', ' ')} - {text}  ({time.time() - t0:.0f}s)")
    if result_path:
        result_path.write_text(json.dumps(res, indent=1))
        out(f"  wrote {result_path}")
    return res
