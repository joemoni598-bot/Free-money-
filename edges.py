"""Run the final-minute analyzer and the lag meter on data your recorder collected. Never trades.

    python edges.py                  both tools
    python edges.py --final-minute   only the final-minute analyzer
    python edges.py --lag            only the lag meter

Needs about a week of recording (100+ settled windows) for a verdict. Writes
data/final_minute.json and data/lag_meter.json (the dashboard and the final-minute paper
trader read them; restart the recorder to pick them up) and data/edges_report.txt.
"""

import argparse
import os
import sys
import time
from pathlib import Path

from kalshi_brain import finalminute, lagmeter
from kalshi_brain.store import Store

ROOT = Path(__file__).resolve().parent


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--data-dir", type=Path, default=Path(os.environ.get("KB_DATA_DIR", ROOT / "data")))
    p.add_argument("--final-minute", action="store_true", help="run only the final-minute analyzer")
    p.add_argument("--lag", action="store_true", help="run only the lag meter")
    a = p.parse_args()
    db = a.data_dir / "kalshi_brain.db"
    if not db.exists():
        print(f"No recording at {db}. Start the recorder first (python recorder.py).")
        return 1
    both = not (a.final_minute or a.lag)
    store = Store(db)
    lines = []

    def out(s=""):
        print(s)
        lines.append(s)

    if both or a.final_minute:
        finalminute.run(store, out=out, result_path=a.data_dir / "final_minute.json")
    if both:
        out("\n" + "-" * 78 + "\n")
    if both or a.lag:
        lagmeter.run(store, out=out, result_path=a.data_dir / "lag_meter.json")
    out("\nRestart the recorder to use these results on the dashboard and in final-minute paper trading.")
    report = a.data_dir / "edges_report.txt"
    report.write_text(f"generated {time.strftime('%Y-%m-%d %H:%M:%S')}\n" + "\n".join(lines) + "\n", encoding="utf-8")
    print(f"report saved to {report}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
