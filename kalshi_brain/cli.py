"""Command line entry point: `python recorder.py [options]`."""

from __future__ import annotations

import argparse
import os
import sys
import threading
import webbrowser
from pathlib import Path

from .feeds import Feeds
from .kalshi import Kalshi
from .recorder import Recorder, backfill
from .server import DashboardData, serve
from .store import Store
from .vault import Vault

ROOT = Path(__file__).resolve().parent.parent
TITLE = "Kalshi recorder - close this window to stop recording"


def _set_title(title: str) -> None:
    try:
        if os.name == "nt":
            import ctypes

            ctypes.windll.kernel32.SetConsoleTitleW(title)
        elif sys.stdout.isatty():
            sys.stdout.write(f"\33]0;{title}\a")
            sys.stdout.flush()
    except Exception:
        pass


def parse_args(argv=None):
    p = argparse.ArgumentParser(
        description="Kalshi Brain - Phase 1: read-only recorder + dashboard for Kalshi KXBTC15M. Places no orders."
    )
    p.add_argument("--data-dir", type=Path, default=Path(os.environ.get("KB_DATA_DIR", ROOT / "data")),
                   help="where the database and Obsidian vault live (default: ./data)")
    p.add_argument("--port", type=int, default=8787, help="dashboard port (default 8787)")
    p.add_argument("--no-dashboard", action="store_true", help="record only, don't serve the dashboard")
    p.add_argument("--dashboard-only", action="store_true", help="serve the dashboard from existing data, don't record")
    p.add_argument("--open", action="store_true", help="open the dashboard in your browser")
    p.add_argument("--interval", type=float, default=2.0, help="seconds between samples (default 2)")
    p.add_argument("--final-interval", type=float, default=1.0,
                   help="seconds between samples in the last 70 s of a window (default 1)")
    p.add_argument("--print-every", type=float, default=30.0, help="seconds between console status lines")
    p.add_argument("--backfill", type=float, metavar="DAYS", default=0,
                   help="first import official Kalshi results for the last DAYS days (no stand-in data)")
    p.add_argument("--goal-days", type=int, default=7, help="recording goal shown on the dashboard")
    p.add_argument("--demo", action="store_true",
                   help="SIMULATED data in ./data/demo (no network) to preview the dashboard")
    return p.parse_args(argv)


def main(argv=None) -> int:
    args = parse_args(argv)
    try:
        sys.stdout.reconfigure(errors="replace", line_buffering=True)
    except Exception:
        pass
    _set_title(TITLE)

    if args.demo:
        from .demo import build_demo

        store, vault, feeds, kalshi = build_demo(args.data_dir / "demo")
        data_dir = args.data_dir / "demo"
    else:
        data_dir = args.data_dir
        store = Store(data_dir / "kalshi_brain.db")
        vault = Vault(data_dir / "vault")
        feeds, kalshi = Feeds(), Kalshi()

    print("Kalshi Brain // KXBTC15M  -  Phase 1: data recorder  -  read-only, no orders")
    if args.demo:
        print("*** DEMO MODE: every number below is SIMULATED, not real market data ***")
    print(f"  database : {data_dir / 'kalshi_brain.db'}")
    print(f"  vault    : {data_dir / 'vault'}   (open this folder in Obsidian)")

    if args.backfill and not args.demo:
        backfill(store, vault, kalshi, args.backfill)

    if not args.no_dashboard:
        try:
            serve(DashboardData(store, vault, goal_days=args.goal_days), port=args.port)
        except OSError as e:
            print(f"  dashboard: could not start on port {args.port} ({e}); try --port 8788")
        else:
            url = f"http://127.0.0.1:{args.port}"
            print(f"  dashboard: {url}")
            if args.open:
                webbrowser.open(url)

    stop = threading.Event()
    try:
        if args.dashboard_only:
            print("Dashboard only (not recording). Press Ctrl+C to quit.")
            while not stop.wait(3600):
                pass
        else:
            print("Recording. Close this window or press Ctrl+C to stop.\n")
            Recorder(store, vault, kalshi, feeds, interval=args.interval, final_interval=args.final_interval,
                     print_every=args.print_every).run(stop)
    except KeyboardInterrupt:
        print("\nRecording stopped.")
    finally:
        stop.set()
        if hasattr(feeds, "close"):
            feeds.close()
    return 0
