import json
import math
import random
import tempfile
import unittest
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

from kalshi_brain import backtest, feeds, timeutil
from kalshi_brain.demo import SimWorld
from kalshi_brain.kalshi import Market, parse_market, pick_current, ticker_for
from kalshi_brain.recorder import Recorder
from kalshi_brain.server import DashboardData, serve
from kalshi_brain.store import Store
from kalshi_brain.vault import MARKER, Vault

FIX = Path(__file__).parent / "fixtures"


def load(name):
    return json.loads((FIX / name).read_text())


def ts(s):
    return datetime.fromisoformat(s).replace(tzinfo=timezone.utc).timestamp()


class FeedTests(unittest.TestCase):
    def test_parsers_use_bid_ask_mid(self):
        cb = feeds.parse_coinbase(load("coinbase.json"))
        kr = feeds.parse_kraken(load("kraken.json"))
        bs = feeds.parse_bitstamp(load("bitstamp.json"))
        for p in (cb, kr, bs):
            self.assertIsInstance(p, float)
            self.assertGreater(p, 1000)
        d = load("coinbase.json")
        self.assertAlmostEqual(cb, (float(d["bid"]) + float(d["ask"])) / 2)

    def test_kraken_error_payload(self):
        self.assertIsNone(feeds.parse_kraken({"error": ["EGeneral:Too many requests"], "result": {}}))

    def test_standin_median(self):
        self.assertEqual(feeds.standin({"a": 1.0, "b": 5.0, "c": 3.0}), 3.0)
        self.assertEqual(feeds.standin({"a": 1.0, "b": None, "c": 3.0}), 2.0)
        self.assertIsNone(feeds.standin({"a": None}))


class KalshiTests(unittest.TestCase):
    def test_parse_open_market(self):
        m = parse_market(load("kalshi_open.json")["markets"][0])
        self.assertEqual(m.ticker, "KXBTC15M-26NOV301915-15")
        self.assertAlmostEqual(m.yes_ask, 0.04)
        self.assertAlmostEqual(m.no_bid, 0.96)
        self.assertAlmostEqual(m.target, 59523.81)
        self.assertEqual(m.close_ts - m.open_ts, 900)
        self.assertFalse(m.settled)

    def test_parse_settled_market(self):
        m = parse_market(load("kalshi_settled.json")["markets"][0])
        self.assertTrue(m.settled)
        self.assertIn(m.result, ("yes", "no"))
        self.assertIsNotNone(m.settle_value)
        # the result follows from the official numbers
        self.assertEqual(m.result == "yes", m.settle_value >= m.target)

    def test_legacy_cent_fields(self):
        m = parse_market({"ticker": "X", "yes_bid": 41, "yes_ask": 42, "open_time": "2026-01-01T00:00:00Z",
                          "close_time": "2026-01-01T00:15:00Z"})
        self.assertAlmostEqual(m.yes_ask, 0.42)

    def test_ticker_for_matches_kalshi(self):
        m = load("kalshi_open.json")["markets"][0]
        self.assertEqual(ticker_for(timeutil.parse_iso(m["close_time"])), m["ticker"])

    def test_pick_current(self):
        a = Market("A", "", "active", 0, 900, 1, .5, .5, .5, .5, .5, "", None)
        b = Market("B", "", "active", 900, 1800, 1, .5, .5, .5, .5, .5, "", None)
        self.assertEqual(pick_current([b, a], 100).ticker, "A")
        self.assertEqual(pick_current([b, a], 1000).ticker, "B")
        self.assertIsNone(pick_current([a], 2000))


class TimeTests(unittest.TestCase):
    def test_fallback_matches_zoneinfo(self):
        fb = timeutil._USEastern()
        for s in ("2026-03-08T06:59:00", "2026-03-08T07:00:00", "2026-11-01T05:59:00",
                  "2026-11-01T06:00:00", "2026-07-04T12:00:00", "2026-12-01T00:15:00"):
            t = ts(s)
            a = datetime.fromtimestamp(t, tz=timezone.utc).astimezone(timeutil.ET)
            b = datetime.fromtimestamp(t, tz=timezone.utc).astimezone(fb)
            self.assertEqual(a.replace(tzinfo=None), b.replace(tzinfo=None), s)

    def test_parse_iso_nanoseconds(self):
        self.assertAlmostEqual(timeutil.parse_iso("2026-12-01T00:09:20.432214475Z") % 60, 20.432214, places=5)


def market(t, open_ts, target=100.0, yes=(0.5, 0.51)):
    return Market(ticker_for(open_ts + 900), "", "active", open_ts, open_ts + 900, target,
                  yes[0], yes[1], 1 - yes[1], 1 - yes[0], yes[0], "", None)


class StoreVaultTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)
        self.store = Store(self.dir / "db.sqlite")
        self.vault = Vault(self.dir / "vault")

    def tearDown(self):
        self.tmp.cleanup()

    def _record(self, open_ts, prices, target=100.0):
        m = market(None, open_ts, target)
        for i, p in enumerate(prices):
            t = open_ts + i * 900 / len(prices)
            self.store.insert_tick(t, {"coinbase": p, "kraken": p, "bitstamp": p}, p, 3, m)
            self.store.see_window(m, t)
        return m

    def test_finalize_uses_last_60_seconds(self):
        o = 1_800_000_000 - (1_800_000_000 % 900)
        # 450 samples (every 2 s): below target until the final minute, then above
        prices = [90.0] * 420 + [110.0] * 30
        m = self._record(o, prices)
        w = self.store.finalize_window(m.ticker, o + 901)
        self.assertAlmostEqual(w["standin_close"], 110.0)
        self.assertEqual(w["standin_result"], "up")
        self.assertEqual(w["last_min_samples"], 30)
        self.assertIsNotNone(w["yes_ask_open"])  # first quote was within 60 s of open

    def test_missed_when_no_last_minute(self):
        o = 1_800_000_000 - (1_800_000_000 % 900)
        m = market(None, o)
        self.store.insert_tick(o + 10, {}, 100.0, 3, m)
        self.store.see_window(m, o + 10)
        w = self.store.finalize_window(m.ticker, o + 901)
        self.assertIsNone(w["standin_result"])

    def test_late_start_has_no_open_quote(self):
        o = 1_800_000_000 - (1_800_000_000 % 900)
        m = market(None, o)
        self.store.see_window(m, o + 300)
        self.assertIsNone(self.store.window(m.ticker)["yes_ask_open"])

    def test_note_keeps_user_text_and_graph(self):
        o = 1_800_000_000 - (1_800_000_000 % 900)
        m = self._record(o, [90.0] * 450)
        w = self.store.finalize_window(m.ticker, o + 901)
        rel = self.vault.write_window(w)
        p = self.vault.root / rel
        p.write_text(p.read_text() + "\nmy own thoughts\n")
        w = self.store.set_settlement(m.ticker, "no", 90.0, o + 906)
        self.vault.write_window(w)
        text = p.read_text()
        self.assertIn("my own thoughts", text)
        self.assertEqual(text.count(MARKER), 1)
        self.assertIn("kalshi_result: no", text)
        self.vault.write_day(timeutil.day_key(o), self.store.all_windows())
        g = self.vault.graph(max_age=0)
        ids = [n["id"] for n in g["nodes"]]
        self.assertIn(rel, ids)
        self.assertGreaterEqual(g["links"], 4)
        win = ids.index(rel)
        down = ids.index("Down.md")
        self.assertIn((min(win, down), max(win, down)), {tuple(e) for e in g["edges"]})

    def test_resolve_note_blocks_traversal(self):
        (self.dir / "secret.md").write_text("no")
        self.assertIsNone(self.vault.resolve_note("../secret.md"))
        self.assertIsNone(self.vault.resolve_note("/etc/passwd"))
        self.assertIsNotNone(self.vault.resolve_note("Up.md"))
        self.assertIsNotNone(self.vault.resolve_note("KXBTC15M.md"))


class FakeFeeds:
    def __init__(self, world, clock):
        self.world, self.clock, self.last_error = world, clock, {}

    def submit(self):
        p = self.world.advance(self.clock())
        return lambda: {"coinbase": p + 1, "kraken": p, "bitstamp": p - 1}


class FakeKalshi:
    def __init__(self, world, clock):
        self.world, self.clock, self.closes = world, clock, {}

    def open_markets(self):
        m = self.world.market_at(self.clock())
        self.closes[m.ticker] = m.close_ts
        return [m]

    def market(self, ticker):
        return self.world.settled_market(ticker, self.closes[ticker], self.clock())


