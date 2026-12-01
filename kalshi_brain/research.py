"""Edge research on real KXBTC15M history.

Question: is there a rule that would have made money buying KXBTC15M contracts at
the quoted ask, after Kalshi's fee, on days the rule had never seen?

Method (walk-forward, no look-ahead):
  * Each window gives up to 14 decision points (one per minute, 14..1 min left).
  * At each point we know: BTC (Coinbase) as of that minute, the window's target,
    Kalshi's Yes bid/ask, and volatility estimated only from earlier minutes.
  * Fair-value models:
      rw     random walk on BTC, variance adjusted for the 60 s settlement average,
             volatility = k x EWMA of 1-minute moves (k fitted on training days)
      blend  logistic regression on [model log-odds, market log-odds, momentum],
             which tells us whether the model adds anything the price lacks
  * Strategy: first decision point in a time band where (fair value - ask - fee)
    exceeds a threshold; buy 10 contracts of that side; hold to settlement.
  * Settings are chosen on past days only, then traded on the next block of days.
    Only those out-of-sample trades are scored, with a day-level bootstrap 95 %
    confidence interval, and again with a one-minute-late fill (latency stress).
"""

from __future__ import annotations

import json
import math
import random
import sqlite3
import time
from bisect import bisect_left
from dataclasses import asdict, dataclass
from pathlib import Path
from statistics import median

from .timeutil import day_key

FEE_RATE = 0.07
CONTRACTS = 10
HALF_LIFE_MIN = 60.0
EDGES = (0.01, 0.02, 0.03, 0.05, 0.08)
BANDS = ((60, 120), (60, 300), (120, 600), (300, 900), (60, 900))
KS = (0.7, 0.8, 0.9, 1.0, 1.1, 1.2, 1.35, 1.5, 1.7)
MIN_TRAIN_TRADES = 40


def phi(x: float) -> float:
    return 0.5 * (1 + math.erf(x / math.sqrt(2)))


def logit(p: float) -> float:
    p = min(0.995, max(0.005, p))
    return math.log(p / (1 - p))


def sigmoid(z: float) -> float:
    if z >= 0:
        return 1 / (1 + math.exp(-z))
    e = math.exp(z)
    return e / (1 + e)


def fee(price: float, contracts: int = CONTRACTS, rate: float = FEE_RATE) -> float:
    """Kalshi taker fee for one order, in dollars: round_up(rate x C x P x (1 - P))."""
    return math.ceil(rate * contracts * price * (1 - price) * 100 - 1e-9) / 100


@dataclass
class Obs:
    day: str
    ticker: str
    close_ts: float
    L: float          # seconds left
    S: float          # BTC as of the decision time
    K: float          # target
    bid: float
    ask: float
    next_bid: float | None
    next_ask: float | None
    sig: float        # $/sqrt(s), from minutes strictly before the decision
    mom: float        # 5-minute BTC change in $
    basis: float      # target minus Coinbase at open, median of recent windows
    y: int            # 1 = Up won

    @property
    def mid(self) -> float:
        return (self.bid + self.ask) / 2


def p_rw(o: Obs, k: float = 1.0) -> float:
    """P(60 s average at close >= target) under a driftless random walk."""
    sd = k * o.sig * math.sqrt(max(o.L - 40.0, 1.0))
    return phi((o.S + o.basis - o.K) / max(sd, 1e-6))


def features(o: Obs, k: float, intercept: bool = False) -> list[float]:
    """[model log-odds, market log-odds, 5-minute momentum z]. No intercept by default, so the
    blend cannot learn a directional bias (e.g. "Down wins more") from a trending period."""
    z_mom = o.mom / max(o.sig * math.sqrt(300.0), 1e-6)
    f = [logit(p_rw(o, k)), logit(o.mid), max(-4.0, min(4.0, z_mom))]
    return [1.0] + f if intercept else f


