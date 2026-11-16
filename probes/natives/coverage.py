#!/usr/bin/env python3
"""How many native calls in real code natives.json types, by call count: `Global.func(` calls whose dotted path is in
its globals, and `.method(` calls of a native class method's name (not also a global function's), typed if any class
has it typed."""
import json
import re
import sys
from pathlib import Path

BBM = Path.home() / "projects/bbm"
TREES = {"vanilla": BBM / "base/scripts-base", "Legends": BBM / "legends", "Reforged": BBM / "3rdparty/reforged",
         "our mods": BBM / "mods"}
GLOBAL = re.compile(r"\b([A-Z]\w*)\.(\w+)\s*\(")
METHOD = re.compile(r"\.(\w+)\s*\(")


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parents[2] / "natives.json"
    d = json.loads(Path(path).read_text())
    globals_ = d["globals"]
    global_names = {k.rsplit(".", 1)[-1] for k in globals_}
    methods = {}
    for ms in d["classes"].values():
        for m, kind in ms.items():
            if m not in global_names:
                methods[m] = methods.get(m, False) or kind != "?"
    print(f"{'tree':10} {'global calls':>14} {'typed':>14} {'method calls':>14} {'typed':>14}")
    for tree, root in TREES.items():
        g = gt = m = mt = 0
        for f in root.rglob("*.nut"):
            text = f.read_text(errors="replace")
            for a, b in GLOBAL.findall(text):
                if f"{a}.{b}" in globals_:
                    g += 1
                    gt += globals_[f"{a}.{b}"] != "?"
            for name in METHOD.findall(text):
                if name in methods:
                    m += 1
                    mt += methods[name]
        pct = lambda n, t: f"{n} ({100 * n / t:.0f}%)" if t else "-"
        print(f"{tree:10} {g:>14} {pct(gt, g):>14} {m:>14} {pct(mt, m):>14}")


if __name__ == "__main__":
    main()
