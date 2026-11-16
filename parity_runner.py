#!/usr/bin/env python3
"""A probe runner for modern-bb-engine's `parity/capture.py` (`BB_PROBE_RUNNER`): runs a probe script in the original
game through bbtales' `game` env and prints its rows as `[time] level tag text`, log.html copied to --out.

    BB_PROBE_RUNNER=<bbtales>/parity_runner.py python3 parity/capture.py menu/vm

A campaign probe runs in the campaign bbtales starts for that seed (a fresh one), not with the probe harness's
first banner. A `--mod NAME=DIR` is mounted as the mod NAME (a stub mod of bbtales). `mods.txt` in --out lists
what was mounted beside vanilla. UI payload probes (--js) aren't supported."""
import argparse, json, os, re, shutil, subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("probe")
    ap.add_argument("--mode", required=True, choices=["menu", "campaign"])
    ap.add_argument("--seed")
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--js")
    ap.add_argument("--mod", action="append", default=[])
    a = ap.parse_args()
    if a.js:
        sys.exit("parity_runner: UI payload probes (--js) aren't supported")
    src = Path(a.probe).read_text()
    header = "// mode: menu" if a.mode == "menu" else f"// mode: campaign seed={a.seed or 'probe'} fresh=1"
    # A dir of its own: captures may wait for the game side by side.
    d = HERE / "work/parity_runner" / str(os.getpid())
    names = []
    for m in a.mod:
        name, files = m.split("=", 1)
        shutil.copytree(files, d / name)
        # bbtales takes a dir next to the tale with a scripts/ dir for a stub mod.
        (d / name / "scripts").mkdir(exist_ok=True)
        names.append(name)
    if names:
        header += "\n// mods: " + " ".join(names)
    # A verbatim string: only its quotes are doubled.
    quoted = '@"' + src.replace('"', '""') + '"'
    tale = (f"{header}\n\ntest(\"probes\", function (t) {{\n"
            "\t::BbProbe <- {DeferDone = false, Done = false, function done() { this.Done = true; }};\n"
            f"\t::compilestring({quoted}, \"parity\").call(::getroottable());\n"
            "\tif (::BbProbe.DeferDone) yield t.until(@(t) ::BbProbe.Done, 360 * 60 * 20);\n"
            "});\n")
    d.mkdir(parents=True, exist_ok=True)
    (d / "tale_parity.nut").write_text(tale)
    p = subprocess.run(["flock", str(Path.home() / ".cache/bb-idle.lock"), "nice", "-n", "10",
                        sys.executable, str(HERE / "bbtales.py"), "--env", "game", "--timeout", "600",
                        str(d / "tale_parity.nut")], capture_output=True, text=True)
    run = re.search(r"^runs in (.+)$", p.stdout, re.M)
    events = Path(run.group(1)) / "1/events.log" if run else None
    if not events or not events.exists():
        sys.exit(f"parity_runner: no launch\n{p.stdout}{p.stderr}")
    if re.search(r"^CRASHED ", p.stdout, re.M):
        sys.exit(f"parity_runner: the launch crashed\n{p.stdout}{p.stderr}")
    shutil.rmtree(d)
    a.out.mkdir(parents=True, exist_ok=True)
    lock = json.loads((events.parent.parent / "mods.lock").read_text())[0]
    (a.out / "mods.txt").write_text("".join(f"{z.name}\n" for z in sorted(events.parent.glob("*.zip")))
                                    + "".join(f"{m['file']}\n" for m in lock["mods"]))
    log = events.parent / "logs/log.html"
    if log.exists():
        shutil.copy(log, a.out / "log.html")
    for line in events.read_text(errors="replace").splitlines():
        m = re.match(r"ROW (\S+) (\S+) (.*)$", line)
        if m:
            print(f"[0] {m[1]} {m[2]} {m[3]}")


if __name__ == "__main__":
    main()