class RecorderTests(unittest.TestCase):
    def test_full_window_lifecycle(self):
        with tempfile.TemporaryDirectory() as d:
            d = Path(d)
            t = [1_800_000_000 - (1_800_000_000 % 900) - 100]
            clock = lambda: t[0]  # noqa: E731
            world = SimWorld(60000.0, t[0] - 120, random.Random(1))
            store, vault = Store(d / "db"), Vault(d / "vault")
            lines = []
            rec = Recorder(store, vault, FakeKalshi(world, clock), FakeFeeds(world, clock),
                           print_every=1e9, out=lines.append, clock=clock)
            for _ in range(1100):  # ~ 2 windows at 2 s
                rec.step()
                t[0] += 2
            ws = [w for w in store.all_windows() if w["finalized_at"]]
            self.assertGreaterEqual(len(ws), 1)
            full = [w for w in ws if w["kalshi_result"] and w["open_ts"] >= 1_800_000_000 - (1_800_000_000 % 900)]
            self.assertTrue(full)
            w = full[0]
            self.assertEqual(w["standin_result"], "up" if w["kalshi_result"] == "yes" else "down")
            self.assertTrue((vault.root / w["note_path"]).exists())
            self.assertTrue(any("Saved note:" in s for s in lines))
            self.assertTrue(any("Kalshi settled" in s for s in lines))
            # the stand-in and the simulated settle are within a few dollars
            self.assertLess(abs(w["standin_close"] - w["settle_value"]), 5)

            # the dashboard API serves it
            httpd = serve(DashboardData(store, vault), port=0)
            try:
                base = f"http://127.0.0.1:{httpd.server_address[1]}"
                st = json.load(urllib.request.urlopen(base + "/api/state"))
                self.assertGreaterEqual(st["scoreboard"]["windows"], 1)
                wins = json.load(urllib.request.urlopen(base + "/api/windows"))["windows"]
                self.assertTrue(any(x["result"] for x in wins))
                note = json.load(urllib.request.urlopen(base + "/api/note?path=" + urllib.request.quote(w["note_path"])))
                self.assertIn(w["ticker"], note["content"])
                self.assertEqual(urllib.request.urlopen(base + "/").status, 200)
                for bad in ("/api/note?path=../db", "/../kalshi_brain/cli.py", "/%2e%2e/recorder.py"):
                    with self.assertRaises(urllib.error.HTTPError) as cm:
                        urllib.request.urlopen(base + bad)
                    self.assertEqual(cm.exception.code, 404)
            finally:
                httpd.shutdown()
                httpd.server_close()


class BacktestTests(unittest.TestCase):
    def test_fee_rounds_up_per_order(self):
        self.assertEqual(backtest.kalshi_fee(0.5, 1), 0.02)    # 0.0175 -> 2c
        self.assertEqual(backtest.kalshi_fee(0.5, 100), 1.75)
        self.assertEqual(backtest.kalshi_fee(0.99, 1), 0.01)

    def test_model_symmetry(self):
        self.assertAlmostEqual(backtest.model_p_up(100, 100, 300, 4), 0.5)
        hi = backtest.model_p_up(110, 100, 300, 4)
        lo = backtest.model_p_up(90, 100, 300, 4)
        self.assertAlmostEqual(hi + lo, 1.0)
        self.assertGreater(hi, 0.5)

    def _simulate(self, d, market_sigma, windows=160, seed=3):
        store = Store(Path(d) / "db")
        o0 = 1_800_000_000 - (1_800_000_000 % 900)
        world = SimWorld(60000.0, o0 - 120, random.Random(seed), market_sigma=market_sigma)
        t, closes = float(o0), {}
        while t < o0 + windows * 900:
            m = world.market_at(t)
            closes[m.ticker] = m.close_ts
            store.insert_tick(t, {}, world.price, 3, m, commit=False)
            store.see_window(m, t)
            t += 5
            if int(t) % 900 == 10:  # settle each window shortly after it closes
                store.conn.commit()
                for w in store.windows_to_finalize(t):
                    store.finalize_window(w["ticker"], t)
                    s = world.settled_market(w["ticker"], closes[w["ticker"]], t)
                    store.set_settlement(w["ticker"], s.result, s.settle_value, t)
        store.conn.commit()
        return store, backtest.run(store, out=lambda s: None)

    def test_no_edge_against_a_fairly_priced_market(self):
        with tempfile.TemporaryDirectory() as d:
            store, res = self._simulate(d, market_sigma=4.2)
            self.assertGreaterEqual(res["windows"], 150)
            self.assertTrue(math.isclose(res["sigma"], 4.2, rel_tol=0.15), res["sigma"])
            # settlement is consistent with prices: Yes under 10c rarely wins, over 90c usually does
            samples, _, _ = backtest.load(store, [300, 120, 60])
            cal = backtest.calibration([(s.mid, s.outcome) for s in samples])
            self.assertLess(cal[0][4], 0.15)
            self.assertGreater(cal[-1][4], 0.85)
            oos = res["results"]["OUT-OF-SAMPLE (second half)"]
            self.assertLessEqual(oos.get("pnl", 0), 0.0)

    def test_finds_edge_when_market_is_mispriced(self):
        """Sanity check on the harness: a market that overestimates volatility is beatable."""
        with tempfile.TemporaryDirectory() as d:
            _, res = self._simulate(d, market_sigma=8.4)
            oos = res["results"]["OUT-OF-SAMPLE (second half)"]
            self.assertGreater(oos["trades"], 10)
            self.assertGreater(oos["pnl"], 0)


if __name__ == "__main__":
    unittest.main()
