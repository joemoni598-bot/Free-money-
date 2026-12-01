import random
import tempfile
import unittest
from pathlib import Path

from kalshi_brain import finalminute, lagmeter
from kalshi_brain.demo import SimWorld
from kalshi_brain.fairvalue import p_up, settle_stats
from kalshi_brain.store import Store

O0 = 1_800_000_000 - (1_800_000_000 % 900)


def record(path, windows, seed=11, **market):
    """Recorder-style data from a simulated market: 2 s samples, 1 s in the last 70 s, settled windows."""
    store = Store(path)
    rng = random.Random(seed)
    world = SimWorld(60000.0, O0 - 7200, rng, **market)
    t = O0 - 3600.0
    end = O0 + windows * 900 + 2
    closes, pending = {}, O0 + 900
    while t < end:
        m = world.market_at(t)
        closes[m.ticker] = m.close_ts
        s = world.price + rng.gauss(0, 1.5)  # our stand-in is a noisy view of the index
        store.insert_tick(t, {"coinbase": s, "kraken": s, "bitstamp": s}, s, 3, m, commit=False)
        if t >= O0:
            store.see_window(m, t)
        left = m.close_ts - t
        t += 1.0 if left <= 71 else 2.0
        if t >= pending + 1:  # a window just closed: finalize and settle it like the recorder does
            store.conn.commit()
            for w in store.windows_to_finalize(t):
                store.finalize_window(w["ticker"], t)
                st = world.settled_market(w["ticker"], closes[w["ticker"]], t + 5)
                store.set_settlement(w["ticker"], st.result, st.settle_value, t)
            pending += 900
    store.conn.commit()
    return store


class FairValueTests(unittest.TestCase):
    def test_locked_in_average_raises_certainty(self):
        # 30 s left, spot $5 above target, but the first half of the average is already $20 above
        loose = p_up(60005, 60000, 30, 4.2, obs_avg=None)
        locked = p_up(60005, 60000, 30, 4.2, obs_avg=60020)
        self.assertGreater(locked, loose)
        self.assertGreater(locked, 0.95)
        self.assertAlmostEqual(p_up(60000, 60000, 300, 4.2), 0.5)

    def test_settle_stats_need_history(self):
        self.assertEqual(settle_stats([1.0] * 3), (0.0, 3.0))
        b, e = settle_stats([0.5, -0.5, 1.0, -1.0, 0.2, 0.1, -0.3, 0.4, 0.0, 0.3, 9.0])
        self.assertLess(abs(b), 0.5)
        self.assertLess(e, 2.0)  # robust to the outlier


class FinalMinuteTests(unittest.TestCase):
    def _run(self, windows=140, **market):
        with tempfile.TemporaryDirectory() as d:
            store = record(Path(d) / "db", windows, **market)
            return finalminute.run(store, out=lambda *_: None)

    def test_fair_market_has_no_final_minute_edge(self):
        r = self._run()
        self.assertGreaterEqual(r["windows"], 100)
        self.assertNotEqual(r["verdict"], "possible_edge")

    def test_market_ignoring_locked_in_average_is_caught(self):
        r = self._run(windows=300, naive_final=True)
        self.assertEqual(r["verdict"], "possible_edge", r.get("test"))
        q = {x["band"][0]: x for x in r["quality"]}
        self.assertLess(q[0]["fair"], q[0]["market"])  # the fair value reads the last 15 s better


class LagMeterTests(unittest.TestCase):
    def _run(self, **market):
        with tempfile.TemporaryDirectory() as d:
            store = record(Path(d) / "db", 120, **market)
            return lagmeter.run(store, out=lambda *_: None)

    def test_fair_market_shows_no_lag_or_edge(self):
        r = self._run()
        self.assertIn(r["lag_s"], (-1, 0, 1))
        self.assertNotEqual(r["verdict"], "possible_edge")

    def test_slow_market_lag_is_measured_and_traded(self):
        r = self._run(quote_lag=4.0)
        self.assertIn(r["lag_s"], (3, 4, 5))
        five = next(x for x in r["catch_up"] if x["after_s"] == 5)
        self.assertGreater(five["share_closed"], 0.3)  # the market closes much of the gap within 5 s
        self.assertGreater(r["test"]["per_contract_c"], 0)
        self.assertGreater(r["test"]["model_edge_c"], 0.5)


if __name__ == "__main__":
    unittest.main()


class LiveFinalMinuteTests(unittest.TestCase):
    def test_paper_trade_in_final_minute_and_settle(self):
        import math
        from kalshi_brain.kalshi import Market, ticker_for
        from kalshi_brain.live_edges import LiveEdges
        from kalshi_brain.research import fee
        with tempfile.TemporaryDirectory() as d:
            store = Store(Path(d) / "db")
            close = O0 + 900
            # the locked-in part of the average is $30 above the target; spot is right at it
            for i in range(40):
                store.insert_tick(close - 60 + i, {}, 60030.0, 3, None, commit=False)
            store.conn.commit()
            lines = []
            le = LiveEdges(store, Path(d), sigma_fn=lambda ts: 4.2, out=lines.append)
            m = Market(ticker_for(close), "", "active", O0, close, 60000.0, 0.69, 0.70, 0.30, 0.31, 0.69, "", None,
                       500.0, 500.0)
            ts = close - 20  # inside the default 25-5 s band
            sig = le.on_tick(ts, m, True, 60000.0)
            self.assertGreater(sig["fair"], 0.95)
            self.assertAlmostEqual(sig["locked"], 40 / 60, places=2)
            self.assertEqual(sig["status"], "traded")
            self.assertEqual(sig["traded_side"], "yes")
            self.assertTrue(any("FINAL-MINUTE PAPER BUY YES" in s for s in lines))
            self.assertEqual(le.on_tick(ts + 1, m, True, 60000.0)["status"], "traded")  # one per window
            le.settle(m.ticker, "yes")
            s = le.summary()
            self.assertEqual((s["trades"], s["wins"]), (1, 1))
            self.assertAlmostEqual(s["pnl"], 10 * (1 - 0.70) - fee(0.70, 10))
            self.assertTrue(math.isfinite(le.state()["series"][-1][1]))

    def test_no_trade_before_final_minute(self):
        from kalshi_brain.kalshi import Market, ticker_for
        from kalshi_brain.live_edges import LiveEdges
        with tempfile.TemporaryDirectory() as d:
            store = Store(Path(d) / "db")
            le = LiveEdges(store, Path(d), sigma_fn=lambda ts: 4.2, out=lambda *_: None)
            m = Market(ticker_for(O0 + 900), "", "active", O0, O0 + 900, 60000.0, 0.10, 0.11, 0.89, 0.90, 0.1, "", None)
            self.assertEqual(le.on_tick(O0 + 300, m, True, 60100.0)["status"], "before_final_minute")
            self.assertEqual(store.conn.execute("SELECT COUNT(*) FROM paper_final_minute").fetchone()[0], 0)
