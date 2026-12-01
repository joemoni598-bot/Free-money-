import json
import math
import random
import tempfile
import unittest
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from kalshi_brain import research
from kalshi_brain.auth import PER_IP_FAILS, Access, host_name, is_local
from kalshi_brain.demo import SimWorld
from kalshi_brain.history import _batches, connect
from kalshi_brain.kalshi import Market, ticker_for
from kalshi_brain.paper import PaperTrader
from kalshi_brain.server import DashboardData, serve
from kalshi_brain.store import Store
from kalshi_brain.vault import Vault

O0 = 1_800_000_000 - (1_800_000_000 % 900)


def make_history(path, days, market_sigma, seed=5, drift=0.0):
    """Simulated history in the same tables the downloader fills."""
    c = connect(path)
    rng = random.Random(seed)
    world = SimWorld(60000.0, O0 - 4 * 3600, rng, market_sigma=market_sigma, drift=drift)
    t = O0 - 4 * 3600
    minute = []
    end = O0 + days * 86400
    btc, quotes = [], []
    while t < end:
        world.advance(t)
        minute.append(world.price)
        if len(minute) == 60:
            btc.append((t - 59, minute[0], max(minute), min(minute), minute[-1], 1.0))
            minute = []
            if t + 1 > O0 and (t + 1 - O0) % 900:
                m = world.market_at(t + 1)
                quotes.append((m.ticker, t + 1, m.yes_bid, m.yes_ask, m.yes_bid, 1.0))
        t += 1
    world.advance(end + 5)
    for o in range(int(O0), int(end), 900):
        s = world.settled_market(ticker_for(o + 900), o + 900, end + 10)
        c.execute("INSERT INTO hist_windows VALUES(?,?,?,?,?,?,1)",
                  (s.ticker, o, o + 900, s.target, s.result, s.settle_value))
    c.executemany("INSERT OR REPLACE INTO hist_btc(ts, open, high, low, close, volume) VALUES(?,?,?,?,?,?)", btc)
    c.executemany("INSERT OR REPLACE INTO hist_quotes VALUES(?,?,?,?,?,?)", quotes)
    c.commit()
    return c


class ResearchTests(unittest.TestCase):
    def test_batches_respect_kalshi_cap(self):
        ws = [{"ticker": str(i), "open_ts": O0 - i * 900, "close_ts": O0 - i * 900 + 900} for i in range(100)]
        bs = _batches(ws)
        self.assertEqual(sum(len(b) for b in bs), 100)
        for b in bs:
            span = (max(w["close_ts"] for w in b) - min(w["open_ts"] for w in b)) / 60 + 1
            self.assertLessEqual(len(b) * span, 10000)
            self.assertLessEqual(len(b), 25)

    def test_logistic_recovers_coefficients(self):
        rng = random.Random(2)
        X, y = [], []
        for _ in range(4000):
            x1 = rng.gauss(0, 1)
            X.append([1.0, x1])
            y.append(1 if rng.random() < research.sigmoid(0.5 + 2.0 * x1) else 0)
        w = research.fit_logistic(X, y, l2=0.01)
        self.assertAlmostEqual(w[0], 0.5, delta=0.15)
        self.assertAlmostEqual(w[1], 2.0, delta=0.2)

    def test_calibration_model_learns_bias_and_shrinks(self):
        rng = random.Random(4)
        obs = []
        for _ in range(20000):  # a market whose 90c contracts actually win 97% of the time
            mid = 0.9 if rng.random() < 0.5 else 0.5
            win = rng.random() < (0.97 if mid == 0.9 else 0.5)
            obs.append(research.Obs("d", "t", 0, 300, 0, 0, mid - 0.005, mid + 0.005, None, None, 1, 0, 0, int(win)))
        table = research.fit_calib(obs)
        self.assertAlmostEqual(research.calib_p(0.9, table), 0.97, delta=0.01)
        self.assertAlmostEqual(research.calib_p(0.5, table), 0.5, delta=0.02)
        self.assertEqual(research.calib_p(0.2, table), 0.2)  # no data in that bucket -> no correction
        thin = research.fit_calib(obs[:3])
        self.assertLess(abs(research.calib_p(0.9, thin) - 0.9), 0.02)  # little data -> shrunk toward the price

    def _run(self, market_sigma, drift=0.0):
        with tempfile.TemporaryDirectory() as d:
            c = make_history(Path(d) / "h.db", days=16, market_sigma=market_sigma, drift=drift)
            sp = Path(d) / "strategy.json"
            s = research.run(c, out=lambda *_: None, min_train_days=6, block_days=5, strategy_path=sp)
            c.close()
            self.assertTrue(sp.exists())
            self.assertEqual(json.loads(sp.read_text())["verdict"], s["verdict"])
            return s

    def test_fair_market_is_not_called_an_edge(self):
        s = self._run(market_sigma=4.2)
        self.assertNotEqual(s["verdict"], "possible_edge")

    def test_trend_is_not_called_an_edge(self):
        """Regression test: on real data a model that could learn direction 'found' an edge that was
        just BTC falling every week. A steady downtrend the market doesn't price must not pass."""
        s = self._run(market_sigma=4.2, drift=-0.03)  # about -$27 per window, every window
        self.assertNotEqual(s["verdict"], "possible_edge")
        diag = s["walk_forward"]["directional_diagnostic"]
        if diag["trades"]:
            self.assertGreater(diag["yes_no"][1], diag["yes_no"][0])  # the directional model just buys Down
        self.assertFalse(s["intercept"])

    def test_mispriced_market_is_detected(self):
        s = self._run(market_sigma=8.4)
        self.assertEqual(s["verdict"], "possible_edge", s["walk_forward"])