def mirror(o: Obs) -> Obs:
    """The same situation with up and down swapped. Training on both halves makes models
    direction-neutral: they can learn how prices behave, not which way BTC trended."""
    flip = lambda v: None if v is None else 1 - v  # noqa: E731
    return Obs(o.day, o.ticker, o.close_ts, o.L, 2 * o.K - o.S - 2 * o.basis, o.K, 1 - o.ask, 1 - o.bid,
               flip(o.next_ask), flip(o.next_bid), o.sig, -o.mom, o.basis, 1 - o.y)


# --------------------------------------------------------------------- data
def build_obs(conn: sqlite3.Connection, half_life_min: float = HALF_LIFE_MIN) -> list[Obs]:
    btc = conn.execute("SELECT ts, open, high, low, close FROM hist_btc ORDER BY ts").fetchall()
    if not btc:
        return []
    lam = 0.5 ** (1 / half_life_min)
    ends, closes, ohlc4, var = [], [], [], []
    v, prev = None, None
    for ts, o, h, lo, c in btc:
        if prev is not None:
            gap = max(1.0, (ts - prev[0]) / 60)
            d2 = (c - prev[1]) ** 2 / gap
            v = d2 if v is None else lam * v + (1 - lam) * d2
        prev = (ts, c)
        ends.append(ts + 60)
        closes.append(c)
        ohlc4.append((o + h + lo + c) / 4)
        var.append(v)
    idx = {t: i for i, t in enumerate(ends)}

    def at(t):
        return idx.get(t)

    windows = conn.execute(
        "SELECT ticker, open_ts, close_ts, target, result FROM hist_windows WHERE candles_done=1"
        " AND target IS NOT NULL AND result IN ('yes','no') ORDER BY open_ts").fetchall()
    quotes: dict[str, dict[float, tuple]] = {}
    for tk, ts, b, a in conn.execute("SELECT ticker, ts, yes_bid, yes_ask FROM hist_quotes"):
        quotes.setdefault(tk, {})[ts] = (b, a)

    out: list[Obs] = []
    recent_basis: list[float] = []
    for tk, o_ts, c_ts, K, res in windows:
        i0 = at(o_ts)
        if i0 is not None:
            recent_basis.append(K - ohlc4[i0])
            recent_basis[:] = recent_basis[-8:]
        basis = median(recent_basis) if recent_basis else 0.0
        q = quotes.get(tk, {})
        day = day_key(o_ts)
        for m in range(1, 15):
            T = o_ts + 60 * m
            i = at(T)
            qq = q.get(T)
            if i is None or qq is None or i < 5 or var[i - 1] is None:
                continue
            b, a = qq
            if b is None or a is None or not (0 <= b < a <= 1) or a >= 0.995 or a <= 0.005:
                continue
            nq = q.get(T + 60)
            j5 = at(T - 300)
            out.append(Obs(
                day=day, ticker=tk, close_ts=c_ts, L=c_ts - T, S=closes[i], K=K, bid=b, ask=a,
                next_bid=nq[0] if nq else None, next_ask=nq[1] if nq else None,
                sig=math.sqrt(var[i - 1] / 60.0), mom=closes[i] - closes[j5] if j5 is not None else 0.0,
                basis=basis, y=1 if res == "yes" else 0))
    return out


# ------------------------------------------------------------------ fitting
def log_loss(pairs) -> float:
    n = s = 0
    for p, y in pairs:
        p = min(1 - 1e-6, max(1e-6, p))
        s -= math.log(p if y else 1 - p)
        n += 1
    return s / n if n else float("nan")


def brier(pairs) -> float:
    pairs = list(pairs)
    return sum((p - y) ** 2 for p, y in pairs) / len(pairs) if pairs else float("nan")


def fit_k(train: list[Obs]) -> float:
    return min(KS, key=lambda k: log_loss((p_rw(o, k), o.y) for o in train))


def _solve(A, b):
    n = len(b)
    M = [row[:] + [b[i]] for i, row in enumerate(A)]
    for c in range(n):
        piv = max(range(c, n), key=lambda r: abs(M[r][c]))
        M[c], M[piv] = M[piv], M[c]
        if abs(M[c][c]) < 1e-12:
            return [0.0] * n
        for r in range(n):
            if r != c:
                f = M[r][c] / M[c][c]
                for cc in range(c, n + 1):
                    M[r][cc] -= f * M[c][cc]
    return [M[i][n] / M[i][i] for i in range(n)]


