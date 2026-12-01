"""Kalshi Brain recorder + dashboard.

    python recorder.py --open        record live data and open the dashboard
    python recorder.py --demo --open preview the dashboard with simulated data
    python recorder.py --help        all options
"""

import sys

from kalshi_brain.cli import main

if __name__ == "__main__":
    sys.exit(main())
