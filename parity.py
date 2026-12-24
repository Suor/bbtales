#!/usr/bin/env python3
"""The parity suite, `bbtales --parity [options]` (README, "Parity"); options but --env and files go to each
run of bbtales.py."""
import json, re, shutil, subprocess, sys
from pathlib import Path
import rngdiff
from config import HERE, WORK

PARITY = HERE / "probes/parity"
SNAPSHOTS = WORK / "snapshots"
DAYS = PARITY / "vanilla_days.nut"
# The factions' draws, all there are till the first party on the map gets an order: it moves by the original's real
# time of a frame.
DAYS_DRAWS = 22
REPEAT = 4


def bbtales(opts, files):
    """Runs bbtales.py, its output passed on: (passed, run dir)."""
    p = subprocess.Popen([sys.executable, str(HERE / "bbtales.py"), *opts, *map(str, files)], stdout=subprocess.PIPE,
                         text=True)
    run = None
    for line in p.stdout:
        print(line, end="", flush=True)
        if line.startswith("runs in "):
            run = Path(line[8:].strip())
    return p.wait() == 0, run


def launches(run):
    """{env: [launch dir]} of a run."""
    out = {}
    for i, l in enumerate(json.loads((run / "mods.lock").read_text()), 1):
        out.setdefault(l["env"], []).append(run / str(i))
    return out


def by_test(dirs):
    tests = {}
    for d in dirs:
        if (d / "events.log").exists():
            tests.update(rngdiff.load(d))
    return tests


def share_start(run):
    """Gives the original the engine's snapshot of a run's campaign: a campaign each made itself differs in the
    factions' timers. The tale's seed is its own, so no other launch loads it."""
    keys = {l["env"]: l["snapshot"] for l in json.loads((run / "mods.lock").read_text())}
    for ext in (".nut", ".sav"):
        shutil.copy(SNAPSHOTS / (keys["engine"] + ext), SNAPSHOTS / (keys["game"] + ext))


def main():
    extra = sys.argv[1:]
    failed = []
    print("== parity: engine against game")
    # The original's vanilla launch (two battles and days, every draw logged) took 200 s on a busy machine.
    # Both from the same kind of start: the game's default snapshot differs from a fresh campaign.
    ok, run = bbtales(["--env", "engine,game", "--draws", "--timeout", "900", "--snapshot", *extra],
                      sorted(f for f in PARITY.glob("*.nut") if f.stem not in ("settings", "start_state", DAYS.stem)))
    if not ok:
        failed.append("engine,game: a test failed")
    if run:
        envs = launches(run)
        eng, game = by_test(envs.get("engine", [])), by_test(envs.get("game", []))
        ran = {n.split("/", 1)[1] for st in json.loads((run / "statuses.json").read_text()).values() for n in st}
        if set(eng) != ran or set(game) != ran:
            failed.append(f"engine,game: tests logged {sorted(eng)} and {sorted(game)}, ran {sorted(ran)}")
        for name in [n for n in sorted(ran & set(eng) & set(game)) if eng[n]["rng"] or game[n]["rng"]]:
            same, part = rngdiff.compare(name, eng[name], game[name])
            if not same:
                failed.append(f"{name}: the engine's and the game's draws differ")

    print("\n== parity: world days from the same campaign")
    days = lambda: bbtales(["--env", "engine,game", "--draws", "--snapshot", *extra], [DAYS])
    ok, run = days()
    if ok:
        share_start(run)
        ok, run = days()
    if not ok:
        failed.append("vanilla_days: a test failed")
    else:
        envs = launches(run)
        eng, game = by_test(envs["engine"]), by_test(envs["game"])
        for name in eng:
            same, part = rngdiff.compare(name, eng[name], game[name])
            if not same and (part is None or part <= DAYS_DRAWS):
                failed.append(f"{name}: parts at draw {part}, the first {DAYS_DRAWS} are to match")

    print("\n== parity: settings in every env")
    if not bbtales(["--env", "code,engine,ui,game", *extra], [PARITY / "settings.nut"])[0]:
        failed.append("settings differ")

    print(f"\n== parity: the campaign start, {REPEAT} engine launches")
    d = WORK / "parity"
    shutil.rmtree(d, ignore_errors=True)
    src = PARITY / "start_state.nut"
    first, rest = src.read_text().split("\n", 1)
    for i in range(REPEAT):
        (d / f"r{i}").mkdir(parents=True)
        (d / f"r{i}" / src.name).write_text(f"{first} launch=r{i}\n{rest}")
    ok, run = bbtales(["--env", "engine", *extra], sorted(d.glob("r*/*.nut")))
    if not ok:
        failed.append("start_state: a test failed")
    if run:
        dumps = [[re.sub(r"^ROW \S+ \S+ ", "", l) for l in (l / "events.log").read_text(errors="replace").splitlines()
                  if re.match(r"ROW .* (STATE|RNG) ", l)] for l in launches(run)["engine"]]
        for i, dump in enumerate(dumps[1:], 2):
            if dump != dumps[0]:
                k = next((j for j, (x, y) in enumerate(zip(dumps[0], dump)) if x != y), min(len(dump), len(dumps[0])))
                failed.append(f"start_state: launch {i} differs from launch 1 at row {k} of {len(dumps[0])}:\n"
                              f"   1: {dumps[0][k] if k < len(dumps[0]) else '-'}\n   {i}: {dump[k] if k < len(dump) else '-'}")
        print(f"{len(dumps)} launches, {len(dumps[0]) if dumps else 0} STATE/RNG rows each")

    print("\n" + "\n".join(["PARITY FAILED:", *failed] if failed else ["PARITY OK"]))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
