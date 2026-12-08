#!/usr/bin/env python3
"""Build build/EscapeTheFloor.rbxlx from src/ without needing Rojo.

Mirrors default.project.json:
  src/ReplicatedStorage/Shared                     -> ReplicatedStorage.Shared
  src/ServerScriptService/Server                   -> ServerScriptService.Server
  src/StarterPlayer/StarterPlayerScripts/Client    -> StarterPlayer.StarterPlayerScripts.Client

File rules (same as Rojo):
  *.server.luau -> Script      *.client.luau -> LocalScript      *.luau -> ModuleScript
  folders       -> Folder

Usage:  python3 tools/build_place.py
Then in Roblox Studio: File > Open from File... > build/EscapeTheFloor.rbxlx
"""

from __future__ import annotations

import itertools
import pathlib
import sys
from xml.sax.saxutils import escape

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ROOT / "src"
OUT = ROOT / "build" / "EscapeTheFloor.rbxlx"

_ref = itertools.count()


def ref() -> str:
    return f"RBX{next(_ref):08X}"


def cdata(text: str) -> str:
    # "]]>" can't appear inside CDATA; split it across two sections.
    return "<![CDATA[" + text.replace("]]>", "]]]]><![CDATA[>") + "]]>"


def item(class_name: str, name: str, children: list[str], source: str | None = None) -> str:
    props = f'<string name="Name">{escape(name)}</string>'
    if source is not None:
        props += f'<ProtectedString name="Source">{cdata(source)}</ProtectedString>'
    inner = "".join(children)
    return f'<Item class="{class_name}" referent="{ref()}"><Properties>{props}</Properties>{inner}</Item>'


def script_for(path: pathlib.Path) -> str:
    name = path.name
    source = path.read_text(encoding="utf-8")
    if name.endswith(".server.luau"):
        return item("Script", name[: -len(".server.luau")], [], source)
    if name.endswith(".client.luau"):
        return item("LocalScript", name[: -len(".client.luau")], [], source)
    return item("ModuleScript", name[: -len(".luau")], [], source)


def folder_for(path: pathlib.Path, name: str | None = None) -> str:
    children = []
    for child in sorted(path.iterdir()):
        if child.is_dir():
            children.append(folder_for(child))
        elif child.suffix == ".luau":
            children.append(script_for(child))
    return item("Folder", name or path.name, children)


def main() -> int:
    services = [
        item("ReplicatedStorage", "ReplicatedStorage", [folder_for(SRC / "ReplicatedStorage" / "Shared")]),
        item("ServerScriptService", "ServerScriptService", [folder_for(SRC / "ServerScriptService" / "Server")]),
        item(
            "StarterPlayer",
            "StarterPlayer",
            [
                item(
                    "StarterPlayerScripts",
                    "StarterPlayerScripts",
                    [folder_for(SRC / "StarterPlayer" / "StarterPlayerScripts" / "Client")],
                )
            ],
        ),
    ]
    xml = (
        '<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" '
        'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
        'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">'
        + "".join(services)
        + "</roblox>"
    )
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(xml, encoding="utf-8")
    count = sum(1 for _ in SRC.rglob("*.luau"))
    print(f"Wrote {OUT.relative_to(ROOT)} with {count} scripts")
    return 0


if __name__ == "__main__":
    sys.exit(main())