def fit_logistic(X: list[list[float]], y: list[int], l2: float = 1.0, iters: int = 30) -> list[float]:
    d = len(X[0])
    w = [0.0] * d
    for _ in range(iters):
        g = [l2 * w[i] if i else 0.0 for i in range(d)]
        H = [[(l2 if (i == j and i) else 0.0) for j in range(d)] for i in range(d)]
        for x, yi in zip(X, y):
            p = sigmoid(sum(a * b for a, b in zip(w, x)))
            r, s = p - yi, p * (1 - p)
            for i in range(d):
                g[i] += r * x[i]
                xi = s * x[i]
                Hi = H[i]
                for j in range(d):
                    Hi[j] += xi * x[j]
        step = _solve(H, g)
        w = [a - b for a, b in zip(w, step)]
        if max(abs(s) for s in step) < 1e-7:
            break
    return w


CAL_BINS, CAL_PRIOR = 20, 20.0


def fit_calib(train: list[Obs]) -> list[list[float]]:
    """Per price bucket: [n, Up wins, average price]. Captures favorite-longshot bias, if any."""
    bins = [[0, 0, 0.0] for _ in range(CAL_BINS)]
    for o in train:
        b = bins[min(CAL_BINS - 1, int(o.mid * CAL_BINS))]
        b[0] += 1
        b[1] += o.y
        b[2] += o.mid
    return [[n, w, (s / n if n else (i + 0.5) / CAL_BINS)] for i, (n, w, s) in enumerate(bins)]


def calib_p(mid: float, table) -> float:
    """Market price corrected by how that price bucket actually did, shrunk toward no correction."""
    if not table:
        return mid
    n, w, avg = table[min(len(table) - 1, int(mid * len(table)))]
    return min(0.999, max(0.001, mid + (w - n * avg) / (n + CAL_PRIOR)))


def predict(o: Obs, model: str, params: dict) -> float:
    k = float(params.get("k", 1.0))
    if model == "rw":
        return p_rw(o, k)
    if model == "calib":
        return calib_p(o.mid, params.get("calib"))
    f = features(o, k, bool(params.get("intercept")))
    w = params.get("blend_w") or []
    if len(w) != len(f):  # weights from an older strategy file: fall back to the plain model
        return p_rw(o, k)
    return sigmoid(sum(a * b for a, b in zip(w, f)))


# ----------------------------------------------------------------- strategy
def group(obs: list[Obs]) -> list[list[Obs]]:
    by: dict[str, list[Obs]] = {}
    for o in obs:
        by.setdefault(o.ticker, []).append(o)
    return [sorted(v, key=lambda o: -o.L) for v in sorted(by.values(), key=lambda v: v[0].close_ts)]


def simulate(windows: list[list[Obs]], probs: dict[int, float], edge: float, band, *,
             stress: bool = False, contracts: int = CONTRACTS) -> list[dict]:
    trades = []
    for win in windows:
        for o in win:
            if not band[0] <= o.L <= band[1]:
                continue
            p = probs[id(o)]
            ya, na = o.ask, 1 - o.bid
            ev_y = p - ya - fee(ya, contracts) / contracts
            ev_n = (1 - p) - na - fee(na, contracts) / contracts
            side, ev = ("yes", ev_y) if ev_y >= ev_n else ("no", ev_n)
            if ev < edge:
                continue
            price = ya if side == "yes" else na
            if stress:  # latency test: the order fills at the price one minute later
                later = o.next_ask if side == "yes" else (1 - o.next_bid if o.next_bid is not None else None)
                if later is not None:
                    price = later
                if not 0 < price < 1:
                    break
            won = (o.y == 1) if side == "yes" else (o.y == 0)
            f = fee(price, contracts)
            trades.append({"day": o.day, "ticker": o.ticker, "L": o.L, "side": side, "price": price,
                           "p": p if side == "yes" else 1 - p, "won": won,
                           "pnl": contracts * ((1.0 if won else 0.0) - price) - f, "fee": f})
            break
    return trades


