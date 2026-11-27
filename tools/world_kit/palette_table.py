#!/usr/bin/env python3
"""Palette table (feature kits): writes kit.PALETTE (tools/world_kit/kit.py) as data/kits/palette.json.

The test run copies only tools/**/*.gd, so a suite cannot read kit.py there. It reads this table instead, and the
table must say the same as kit.py: --check exits 1 when it does not (or when the table is missing).
kit.py imports bpy, so the table is read from its source with ast, never imported.

  python3 tools/world_kit/palette_table.py          # write the table
  python3 tools/world_kit/palette_table.py --check  # exit 0 only when the table matches kit.py
"""
import ast
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
KIT = ROOT / "tools/world_kit/kit.py"
TABLE = ROOT / "data/kits/palette.json"


def palette() -> dict:
    for node in ast.parse(KIT.read_text()).body:
        if isinstance(node, ast.Assign) and any(isinstance(t, ast.Name) and t.id == "PALETTE" for t in node.targets):
            return ast.literal_eval(node.value)
    sys.exit("no PALETTE in %s" % KIT)


def text(table: dict) -> str:
    # keys keep kit.py's order: it is the shared palette texture's order (append only)
    return json.dumps({"source": "tools/world_kit/kit.py PALETTE (made by tools/world_kit/palette_table.py)",
                       "palette": table}, indent=1) + "\n"


def main() -> int:
    want = text(palette())
    if "--check" in sys.argv:
        have = TABLE.read_text() if TABLE.exists() else ""
        if have != want:
            print("FAIL %s does not match kit.PALETTE: run python3 tools/world_kit/palette_table.py" % TABLE.relative_to(ROOT))
            return 1
        print("PASS %s matches kit.PALETTE (%d colours)" % (TABLE.relative_to(ROOT), len(palette())))
        return 0
    TABLE.parent.mkdir(parents=True, exist_ok=True)
    TABLE.write_text(want)
    print("wrote %s (%d colours)" % (TABLE.relative_to(ROOT), len(palette())))
    return 0


if __name__ == "__main__":
    sys.exit(main())
