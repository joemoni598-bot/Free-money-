"""Read-only client for Kalshi's public market-data API (no key, no orders)."""

from __future__ import annotations

import time
import urllib.parse
from dataclasses import dataclass

from .net import get_json
from .timeutil import parse_iso

BASE = "https://api.elections.kalshi.com/trade-api/v2"
SERIES = "KXBTC15M"


def _dollars(m: dict, key: str) -> float | None:
    """Kalshi now sends prices as dollar strings ('0.9610'); older payloads used cents."""
    v = m.get(f"{key}_dollars")
    if v not in (None, ""):
        try:
            return float(v)
        except (TypeError, ValueError):
            pass
    v = m.get(key)
    if isinstance(v, (int, float)):
        return float(v) / 100.0
    return None


def _float(v) -> float | None:
    if v in (None, ""):
        return None
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def _candle(c: dict) -> dict:
    def close(key):
        return _float((c.get(key) or {}).get("close_dollars"))

    return {"ts": float(c["end_period_ts"]), "yes_bid": close("yes_bid"), "yes_ask": close("yes_ask"),
            "price": close("price"), "volume": _float(c.get("volume_fp"))}


@dataclass
class Market:
    ticker: str
    event_ticker: str
    status: str
    open_ts: float | None
    close_ts: float | None
    target: float | None  # floor_strike: the 60 s BRTI average at the window's open
    yes_bid: float | None
    yes_ask: float | None
    no_bid: float | None
    no_ask: float | None
    last: float | None
    result: str  # 'yes' | 'no' | '' while open
    settle_value: float | None  # expiration_value: the 60 s BRTI average at close
    yes_bid_size: float | None = None  # contracts resting at the best bid / ask
    yes_ask_size: float | None = None

    @property
    def settled(self) -> bool:
        return self.result in ("yes", "no")

    def secs_left(self, now: float) -> float | None:
        return None if self.close_ts is None else self.close_ts - now


def parse_market(m: dict) -> Market:
    return Market(
        ticker=m.get("ticker", ""),
        event_ticker=m.get("event_ticker", ""),
        status=m.get("status", ""),
        open_ts=parse_iso(m.get("open_time")),
        close_ts=parse_iso(m.get("close_time")),
        target=_float(m.get("floor_strike")),
        yes_bid=_dollars(m, "yes_bid"),
        yes_ask=_dollars(m, "yes_ask"),
        no_bid=_dollars(m, "no_bid"),
        no_ask=_dollars(m, "no_ask"),
        last=_dollars(m, "last_price"),
        result=(m.get("result") or "").lower(),
        settle_value=_float(m.get("expiration_value")),
        yes_bid_size=_float(m.get("yes_bid_size_fp")),
        yes_ask_size=_float(m.get("yes_ask_size_fp")),
    )


def ticker_for(close_ts: float, series: str = SERIES) -> str:
    """Kalshi's naming: KXBTC15M-26NOV301915-15 closes 2026-11-30 19:15 Eastern."""
    from .timeutil import et

    d = et(close_ts)
    return f"{series}-{d:%y}{d:%b}".upper() + f"{d:%d%H%M}-{d:%M}"


def pick_current(markets: list[Market], now: float) -> Market | None:
    """The window that is trading right now (open <= now < close), else the next to close."""
    live = [m for m in markets if m.open_ts and m.close_ts and m.open_ts <= now < m.close_ts]
    if live:
        return min(live, key=lambda m: m.close_ts)
    upcoming = [m for m in markets if m.close_ts and m.close_ts > now]
    return min(upcoming, key=lambda m: m.close_ts) if upcoming else None


class Kalshi:
    def __init__(self, base: str = BASE, series: str = SERIES, timeout: float = 5.0):
        self.base = base.rstrip("/")
        self.series = series
        self.timeout = timeout

    def _get(self, path: str, **params):
        q = urllib.parse.urlencode({k: v for k, v in params.items() if v is not None})
        return get_json(f"{self.base}{path}{'?' + q if q else ''}", timeout=self.timeout)

    def open_markets(self) -> list[Market]:
        d = self._get("/markets", series_ticker=self.series, status="open", limit=20)
        return [parse_market(m) for m in d.get("markets", [])]

    def current(self, now: float | None = None) -> Market | None:
        return pick_current(self.open_markets(), time.time() if now is None else now)

    def market(self, ticker: str) -> Market:
        d = self._get(f"/markets/{urllib.parse.quote(ticker)}")
        return parse_market(d.get("market", d))

    def candlesticks(self, ticker: str, start_ts: float, end_ts: float, period: int = 1) -> list[dict]:
        """One-minute candles: [{'ts': end of minute, 'yes_bid', 'yes_ask', 'price', 'volume'}] (closes)."""
        d = self._get(f"/series/{self.series}/markets/{urllib.parse.quote(ticker)}/candlesticks",
                      start_ts=int(start_ts), end_ts=int(end_ts), period_interval=period)
        return [_candle(c) for c in d.get("candlesticks", [])]

    def candlesticks_batch(self, tickers: list[str], start_ts: float, end_ts: float,
                           period: int = 1) -> dict[str, list[dict]]:
        """Several markets in one request. Kalshi caps markets x minutes-in-range at 10,000."""
        d = self._get("/markets/candlesticks", market_tickers=",".join(tickers), start_ts=int(start_ts),
                      end_ts=int(end_ts), period_interval=period)
        out = {}
        for m in d.get("markets", []):
            tk = m.get("market_ticker") or m.get("ticker")
            if tk:
                out[tk] = [_candle(c) for c in m.get("candlesticks", [])]
        return out

    def settled_page(self, min_close_ts: float | None = None, cursor: str | None = None,
                     limit: int = 500) -> tuple[list[Market], str | None]:
        d = self._get("/markets", series_ticker=self.series, status="settled", limit=limit,
                      min_close_ts=int(min_close_ts) if min_close_ts else None, cursor=cursor)
        return [parse_market(m) for m in d.get("markets", [])], (d.get("cursor") or None)

    def settled(self, min_close_ts: float | None = None, max_pages: int = 20):
        """Yield settled markets, newest first, paging with Kalshi's cursor."""
        cursor = None
        for _ in range(max_pages):
            d = self._get(
                "/markets",
                series_ticker=self.series,
                status="settled",
                limit=1000,
                min_close_ts=int(min_close_ts) if min_close_ts else None,
                cursor=cursor,
            )
            for m in d.get("markets", []):
                yield parse_market(m)
            cursor = d.get("cursor")
            if not cursor or not d.get("markets"):
                return
