"""Thin wrapper around the official Obsidian command-line interface (`obsidian`).

The Obsidian CLI talks to the running Obsidian desktop app, so it only works on the
computer where Obsidian is installed, with the CLI turned on (Settings -> General ->
Command line interface) and the recorder's vault (data/vault) opened in Obsidian once.

Every call looks like:

    obsidian vault=<vault name> <command> key=value key=value ...

Multi-line text is passed with escaped newlines (\\n), which is how the CLI expects it.
Nothing here is required by the recorder: the vault is always written as plain files,
and this module only adds "open it / search it / append to it" from the terminal.
"""

from __future__ import annotations

import os
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path


class ObsidianCLIError(RuntimeError):
    pass


@dataclass
class Result:
    ok: bool
    output: str


def escape(text: str) -> str:
    """Encode text for a single key=value argument (backslashes, newlines, tabs)."""
    return text.replace("\\", "\\\\").replace("\r\n", "\n").replace("\n", "\\n").replace("\t", "\\t")


def find_binary(explicit: str | None = None) -> str | None:
    """The CLI path: --obsidian-bin, then $OBSIDIAN_CLI, then `obsidian` on PATH."""
    for cand in (explicit, os.environ.get("OBSIDIAN_CLI")):
        if cand:
            return cand if Path(cand).exists() else shutil.which(cand)
    return shutil.which("obsidian")


class ObsidianCLI:
    def __init__(self, vault: str | None = None, binary: str | None = None, timeout: float = 20.0):
        self.binary = find_binary(binary)
        self.vault = vault
        self.timeout = timeout

    def args(self, command: str, **params) -> list[str]:
        if not self.binary:
            raise ObsidianCLIError(
                "Obsidian CLI not found. Install Obsidian 1.12 or newer, turn on "
                "Settings -> General -> Command line interface, then open a new terminal "
                "(or pass --obsidian-bin / set OBSIDIAN_CLI to its path)."
            )
        out = [self.binary]
        if self.vault:
            out.append(f"vault={self.vault}")
        out.append(command)
        for k, v in params.items():
            if v is None or v is False:
                continue
            k = k.rstrip("_").replace("_", "-")
            out.append(k if v is True else f"{k}={escape(str(v))}")
        return out

    def run(self, command: str, **params) -> Result:
        try:
            p = subprocess.run(self.args(command, **params), capture_output=True, text=True,
                               encoding="utf-8", errors="replace", timeout=self.timeout)
        except subprocess.TimeoutExpired:
            return Result(False, f"obsidian {command}: no answer after {self.timeout:.0f} s. Is Obsidian running?")
        except OSError as e:
            return Result(False, f"obsidian {command}: {e}")
        text = (p.stdout + (("\n" + p.stderr) if p.stderr.strip() else "")).strip()
        # Some CLI versions exit 0 but print "Error: ..." -- treat that as a failure too.
        ok = p.returncode == 0 and not text.lower().startswith("error")
        return Result(ok, text)

    # ------------------------------------------------------------ commands
    def version(self) -> Result:
        return self.run("version")

    def open(self, path: str) -> Result:
        return self.run("open", path=path)

    def read(self, path: str) -> Result:
        return self.run("read", path=path)

    def search(self, query: str, limit: int | None = None) -> Result:
        return self.run("search", query=query, limit=limit)

    def append(self, path: str, content: str) -> Result:
        return self.run("append", path=path, content=content)

    def create(self, path: str, content: str, overwrite: bool = False) -> Result:
        return self.run("create", path=path, content=content, overwrite=overwrite)
