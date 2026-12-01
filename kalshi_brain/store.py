"""SQLite storage: one row per sample (ticks) and one row per 15-minute window."""

from __future__ import annotations

import sqlite3
import threading
from pathlib import Path

from .feeds import FEED_NAMES
from .kalshi import Market

SCHEMA = """
CREATE TABLE IF NOT EXISTS ticks (
    ts        REAL NOT NULL,          -- unix seconds (midpoint of the fetch)
    coinbase  REAL, kraken REAL, bitstamp REAL,
    standin   REAL,                   -- median of the feeds that answered
    feeds     INTEGER NOT NULL,       -- how many feeds answered (0-3)
    ticker    TEXT,
    target    REAL,
    yes_bid   REAL, yes_ask REAL, no_bid REAL, no_ask REAL,   -- dollars (0-1)
    secs_left REAL,
    yes_bid_size REAL, yes_ask_size REAL                       -- contracts at the best bid / ask
);
CREATE INDEX IF NOT EXISTS ix_ticks_ts ON ticks(ts);

CREATE TABLE IF NOT EXISTS windows (
    ticker          TEXT PRIMARY KEY,
    open_ts         REAL NOT NULL,
    close_ts        REAL NOT NULL,
    target          REAL,             -- Kalshi floor_strike (BRTI 60 s avg at open)
    first_seen_ts   REAL,
    yes_bid_open    REAL,             -- first quote seen, if within 60 s of open
    yes_ask_open    REAL,
    standin_open    REAL,             -- stand-in 60 s avg before open
    standin_close   REAL,             -- stand-in 60 s avg before close
    standin_result  TEXT,             -- 'up' | 'down' | NULL (stand-in missed)
    samples         INTEGER,
    last_min_samples INTEGER,
    kalshi_result   TEXT,             -- 'yes' | 'no' | NULL (not settled yet)
    settle_value    REAL,             -- Kalshi expiration_value (BRTI 60 s avg at close)
    note_path       TEXT,
    source          TEXT NOT NULL DEFAULT 'live',   -- 'live' | 'backfill'
    finalized_at    REAL,
    settled_at      REAL
);
CREATE INDEX IF NOT EXISTS ix_windows_open ON windows(open_ts);

CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
"""

OPEN_QUOTE_GRACE = 60.0  # a quote counts as "at open" if seen within this many seconds
AVG_SECONDS = 60.0       # Kalshi settles on a 60-second average


def official_result(w: dict) -> str | None:
    """'up'/'down' from Kalshi when settled, else the stand-in's call, else None."""
    kr = w.get("kalshi_result")
    if kr == "yes":
        return "up"
    if kr == "no":
        return "down"
    return w.get("standin_result")


