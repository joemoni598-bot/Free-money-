import json
import os
import stat
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

import obsidian  # noqa: E402
from kalshi_brain.obsidian_cli import ObsidianCLI, escape  # noqa: E402
from kalshi_brain.timeutil import day_key  # noqa: E402
from kalshi_brain.vault import Vault  # noqa: E402

# A stand-in `obsidian` binary: logs its argv as JSON and prints a canned reply.
FAKE = """#!{py}
import json, sys
with open({log!r}, "a") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")
print("1.12.0" if "version" in sys.argv else "ok")
"""


@unittest.skipIf(os.name == "nt", "fake CLI is a shebang script")
class ObsidianCLITests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        d = Path(self.tmp.name)
        self.log = d / "calls.log"
        self.bin = d / "obsidian"
        self.bin.write_text(FAKE.format(py=sys.executable, log=str(self.log)))
        self.bin.chmod(self.bin.stat().st_mode | stat.S_IEXEC)
        self.data = d / "data"
        self.vault = Vault(self.data / "vault")

    def tearDown(self):
        self.tmp.cleanup()

    def calls(self):
        return [json.loads(l) for l in self.log.read_text().splitlines()]

    def run_main(self, *args):
        return obsidian.main(["--data-dir", str(self.data), "--obsidian-bin", str(self.bin), *args])

    def test_escape(self):
        self.assertEqual(escape("a\nb\tc\\d"), "a\\nb\\tc\\\\d")

    def test_args(self):
        cli = ObsidianCLI(vault="vault", binary=str(self.bin))
        self.assertEqual(cli.args("create", path="A.md", content="x\ny", overwrite=True, limit=None),
                         [str(self.bin), "vault=vault", "create", "path=A.md", "content=x\\ny", "overwrite"])

    def test_missing_binary_is_reported(self):
        cli = ObsidianCLI(binary=str(Path(self.tmp.name) / "nope"))
        self.assertIsNone(cli.binary)
        with self.assertRaises(Exception):
            cli.args("version")

    def test_check(self):
        self.assertEqual(self.run_main("check"), 0)
        self.assertEqual(self.calls(), [["vault=vault", "version"], ["vault=vault", "read", "path=Recorder.md"]])

    def test_journal_creates_day_note_and_appends(self):
        self.assertEqual(self.run_main("journal", "skipped", "9:30"), 0)
        rel = f"Days/{day_key(time.time())}.md"
        self.assertTrue((self.vault.root / rel).exists())
        call = self.calls()[0]
        self.assertEqual(call[:3], ["vault=vault", "append", f"path={rel}"])
        self.assertTrue(call[3].startswith("content=- ") and call[3].endswith(" skipped 9:30"))

    def test_open_latest_and_missing(self):
        self.assertEqual(self.run_main("open", "latest"), 1)  # no window notes yet
        (self.vault.root / "Windows" / "2026-12-05 0930.md").write_text("x")
        self.assertEqual(self.run_main("open", "latest"), 0)
        self.assertEqual(self.calls()[-1], ["vault=vault", "open", "path=Windows/2026-12-05 0930.md"])

    def test_report(self):
        self.assertEqual(self.run_main("report"), 1)
        (self.data / "edges_report.txt").write_text("no edge\n")
        self.assertEqual(self.run_main("report"), 0)
        call = self.calls()[-1]
        self.assertEqual(call[:3], ["vault=vault", "create", "path=Reports/Edges report.md"])
        self.assertIn("no edge", call[3])
        self.assertEqual(call[-1], "overwrite")


if __name__ == "__main__":
    unittest.main()
