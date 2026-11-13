#!/usr/bin/env python3
"""bbtest's code env: the vanilla scripts and the mods in the plain `squirrel` interpreter. See README.md."""
import calendar, hashlib, os, re, shutil, subprocess, sys, time, zipfile
from pathlib import Path
from config import BBM, MODS as MODS_ROOT, STDLIB, ENGINE

HERE = Path(__file__).resolve().parent
VANILLA = Path(os.environ.get("CODETEST_VANILLA", BBM / "base/scripts-base"))
# The same framework zips bbtest mounts, so both approaches test against the same versions.
FW_ZIPS = [HERE.parent / "mods" / z for z in ("mod_modern_hooks-0.7.0.zip", "mod_msu-1.9.0.zip")]
WORK = HERE / "work"
# The engine's Squirrel fork: 3.2 with the original's 3.0 behaviours restored (string hashes,
# so table order; split, format; compiler fixes), built with 32-bit floats as the original's.
SQ_BUILD = WORK / "sq"
GAMEDATA = Path(os.environ.get("CODETEST_GAMEDATA", HERE.parent / "work/gamedata"))
TRANSCODER = ENGINE / "target/release/examples/transcode_scripts"


def interpreter():
    if "CODETEST_SQ" in os.environ:
        return os.environ["CODETEST_SQ"]
    sq = SQ_BUILD / "bin/sq_static"
    if not sq.exists():
        src = ENGINE / "squirrel-sys/squirrel"
        subprocess.run(["cmake", "-S", src, "-B", SQ_BUILD, "-DCMAKE_BUILD_TYPE=Release", "-DDISABLE_DYNAMIC=ON",
                        "-DCMAKE_CXX_FLAGS=-ffp-contract=off"], check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["make", "-C", SQ_BUILD, "-j8"], check=True, stdout=subprocess.DEVNULL)
    return str(sq)


def zip_time(info):
    """An entry's DOS time as Unix seconds (taken as UTC): only compared with each other."""
    return calendar.timegm(info.date_time + (0, 0, 0))


def file_time(p: Path):
    """A loose file's time as bbtest's zip of it stores it (local, DOS)."""
    return calendar.timegm(time.localtime(p.stat().st_mtime)[:6] + (0, 0, 0))


def transcode(archives, key_extra: str):
    """The archives' .cnut, transcoded for our interpreter into a cache keyed by the transcoder's
    sources and `key_extra`: {path in archive: transcoded file}."""
    srcs = [ENGINE / "bb-engine/src" / f for f in ("transcode.rs", "crypt.rs")]
    srcs.append(ENGINE / "bb-engine/examples/transcode_scripts.rs")
    key = hashlib.md5(b"".join(f.read_bytes() for f in srcs) + key_extra.encode())
    out = WORK / "cnut" / key.hexdigest()[:12]
    if not (out / ".done").exists():
        subprocess.run(["cargo", "build", "--release", "-p", "bb-engine", "--example", "transcode_scripts"],
                       cwd=ENGINE, env=dict(os.environ, RUSTC_BOOTSTRAP="1"), check=True, capture_output=True)
        # codetest's interpreter has the original's 4-byte floats.
        subprocess.run([TRANSCODER, "--float32", out, *archives], check=True, stdout=subprocess.DEVNULL)
        (out / ".done").touch()
    return {p.relative_to(out).as_posix(): p for p in out.rglob("*.cnut")}


def dats():
    found = sorted(GAMEDATA.glob("data_*.dat"))
    if not found:
        sys.exit(f"no data_*.dat in {GAMEDATA}: set CODETEST_GAMEDATA, or --nut for the decompiled scripts")
    return found


def vanilla_times():
    """{x.cnut: time} of the game's scripts, from the last archive that has each."""
    out = {}
    for d in dats():
        for i in zipfile.ZipFile(d).infolist():
            out[i.filename.replace("\\", "/")] = zip_time(i)
    return out


def vanilla_cnut():
    """{vfs path: (real path, time)} for the game's compiled scripts, transcoded."""
    ds = dats()
    files = transcode(ds, "".join(f"{d.resolve()} {d.stat().st_size} {d.stat().st_mtime}\n" for d in ds))
    times = vanilla_times()
    return {rel: (p, times.get(rel)) for rel, p in files.items()}


def mod_root_files(root: Path):
    """{vfs path: (real path, time)} for a mod source dir: its Makefile's SOURCES, or all of it."""
    mk = root / "Makefile"
    dirs = [root]
    if mk.exists():
        m = re.search(r"^SOURCES\s*=\s*(.+)$", mk.read_text(), re.M)
        if m:
            dirs = [root / s for s in m.group(1).split()]
    out = {}
    for d in dirs:
        for p in d.rglob("*"):
            if p.is_file():
                out[p.relative_to(root).as_posix()] = (p, file_time(p))
    return out