class Store:
    def __init__(self, path: str | Path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._local = threading.local()
        conn = self.conn
        conn.execute("PRAGMA journal_mode=WAL")
        conn.executescript(SCHEMA)
        cols = {r[1] for r in conn.execute("PRAGMA table_info(ticks)")}
        for col in ("yes_bid_size", "yes_ask_size"):  # databases recorded by earlier versions
            if col not in cols:
                conn.execute(f"ALTER TABLE ticks ADD COLUMN {col} REAL")
        conn.commit()

    @property
    def conn(self) -> sqlite3.Connection:
        """One connection per thread (the dashboard server reads from its own threads)."""
        c = getattr(self._local, "conn", None)
        if c is None:
            c = sqlite3.connect(self.path, timeout=15)
            c.row_factory = sqlite3.Row
            c.execute("PRAGMA busy_timeout=15000")
            self._local.conn = c
        return c

    # ------------------------------------------------------------------ meta
    def get_meta(self, key: str, default: str | None = None) -> str | None:
        r = self.conn.execute("SELECT value FROM meta WHERE key=?", (key,)).fetchone()
        return r[0] if r else default

    def set_meta(self, key: str, value) -> None:
        self.conn.execute(
            "INSERT INTO meta(key, value) VALUES(?, ?) "
            "ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            (key, str(value)),
        )
        self.conn.commit()

    # ----------------------------------------------------------------- ticks
    def insert_tick(self, ts: float, prices: dict, standin: float | None, feeds_ok: int,
                    market: Market | None, quotes_fresh: bool = True, commit: bool = True) -> None:
        m = market
        q = quotes_fresh and m is not None
        self.conn.execute(
            "INSERT INTO ticks(ts, coinbase, kraken, bitstamp, standin, feeds, ticker, target,"
            " yes_bid, yes_ask, no_bid, no_ask, secs_left, yes_bid_size, yes_ask_size)"
            " VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                ts, *(prices.get(n) for n in FEED_NAMES), standin, feeds_ok,
                m.ticker if m else None, m.target if m else None,
                m.yes_bid if q else None, m.yes_ask if q else None,
                m.no_bid if q else None, m.no_ask if q else None,
                m.secs_left(ts) if m else None,
                m.yes_bid_size if q else None, m.yes_ask_size if q else None,
            ),
        )
        if commit:
            self.conn.commit()

    def avg_standin(self, start: float, end: float) -> tuple[float | None, int]:
        r = self.conn.execute(
            "SELECT AVG(standin), COUNT(standin) FROM ticks WHERE ts >= ? AND ts < ? AND standin IS NOT NULL",
            (start, end),
        ).fetchone()
        return (r[0], r[1] or 0)

    # --------------------------------------------------------------- windows
    def see_window(self, m: Market, ts: float, quotes_fresh: bool = True) -> bool:
        """Record that a market was seen trading. Returns True the first time."""
        if not m.ticker or m.open_ts is None or m.close_ts is None:
            return False
        cur = self.conn.execute("SELECT target, yes_ask_open FROM windows WHERE ticker=?", (m.ticker,)).fetchone()
        at_open = quotes_fresh and (ts - m.open_ts) <= OPEN_QUOTE_GRACE
        if cur is None:
            self.conn.execute(
                "INSERT INTO windows(ticker, open_ts, close_ts, target, first_seen_ts, yes_bid_open, yes_ask_open, source)"
                " VALUES(?,?,?,?,?,?,?, 'live')",
                (m.ticker, m.open_ts, m.close_ts, m.target, ts,
                 m.yes_bid if at_open else None, m.yes_ask if at_open else None),
            )
            self.conn.commit()
            return True
        updates, args = [], []
        if m.target is not None and cur["target"] != m.target:
            updates.append("target=?"); args.append(m.target)
        if cur["yes_ask_open"] is None and at_open and m.yes_ask is not None:
            updates += ["yes_bid_open=?", "yes_ask_open=?"]; args += [m.yes_bid, m.yes_ask]
        if updates:
            self.conn.execute(f"UPDATE windows SET {', '.join(updates)} WHERE ticker=?", (*args, m.ticker))
            self.conn.commit()
        return False

    def windows_to_finalize(self, now: float, grace: float = 1.0) -> list[dict]:
        rows = self.conn.execute(
            "SELECT * FROM windows WHERE finalized_at IS NULL AND close_ts <= ? ORDER BY close_ts",
            (now - grace,),
        ).fetchall()
        return [dict(r) for r in rows]

    def finalize_window(self, ticker: str, now: float) -> dict:
        w = self.window(ticker)
        sc, n_last = self.avg_standin(w["close_ts"] - AVG_SECONDS, w["close_ts"])
        so, _ = self.avg_standin(w["open_ts"] - AVG_SECONDS, w["open_ts"])
        samples = self.conn.execute(
            "SELECT COUNT(*) FROM ticks WHERE ts >= ? AND ts < ?", (w["open_ts"], w["close_ts"])
        ).fetchone()[0]
        res = None
        if sc is not None and w["target"] is not None:
            res = "up" if sc >= w["target"] else "down"
        self.conn.execute(
            "UPDATE windows SET standin_close=?, standin_open=?, standin_result=?, samples=?,"
            " last_min_samples=?, finalized_at=? WHERE ticker=?",
            (sc, so, res, samples, n_last, now, ticker),
        )
        self.conn.commit()
        return self.window(ticker)

    def windows_awaiting_settlement(self, now: float, settle_delay: float = 4.0,
                                    max_age: float = 3 * 86400, limit: int = 4) -> list[dict]:
        rows = self.conn.execute(
            "SELECT * FROM windows WHERE finalized_at IS NOT NULL AND kalshi_result IS NULL"
            " AND close_ts <= ? AND close_ts >= ? ORDER BY close_ts DESC LIMIT ?",
            (now - settle_delay, now - max_age, limit),
        ).fetchall()
        return [dict(r) for r in rows]

    def set_settlement(self, ticker: str, result: str, settle_value: float | None, now: float) -> dict:
        self.conn.execute(
            "UPDATE windows SET kalshi_result=?, settle_value=?, settled_at=? WHERE ticker=?",
            (result, settle_value, now, ticker),
        )
        self.conn.commit()
        return self.window(ticker)

    def set_note_path(self, ticker: str, rel: str) -> None:
        self.conn.execute("UPDATE windows SET note_path=? WHERE ticker=?", (rel, ticker))
        self.conn.commit()

    def insert_backfill(self, m: Market, now: float) -> bool:
        """Store an official result we did not record live. Live rows always win."""
        if not m.settled or m.open_ts is None or m.close_ts is None:
            return False
        cur = self.conn.execute(
            "INSERT OR IGNORE INTO windows(ticker, open_ts, close_ts, target, kalshi_result, settle_value,"
            " source, finalized_at, settled_at) VALUES(?,?,?,?,?,?, 'backfill', ?, ?)",
            (m.ticker, m.open_ts, m.close_ts, m.target, m.result, m.settle_value, now, now),
        )
        return cur.rowcount > 0

    def window(self, ticker: str) -> dict | None:
        r = self.conn.execute("SELECT * FROM windows WHERE ticker=?", (ticker,)).fetchone()
        return dict(r) if r else None

    def windows_between(self, start: float, end: float) -> list[dict]:
        rows = self.conn.execute(
            "SELECT * FROM windows WHERE open_ts >= ? AND open_ts < ? ORDER BY open_ts", (start, end)
        ).fetchall()
        return [dict(r) for r in rows]

    def all_windows(self) -> list[dict]:
        return [dict(r) for r in self.conn.execute("SELECT * FROM windows ORDER BY open_ts")]
