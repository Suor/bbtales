#!/usr/bin/env python3
"""natives.json from natives.nut's NATIVES rows in a run's events.log (README beside)."""
import argparse
import html
import json
import re
from collections import defaultdict
from pathlib import Path

TYPES = [(0x1, "null"), (0x2, "integer"), (0x4, "float"), (0x8, "bool"), (0x10, "string"), (0x20, "table"),
         (0x40, "array"), (0x80, "userdata"), (0x300, "function"), (0x400, "generator"), (0x800, "userpointer"),
         (0x1000, "thread"), (0x4000, "class"), (0x8000, "instance"), (0x10000, "weakref")]


def typemask(m):
    m = int(m)
    return "any" if m == -1 else "|".join(n for bit, n in TYPES if m & bit)


def rows(run):
    for log in sorted(Path(run).glob("*/events.log")):
        for line in log.read_text(errors="replace").splitlines():
            text = html.unescape(re.sub(r"<[^>]*>", "", line))
            m = re.search(r"NATIVES (\w+) (.*)", text)
            if m:
                yield m[1], m[2]


def pick(kinds):
    """One kind from what the calls returned: null only when nothing else came back."""
    if not kinds:
        return None
    rest = sorted(kinds - {"null"}) or ["null"]
    return "|".join(rest)


def collect(run):
    globals_, classes, arity = {}, defaultdict(dict), {}
    results, arrays, errors = defaultdict(set), defaultdict(set), {}
    for ctx, row in rows(run):
        tag, *f = row.split(" ")
        if tag in ("G", "M", "RG", "RM"):
            # sqrat's overload dispatchers ("__sqrat_ol_ rand_2") aren't callable by name
            name = " ".join(f[1:-2 if tag in ("G", "M") else -1])
            if name.startswith("__sqrat_ol_"):
                continue
            f = [f[0], name] + f[-2 if tag in ("G", "M") else -1:]
        if tag == "C":
            classes[f[0]]
        elif tag in ("G", "M"):
            owner, name, pc, tc = f
            key = f"{owner}.{name}" if owner else name
            (globals_ if tag == "G" else classes[owner])[key if tag == "G" else name] = None
            arity[key] = [int(pc), None if tc == "-" else [typemask(m) for m in tc.split("/")]]
        elif tag in ("RG", "RM"):
            owner, name, kind = f
            results[(tag, owner, name)].add(kind)
        elif tag == "A":
            path, el, _n = f
            if el != "-":
                arrays[path].add(el)
        elif tag == "E":
            errors[f[0]] = " ".join(f[1:])
    for (tag, owner, name), kinds in results.items():
        if tag == "RG":
            globals_[f"{owner}.{name}" if owner else name] = pick(kinds)
        else:
            classes[owner][name] = pick(kinds)
    out_arrays = {p: next(iter(k)) for p, k in arrays.items() if len(k) == 1 and "*" not in k}
    return {
        "globals": dict(sorted(globals_.items())),
        "classes": {c: dict(sorted(m.items())) for c, m in sorted(classes.items())},
        "arrays": dict(sorted(out_arrays.items())),
        "arity": dict(sorted(arity.items())),
    }, errors


def flat(d):
    out = {f"G {k}": v for k, v in d["globals"].items()}
    out.update({f"M {c}.{m}": v for c, ms in d["classes"].items() for m, v in ms.items()})
    out.update({f"A {k}": v for k, v in d["arrays"].items()})
    out.update({f"P {k}": v[0] for k, v in d["arity"].items() if f"G {k}" in out or f"M {k}" in out})
    return out


def diff(game, engine):
    """Engine vs game, the engine's class names mapped to the game's where the same call returns them."""
    names = {}
    for _ in range(3):  # a class's methods name more classes
        g, e = flat(game), flat(engine)
        for k in g.keys() & e.keys():
            if isinstance(g[k], str) and isinstance(e[k], str) and ":" in g[k] and ":" in e[k]:
                names[e[k].split(":", 1)[1]] = g[k].split(":", 1)[1]
        engine = rename(engine, names)
    g, e = flat(game), flat(engine)
    return {
        "only_game": sorted(k for k in g if k not in e),
        "only_engine": sorted(k for k in e if k not in g),
        "differ": {k: [g[k], e[k]] for k in sorted(g) if k in e and g[k] != e[k]},
    }


def rename(data, names):
    def kind(v):
        if v and ":" in v:
            t, n = v.split(":", 1)
            return f"{t}:{names.get(n, n)}"
        return v
    return {
        "globals": {k: kind(v) for k, v in data["globals"].items()},
        "classes": {names.get(c, c): {m: kind(v) for m, v in ms.items()} for c, ms in data["classes"].items()},
        "arity": {(lambda c, _, m: f"{names.get(c, c)}.{m}")(*k.rpartition(".")): v for k, v in data["arity"].items()},
        "arrays": {(lambda c, _, m: f"{names.get(c, c)}.{m}")(*k.rpartition(".")) if k.split(".")[0] in names else k:
                   kind(v) for k, v in data["arrays"].items()},
    }


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("game_run", help="run dir of ./bbtales.py --env game probes/natives/natives.nut")
    ap.add_argument("--engine", help="run dir of the same in --env engine: adds natives_engine_diff")
    ap.add_argument("-o", "--out", default=str(Path(__file__).resolve().parents[2] / "natives.json"))
    args = ap.parse_args()
    data, errors = collect(args.game_run)
    if args.engine:
        data["natives_engine_diff"] = diff(data, collect(args.engine)[0])
    Path(args.out).write_text(json.dumps(data, indent=1) + "\n")
    n = sum(len(m) for m in data["classes"].values())
    print(f"{args.out}: {len(data['globals'])} globals, {len(data['classes'])} classes, {n} methods, "
          f"{len(data['arrays'])} arrays; {len(errors)} getters raised")
    for path, e in sorted(errors.items()):
        print(f"  {path}: {e}")


if __name__ == "__main__":
    main()