def mk_market(open_ts, target, yb, ya):
    return Market(ticker_for(open_ts + 900), "", "active", open_ts, open_ts + 900, target, yb, ya,
                  1 - ya, 1 - yb, yb, "", None)


class PaperTests(unittest.TestCase):
    def test_trades_once_and_settles(self):
        with tempfile.TemporaryDirectory() as d:
            store = Store(Path(d) / "db")
            sp = Path(d) / "strategy.json"
            sp.write_text(json.dumps({"k": 1.0, "rule": {"model": "rw", "edge": 0.03, "band": [60, 600]},
                                      "verdict": "no_edge", "verdict_text": "test"}))
            rng = random.Random(1)
            p = 60000.0
            for i in range(2400):  # 40 minutes of history for the volatility estimate
                p += rng.gauss(0, 4.2 * math.sqrt(1))
                store.insert_tick(O0 - 2400 + i, {}, p, 3, None, commit=False)
            store.conn.commit()
            lines = []
            pt = PaperTrader(store, sp, out=lines.append)
            self.assertIn("NO EDGE", pt.describe())
            ts = O0 + 600  # 300 s left
            # BTC is $150 above target: fair P(up) is ~0.95, but the market offers Yes at 60c
            m = mk_market(O0, p - 150, 0.59, 0.60)
            sig = pt.on_tick(ts, m, True, p)
            self.assertEqual(sig["status"], "traded")
            self.assertEqual(sig["traded_side"], "yes")
            self.assertTrue(any("PAPER BUY YES" in s for s in lines))
            sig = pt.on_tick(ts + 2, m, True, p)
            self.assertEqual(sig["status"], "traded")
            self.assertEqual(store.conn.execute("SELECT COUNT(*) FROM paper_trades").fetchone()[0], 1)
            pt.settle(m.ticker, "yes")
            s = pt.summary()
            self.assertEqual(s["trades"], 1)
            self.assertEqual(s["wins"], 1)
            self.assertAlmostEqual(s["pnl"], 10 * (1 - 0.60) - research.fee(0.60, 10))

    def test_no_trade_without_edge_or_outside_band(self):
        with tempfile.TemporaryDirectory() as d:
            store = Store(Path(d) / "db")
            for i in range(2400):
                store.insert_tick(O0 - 2400 + i, {}, 60000.0 + (i % 7), 3, None, commit=False)
            store.conn.commit()
            pt = PaperTrader(store, None, out=lambda *_: None)
            m = mk_market(O0, 60000.0, 0.49, 0.50)
            self.assertEqual(pt.on_tick(O0 + 600, m, True, 60000.0)["status"], "no_edge")
            self.assertEqual(pt.on_tick(O0 + 100, m, True, 60000.0)["status"], "waiting")  # 800 s left
            self.assertEqual(pt.on_tick(O0 + 870, m, True, 60000.0)["status"], "final_minute")
            self.assertEqual(pt.on_tick(O0 + 600, m, False, 60000.0)["status"], "no_data")


