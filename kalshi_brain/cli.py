"""Command line entry point: `python recorder.py [options]`."""

from __future__ import annotations

import argparse
import os
import socket
import sys
import threading
import webbrowser
from pathlib import Path

from .auth import Access
from .feeds import Feeds
from .kalshi import Kalshi
from .live_edges import LiveEdges
from .paper import PaperTrader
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


def lan_ip() -> str:
    """This computer's address on the local network (no packets are sent)."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.254.254.254", 1))  # UDP connect only picks the outgoing interface
        return s.getsockname()[0]
    except OSError:
        try:
            return socket.gethostbyname(socket.gethostname())
        except OSError:
            return "<this computer's IP address>"
    finally:
        s.close()


def parse_args(argv=None):
    p = argparse.ArgumentParser(
        description="Kalshi Brain - Phase 1: read-only recorder + dashboard for Kalshi KXBTC15M. Places no orders."
    )
    p.add_argument("--data-dir", type=Path, default=Path(os.environ.get("KB_DATA_DIR", ROOT / "data")),
                   help="where the database and Obsidian vault live (default: ./data)")
    p.add_argument("--port", type=int, default=8787, help="dashboard port (default 8787)")
    p.add_argument("--lan", action="store_true",
                   help="let phones and tablets on the same Wi-Fi open the dashboard (same as --host 0.0.0.0)")
    p.add_argument("--host", default="127.0.0.1",
                   help="address the dashboard listens on (default 127.0.0.1 = this computer only)")
    p.add_argument("--new-code", action="store_true",
                   help="make a new phone access code (signs out every phone)")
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

    strategy = data_dir / "strategy.json"
    if not strategy.exists() and not args.demo:
        strategy = ROOT / "strategies" / "kxbtc15m.json"  # the rule researched on real history, shipped with the repo
    paper = PaperTrader(store, strategy, demo=args.demo)
    edges = LiveEdges(store, data_dir, sigma_fn=paper.sigma)
    if not args.no_dashboard:
        host = "0.0.0.0" if args.lan else args.host
        remote = host not in ("127.0.0.1", "localhost", "::1")
        access = Access(args.data_dir, new_code=args.new_code) if remote else None
        try:
            serve(DashboardData(store, vault, goal_days=args.goal_days, paper=paper, edges=edges),
                  host=host, port=args.port, access=access)
        except OSError as e:
            print(f"  dashboard: could not start on port {args.port} ({e}); try --port 8788")
        else:
            url = f"http://127.0.0.1:{args.port}"
            print(f"  dashboard: {url}")
            if remote:
                phone = f"http://{lan_ip() if host == '0.0.0.0' else host}:{args.port}"
                print(f"  on your phone (same Wi-Fi): {phone}")
                print(f"  access code: {access.pretty_code}   (phones must enter it once; "
                      "change it with --new-code)")
                if os.name == "nt":
                    print("             If Windows Firewall asks, allow Python on Private networks.")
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
            print(paper.describe())
            Recorder(store, vault, kalshi, feeds, interval=args.interval, final_interval=args.final_interval,
                     print_every=args.print_every, paper=paper, edges=edges).run(stop)
    except KeyboardInterrupt:
        print("\nRecording stopped.")
    finally:
        stop.set()
        if hasattr(feeds, "close"):
            feeds.close()
    return 0
