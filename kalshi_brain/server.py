"""Local dashboard: static files + a small JSON API over the recorder's database.

Binds to 127.0.0.1 (this computer only) unless started with --lan. Endpoints:
  /api/state    live numbers (polled every ~1.5 s)
  /api/windows  every recorded window (re-fetched when `windows_version` changes)
  /api/vault    the vault's note/link graph
  /api/note     one note's Markdown, by vault-relative path
"""

from __future__ import annotations

import json
import mimetypes
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from .feeds import FEED_NAMES
from .store import Store, official_result
from .vault import Vault

DASHBOARD_DIR = Path(__file__).resolve().parent.parent / "dashboard"
WINDOWS_PER_DAY = 96


def _downsample(rows: list, max_points: int) -> list:
    if len(rows) <= max_points:
        return rows
    step = len(rows) / max_points
    out = [rows[int(i * step)] for i in range(max_points)]
    out[-1] = rows[-1]
    return out


class DashboardData:
    def __init__(self, store: Store, vault: Vault, goal_days: int = 7):
        self.store, self.vault, self.goal_days = store, vault, goal_days

    def state(self, now: float | None = None) -> dict:
        now = time.time() if now is None else now
        c = self.store.conn
        latest = c.execute("SELECT * FROM ticks ORDER BY ts DESC LIMIT 1").fetchone()
        latest = dict(latest) if latest else None
        ref = latest["ts"] if latest else now

        line = c.execute(
            "SELECT ts, standin FROM ticks WHERE ts >= ? AND standin IS NOT NULL ORDER BY ts", (ref - 1800,)
        ).fetchall()
        ago = c.execute(
            "SELECT standin FROM ticks WHERE ts <= ? AND standin IS NOT NULL ORDER BY ts DESC LIMIT 1", (ref - 900,)
        ).fetchone()
        last_quote = c.execute(
            "SELECT ts, yes_bid, yes_ask, no_bid, no_ask FROM ticks WHERE yes_ask IS NOT NULL ORDER BY ts DESC LIMIT 1"
        ).fetchone()
        chart_windows = c.execute(
            "SELECT ticker, open_ts, close_ts, target FROM windows WHERE close_ts >= ? ORDER BY open_ts", (ref - 2700,)
        ).fetchall()

        current = None
        if latest and latest["ticker"]:
            w = self.store.window(latest["ticker"])
            if w and w["close_ts"] > ref:
                current = {k: w[k] for k in ("ticker", "open_ts", "close_ts", "target", "yes_ask_open")}

        # freshness over the last hour
        hour = c.execute(
            "SELECT COUNT(*) n, COUNT(coinbase) cb, COUNT(kraken) kr, COUNT(bitstamp) bs, COUNT(yes_ask) ks,"
            " MAX(CASE WHEN coinbase IS NOT NULL THEN ts END) cb_t,"
            " MAX(CASE WHEN kraken IS NOT NULL THEN ts END) kr_t,"
            " MAX(CASE WHEN bitstamp IS NOT NULL THEN ts END) bs_t,"
            " MAX(CASE WHEN yes_ask IS NOT NULL THEN ts END) ks_t"
            " FROM ticks WHERE ts >= ?", (now - 3600,)
        ).fetchone()
        n = hour["n"] or 0
        fresh = {}
        for name, key in zip(FEED_NAMES, ("cb", "kr", "bs")):
            fresh[name] = {
                "pct": (hour[key] / n) if n else 0,
                "last_ts": hour[f"{key}_t"],
                "price": latest[name] if latest else None,
            }
        fresh["kalshi"] = {
            "pct": (hour["ks"] / n) if n else 0,
            "last_ts": hour["ks_t"],
            "price": last_quote["yes_ask"] if last_quote else None,
        }

        sb = self.scoreboard()
        version = c.execute(
            "SELECT COUNT(*), MAX(finalized_at), MAX(settled_at), MAX(open_ts) FROM windows"
        ).fetchone()
        return {
            "now": now,
            "demo": self.store.get_meta("demo") == "1",
            "series": "KXBTC15M",
            "recorder_live": bool(latest and now - latest["ts"] < 20),
            "latest": latest,
            "quote": dict(last_quote) if last_quote else None,
            "change15": (latest["standin"] - ago[0]) if (latest and latest["standin"] and ago) else None,
            "line": _downsample([[r[0], r[1]] for r in line], 900),
            "chart_windows": [dict(r) for r in chart_windows],
            "current": current,
            "fresh": fresh,
            "scoreboard": sb,
            "notes_saved": self.vault.notes_saved,
            "windows_version": "|".join(str(v) for v in version),
        }

    def scoreboard(self) -> dict:
        ws = [dict(r) for r in self.store.conn.execute(
            "SELECT * FROM windows WHERE finalized_at IS NOT NULL")]
        results = [official_result(w) for w in ws]
        up, down = results.count("up"), results.count("down")
        both = [w for w in ws if w["kalshi_result"] and w["standin_result"]]
        agree = sum(official_result({"kalshi_result": w["kalshi_result"]}) == w["standin_result"] for w in both)
        settled_live = [w for w in ws if w["kalshi_result"] and w["source"] == "live"]
        missed = sum(1 for w in settled_live if not w["standin_result"])
        gap_open = [w["standin_open"] - w["target"] for w in ws if w["standin_open"] is not None and w["target"] is not None]
        gap_close = [w["standin_close"] - w["settle_value"] for w in ws
                     if w["standin_close"] is not None and w["settle_value"] is not None]
        live = sum(1 for w in ws if w["source"] == "live")
        return {
            "windows": up + down,
            "up": up,
            "down": down,
            "up_pct": up / (up + down) if up + down else None,
            "agree": agree,
            "agree_of": len(both),
            "missed": missed,
            "gap_open": sum(gap_open) / len(gap_open) if gap_open else None,
            "gap_close": sum(gap_close) / len(gap_close) if gap_close else None,
            "live_windows": live,
            "backfilled": sum(1 for w in ws if w["source"] == "backfill"),
            "days": live / WINDOWS_PER_DAY,
            "goal_days": self.goal_days,
        }

    def windows(self) -> dict:
        keys = ("ticker", "open_ts", "close_ts", "target", "standin_open", "standin_close", "standin_result",
                "kalshi_result", "settle_value", "yes_ask_open", "note_path", "source", "finalized_at")
        out = []
        for w in self.store.all_windows():
            d = {k: w[k] for k in keys}
            d["result"] = official_result(w) if w["finalized_at"] else None
            out.append(d)
        return {"windows": out}

    def note(self, rel: str) -> dict | None:
        p = self.vault.resolve_note(rel)
        if p is None:
            return None
        return {"path": rel, "abs_path": str(p), "content": p.read_text(encoding="utf-8", errors="replace")}


