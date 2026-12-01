"""Look for an edge in real KXBTC15M history. Never trades.

    python research.py --download 60   fetch about 60 days of history (resumable), then research
    python research.py                 re-run the research on the history you already have

Writes data/strategy.json (the rule the recorder paper-trades) and
data/research_report.txt (the full report).
"""

import argparse
import os
import sys
import time
from pathlib import Path

from kalshi_brain.history import connect, download
from kalshi_brain.research import run

ROOT = Path(__file__).resolve().parent


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--data-dir", type=Path, default=Path(os.environ.get("KB_DATA_DIR", ROOT / "data")))
    p.add_argument("--download", type=float, metavar="DAYS", default=0,
                   help="download (or top up) this many days of history first; Kalshi keeps about 60")
    p.add_argument("--rate", type=float, default=0.5, help="Kalshi requests per second while downloading")
    p.add_argument("--min-train-days", type=int, default=14)
    p.add_argument("--block-days", type=int, default=7)
    a = p.parse_args()
    a.data_dir.mkdir(parents=True, exist_ok=True)
    db = a.data_dir / "history.db"
    if a.download:
        download(db, days=a.download, rate=a.rate)
    if not db.exists():
        print("No history yet. Run: python research.py --download 60")
        return 1
    lines = []

    def out(s=""):
        print(s)
        lines.append(s)

    run(connect(db), out=out, min_train_days=a.min_train_days, block_days=a.block_days,
        strategy_path=a.data_dir / "strategy.json")
    report = a.data_dir / "research_report.txt"
    report.write_text(f"generated {time.strftime('%Y-%m-%d %H:%M:%S')}\n" + "\n".join(lines) + "\n", encoding="utf-8")
    print(f"  report saved to {report}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
