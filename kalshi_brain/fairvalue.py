"""Fair value of a KXBTC15M Yes contract from the stand-in price, and recorded data for analysis.

Kalshi settles on the 60-second average of BRTI before the close. Inside the final minute part
of that average is already fixed, so the outcome is more certain than the spot price alone
suggests:

    final average = (1 - f) * (average so far) + f * (average of the remaining f*60 seconds)

with f = seconds left / 60. For a random walk the remaining part has mean S (spot now) and
standard deviation sigma * sqrt(L / 3). On top of that our stand-in is not BRTI, so we add the
typical gap between the stand-in's close and Kalshi's official settle (`bias`, `err`), measured
from earlier settled windows only.
"""

from __future__ import annotations

import math
import random
from bisect import bisect_left, bisect_right
from dataclasses import dataclass, field
from statistics import median

from .store import Store
from .timeutil import day_key

DEFAULT_ERR = 3.0      # $ - until enough settled windows exist to measure it
MIN_SETTLED_FOR_STATS = 10


def phi(x: float) -> float:
    return 0.5 * (1 + math.erf(x / math.sqrt(2)))


def p_up(S: float, K: float, L: float, sigma: float, obs_avg: float | None = None,
         bias: float = 0.0, err: float = 0.0) -> float:
    """P(official 60 s average at the close >= K), given the stand-in S with L seconds left."""
    if L >= 60 or obs_avg is None:
        mean = S + bias
        # inside the final minute without samples of it, stay as uncertain as at 60 s left
        var = sigma * sigma * max(L - 40.0, 1.0) if L >= 60 else sigma * sigma * 20.0
    else:
        f = max(L, 0.0) / 60.0
        mean = (1 - f) * obs_avg + f * S + bias
        var = (f * sigma) ** 2 * max(L, 0.0) / 3.0
    sd = math.sqrt(var + err * err)
    if sd <= 1e-9:
        return 1.0 if mean >= K else 0.0
    return phi((mean - K) / sd)


def settle_stats(gaps: list[float]) -> tuple[float, float]:
    """(bias, err) from (official settle - stand-in close) of earlier windows; robust to outliers."""
    if len(gaps) < MIN_SETTLED_FOR_STATS:
        return 0.0, DEFAULT_ERR
    b = median(gaps)
    mad = median(abs(g - b) for g in gaps)
    return b, max(0.5, 1.4826 * mad)


def sigma_between(ts: list[float], vals: list[float], start: float, end: float, step: float = 30.0) -> float | None:
    """Volatility in $/sqrt(s) from changes about `step` seconds apart within [start, end)."""
    i, j = bisect_left(ts, start), bisect_left(ts, end)
    num = den = 0.0
    last = None
    for k in range(i, j):
        if last is None or ts[k] - ts[last] >= step:
            if last is not None and ts[k] - ts[last] <= 3 * step:
                num += (vals[k] - vals[last]) ** 2
                den += ts[k] - ts[last]
            last = k
    return math.sqrt(num / den) if den > 0 else None


@dataclass
class Quote:
    ts: float
    S: float
    bid: float
    ask: float
    bid_size: float | None
    ask_size: float | None

    @property
    def mid(self) -> float:
        return (self.bid + self.ask) / 2


@dataclass
class RecordedWindow:
    ticker: str
    day: str
    open_ts: float
    close_ts: float
    K: float
    y: int                                   # 1 = Up won (Kalshi's official result)
    sigma: float
    bias: float
    err: float
    series: list[tuple[float, float]] = field(default_factory=list)   # every stand-in sample in the window
    quotes: list[Quote] = field(default_factory=list)                  # samples that also had a Kalshi quote

    def avg_between(self, start: float, end: float) -> float | None:
        """Average stand-in over [start, end] (the locked-in part of the settlement average)."""
        ts = [t for t, _ in self.series]
        i, j = bisect_left(ts, start), bisect_right(ts, end)
        if j <= i:
            return None
        return sum(v for _, v in self.series[i:j]) / (j - i)


