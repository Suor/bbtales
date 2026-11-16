#!/usr/bin/env python3
"""bbtales's code env: the vanilla scripts and the mods in the plain `squirrel` interpreter. See README.md."""
import functools, hashlib, os, re, subprocess, sys, time
from pathlib import Path
from config import BBM, MODS as MODS_ROOT, STDLIB, ENGINE, built

HERE = Path(__file__).resolve().parent
VANILLA = Path(os.environ.get("CODETEST_VANILLA", BBM / "base/scripts-base"))
# The same framework zips bbtales mounts, so both approaches test against the same versions.
FW_ZIPS = [HERE.parent / "mods" / z for z in ("mod_modern_hooks-0.7.0.zip", "mod_msu-1.9.0.zip")]
WORK = HERE / "work"
GAMEDATA = Path(os.environ.get("CODETEST_GAMEDATA", HERE.parent / "work/gamedata"))
# sqbb/ on the original's own Squirrel 3.0 (sq30/build.sh); True (bbtales --sq32): on the engine's fork, 3.2 with the
# original's 3.0 behaviours restored (string hashes, so table order; split, format; compiler fixes).
SQ32 = False


@functools.cache
def interpreter():
    if "CODETEST_SQ" in os.environ:
        return os.environ["CODETEST_SQ"]
    if SQ32:
        out = WORK / "sqbb32"
        lib = built(HERE.parent / "engine/sqbb_transcode", "libsqbb_transcode.a")
        args = ["32", ENGINE / "squirrel-sys/squirrel", lib]
    else:
        out = WORK / "sqbb"
        args = ["30", WORK / "sq30"]
    t0 = time.monotonic()
    p = subprocess.Popen([HERE / "sqbb/build.sh", out, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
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
    p = subprocess.run([HERE / "sq30/build.sh", WORK / "sq30"], capture_output=True, text=True)
    if p.returncode:
        sys.exit(f"bbtales: building sq30 failed\n{p.stderr}")
    return str(WORK / "sq30/bin/sqdump")


def dats():
    found = sorted(GAMEDATA.glob("data_*.dat"))
    if not found:
        sys.exit(f"no data_*.dat in {GAMEDATA}: set CODETEST_GAMEDATA, or --nut for the decompiled scripts")
    return found


def mod_dir(root: Path):
    """A mod source dir: its Makefile's SOURCES, or all of it."""
    mk = root / "Makefile"
    m = mk.exists() and re.search(r"^SOURCES\s*=\s*(.+)$", mk.read_text(), re.M)
    return ["dir", root.absolute(), *(m.group(1).split() if m else ["."])]


def layers(token: str, base: Path):
    if token == "fw":
        return [["zip", z.absolute()] for z in FW_ZIPS] + [mod_dir(STDLIB)]
    p = Path(os.path.expanduser(token))
    if token.endswith(".zip"):
        return [["zip", (base / p).absolute()]]
    if "/" in token:
        return [mod_dir(base / p)]
    if token == "stdlib":
        return [mod_dir(STDLIB)]
    d = MODS_ROOT / token
    if (d / "Makefile").exists():
        subprocess.run(["make", "-s", "include"], cwd=d, stdout=subprocess.DEVNULL, check=False)
    return [mod_dir(d)]


def build_vfs(mods, base: Path, cnut: bool):
    """The dir sqbb runs in: only its `vfs.layers`, vanilla (the .dat, or with `cnut` false the decompiled
    scripts at the archives' times) and the mods in mount order. Kept per layer list."""
    if cnut:
        rows = [["dat", d.absolute()] for d in dats()]
    else:
        rows = [["nut", VANILLA.absolute(), "scripts", *(d.absolute() for d in sorted(GAMEDATA.glob("data_*.dat")))]]
    rows += [l for tok in mods for l in layers(tok, base)]
    # The data dir's listing, as mods read it to detect other mods by file name.
    rows += [["name", f"data/{Path(os.path.expanduser(t)).stem}" if t.endswith(".zip") else f"data/mod_{Path(t).name}_TMP"]
             for t in mods if t != "fw"]
    text = "".join("\t".join(map(str, r)) + "\n" for r in rows)
    vfs = WORK / "sqbb/vfs" / hashlib.md5(text.encode()).hexdigest()[:12]
    if not (vfs / "vfs.layers").exists():
        vfs.mkdir(parents=True, exist_ok=True)
        tmp = vfs / f"vfs.layers.{os.getpid()}"
        tmp.write_text(text)
        tmp.rename(vfs / "vfs.layers")
    return vfs
