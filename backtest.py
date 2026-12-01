"""Phase 2 starter: replay recorded data and check for an edge after fees. Never trades.

    python backtest.py
    python backtest.py --edge 0.05 --contracts 10 --checkpoints 600,300,120,60
"""

import argparse
import os
import sys
from pathlib import Path

from kalshi_brain.backtest import run
from kalshi_brain.store import Store

ROOT = Path(__file__).resolve().parent


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--data-dir", type=Path, default=Path(os.environ.get("KB_DATA_DIR", ROOT / "data")))
    p.add_argument("--checkpoints", default="600,300,180,120,60",
                   help="seconds before close to evaluate, comma separated (>= 60)")
    p.add_argument("--edge", type=float, default=0.03, help="minimum model edge after fees, in dollars (0.03 = 3c)")
    p.add_argument("--contracts", type=int, default=10, help="contracts per simulated order (fees round per order)")
    p.add_argument("--fee-rate", type=float, default=0.07, help="Kalshi taker fee coefficient (check current schedule)")
    a = p.parse_args()
    db = a.data_dir / "kalshi_brain.db"
    if not db.exists():
        print(f"No database at {db}. Run `python recorder.py` first.")
        return 1
    cps = [float(x) for x in a.checkpoints.split(",") if x.strip()]
    run(Store(db), checkpoints=cps, edge=a.edge, contracts=a.contracts, fee_rate=a.fee_rate)
    return 0


if __name__ == "__main__":
    sys.exit(main())