def load_recorded(store: Store) -> list[RecordedWindow]:
    """Settled windows the recorder saw live, with their samples. No look-ahead: volatility comes
    from the hour before each window opened; bias/err from windows that closed before it opened."""
    c = store.conn
    rows = c.execute("SELECT ts, standin, ticker, yes_bid, yes_ask, yes_bid_size, yes_ask_size FROM ticks"
                     " WHERE standin IS NOT NULL ORDER BY ts").fetchall()
    ts = [r[0] for r in rows]
    vals = [r[1] for r in rows]
    windows = c.execute(
        "SELECT ticker, open_ts, close_ts, target, kalshi_result, settle_value, standin_close FROM windows"
        " WHERE source='live' AND kalshi_result IN ('yes','no') AND target IS NOT NULL ORDER BY close_ts").fetchall()
    sig_all = [s for s in (sigma_between(ts, vals, w[1] - 3600, w[1]) for w in windows) if s]
    fallback_sigma = median(sig_all) if sig_all else 4.0
    gaps: list[tuple[float, float]] = []  # (close_ts, settle - stand-in close)
    out = []
    for tk, o, cl, K, res, settle, sclose in windows:
        prior = [g for t, g in gaps if t <= o][-50:]
        bias, err = settle_stats(prior)
        i, j = bisect_left(ts, o), bisect_left(ts, cl)
        w = RecordedWindow(tk, day_key(o), o, cl, K, 1 if res == "yes" else 0,
                           sigma_between(ts, vals, o - 3600, o) or fallback_sigma, bias, err)
        for r in rows[i:j]:
            w.series.append((r[0], r[1]))
            if r[2] == tk and r[3] is not None and r[4] is not None and 0 <= r[3] < r[4] <= 1:
                w.quotes.append(Quote(r[0], r[1], r[3], r[4], r[5], r[6]))
        out.append(w)
        if settle is not None and sclose is not None:
            gaps.append((cl, settle - sclose))
    return out


# ------------------------------------------------------------ shared scoring
def side_edges(p: float, bid: float, ask: float, contracts: int, fee_fn) -> tuple[str, float, float]:
    """Best side to buy, its edge after fee per contract, and its price."""
    ya, na = ask, 1 - bid
    ev_y = p - ya - fee_fn(ya, contracts) / contracts
    ev_n = (1 - p) - na - fee_fn(na, contracts) / contracts
    return ("yes", ev_y, ya) if ev_y >= ev_n else ("no", ev_n, na)


def bootstrap_trades(trades: list[dict], contracts: int, n: int = 2000, seed: int = 1) -> tuple[float, float]:
    """95% range of profit per contract (cents), resampling trades. These tools trade at most once per
    15-minute window, so trades are close to independent; resampling days would understate the range
    when a recording covers only a few days."""
    if not trades:
        return (0.0, 0.0)
    rng, k = random.Random(seed), len(trades)
    stats = sorted(100 * sum(trades[rng.randrange(k)]["pnl"] for _ in range(k)) / (contracts * k) for _ in range(n))
    return (stats[int(0.025 * n)], stats[int(0.975 * n) - 1])


def verdict(base: dict, stress: dict, yes: int, no: int, enough_data: bool, min_trades: int = 30) -> tuple[str, str]:
    n = base.get("trades", 0)
    if not enough_data:
        return "not_enough_data", "Not enough recorded windows yet. Keep the recorder running for about a week."
    lo, slo = base.get("ci95_c", [0, 0])[0], stress.get("ci95_c", [0, 0])[0]
    if 0 < n < min_trades:
        return "not_enough_data", (f"Only {n} trades on the later windows, too few to judge "
                                   f"(need {min_trades}). Keep recording and re-run.")
    one_sided = n >= min_trades and max(yes, no) >= 0.75 * n
    if n >= min_trades and lo > 0 and slo > 0 and not one_sided:
        return "possible_edge", ("Made money on later windows it was not tuned on, and the 95% range stays above "
                                 "zero even with slower fills. Paper-trade it for a few weeks before anything else.")
    if n >= min_trades and lo > 0 and slo > 0:
        return "one_sided", (f"Profitable, but {max(yes, no)} of {n} trades were on one side: that looks like a bet "
                             "on the trend, not a pricing gap.")
    if n >= min_trades and base.get("per_contract_c", 0) > 0:
        return "inconclusive", ("Positive on later windows, but the 95% range includes zero or slower fills erase "
                                "it. Not reliable yet; keep recording and re-run.")
    return "no_edge", "No gap worth trading after fees on later windows."