def make_handler(data: DashboardData, static_dir: Path = DASHBOARD_DIR):
    static_root = static_dir.resolve()

    class Handler(BaseHTTPRequestHandler):
        server_version = "KalshiBrain/1.0"

        def log_message(self, fmt, *args):  # keep the recorder console clean
            pass

        def _send(self, code: int, body: bytes, ctype: str) -> None:
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(body)

        def _json(self, obj, code: int = 200) -> None:
            self._send(code, json.dumps(obj, separators=(",", ":")).encode(), "application/json")

        def do_GET(self):  # noqa: N802
            url = urllib.parse.urlparse(self.path)
            try:
                if url.path == "/api/state":
                    return self._json(data.state())
                if url.path == "/api/windows":
                    return self._json(data.windows())
                if url.path == "/api/vault":
                    return self._json(data.vault.graph())
                if url.path == "/api/note":
                    rel = urllib.parse.parse_qs(url.query).get("path", [""])[0]
                    note = data.note(rel)
                    return self._json(note) if note else self._json({"error": "note not found"}, 404)
            except Exception as e:  # never kill the server thread
                return self._json({"error": f"{type(e).__name__}: {e}"}, 500)

            rel = urllib.parse.unquote(url.path).lstrip("/") or "index.html"
            p = (static_root / rel).resolve()
            if static_root not in p.parents or not p.is_file():
                return self._send(404, b"not found", "text/plain")
            ctype = mimetypes.guess_type(p.name)[0] or "application/octet-stream"
            if ctype.startswith("text/") or ctype in ("application/javascript", "text/javascript"):
                ctype += "; charset=utf-8"
            self._send(200, p.read_bytes(), ctype)

    return Handler


def serve(data: DashboardData, host: str = "127.0.0.1", port: int = 8787) -> ThreadingHTTPServer:
    mimetypes.add_type("text/javascript", ".js")
    httpd = ThreadingHTTPServer((host, port), make_handler(data))
    httpd.daemon_threads = True
    threading.Thread(target=httpd.serve_forever, name="dashboard", daemon=True).start()
    return httpd