def per_contract_cents(trades: list[dict], contracts: int = CONTRACTS) -> float:
    return 100 * sum(t["pnl"] for t in trades) / (contracts * len(trades)) if trades else 0.0


def bootstrap_ci(trades: list[dict], n: int = 2000, seed: int = 1, contracts: int = CONTRACTS):
    if not trades:
        return (0.0, 0.0)
    by: dict[str, list[dict]] = {}
    for t in trades:
        by.setdefault(t["day"], []).append(t)
    days = list(by)
    rng = random.Random(seed)
    stats = []
    for _ in range(n):
        pick = [t for _ in days for t in by[rng.choice(days)]]
        stats.append(per_contract_cents(pick, contracts))
    stats.sort()
    return (stats[int(0.025 * n)], stats[int(0.975 * n) - 1])


MODELS = ("rw", "blend", "calib")


def select(train: list[Obs], params: dict):
    """Best (model, edge, band) on training data; None if nothing made money there."""
    wins = group(train)
    probs = {m: {id(o): predict(o, m, params) for o in train} for m in MODELS}
    best = None
    for m in MODELS:
        for e in EDGES:
            for band in BANDS:
                tr = simulate(wins, probs[m], e, band)
                if len(tr) < MIN_TRAIN_TRADES:
                    continue
                score = per_contract_cents(tr)
                if best is None or score > best[0]:
                    best = (score, m, e, band, len(tr))
    if best is None or best[0] <= 0:
        return None, best
    return {"model": best[1], "edge": best[2], "band": list(best[3])}, best


def fit_all(train: list[Obs], directional: bool = False) -> dict:
    """Fit k, the blend and the calibration table. Direction-neutral unless `directional`."""
    data = train if directional else train + [mirror(o) for o in train]
    k = fit_k(train)
    w = fit_logistic([features(o, k, directional) for o in data], [o.y for o in data])
    return {"k": k, "blend_w": w, "intercept": directional, "calib": fit_calib(data)}


def walk_forward(obs: list[Obs], days: list[str], min_train_days: int, block_days: int,
                 directional: bool = False) -> dict:
    oos, oos_stress, scored, folds = [], [], [], []
    start = min_train_days
    while start < len(days):
        test_days = set(days[start:start + block_days])
        train = [o for o in obs if o.day < days[start]]
        test = [o for o in obs if o.day in test_days]
        params = fit_all(train, directional)
        cfg, best = select(train, params)
        probs = {id(o): predict(o, cfg["model"] if cfg else "rw", params) for o in test}
        scored += [(o.mid, p_rw(o, params["k"]), predict(o, "blend", params), o.y, predict(o, "calib", params))
                   for o in test]
        tr = ts = []
        if cfg:
            tw = group(test)
            tr = simulate(tw, probs, cfg["edge"], cfg["band"])
            ts = simulate(tw, probs, cfg["edge"], cfg["band"], stress=True)
            oos += tr
            oos_stress += ts
        tws = group(test)
        folds.append({"test": f"{min(test_days)}..{max(test_days)}", "params": params, "cfg": cfg,
                      "trades": len(tr), "pnl_c": per_contract_cents(tr),
                      "btc_move": (tws[-1][-1].S / tws[0][0].S - 1) if tws else 0.0,
                      "up": sum(w[0].y for w in tws) / len(tws) if tws else 0.0})
        start += block_days
    return {"oos": oos, "oos_stress": oos_stress, "scored": scored, "folds": folds}


def side_split(trades: list[dict]) -> tuple[int, int]:
    yes = sum(1 for t in trades if t["side"] == "yes")
    return yes, len(trades) - yes


