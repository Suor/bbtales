#!/usr/bin/env python3
"""bbtales's code env: the vanilla scripts and the mods in the plain `squirrel` interpreter. See README.md."""
import functools, hashlib, os, re, subprocess, sys, time
from pathlib import Path
from config import ENGINE, EXE, PREBUILT, WINDOWS, built, prebuilt, sh
from store import make_includes, own_sources

HERE = Path(__file__).resolve().parent
WORK = HERE / "work"
GAMEDATA = Path(os.environ.get("CODETEST_GAMEDATA", HERE.parent / "work/gamedata-en"))
# sqbb/ on the original's own Squirrel 3.0 (sq30/build.sh); True (bbtales --sq32): on the engine's fork, 3.2 with the
# original's 3.0 behaviours restored (string hashes, so table order; split, format; compiler fixes).
SQ32 = False


@functools.cache
def interpreter():
    if "CODETEST_SQ" in os.environ:
        return os.environ["CODETEST_SQ"]
    if SQ32:
        if WINDOWS:
            sys.exit("bbtales: no --sq32 on Windows: the engine's VM is 64-bit, the compiler here is for 32")
        if PREBUILT:
            sys.exit("bbtales: --sq32 is built from the engine's sources: set `engine`, see README, \"Setup\"")
        out = WORK / "sqbb32"
        lib = built(HERE.parent / "engine/sqbb_transcode", "libsqbb_transcode.a")
        args = ["32", ENGINE / "squirrel-sys/squirrel", lib]
    elif PREBUILT:
        return str(prebuilt() / f"sqbb{EXE}")
    else:
        out = WORK / "sqbb"
        args = ["30", WORK / "sq30"]
    t0 = time.monotonic()
    cmd, env = sh(HERE / "sqbb/build.sh", out, *args)
    p = subprocess.Popen(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                         errors="replace")
    building = bool(p.stdout.readline())  # build.sh prints a line when it compiles
    if building:
        print(f"Rebuilding {out.name} ...", end=" ", flush=True)
    _, err = p.communicate()
    if p.returncode:
        sys.exit(f"FAILED\n{err}")
    if building:
        print(f"OK, {time.monotonic() - t0:.0f}s", flush=True)
    return str(out / "sqbb")


def sqdump():
    """sq30's sqdump (lint.py): built with the 3.0 interpreter."""
    if PREBUILT:
        return str(prebuilt() / f"sqdump{EXE}")
    cmd, env = sh(HERE / "sq30/build.sh", WORK / "sq30")
    p = subprocess.run(cmd, env=env, capture_output=True, text=True, errors="replace")
    if p.returncode:
        sys.exit(f"bbtales: building sq30 failed\n{p.stderr}")
    return str(WORK / "sq30/bin/sqdump")


def dats(gamedata=GAMEDATA):
    found = sorted(gamedata.glob("data_*.dat"))
    if not found:
        sys.exit(f"no data_*.dat in {gamedata}: set CODETEST_GAMEDATA, or --nut for the decompiled scripts")
    return found


def mod_dir(root: Path):
    """A mod source dir, all that looks like a part of the mod."""
    return ["dir", root.absolute(), *own_sources(root)]


def layers(token: str, base: Path):
    p = Path(os.path.expanduser(token))
    if token.endswith(".zip"):
        return [["zip", (base / p).absolute()]]
    d = base / p
    make_includes(d)
    return [mod_dir(d)]


def build_vfs(mods, base: Path, nut: Path = None, gamedata: Path = GAMEDATA):
    """The dir sqbb runs in: only its `vfs.layers`, vanilla (the .dat of `gamedata`, or the decompiled scripts in
    `nut` at the archives' times) and the mods in mount order. Kept per layer list."""
    if nut is None:
        rows = [["dat", d.absolute()] for d in dats(gamedata)]
    else:
        rows = [["nut", nut.absolute(), "scripts", *(d.absolute() for d in sorted(gamedata.glob("data_*.dat")))]]
    rows += [l for tok in mods for l in layers(tok, base)]
    # The data dir's listing, as mods read it to detect other mods by file name.
    rows += [["name", f"data/{Path(os.path.expanduser(t)).stem}" if t.endswith(".zip") else f"data/mod_{Path(t).name}_TMP"]
             for t in mods]
    text = "".join("\t".join(map(str, r)) + "\n" for r in rows)
    vfs = WORK / "sqbb/vfs" / hashlib.md5(text.encode()).hexdigest()[:12]
    if not (vfs / "vfs.layers").exists():
        vfs.mkdir(parents=True, exist_ok=True)
        tmp = vfs / f"vfs.layers.{os.getpid()}"
        tmp.write_text(text)
        tmp.rename(vfs / "vfs.layers")
    return vfs
