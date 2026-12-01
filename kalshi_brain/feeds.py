"""Spot BTC/USD price feeds and the 'stand-in' price.

Kalshi settles KXBTC15M on CF Benchmarks' BRTI, which is not free to stream.
The stand-in is a do-it-yourself proxy: the median of the bid/ask midpoints on
Coinbase, Kraken and Bitstamp (all BRTI constituent exchanges).
"""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from statistics import median
from typing import Callable

from .net import FetchError, get_json

FEED_NAMES = ("coinbase", "kraken", "bitstamp")

URLS = {
    "coinbase": "https://api.exchange.coinbase.com/products/BTC-USD/ticker",
    "kraken": "https://api.kraken.com/0/public/Ticker?pair=XBTUSD",
    "bitstamp": "https://www.bitstamp.net/api/v2/ticker/btcusd/",
}


def _mid(bid, ask, last=None) -> float | None:
    try:
        b, a = float(bid), float(ask)
        if b > 0 and a > 0 and a >= b:
            return (a + b) / 2
    except (TypeError, ValueError):
        pass
    try:
        return float(last) if last is not None else None
    except (TypeError, ValueError):
        return None


def parse_coinbase(d: dict) -> float | None:
    return _mid(d.get("bid"), d.get("ask"), d.get("price"))


def parse_kraken(d: dict) -> float | None:
    if d.get("error"):
        return None
    result = d.get("result") or {}
    if not result:
        return None
    t = next(iter(result.values()))
    return _mid((t.get("b") or [None])[0], (t.get("a") or [None])[0], (t.get("c") or [None])[0])


def parse_bitstamp(d: dict) -> float | None:
    return _mid(d.get("bid"), d.get("ask"), d.get("last"))


PARSERS: dict[str, Callable[[dict], float | None]] = {
    "coinbase": parse_coinbase,
    "kraken": parse_kraken,
    "bitstamp": parse_bitstamp,
}


def standin(prices: dict[str, float | None]) -> float | None:
    vals = [p for p in prices.values() if p is not None]
    return float(median(vals)) if vals else None


class Feeds:
    """Fetches all feeds concurrently. Failures come back as None, never raise."""

    def __init__(self, timeout: float = 4.0):
        self.timeout = timeout
        self.pool = ThreadPoolExecutor(max_workers=len(FEED_NAMES), thread_name_prefix="feed")
        self.last_error: dict[str, str] = {}

    def _one(self, name: str) -> float | None:
        try:
            price = PARSERS[name](get_json(URLS[name], timeout=self.timeout))
            self.last_error.pop(name, None)
            return price
        except (FetchError, KeyError, TypeError, ValueError, StopIteration) as e:
            self.last_error[name] = str(e)
            return None

    def submit(self):
        """Start fetching; returns a function that blocks for the results."""
        futures = {n: self.pool.submit(self._one, n) for n in FEED_NAMES}
        return lambda: {n: f.result() for n, f in futures.items()}

    def fetch(self) -> dict[str, float | None]:
        return self.submit()()

    def close(self):
        self.pool.shutdown(wait=False, cancel_futures=True)