# --------------------------------------------------------------------- main
def run(conn: sqlite3.Connection, out=print, min_train_days: int = 14, block_days: int = 7,
        strategy_path: Path | None = None) -> dict:
    t0 = time.time()
    obs = build_obs(conn)
    days = sorted({o.day for o in obs})
    n_win = len({o.ticker for o in obs})
    out("Kalshi Brain - edge research on real KXBTC15M history (no trading)")
    if len(days) < min_train_days + 3:
        out(f"  only {len(days)} days of usable history ({n_win} windows); need {min_train_days + 3}+. "
            "Run with --download first.")
        return {"days": len(days)}
    up = sum(1 for g in group(obs) if g[0].y) / n_win
    out(f"  data: {n_win} windows over {len(days)} days ({days[0]} .. {days[-1]}), "
        f"{len(obs)} decision points; Up won {up * 100:.1f}%")
    out(f"  walk-forward: train on all earlier days (first {min_train_days} train only), "
        f"test {block_days}-day blocks; fills at the ask, {CONTRACTS} contracts, Kalshi fee {FEE_RATE}")

    wf = walk_forward(obs, days, min_train_days, block_days)
    oos, oos_stress, scored, folds = wf["oos"], wf["oos_stress"], wf["scored"], wf["folds"]

    out("\n  folds (settings picked on earlier days only):")
    for f in folds:
        cfg = f["cfg"]
        desc = (f"{cfg['model']:<5} edge>={cfg['edge'] * 100:.0f}c  {cfg['band'][0]:>3}-{cfg['band'][1]:<3}s left"
                if cfg else "no rule made money in training -> sit out")
        w = f["params"]["blend_w"]
        out(f"    test {f['test']}: BTC {f['btc_move'] * 100:+5.1f}%  Up {f['up'] * 100:4.1f}%  "
            f"k={f['params']['k']:.2f}  blend w(model)={w[0]:+.2f} w(market)={w[1]:+.2f} w(mom)={w[2]:+.2f}  "
            f"{desc}  ->  {f['trades']} trades, {f['pnl_c']:+.2f}c/contract")

    out("\n  forecast quality on test days (lower is better):")
    for name, fn in (("log loss", log_loss), ("Brier   ", brier)):
        out(f"    {name}  market {fn((m, y) for m, _, _, y, _ in scored):.4f}   "
            f"rw model {fn((r, y) for _, r, _, y, _ in scored):.4f}   "
            f"blend {fn((b, y) for _, _, b, y, _ in scored):.4f}   "
            f"calibrated market {fn((c, y) for _, _, _, y, c in scored):.4f}")
    out("\n  is the market's price honest? (test days; Yes price bucket -> how often Up won)")
    out("    bucket      n    avg price   Up won   gap")
    for i, (n, wn, avg) in enumerate(fit_calib([Obs("", "", 0, 0, 0, 0, m, m, None, None, 0, 0, 0, y)
                                                 for m, _, _, y, _ in scored])):
        if n >= 100:
            out(f"    {i * 5:>2}-{i * 5 + 5:<3}c {n:>6}   {avg * 100:>6.1f}c   {wn / n * 100:>5.1f}%   "
                f"{(wn / n - avg) * 100:+5.1f}c")

    res = {}
    for name, tr in (("at the quoted ask", oos), ("one-minute-late fill", oos_stress)):
        lo, hi = bootstrap_ci(tr)
        r = {"trades": len(tr), "win_rate": (sum(t["won"] for t in tr) / len(tr)) if tr else None,
             "pnl": sum(t["pnl"] for t in tr), "fees": sum(t["fee"] for t in tr),
             "per_contract_c": per_contract_cents(tr), "ci95_c": [lo, hi]}
        res[name] = r
        out(f"\n  OUT-OF-SAMPLE, {name}:")
        if not tr:
            out("    no trades")
            continue
        out(f"    trades {r['trades']}   win rate {r['win_rate'] * 100:.1f}%   avg price "
            f"{100 * sum(t['price'] for t in tr) / len(tr):.1f}c   fees ${r['fees']:.2f}")
        out(f"    P&L ${r['pnl']:+.2f}  =  {r['per_contract_c']:+.2f}c per contract   "
            f"95% CI [{lo:+.2f}c, {hi:+.2f}c]")

    yes, no = side_split(oos)
    res["at the quoted ask"]["yes_no"] = [yes, no]
    if oos:
        out(f"    sides: bought YES {yes} times, NO {no} times")

    # diagnostic: what a model that is allowed to learn direction would have done
    d = walk_forward(obs, days, min_train_days, block_days, directional=True)
    dy, dn = side_split(d["oos"])
    dlo, dhi = bootstrap_ci(d["oos"])
    down_weeks = sum(1 for f in folds if f["btc_move"] < 0)
    out(f"\n  diagnostic (not used): a model allowed to learn direction made {len(d['oos'])} trades, "
        f"{per_contract_cents(d['oos']):+.2f}c/contract (95% CI [{dlo:+.2f}c, {dhi:+.2f}c]), YES {dy} / NO {dn}.")
    out(f"    BTC fell in {down_weeks} of {len(folds)} test weeks. A one-sided result like that is a bet on the "
        "trend continuing, which is why the models above are trained direction-neutral.")
    res["directional_diagnostic"] = {"trades": len(d["oos"]), "per_contract_c": per_contract_cents(d["oos"]),
                                     "ci95_c": [dlo, dhi], "yes_no": [dy, dn], "down_weeks": down_weeks,
                                     "weeks": len(folds)}

    base, stress = res["at the quoted ask"], res["one-minute-late fill"]
    one_sided = base["trades"] >= 30 and max(yes, no) >= 0.75 * base["trades"]
    if base["trades"] >= 30 and base["ci95_c"][0] > 0 and stress["ci95_c"][0] > 0 and one_sided:
        verdict = "one_sided"
        text = (f"Profitable on unseen days, but {max(yes, no)} of {base['trades']} trades were on one side while BTC "
                f"fell in {down_weeks} of {len(folds)} test weeks. That is a bet on the trend, not a pricing edge.")
    elif base["trades"] >= 30 and base["ci95_c"][0] > 0 and stress["ci95_c"][0] > 0:
        verdict = "possible_edge"
        text = ("The rule made money on unseen days, and the 95% interval stays above zero even with late fills. "
                "Paper-trade it forward before risking anything.")
    elif base["trades"] >= 30 and base["per_contract_c"] > 0:
        verdict = "inconclusive"
        text = ("Positive on unseen days, but the 95% interval includes zero (or late fills erase it). "
                "Not a reliable edge yet. Paper-trade it and re-run with more data.")
    else:
        verdict = "no_edge"
        text = "No reliable edge after fees on unseen days. The market price already contains this information."
    out(f"\n  VERDICT: {verdict.upper().replace('_', ' ')} - {text}")

    # final settings fitted on everything (direction-neutral), for live paper trading
    params = fit_all(obs)
    cfg, best = select(obs, params)
    strategy = {
        "created": time.time(),
        "data": {"windows": n_win, "days": len(days), "from": days[0], "to": days[-1], "up_pct": up},
        "k": params["k"], "half_life_min": HALF_LIFE_MIN, "blend_w": params["blend_w"],
        "intercept": params["intercept"], "calib": params["calib"],
        "rule": (cfg or {"model": best[1], "edge": best[2], "band": list(best[3])}) if best
        else {"model": "rw", "edge": 0.05, "band": [60, 600]},
        "rule_made_money_in_sample": bool(cfg),
        "contracts": CONTRACTS, "fee_rate": FEE_RATE,
        "walk_forward": res, "verdict": verdict, "verdict_text": text,
    }
    if strategy_path:
        strategy_path.write_text(json.dumps(strategy, indent=1))
        out(f"\n  wrote {strategy_path} (used by the recorder's paper trader)")
    out(f"  ({time.time() - t0:.0f}s)")
    return strategy


def obs_to_dict(o: Obs) -> dict:
    return asdict(o)


def nearest(sorted_ts: list[float], t: float) -> int:
    i = bisect_left(sorted_ts, t)
    return min(max(i, 0), len(sorted_ts) - 1)