def zip_files(z: Path):
    """{vfs path: (real path, time)} for a mod zip; its .cnut transcoded, cached per the zip's hash."""
    dest = WORK / "unzip" / z.stem
    stamp = dest / ".stamp"
    with zipfile.ZipFile(z) as zf:
        # Some mods are zipped on Windows with `\` separators.
        infos = {i.filename.replace("\\", "/"): i for i in zf.infolist() if not i.filename.endswith(("/", "\\"))}
        if not stamp.exists() or stamp.read_text() != f"2 {z.stat().st_mtime}":
            shutil.rmtree(dest, ignore_errors=True)
            for rel, i in infos.items():
                (dest / rel).parent.mkdir(parents=True, exist_ok=True)
                (dest / rel).write_bytes(zf.read(i))
            stamp.write_text(f"2 {z.stat().st_mtime}")
    out = {rel: (dest / rel, zip_time(i)) for rel, i in infos.items()}
    if any(rel.endswith(".cnut") for rel in out):
        for rel, p in transcode([z], hashlib.md5(z.read_bytes()).hexdigest()).items():
            out[rel] = (p, out[rel][1])
    return out


def resolve(token: str, base: Path):
    if token == "fw":
        return [zip_files(z) for z in FW_ZIPS] + [mod_root_files(STDLIB)]
    p = Path(os.path.expanduser(token))
    if token.endswith(".zip"):
        return [zip_files(p if p.is_absolute() else base / p)]
    if "/" in token:
        return [mod_root_files(p if p.is_absolute() else base / p)]
    if token == "stdlib":
        return [mod_root_files(STDLIB)]
    d = MODS_ROOT / token
    if (d / "Makefile").exists():
        subprocess.run(["make", "-s", "include"], cwd=d, stdout=subprocess.DEVNULL, check=False)
    return [mod_root_files(d)]


def fix_decompiled(p: Path):
    """The decompiler left `$[stack offset 0]` where a function's `this` is read: a patched copy."""
    text = p.read_bytes()
    if b"$[stack offset 0]" not in text:
        return p
    out = WORK / "patched" / p.relative_to(VANILLA)
    if not out.exists() or out.stat().st_mtime < p.stat().st_mtime:
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(text.replace(b"$[stack offset 0]", b"this"))
    return out


def pick_scripts(layers):
    """{vfs path: real path}: a later layer's file wins; of a script's .nut and .cnut (each the last
    layer's) the newer one, a tie or an unknown time loading the .cnut, as the game (engine's
    docs/modding.md, "Which copy of a file is used"). A script is linked as .nut: loadfile tells
    bytecode by its tag."""
    files = {}
    for layer in layers:
        files.update(layer)
    out = {}
    for rel, (p, t) in files.items():
        if rel.endswith(".cnut"):
            nut = files.get(rel[:-5] + ".nut")
            if nut is None or nut[1] is None or t is not None and nut[1] <= t:
                out[rel[:-5] + ".nut"] = p
        elif rel.endswith(".nut"):
            cnut = files.get(rel[:-4] + ".cnut")
            if cnut is None or t is not None and (cnut[1] is None or t > cnut[1]):
                out[rel] = p
        else:
            out[rel] = p
    return out


def build_vfs(mods, base: Path, cnut: bool):
    """A symlink tree: vanilla under scripts/, mods over it (a later layer wins), + a file index.
    Kept per mod set, rebuilt when its file list changes (links follow edits by themselves)."""
    layers = [l for tok in mods for l in resolve(tok, base)]
    vfs = WORK / "vfs" / hashlib.md5(" ".join(mods + ["cnut"] * cnut).encode()).hexdigest()[:12]
    if cnut:
        vanilla = vanilla_cnut()
    else:
        # The decompiled scripts stand in for the game's .cnut, with their times when the archives are here.
        times = vanilla_times() if list(GAMEDATA.glob("data_*.dat")) else {}
        vanilla = {}
        for p in VANILLA.rglob("*.nut"):
            rel = "scripts/" + p.relative_to(VANILLA).as_posix()[:-4] + ".cnut"
            vanilla[rel] = (fix_decompiled(p), times.get(rel))
    files = pick_scripts([vanilla] + layers)
    listing = "".join(f"{rel} {real.resolve()}\n" for rel, real in sorted(files.items()))
    stamp = vfs / "__files.txt"
    if stamp.exists() and stamp.read_text() == listing:
        return vfs
    if vfs.exists():
        for p in sorted(vfs.rglob("*"), reverse=True):
            p.unlink() if p.is_symlink() or p.is_file() else p.rmdir()
    for rel, real in files.items():
        dst = vfs / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        dst.symlink_to(real.resolve())
    names = sorted({rel.rsplit(".", 1)[0] for rel in files})
    # The data dir's listing, as mods read it to detect other mods by file name.
    names += [f"data/{Path(os.path.expanduser(t)).stem}" if t.endswith(".zip") else f"data/mod_{Path(t).name}_TMP"
              for t in mods if t != "fw"]
    quote = lambda n: '"' + n.replace("\\", "\\\\").replace('"', '\\"') + '"'
    (vfs / "__index.nut").write_text("::__CT_FILES <- [\n" + "".join(f"{quote(n)},\n" for n in names) + "];\n")
    stamp.write_text(listing)
    return vfs

