"""US/Eastern time helpers.

Kalshi names and closes the KXBTC15M windows on Eastern time. Python's zoneinfo
needs the `tzdata` package on Windows; if it is missing we fall back to a small
built-in US/Eastern rule (second Sunday of March -> first Sunday of November).
"""

from __future__ import annotations

from datetime import datetime, timedelta, timezone, tzinfo

_EST = timedelta(hours=-5)
_EDT = timedelta(hours=-4)


def _nth_sunday(year: int, month: int, n: int) -> datetime:
    d = datetime(year, month, 1)
    first_sunday = d + timedelta(days=(6 - d.weekday()) % 7)
    return first_sunday + timedelta(weeks=n - 1)


class _USEastern(tzinfo):
    """Fallback US/Eastern zone used only when the IANA database is unavailable."""

    def _dst_bounds_utc(self, year: int):
        start = _nth_sunday(year, 3, 2).replace(hour=7)  # 2:00 EST == 07:00 UTC
        end = _nth_sunday(year, 11, 1).replace(hour=6)  # 2:00 EDT == 06:00 UTC
        return start, end

    def _is_dst_local(self, dt: datetime) -> bool:
        naive = dt.replace(tzinfo=None)
        start = _nth_sunday(naive.year, 3, 2).replace(hour=2)
        end = _nth_sunday(naive.year, 11, 1).replace(hour=1)
        return start <= naive < end

    def utcoffset(self, dt):
        return _EDT if self._is_dst_local(dt) else _EST

    def dst(self, dt):
        return timedelta(hours=1) if self._is_dst_local(dt) else timedelta(0)

    def tzname(self, dt):
        return "EDT" if self._is_dst_local(dt) else "EST"

    def fromutc(self, dt):
        naive = dt.replace(tzinfo=None)
        start, end = self._dst_bounds_utc(naive.year)
        offset = _EDT if start <= naive < end else _EST
        return (naive + offset).replace(tzinfo=self)


try:  # pragma: no cover - depends on the platform
    from zoneinfo import ZoneInfo

    ET: tzinfo = ZoneInfo("America/New_York")
except Exception:  # pragma: no cover
    ET = _USEastern()


def et(ts: float) -> datetime:
    """Unix seconds -> aware datetime in Eastern time."""
    return datetime.fromtimestamp(ts, tz=timezone.utc).astimezone(ET)


def parse_iso(s: str | None) -> float | None:
    """Parse Kalshi's ISO-8601 timestamps ('2026-12-01T00:15:00Z') to unix seconds."""
    if not s:
        return None
    s = s.strip()
    if s.endswith("Z"):
        s = s[:-1] + "+00:00"
    # Python < 3.11 can't parse more than 6 fractional digits; trim defensively.
    if "." in s:
        head, _, rest = s.partition(".")
        frac = "".join(ch for ch in rest if ch.isdigit())
        tz = rest[len(frac):]
        s = f"{head}.{frac[:6]}{tz}"
    dt = datetime.fromisoformat(s)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.timestamp()


def hms(ts: float) -> str:
    return et(ts).strftime("%H:%M:%S")


def hm(ts: float) -> str:
    return et(ts).strftime("%H:%M")


def mmss(seconds: float) -> str:
    seconds = max(0, int(seconds))
    return f"{seconds // 60}:{seconds % 60:02d}"


def day_key(ts: float) -> str:
    return et(ts).strftime("%Y-%m-%d")
