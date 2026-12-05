"""Work with the recorder's Obsidian vault through the Obsidian CLI. Never trades.

    python obsidian.py check                      is the CLI installed and can it reach the vault?
    python obsidian.py open                       open today's day note in Obsidian
    python obsidian.py open latest                open the most recent window note
    python obsidian.py open "Windows/2026-12-05 0930"
    python obsidian.py journal "Skipped 9:30, spread too wide"   add a line to today's day note
    python obsidian.py search "NO - stand-in missed"             search the vault
    python obsidian.py report                     copy the research / edges reports into the vault

Needs Obsidian 1.12+ running on this computer, with Settings -> General -> Command line
interface turned on, and data/vault opened once as a vault (Open folder as vault).
Text added with `journal` goes below the marker line, so the recorder keeps it.
"""

import argparse
import os
import sys
import time
from pathlib import Path

from kalshi_brain.obsidian_cli import ObsidianCLI
from kalshi_brain.timeutil import day_key
from kalshi_brain.vault import MARKER, Vault

ROOT = Path(__file__).resolve().parent

REPORTS = {
    "research_report.txt": "Reports/Research report.md",
    "edges_report.txt": "Reports/Edges report.md",
}


def latest_window(vault_dir: Path) -> str | None:
    notes = sorted((vault_dir / "Windows").glob("*.md"))
    return notes[-1].relative_to(vault_dir).as_posix() if notes else None


def note_path(arg: str | None, vault_dir: Path) -> str | None:
    if not arg or arg == "today":
        return f"Days/{day_key(time.time())}.md"
    if arg == "latest":
        return latest_window(vault_dir)
    return arg if arg.endswith(".md") else arg + ".md"


def main(argv=None) -> int:
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--data-dir", type=Path, default=Path(os.environ.get("KB_DATA_DIR", ROOT / "data")))
    p.add_argument("--vault-name", default=None,
                   help="the vault's name in Obsidian (default: the vault folder's name, 'vault')")
    p.add_argument("--obsidian-bin", default=None, help="path to the obsidian CLI if it is not on PATH")
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("check", help="check the CLI and the vault")
    o = sub.add_parser("open", help="open a note (today, latest, or a vault path)")
    o.add_argument("note", nargs="?", default="today")
    j = sub.add_parser("journal", help="append a timestamped line to today's day note")
    j.add_argument("text", nargs="+")
    s = sub.add_parser("search", help="search the vault")
    s.add_argument("query", nargs="+")
    s.add_argument("--limit", type=int, default=20)
    sub.add_parser("report", help="copy data/*_report.txt into the vault as notes")
    a = p.parse_args(argv)

    vault_dir = a.data_dir / "vault"
    if not vault_dir.exists():
        print(f"No vault at {vault_dir}. Run `python recorder.py` first.")
        return 1
    cli = ObsidianCLI(vault=a.vault_name or vault_dir.name, binary=a.obsidian_bin)

    if a.cmd == "check":
        print(f"  vault folder : {vault_dir}")
        print(f"  vault name   : {cli.vault}")
        print(f"  obsidian CLI : {cli.binary or 'not found'}")
        if not cli.binary:
            print("\nInstall Obsidian 1.12+, turn on Settings -> General -> Command line interface,\n"
                  "then open a new terminal.")
            return 1
        r = cli.version()
        print(f"  version      : {r.output or '-'}")
        if not r.ok:
            print("\nThe CLI did not answer. Start Obsidian and try again.")
            return 1
        r = cli.read("Recorder.md")
        if r.ok:
            print("  vault        : reachable")
            return 0
        print(f"  vault        : NOT reachable ({r.output})\n\n"
              f"In Obsidian choose 'Open folder as vault' and pick {vault_dir},\n"
              f"or pass --vault-name with the name it has in Obsidian.")
        return 1

    if a.cmd == "open":
        rel = note_path(a.note, vault_dir)
        if not rel:
            print("No window notes yet.")
            return 1
        if not (vault_dir / rel).exists():
            print(f"No note {rel} in the vault yet.")
            return 1
        r = cli.open(rel)

    elif a.cmd == "journal":
        rel = note_path("today", vault_dir)
        day = vault_dir / rel
        if not day.exists():
            # Create the day note the same way the recorder would, so the marker is in place.
            Vault(vault_dir).write_day(day_key(time.time()), [])
        line = f"- {time.strftime('%H:%M')} {' '.join(a.text)}"
        if MARKER not in day.read_text(encoding="utf-8"):
            print(f"{rel} has no marker line; not touching it.")
            return 1
        r = cli.append(rel, line)

    elif a.cmd == "search":
        r = cli.search(" ".join(a.query), limit=a.limit)

    else:  # report
        done = 0
        for src, rel in REPORTS.items():
            f = a.data_dir / src
            if not f.exists():
                continue
            body = (f"---\ntype: report\nsource: {src}\n---\n# {Path(rel).stem}\n\n"
                    f"Series: [[KXBTC15M]]\n\n```\n{f.read_text(encoding='utf-8').rstrip()}\n```\n")
            r = cli.create(rel, body, overwrite=True)
            print(f"  {rel}: {'saved' if r.ok else r.output}")
            done += r.ok
        if not done:
            print("No reports saved. Run `python research.py` or `python edges.py` first.")
            return 1
        return 0

    if r.output:
        print(r.output)
    return 0 if r.ok else 1


if __name__ == "__main__":
    sys.exit(main())
