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


def rows(runs):
    """NATIVES rows of the runs' launches; natives_crashes.nut's (context ecrash) aren't natives.json's."""
    for log in sorted(p for run in runs for p in Path(run).glob("*/events.log")):
        for line in log.read_text(errors="replace").splitlines():
            text = html.unescape(re.sub(r"<[^>]*>", "", line))
            m = re.search(r"NATIVES (\w+) (.*)", text)
            if m and m[1] != "ecrash":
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
    props, writable, objects = defaultdict(lambda: defaultdict(set)), defaultdict(set), defaultdict(dict)
    wrapped = {}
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
            (globals_ if tag == "G" else classes[owner])[key if tag == "G" else name] = "?"
            arity[key] = [int(pc), None if tc == "-" else [typemask(m) for m in tc.split("/")]]
        elif tag in ("RG", "RM"):
            owner, name, kind = f
            results[(tag, owner, name)].add(kind)
        elif tag == "A":
            path, el, _n = f
            if el != "-":
                arrays[path].add(el)
        elif tag == "P":
            cls, prop, kind, w = f[:4]
            if cls.startswith("@"):
                objects[cls[1:]][prop] = [kind, int(w), " ".join(f[4:])]
                continue
            props[cls][prop].add(kind)
            if w == "1":
                writable[cls].add(prop)
        elif tag == "H":
            wrapped[" ".join(f[:-1])] = f[-1] == "1"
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
        "props": {c: {p: pick(k - {"?"}) or "?" for p, k in sorted(ps.items())} for c, ps in sorted(props.items())},
        "writable": {c: sorted(ps) for c, ps in sorted(writable.items())},
        "arity": dict(sorted(arity.items())),
        "wrapped": dict(sorted(wrapped.items())),
    }, errors, objects


def flat(d):
    out = {f"G {k}": v for k, v in d["globals"].items()}
    out.update({f"M {c}.{m}": v for c, ms in d["classes"].items() for m, v in ms.items()})
    out.update({f"A {k}": v for k, v in d["arrays"].items()})
    out.update({f"Prop {c}.{p}": v for c, ps in d["props"].items() for p, v in ps.items()})
    out.update({f"Writable {c}.{p}": True for c, ps in d["writable"].items() for p in ps})
    out.update({f"Arity {k}": v[0] for k, v in d["arity"].items() if f"G {k}" in out or f"M {k}" in out})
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
    # what the harness wraps without keeping the original is unknown there, not missing
    lost = {p for d in (game, engine) for p, kept in d["wrapped"].items() if not kept}
    g = {k: v for k, v in g.items() if k.split(" ", 1)[1] not in lost}
    e = {k: v for k, v in e.items() if k.split(" ", 1)[1] not in lost}
    return {
        "harness_wrapped": {"game": game["wrapped"], "engine": engine["wrapped"]},
        "only_game": sorted(k for k in g if k not in e),
        "only_engine": sorted(k for k in e if k not in g),
        "differ": {k: [g[k], e[k]] for k in sorted(g) if k in e and g[k] != e[k]},
    }


def merged(names, classes):
    """Classes renamed, those of one new name merged (the engine's SaveInputStream and SaveOutputStream are the
    game's one storage class)."""
    out = {}
    for c, ms in classes.items():
        for m, v in ms.items():
            had = out.setdefault(names.get(c, c), {}).get(m)
            out[names.get(c, c)][m] = v if had in (None, "?") else had
    return out


def rename(data, names):
    def kind(v):
        if v and ":" in v:
            t, n = v.split(":", 1)
            return f"{t}:{names.get(n, n)}"
        return v
    return {
        "globals": {k: kind(v) for k, v in data["globals"].items()},
        "classes": merged(names, {c: {m: kind(v) for m, v in ms.items()} for c, ms in data["classes"].items()}),
        "props": {names.get(c, c): {p: kind(v) for p, v in ps.items()} for c, ps in data["props"].items()},
        "writable": {names.get(c, c): ps for c, ps in data["writable"].items()},
        "arity": {(lambda c, _, m: f"{names.get(c, c)}.{m}")(*k.rpartition(".")): v for k, v in data["arity"].items()},
        "wrapped": data["wrapped"],
        "arrays": {(lambda c, _, m: f"{names.get(c, c)}.{m}")(*k.rpartition(".")) if k.split(".")[0] in names else k:
                   kind(v) for k, v in data["arrays"].items()},
    }


def compare_objects(game, engine):
    """The objects natives.nut dumps whole: their members in the game against the engine's."""
    for path in sorted(game.keys() | engine.keys()):
        g, e = game.get(path, {}), engine.get(path, {})
        print(f"{path}: game {len(g)} members, engine {len(e)}")
        same = sorted(k for k in g.keys() & e.keys() if g[k][0].split(":")[0] == e[k][0].split(":")[0]
                      and g[k][2] == e[k][2])
        print(f"  same: {' '.join(same) or '-'}")
        for k in sorted(g.keys() - e.keys()):
            print(f"  only game: {k} = {g[k][2]} ({g[k][0]}{', writable' if g[k][1] else ''})")
        for k in sorted(e.keys() - g.keys()):
            print(f"  only engine: {k} = {e[k][2]} ({e[k][0]})")
        for k in sorted(g.keys() & e.keys()):
            if k not in same:
                print(f"  differs: {k}: game {g[k][2]} ({g[k][0]}), engine {e[k][2]} ({e[k][0]})")
        ro = sorted(k for k in g if not g[k][1])
        if ro:
            print(f"  read-only in game: {' '.join(ro)}")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("game_run", nargs="+", help="run dirs of ./bbtales.py --env game over probes/natives/")
    ap.add_argument("--engine", nargs="+", help="run dirs of the same in --env engine: adds natives_engine_diff")
    ap.add_argument("-o", "--out", default=str(Path(__file__).resolve().parents[2] / "natives.json"))
    args = ap.parse_args()
    data, errors, objects = collect(args.game_run)
    if args.engine:
        engine, _, engine_objects = collect(args.engine)
        data["natives_engine_diff"] = diff(data, engine)
        compare_objects(objects, engine_objects)
    data.pop("wrapped")
    Path(args.out).write_text(json.dumps(data, indent=1) + "\n")
    n = sum(len(m) for m in data["classes"].values())
    print(f"{args.out}: {len(data['globals'])} globals, {len(data['classes'])} classes, {n} methods, "
          f"{len(data['arrays'])} arrays; {len(errors)} getters raised")
    for path, e in sorted(errors.items()):
        print(f"  {path}: {e}")


if __name__ == "__main__":
    main()