class AuthTests(unittest.TestCase):
    def test_local_requires_loopback_ip_and_host(self):
        self.assertTrue(is_local("127.0.0.1", "127.0.0.1:8787"))
        self.assertTrue(is_local("127.0.0.1", "localhost:8787"))
        self.assertTrue(is_local("::1", "[::1]:8787"))
        self.assertFalse(is_local("127.0.0.1", "evil.example:8787"))  # DNS rebinding
        self.assertFalse(is_local("192.168.1.20", "192.168.1.5:8787"))
        self.assertEqual(host_name("[::1]:8787"), "[::1]")

    def test_codes_sessions_and_lockout(self):
        with tempfile.TemporaryDirectory() as d:
            a = Access(d)
            self.assertEqual(len(a.code), 8)
            tok, err = a.login("10.0.0.2", a.pretty_code)  # spaces are fine
            self.assertTrue(tok and not err)
            self.assertTrue(a.valid_session(tok))
            self.assertTrue(Access(d).valid_session(tok))  # survives a restart
            for _ in range(PER_IP_FAILS):
                bad = "0" * 8 if a.code != "0" * 8 else "1" * 8
                self.assertIsNone(a.login("10.0.0.3", bad)[0])
            tok2, err = a.login("10.0.0.3", a.code)  # locked out even with the right code
            self.assertIsNone(tok2)
            self.assertIn("Try again", err)
            self.assertTrue(a.login("10.0.0.4", a.code)[0])  # other devices unaffected
            a.logout(tok)
            self.assertFalse(a.valid_session(tok))
            b = Access(d, new_code=True)
            self.assertFalse(b.valid_session(a.login("10.0.0.5", a.code)[0] or "x"))


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


class ServerAuthTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        d = Path(self.tmp.name)
        self.store, self.vault = Store(d / "db"), Vault(d / "vault")
        self.access = Access(d)
        self.httpd = serve(DashboardData(self.store, self.vault, paper=PaperTrader(self.store, None)),
                           port=0, access=self.access)
        self.base = f"http://127.0.0.1:{self.httpd.server_address[1]}"
        self.opener = urllib.request.build_opener(NoRedirect)

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        self.tmp.cleanup()

    def req(self, path, host=None, data=None, cookie=None):
        r = urllib.request.Request(self.base + path, data=data)
        if host:
            r.add_header("Host", host)
        if cookie:
            r.add_header("Cookie", cookie)
        try:
            resp = self.opener.open(r)
            return resp.status, resp.headers, resp.read()
        except urllib.error.HTTPError as e:
            return e.code, e.headers, e.read()

    def test_local_browser_needs_no_code(self):
        code, headers, body = self.req("/api/state")
        self.assertEqual(code, 200)
        self.assertIn("frame-ancestors 'none'", headers["Content-Security-Policy"])
        self.assertIn("paper", json.loads(body))

    def test_phone_must_sign_in(self):
        phone = "192.168.1.5:8787"
        code, _, body = self.req("/api/state", host=phone)
        self.assertEqual(code, 401)
        code, _, body = self.req("/", host=phone)
        self.assertEqual(code, 200)
        self.assertIn(b"ACCESS CODE", body)
        code, _, body = self.req("/login", host=phone, data=b"code=00000001" if self.access.code != "00000001" else b"code=2")
        self.assertEqual(code, 401)
        self.assertIn(b"Wrong code", body)
        code, headers, _ = self.req("/login", host=phone, data=urllib.parse.urlencode({"code": self.access.code}).encode())
        self.assertEqual(code, 303)
        cookie = headers["Set-Cookie"]
        self.assertIn("HttpOnly", cookie)
        self.assertIn("SameSite=Strict", cookie)
        session = cookie.split(";")[0]
        code, _, body = self.req("/api/state", host=phone, cookie=session)
        self.assertEqual(code, 200)
        self.assertEqual(self.req("/api/state", host=phone, cookie="kb_session=forged")[0], 401)
        # notes don't reveal absolute file paths to other devices
        _, _, body = self.req("/api/note?path=Up.md", host=phone, cookie=session)
        self.assertNotIn("abs_path", json.loads(body))
        _, _, body = self.req("/api/note?path=Up.md")
        self.assertIn("abs_path", json.loads(body))
        # sign out
        code, _, _ = self.req("/logout", host=phone, cookie=session)
        self.assertEqual(code, 303)
        self.assertEqual(self.req("/api/state", host=phone, cookie=session)[0], 401)

    def test_rebinding_host_is_not_trusted(self):
        self.assertEqual(self.req("/api/state", host="attacker.example:80")[0], 401)


if __name__ == "__main__":
    unittest.main()
