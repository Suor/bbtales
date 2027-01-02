#!/usr/bin/env python3
"""Run Battle Brothers mod tests (tales) headless on modern-bb-engine.

Usage: bbtales.py [--env code|engine|ui|app|game|all|auto] [options] [tale_X.nut | DIR]...

Each tale file starts with header comments:
    // mode: menu | campaign [seed=S] [origin=scenario.X] [fresh=0] [rng=free] [snapshot=0] [speed=N|combat=N,world=M]
    // mods: mod_nicknames mod_reforged==0.9.3 mod_msu   (README, "Mods")
    // needs: worldgen          (optional: skipped in envs that lack it)
    // matrix: vanilla, legends (optional: a run per column, as tox's envs; README, "Tales")
Files with the same header share one game launch. See README.md.
"""
import argparse, concurrent.futures, contextlib, fnmatch, functools, gzip, hashlib, html, itertools, json, os, re, shlex, shutil, signal, struct, subprocess, sys, threading, time, zipfile
from pathlib import Path
import store
from config import HERE, CONFIG, DEV_DIRS, ENGINE, EXE, GAME_DATA, STEAM, WINDOWS, WORK, BIN_DIR, built, download, engine_bin, engine_env, link, linked, sh, short_path

BIN = BIN_DIR / f"bbtales{EXE}"
BIN_UI = BIN_DIR / f"bbtales_ui{EXE}"
BIN_APP = BIN_DIR / f"bb{EXE}"  # the engine's windowed game: `--env app`
CODETEST = HERE / "code"
SMOKE = HERE / "tale_smoke.nut"  # `bbtales.py smoke`
ENVS = ("code", "engine", "ui", "app", "game")
ALL = ("code", "engine", "ui")
AUTO = ("code", "engine", "ui")  # cheapest first
AUTO_ENVS = WORK / "auto_envs.json"  # --env auto: the env each test ran in last time
# What each env provides of what a test or file may declare in `needs` (README, "Tales").
HAS = {"code": set(), "engine": {"worldgen", "map", "saves", "installed"},
       "ui": {"worldgen", "map", "ui", "saves", "installed"},
       "app": {"worldgen", "map", "ui", "saves", "installed"},
       "game": {"worldgen", "map", "ui", "saves", "installed"}}
# The original game under Proton (`--env game`, docs/original_game.md): a launch takes one of these places, each with
# an isolated install and prefix of its own.
GAME_INSTALL = GAME_DATA.parent
GAME_PLACES = [WORK / "game", *(() if WINDOWS else (WORK / "game" / n for n in "234"))]
PROTON = Path.home() / ".local/share/Steam/steamapps/common" / CONFIG.get("proton", "Proton - Experimental")
STEAMLESS = WORK / "tools/steamless/v3.1.0.5"  # its wine prefix: ../pfx
# gbe_fork, a Steam API emulator, in place of the game's steam_api.dll: the game runs without the Steam client.
STEAM_EMU = ("https://github.com/Detanup01/gbe_fork/releases/download/release-2026_09_27/emu-win-release-vs22.7z",
             "300186c34f49a9ea75b33ce2af299267cc1dad0225cf45e81a229578d4e11c85")
# Unpacks it on Windows, whose tar can't.
SEVENZIP = ("https://github.com/ip7z/7zip/releases/download/26.06/7zr.exe",
            "e80db2dad715a6c5adabe292d31ed54e11f4e9b99ca349827b50573b175891bc")
GAME_STALL = 120  # seconds the game may use no CPU before it's taken for hung
GAME_QUIT_GRACE = 20  # seconds the game gets to quit after the runner's EXIT before it's killed
GAME_LOCK = threading.Lock()  # one window at a time on the user's screen
# Edits applied to a copy of a third-party zip (work/patched/, same file name) for engine divergences:
# {zip name: [(file in zip, old text, new text)]}. Each is in docs/engine_issues.md.
ZIP_PATCHES = {
    # Squirrel 3.0 compiles `typeof x = y` (the condition is then y, truthy); 3.2 rejects it.
    "mod_legends-19.4.23.zip": [("scripts/entity/world/camp/buildings/hunter_building.nut",
                                 'typeof _m = "integer"', '"integer"')],
}


def patched(z: Path) -> Path:
    edits = ZIP_PATCHES.get(z.name)
    if not edits:
        return z
    out = WORK / "patched" / z.name
    if out.exists() and out.stat().st_mtime >= max(z.stat().st_mtime, Path(__file__).stat().st_mtime):
        return out
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_suffix(f".{os.getpid()}.{threading.get_ident()}.tmp")
    with zipfile.ZipFile(z) as zin, zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
        for info in zin.infolist():
            data = zin.read(info)
            for name, old, new in edits:
                if info.filename == name:
                    text = data.decode()
                    if old not in text:
                        sys.exit(f"bbtales: patch for {z.name}:{name} doesn't apply")
                    data = text.replace(old, new).encode()
            zout.writestr(info, data)
    tmp.replace(out)
    return out


CHILDREN = set()  # launches' processes, killed on Ctrl-C
STOP = threading.Event()
# Kills the launches' process groups once this process is gone, by any signal: its stdin, our pipe, hits EOF.
REAPER = """import os, signal, sys
groups = set()
for line in sys.stdin:
    pg = int(line)
    groups.add(pg) if pg > 0 else groups.discard(-pg)
for pg in groups:
    try:
        os.killpg(pg, signal.SIGKILL)
    except ProcessLookupError:
        pass
"""
REAPER_LOCK = threading.Lock()
reaper_fd = None


def reap(pg):
    """The reaper kills group pg if we die: pg > 0 adds it, -pg drops it once its leader is reaped."""
    global reaper_fd
    if WINDOWS:
        return kill_children_on_exit()
    with REAPER_LOCK:
        if reaper_fd is None:
            r, reaper_fd = os.pipe()
            subprocess.Popen([sys.executable, "-c", REAPER], stdin=r, start_new_session=True)
            os.close(r)
        os.write(reaper_fd, b"%d\n" % pg)


@functools.cache
def kill_children_on_exit():
    """Windows: this process in a job object of its own, its children join it; the last handle gone, all are killed."""
    import ctypes
    from ctypes import wintypes
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateJobObjectW.restype = k32.GetCurrentProcess.restype = wintypes.HANDLE
    job = wintypes.HANDLE(k32.CreateJobObjectW(None, None))
    info = (ctypes.c_byte * 144)()  # JOBOBJECT_EXTENDED_LIMIT_INFORMATION, 64-bit
    ctypes.c_uint32.from_buffer(info, 16).value = 0x2000  # LimitFlags: JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    if not k32.SetInformationJobObject(job, 9, info, len(info)) \
            or not k32.AssignProcessToJobObject(job, wintypes.HANDLE(k32.GetCurrentProcess())):
        raise ctypes.WinError(ctypes.get_last_error())
    return job


def be_nice():
    """The desktop stays responsive: niceness at least 10, or Windows' "below normal"; the launches inherit it."""
    if WINDOWS:
        import ctypes
        k32 = ctypes.WinDLL("kernel32")
        k32.GetCurrentProcess.restype = ctypes.c_void_p
        k32.SetPriorityClass(ctypes.c_void_p(k32.GetCurrentProcess()), subprocess.BELOW_NORMAL_PRIORITY_CLASS)
    else:
        os.nice(max(0, 10 - os.nice(0)))


class Stopped(Exception):
    pass


def child(cmd, **kw):
    """A launch's process, started unless Ctrl-C was pressed."""
    if STOP.is_set():
        raise Stopped()
    if WINDOWS:
        reap(0)
        p = subprocess.Popen(cmd, creationflags=subprocess.CREATE_NEW_PROCESS_GROUP, **kw)
    else:
        p = subprocess.Popen([HERE / "intel_gpu.sh", *cmd], start_new_session=True, **kw)
        reap(p.pid)
    CHILDREN.add(p)
    return p


def kill(p):
    """The launch's whole process group: bwrap --die-with-parent reaches only its own child, not KWin under it."""
    if WINDOWS:
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(p.pid)], capture_output=True)
        return
    try:
        os.killpg(p.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


def run_child(cmd, timeout, stdout=subprocess.PIPE, **kw):
    """subprocess.run(capture_output=True, text=True) of a launch's process."""
    with child(cmd, stdout=stdout, stderr=subprocess.PIPE, text=True, **kw) as p:
        try:
            out, err = p.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            kill(p)
            out, err = p.communicate()
            raise subprocess.TimeoutExpired(cmd, timeout, out, err)
        finally:
            CHILDREN.discard(p)
            reap(-p.pid)
    return subprocess.CompletedProcess(cmd, p.returncode, out, err)


def log(*a):
    print(*a, file=sys.stderr, flush=True)


# --- Setup ---

def steam_files():
    """What the game's installed Steam depots put into its data dir, vanilla and DLCs: archives and the loose fonts
    (`gfx`). A translation there is a player's addition."""
    lib = GAME_INSTALL.parent.parent.parent
    acf = lib / "steamapps/appmanifest_365360.acf"
    caches = [lib / "depotcache", lib / "steamapps/depotcache", STEAM / "depotcache"]
    names = set()
    for depot, manifest in re.findall(r'"(\d+)"\s*\{\s*"manifest"\s+"(\d+)"', acf.read_text() if acf.exists() else ""):
        for m in (c / f"{depot}_{manifest}.manifest" for c in caches):
            if m.exists():
                names.update(x.decode() for x in re.findall(rb"data\\([\w.\- ]+)", m.read_bytes()))
                break
    return names


def lang_files(code):
    """The names of the game's data dir a language mounts (README, "Languages"): "steam", the Steam depots', or its
    `files` in order, names and globs added, `-name` left out, `name?` only if there; en's by default every archive
    and the loose fonts, another language's over en's."""
    files = store.LANGS.get(code, {}).get("files", ["data_*.dat", "gfx"] if code == "en" else [])
    out = set() if code == "en" else lang_files("en")
    if files == "steam":
        if not (found := steam_files()):
            sys.exit(f"bbtales: [lang.{code}] files = \"steam\": no Steam depot manifests of the game in {GAME_INSTALL}")
        return out | found
    for f in files:
        if f.startswith("-"):
            out -= set(fnmatch.filter(out, f[1:]))
        else:
            found = {p.name for p in GAME_DATA.glob(f.rstrip("?"))}
            if not found and not f.endswith("?"):
                sys.exit(f"bbtales: [lang.{code}] files: no {f} in {GAME_DATA} (`{f}?` if optional)")
            out |= found
    return out


def shadow_data(names, name="gamedata"):
    """A data dir of links to `names` of the game's data dir: the game's dir is never touched."""
    d = WORK / name
    if GAME_DATA.parent != GAME_INSTALL:  # --data: runs on the game's go on meanwhile
        d = GAME_DATA.with_name(f"{GAME_DATA.name}-{name}")
    d.mkdir(parents=True, exist_ok=True)
    want = {n: GAME_DATA / n for n in names}
    with open(d.with_name(f"{d.name}.lock"), "w") as f:  # runs started together share the dir
        lock_file(f)
        for p in d.iterdir():
            if p.name not in want:
                p.unlink()
        for name, src in want.items():
            if not linked(d / name, src):
                link(d / name, src)
    return d


def ensure_engine():
    engine_bin("bbtales")


def ensure_ui_engine():
    engine_bin("bbtales_ui", "cef")


def zip_dir(src: Path, out_dir: Path) -> Path:
    """A mod dir zipped as is, e.g. a test-only stub; the zip is named after the dir."""
    if not src.is_dir():
        sys.exit(f"bbtales: no mod dir {src}")
    out_dir.mkdir(parents=True, exist_ok=True)
    tmp = out_dir / f"{src.name}.zip.{os.getpid()}.{threading.get_ident()}.tmp"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for p in sorted(src.rglob("*")):
            if p.is_file():
                z.write(p, p.relative_to(src))
    return store.place_built(tmp, out_dir, f"{src.name}.zip")[0]


def working_copies(p: Path):
    """The mods a run points at: the one p is in, or else those in p (a dir of mods)."""
    p = p.resolve()
    d = p if p.is_dir() else p.parent
    if mod := next((x for x in [d, *d.parents] if store.dev_info(x)), None):
        return [mod]
    return [x for x in sorted(d.iterdir()) if x.is_dir() and store.dev_info(x)]


def stubs(f: Path):
    """Test-only mod dirs next to a tale file, named in headers by the dir name."""
    return {d.name: d for d in f.parent.iterdir() if d.is_dir() and (d / "scripts").is_dir()}


def mount(entries, env, built):
    """What a launch mounts: zip paths, or for code codetest's vfs tokens (working copies as dirs)."""
    out = []
    for e in entries:
        if e.source == "dev":
            if env == "code":
                out.append(str(e.dir))
                continue
            if e.dir not in built:
                built[e.dir] = store.build_dev(e, WORK / "built")
            e.path, e.sha = built[e.dir], store.sha256(built[e.dir])
            out.append(built[e.dir])
        elif e.source == "stub":
            out.append(str(e.dir) if env == "code" else zip_dir(e.dir, WORK / "built"))
        else:
            z = patched(store.mount_path(e))
            out.append(str(z) if env == "code" else z)
    seen, uniq = set(), []
    for z in out:
        if Path(z).name not in seen:
            seen.add(Path(z).name)
            uniq.append(z)
    return uniq


# --- Tale files ---

def stem(f: Path):
    """A tale's name in test ids: `tale_core.nut` is `core`, in its env of factors legends and ru `core[legends-ru]`."""
    factors = getattr(f, "factors", ())
    return f.stem.removeprefix("tale_") + (f"[{'-'.join(factors)}]" if factors else "")


HEADER_KEYS = {"mode", "mods", "needs", "langs", "include", "saves", "allow-errors", "allow-padding",
               "matrix", "stages"}


class Tale(Path):
    """A tale file in one column of its `// matrix:`: its user factors, and the bbtales envs it runs in; in a run, its
    language too: the tests a tale registers may differ by ::Tales.Lang."""

    def __init__(self, *args, factors=(), envs=ENVS, stages=(), lang=None):
        super().__init__(*args)
        self.factors, self.envs, self.stages, self.lang = tuple(factors), frozenset(envs), tuple(stages), lang

    def with_segments(self, *args):
        return Path(*args)

    def resolve(self, strict=False):
        return Tale(super().resolve(strict), factors=self.factors, envs=self.envs, stages=self.stages, lang=self.lang)

    def in_lang(self, lang):
        return Tale(self.resolve(), factors=self.factors, envs=self.envs, stages=self.stages, lang=lang)

    def __eq__(self, other):
        return super().__eq__(other) and getattr(other, "factors", ()) == self.factors \
            and getattr(other, "lang", None) == self.lang

    def __hash__(self):
        return hash((super().__hash__(), self.factors, self.lang))


@functools.cache
def _header_entries(path, mtime_ns):
    out, key = [], None
    for line in path.read_text().splitlines():
        m = re.match(r"\s*//(\s*)(.*?)\s*$", line)
        if not m:
            if line.strip():
                break
            key = None
            continue
        km = re.match(r"([\w-]+):\s*(.*)", m[2])
        if key and len(m[1]) > 1 and m[2]:
            fm = re.match(r"([\w.-]+(?:\s*,\s*[\w.-]+)*):\s*(.*)", m[2])
            out.append((key, tuple(re.split(r"\s*,\s*", fm[1])), fm[2]) if fm else (key, (), m[2]))
        elif km and km[1] in HEADER_KEYS:
            key = km[1]
            out.append((key, (), km[2]))
        else:
            key = None
    return out


def header_entries(path: Path):
    """[(key, factors, value)] of a tale's header, the comments before its code: a `// key: value` line and the lines
    indented further under it, those of `f1,f2: value` with their factors (`a-b`: both a and b)."""
    path = Path(path)
    return _header_entries(path, path.stat().st_mtime_ns)


def expand(spec):
    """tox's env list: names split by commas or spaces, each {a,b} in one a product of its options."""
    out = []
    for name in re.findall(r"(?:[^,{}\s]|\{[^{}]*\})+", spec):
        parts = re.findall(r"\{[^{}]*\}|[^{}]+", name)
        out += ["".join(p) for p in itertools.product(*([o.strip() for o in x[1:-1].split(",")] if x[0] == "{" else [x]
                                                        for x in parts))]
    return out


def tale_columns(path: Path):
    """The tale per user factors of its `// matrix:`, each with the bbtales envs (factors of ENVS) named with them;
    none of them = any. No matrix: the tale as it is."""
    by = {}
    for key, fs, value in header_entries(path):
        if key != "matrix":
            continue
        if fs:
            sys.exit(f"bbtales: {path}: matrix: lines take no factors")
        for name in expand(value):
            factors = name.split("-")
            if bad := [x for x in factors if not re.fullmatch(r"[\w.]+", x)]:
                sys.exit(f"bbtales: {path}: matrix: {name!r}: a bad factor {bad[0]!r}")
            if len(envs := [x for x in factors if x in ENVS]) > 1:
                sys.exit(f"bbtales: {path}: matrix: {name!r} names two bbtales envs")
            by.setdefault(tuple(x for x in factors if x not in ENVS), set()).update(envs or ENVS)
    cols = [Tale(path, factors=fs, envs=es) for fs, es in by.items()] or [Tale(path)]
    stages = tale_stages(path)
    return [Tale(path, factors=c.factors + (s,), envs=c.envs, stages=stages) for c in cols for s in stages] or cols


def tale_stages(path: Path):
    """`// stages: old -> dev`: the launches the tale's column runs in this order, a factor each; the saves of one go
    to the next."""
    values = [v for k, fs, v in header_entries(path) if k == "stages"]
    if not values:
        return ()
    stages = tuple(x.strip() for x in values[0].split("->"))
    if len(values) > 1 or len(stages) < 2 or any(not re.fullmatch(r"\w+", x) or x in ENVS for x in stages) \
            or len(set(stages)) < len(stages):
        sys.exit(f"bbtales: {path}: stages: one line of two or more names, `old -> dev`")
    return stages


def head(path: Path, key):
    """The values of the header's key lines in the tale's column: those with factors if it has one of them."""
    factors = set(getattr(path, "factors", ()))
    known = {x for t in tale_columns(Path(path)) for x in t.factors}
    out = []
    for k, fs, value in header_entries(path):
        if bad := [x for f in fs for x in f.split("-") if x not in known]:
            sys.exit(f"bbtales: {path}: {k}: {bad[0]!r} is no user factor of its matrix")
        if k == key and (not fs or any(set(f.split("-")) <= factors for f in fs)):
            out.append(value)
    return out


def factor_mod_ids(path: Path):
    """The mods only lines with factors name: `-r` replaces them where they are, doesn't add them elsewhere."""
    return {store.Spec(s).id for k, fs, value in header_entries(path) if k == "mods" and fs for s in value.split()}


def header(path: Path):
    mode, opts = "menu", {}
    for i, value in enumerate(head(path, "mode")):
        words = value.split()
        if i == 0:
            mode, words = words[0], words[1:]
        opts.update(kv.split("=", 1) for kv in words)
    mods = [s for value in head(path, "mods") for s in value.split() if s != "installed"]
    return (mode, opts.get("seed", "bbtest"), opts.get("origin", "scenario.early_access"),
            opts.get("fresh", "1" if mode == "campaign" else "0") == "1", tuple(mods), opts.get("launch", ""),
            opts.get("rng", "stable") == "free", speed(opts["speed"]) if "speed" in opts else None)


# Swifter's turn bar at the combat speed: each AI turn waits for its slides, on the page's own clock.
TURN_BAR_JS = ("(function (k) { var m = Screens.TacticalScreen.getModule('TurnSequenceBarModule'); "
               "['mFadeInDuration', 'mFadeOutDuration', 'mFadeOutDurationIfHiddenToPlayer', 'mSlideInDuration', "
               "'mSlideOutDuration', 'mSlideOutDurationIfHiddenToPlayer', 'mResizeFirstSlotTime', "
               "'mResizeFirstSlotTimeIfPreviousWasHiddenToPlayer', 'mResizeFirstSlotImageTime', 'mStatsPanelFadeInTime', "
               "'mStatsPanelFadeOutTime']"
               ".forEach(function (f) { m[f] /= k; }); })(%r);")


def game_docs(place):
    """The original's saves, config and log: in its Proton prefix, on Windows where game/win32/bbtales.c sends it."""
    return place / ("docs" if WINDOWS else "pfx/pfx/drive_c/users/steamuser/Documents") / "Battle Brothers"


@contextlib.contextmanager
def game_place():
    """The first free of GAME_PLACES, waited for, other bbtales processes take them too."""
    while True:
        for place in GAME_PLACES:
            (place / "pfx").mkdir(parents=True, exist_ok=True)  # Proton makes the prefix only inside it
            with open(place / "launch.lock", "w") as lock:
                if lock_file(lock, wait=False):
                    yield place
                    return
        time.sleep(1)


def stop_wine(place):
    """Ends all that runs in the place's prefix, returns once it's gone."""
    subprocess.run([PROTON / "files/bin/wineserver", "-k"], env=dict(os.environ, WINEPREFIX=str(place / "pfx/pfx")))


def size_game_config(place, _config):
    """The game takes its resolution and UI scale from its config at start: --config's there, the display's size."""
    cfg = game_docs(place) / "config.cfg"
    # The first place's settings; without its version.cfg the game stops on a message about mods.
    for f in ("config.cfg", "version.cfg"):
        first = game_docs(GAME_PLACES[0]) / f
        if first.exists() and not cfg.with_name(f).exists():
            cfg.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(first, cfg.with_name(f))
    if WINDOWS and not cfg.exists():
        cfg.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy(HERE / "game/win32/config.cfg", cfg)
    if not cfg.exists():
        return
    data = bytearray(cfg.read_bytes())
    if WINDOWS:
        data[0x36] = 0  # in a window: fullscreen it changes the mode of the user's own display
        data[0x38] = 0  # frames uncapped, as with session.sh's vblank_mode; --realtime turns vsync on by runner.nut
    struct.pack_into("<II", data, 10, int(_config.get("video.width", 1280)), int(_config.get("video.height", 720)))
    struct.pack_into("<ff", data, 0x2e, float(_config.get("video.ui_scale", 1.0)), float(_config.get("video.scene_scale", 1.0)))
    cfg.write_bytes(data)


def config_arg(value):
    """--config: a settings file's `key = value` lines, or `key=value` pairs comma-separated."""
    pairs = Path(value).read_text().splitlines() if Path(value).is_file() else value.split(",")
    return {k.strip(): v.strip() for k, _, v in (p.partition("=") for p in pairs) if k.strip() and v.strip()}


INSTANT = (float("inf"), 1.0)


def speed(spec: str):
    """(combat, world) of `N` or `combat=N,world=M` (either left out is 1), INSTANT of `instant`."""
    if spec == "instant":
        return INSTANT
    d = dict(kv.split("=", 1) for kv in spec.split(",")) if "=" in spec else {"combat": spec, "world": spec}
    if set(d) - {"combat", "world"}:
        raise ValueError(f"speed: only combat= and world=, not {spec!r}")
    k = float(d.get("combat", 1)), float(d.get("world", 1))
    if not 0 < min(k) <= max(k) < float("inf"):
        raise ValueError(f"speed: not above 0: {spec!r}")
    return k


def includes(path: Path):
    """Files named by `// include: a.nut b.nut` header lines, relative to the tale file."""
    found = [(path.parent / n).resolve() for value in head(path, "include") for n in value.split()]
    if gone := [str(f) for f in found if not f.is_file()]:
        sys.exit(f"bbtales: {path}: no include {', '.join(gone)}")
    return found


def saves(path: Path):
    """The player's saves named by `// saves: a.sav` header lines, relative to the tale file."""
    found = [path.parent / Path(n).expanduser() for value in head(path, "saves") for n in value.split()]
    if gone := [str(f) for f in found if not f.is_file()]:
        sys.exit(f"bbtales: {path}: no save {', '.join(gone)}")
    return found


def needs(path: Path):
    """`// needs: a b` header lines; a tale of stages needs saves on disk, to pass them on, one of saves to load them."""
    return ([n for value in head(path, "needs") for n in value.split()]
            + ["saves"] * bool(getattr(path, "stages", ()) or saves(path))
            + ["installed"] * (langs(path) == ["installed"]))


def langs(path: Path):
    """`// langs: ru` header lines: the only languages the file runs in; none = any. `// mods: installed` is one."""
    if any("installed" in value.split() for value in head(path, "mods")):
        return ["installed"]
    return [n for value in head(path, "langs") for n in value.split()]


def langs_in(path: Path, run_langs):
    """Those of the run's languages the file runs in, or its own first one: no file is left out."""
    own = langs(path)
    return [l for l in run_langs if not own or l in own] or own[:1]


def allowed_errors(path: Path):
    """Regexes from `// allow-errors: REGEX` header lines: expected errors outside tests."""
    return head(path, "allow-errors")


def allowed_padding(path: Path, window):
    """Whether a `// allow-padding: .class why` header line is of the window, `.its.classes`."""
    classes = set(window.split("."))
    return any(set(line.split()[0].split(".")) <= classes for line in head(path, "allow-padding"))


# Windows of mods: the game's own are as they are.
PADDINGS_OF = ".popup-dialog" + "".join(f":not(.{c})" for c in (
    "retire-dialog", "enter-save-name-dialog", "delete-save-dialog", "dismiss-popup",
    "change-name-and-title-popup", "levelup-popup", "unlock-perk-popup", "swap-confirmation-popup"))

TEST_RE = re.compile(r'^\s*test\(\s*"([^"]+)"', re.M)
NAMES = {}  # tale file: the names of its tests, see collect_names()


def collect_names(files):
    """The names of the tests each tale registers, in order: its top level (and includes) run by codetest's
    interpreter with test() only recording them (code/collect.nut)."""
    import codetest
    for f in files:
        NAMES[f] = []
    # sq's main pushes every argument onto the VM's stack of 1024 slots: past it, it segfaults.
    batches = [[]]
    for i, f in enumerate(files):
        args = ["--", *map(str, includes(f)), "@" + ",".join(getattr(f, "factors", ())),
                "~" + (getattr(f, "lang", None) or "en"),
                "^" + ",".join(getattr(f, "stages", ())), f"={i}", str(f)]
        if len(batches[-1]) + len(args) > 500:
            batches.append([])
        batches[-1] += args
    for argv in batches:
        out = subprocess.run([codetest.interpreter(), str(CODETEST / "collect.nut"), *argv],
                             capture_output=True, text=True)
        if out.returncode:
            sys.exit(f"bbtales: collecting tests: the interpreter exited with {out.returncode}\n{out.stderr}")
        # Other lines are the interpreter's own error reports.
        for i, name in (l.split("\t", 1) for l in out.stdout.splitlines() if "\t" in l):
            if i == "ERROR":
                print(f"bbtales: collecting tests: {name}", file=sys.stderr)
            else:
                NAMES[files[int(i)]].append(name)


def test_names(path: Path):
    """The names of the tests a tale registers."""
    if path not in NAMES:
        collect_names([path])
    return NAMES[path]


# --- One launch ---

SNAPSHOTS = WORK / "snapshots"


def unpack_snapshot(snap, saves):
    for p in (snap, snap.with_suffix(".nut")):
        os.utime(p)  # in use: see the pruning in main()
    (saves / "bbtales_snapshot.sav").write_bytes(gzip.decompress(snap.read_bytes()))


@functools.cache
def content_hash(path, mtime_ns):
    return hashlib.sha1(path.read_bytes()).hexdigest()


def snapshot_key(seed, origin, zips, files, env, dats):
    """The campaign a launch starts, as a cache key; None if its files may change it (`beforeCampaign`) or opt out
    (`snapshot=0`: they read what the campaign's start left in memory)."""
    if any("beforeCampaign(" in t or re.search(r"//\s*mode:.*\ssnapshot=0\b", t)
           for t in (f.read_text() for f in files + [i for f in files for i in includes(f)])):
        return None
    made_by = GAME_INSTALL / "win32/BattleBrothers.exe" if env == "game" else BIN_APP if env == "app" else BIN  # saves differ
    # By content: a rebuild that changed nothing (`built` touches the binary) keeps the snapshots.
    parts = [seed, origin, str(made_by), content_hash(made_by, made_by.stat().st_mtime_ns)]
    # The harness scripts that start the campaign: a change to them is a different start.
    parts += [hashlib.sha1(p.read_bytes()).hexdigest()
              for p in (HERE / "bbtales.nut", HERE / "game/runner.nut", ENGINE / "bb-engine/src/harness.rs")]
    for p in [*zips, *(GAME_DATA / n for n in sorted(dats))]:
        st = p.stat()
        # Zips built here are rewritten every run: by content. The rest by size and time.
        parts += [str(p), hashlib.sha1(p.read_bytes()).hexdigest() if p.is_relative_to(WORK / "built")
                  else f"{st.st_size} {st.st_mtime_ns}"]
    return hashlib.sha1("\0".join(parts).encode()).hexdigest()[:16]


PASSED = WORK / "passed"  # tests passed before, a file per tale and all its results depend on, see passed_key()


def stamp_of(p: Path):
    st = p.stat()
    return f"{p} {st.st_size} {st.st_mtime_ns}"


def contents(paths):
    return [f"{p} {content_hash(p, p.stat().st_mtime_ns)}" for p in paths]


def mounted_state(mounts, env):
    """What a launch mounts, as parts of a key: a change to any file of it changes them."""
    if env != "code":
        return [stamp_of(z) for z in mounts]
    out = []
    for row in (mounts / "vfs.layers").read_text().splitlines():
        kind, *rest = row.split("\t")
        out.append(row)
        if kind == "dir":  # a working copy, read as it is on the disk
            out += [stamp_of(p) for d in rest[1:] for p in sorted(Path(rest[0], d).rglob("*")) if p.is_file()]
        elif kind != "name":
            out.append(stamp_of(Path(rest[0])))
    return out


def passed_key(f, names, env, spec, mounts, data, options):
    """All that a tale's results depend on, as a key of PASSED; None if they aren't to be reused: battles on real time
    (`rng=free`), stages, whose saves the next ones need, and probes, run for what they print."""
    fresh, free = spec[3:5]
    if free or f.stages or not f.name.startswith("tale_"):
        return None
    import codetest
    binary = {"code": Path(codetest.interpreter()), "engine": BIN, "ui": BIN_UI, "app": BIN_APP,
              "game": GAME_INSTALL / "win32/BattleBrothers.exe"}[env]
    harness = [HERE / n for n in ("bbtales.py", "config.py", "store.py", "bbtales.nut", "paddings.js",
                                  "known_errors.txt", "natives.json", "bbtales.toml")]
    harness += [*CODETEST.glob("*.nut"), *CODETEST.glob("*.py"),
                *(p for p in (HERE / "game").rglob("*") if p.is_file()),
                ENGINE / "bb-engine/tests/testdata/scripted_player.nut", ENGINE / "bb-engine/src/harness.rs"]
    parts = [env, repr(spec), repr(options), f.lang, repr(f.factors), str(f.resolve()),
             # Tests sharing a campaign may read what those before them left.
             "" if fresh else repr(names)]
    parts += [f"{k}={v}" for k, v in sorted(os.environ.items()) if k.startswith(("BB_", "BBTALES_", "CODETEST_"))]
    parts += contents([binary, *sorted(p for p in harness if p.exists()), f, *includes(f), *saves(f)])
    parts += mounted_state(mounts, env) + [stamp_of(GAME_DATA / n) for n in sorted(data)]
    return hashlib.sha1("\0".join(parts).encode()).hexdigest()


def passed_before(key):
    """{test: (status, the launch's dir)} of the key."""
    path = PASSED / key
    if not path.exists():
        return {}
    os.utime(path)  # in use: see the pruning in main()
    return {name: (status, dir) for status, dir, name in (l.split("\t", 2) for l in path.read_text().splitlines())}


class Launch:
    def __init__(self, idx, mode, seed, origin, fresh, mods, files, only, run_dir, snapshot=None, env="engine"):
        self.idx, self.mode, self.seed, self.origin, self.fresh = idx, mode, seed, origin, fresh
        self.env = env
        self.mods, self.files, self.only, self.dir = mods, files, only, run_dir  # mods: zips, or for code its vfs
        self.snapshot = snapshot  # a key of SNAPSHOTS, see snapshot_key()
        self.loaded = False  # the campaign came from the snapshot
        self.stable_rng = True
        self.draws = False
        self.auto = False  # --env auto
        self.speed = INSTANT  # (combat, world), see speed()
        self.show = self.sound = self.realtime = False  # --show, --sound, --realtime
        self.config = {}  # --config: the engine's settings over bbtales' own
        self.names = {}  # game, app: a script's name in the runner zip: its source
        self.lang, self.data = "en", None  # --lang, and its data dir of the game's archives
        self.est = None  # the wall expected from earlier runs' test walls
        self.after = []  # the launches of the stages before this one's: it waits for them and takes their saves
        self.done = threading.Event()
        self.live_read, self.live_rows = 0, []  # bytes of the log looked through while it runs, the tests ended there

    def title(self):
        names = " ".join(stem(f) for f in self.files)
        s = f"{self.mode}" + (f" seed={self.seed} origin={self.origin}" if self.mode == "campaign" else "") \
            + (" fresh" if self.fresh else "") + (" speed=%g,%g" % self.speed if self.speed != INSTANT else "")
        mods = self.code_mods if self.env == "code" else ' '.join(m.name for m in self.mods)
        return f"[{self.idx}] {self.env} {names} ({s}{'; lang ' + self.lang if self.lang != 'en' else ''}; mods: {mods or '-'})" + \
            (f" only={self.only}" if self.only else "") + (" snapshot" if self.loaded else "")

    def run(self, data, timeout):
        try:
            for p in self.after:
                p.done.wait()
            return self.run_now(data, timeout)
        finally:
            self.done.set()

    def take_saves(self, dest):
        """The saves the tales name and those of the launches of the stage before, but bbtales' own."""
        made = [s for p in self.after for s in (p.dir / "saves").glob("*.sav") if not s.name.startswith("bbtales_")]
        for sav in [s for f in self.files for s in saves(f)] + made:
            dest.mkdir(parents=True, exist_ok=True)
            shutil.copy(sav, dest / sav.name)

    def run_now(self, data, timeout):
        self.dir.mkdir(parents=True, exist_ok=True)
        # The engine's input-driven scripted player: t.battle({player = ::__botTick}).
        scripts = [HERE / "bbtales.nut", ENGINE / "bb-engine/tests/testdata/scripted_player.nut"]
        head = self.dir / "_head.nut"
        snap = SNAPSHOTS / f"{self.snapshot}.gz" if self.snapshot else None
        unsaved = snap.with_suffix(".nut") if snap else None
        self.loaded = bool(snap and snap.exists() and unsaved.exists())
        head.write_text(f"::__Tales.Env = {quote(self.env)};\n"
                        + f"::Tales.Lang = {quote(self.lang)};\n"
                        + f"::Tales.Factors = [{', '.join(map(quote, getattr(next(iter(self.files), None), 'factors', ())))}];\n"
                        + (f"::Tales.Stages = [{', '.join(map(quote, stages))}];\n::Tales.Stage = {quote(self.files[0].factors[-1])};\n"
                           if (stages := getattr(next(iter(self.files), None), 'stages', ())) else "")
                        + "::__Tales.Has = {" + ", ".join(f"{n} = true" for n in sorted(HAS[self.env])) + "};\n"
                        + (f"::__Tales.Only = {quote(self.only) if isinstance(self.only, str) else '[' + ', '.join(map(quote, self.only)) + ']'};\n"
                           if self.only else "")
                        + ("::__Tales.Fresh = true;\n" if self.fresh else "")
                        + ("::__Tales.Auto = true;\n" if self.auto else "")
                        + ("::__Tales.StableRng = true;\n" if self.stable_rng else "")
                        + ("::__rng.log = true;\n" if self.draws else "")
                        + ("::__Tales.Speed = {combat = %r, world = %r, js = %s};\n"
                           % (*self.speed, quote(TURN_BAR_JS % self.speed[0]))
                           if self.speed not in ((1.0, 1.0), INSTANT) else "")
                        + ("::__Tales.Paddings <- {of = %s, js = %s};\n" % (
                               quote(PADDINGS_OF),
                               quote((HERE / "paddings.js").read_text().replace("var paddings =", "window.paddings =", 1))
                               .replace("\n", "\\n")) if self.env in ("ui", "app") else "")
                        + ("::__Tales.Instant = true;\n"
                           if self.speed == INSTANT and self.env == "engine" else "")
                        + (f"::__Tales.Unsaved = {unsaved.read_text()};\n" if self.loaded else ""))
        scripts.append(head)
        # Includes once, in the root table; a tale as (path, stem): in a table of its own, see ::__Tales.env.
        for f in self.files:
            scripts += [inc for inc in includes(f) if inc not in scripts] + [(f, stem(f))]
        if self.env == "code":
            return self.run_code(scripts[2:], timeout)
        if self.env in ("game", "app"):
            # Hidden, each launch has a KWin of its own.
            with GAME_LOCK if self.show else contextlib.nullcontext():
                self.run_game(scripts, timeout, snap)
            self.store_snapshot(snap, unsaved)
            return self
        # A player's data dir: mods look in `data/` for others by the files' names.
        place = self.dir / "data"
        shutil.rmtree(place, ignore_errors=True)
        place.mkdir()
        for p in [*data.iterdir(), *self.mods]:
            link(place / p.name, p.resolve() if p.is_symlink() else p)
        cmd = [str(BIN_UI if self.env == "ui" else BIN), "--data", str(place), "--out", str(self.dir / "events.log"),
               "--logs", str(self.dir / "logs"), "--saves", str(self.dir / "saves"),
               "--mode", self.mode, "--seed", self.seed, "--origin", self.origin,
               "--timeout", str(timeout)]
        self.take_saves(self.dir / "saves")
        for s in scripts:
            cmd += ["--tale", s[1], str(s[0])] if isinstance(s, tuple) else ["--script", str(s)]
        if self.loaded:
            (self.dir / "saves").mkdir(exist_ok=True)
            unpack_snapshot(snap, self.dir / "saves")
            cmd += ["--load", "bbtales_snapshot"]
        elif snap:
            cmd += ["--snapshot", "bbtales_snapshot"]
        # The engine's own streams (buildTextFromTemplate's choices among others) are seeded from the clock otherwise.
        env = {"BB_ENGINE_SEED": "1", **engine_env(), "BB_NO_STEAM": "1", "BB_LOGS_DIR": str(self.dir / "logs"),
               "BB_SAVES_DIR": str(self.dir / "saves"), "BB_ERROR_DIALOG": "0"}
        t0 = time.monotonic()
        try:
            p = run_child(cmd, timeout + 30, env=env)
            self.rc, self.stderr = p.returncode, p.stderr
        except subprocess.TimeoutExpired as e:
            self.rc, self.stderr = 124, (e.stderr or b"").decode(errors="replace") if isinstance(e.stderr, bytes) else (e.stderr or "")
        self.wall = time.monotonic() - t0
        (self.dir / "stderr.txt").write_text(self.stderr)
        self.store_snapshot(snap, unsaved)
        return self

    def store_snapshot(self, snap, unsaved):
        """The campaign this launch saved at its start, kept for later launches with the same key."""
        made = self.dir / "saves" / "bbtales_snapshot.sav"
        log = (self.dir / "events.log").read_text(errors="replace") if snap and not self.loaded else ""
        m = re.search(r"BBTALES_UNSAVED (.*)", log)
        if snap and not self.loaded and self.rc == 0 and made.exists() and m:
            SNAPSHOTS.mkdir(parents=True, exist_ok=True)
            tmp = snap.with_suffix(f".{os.getpid()}.{self.idx}")
            tmp.write_text(m[1])
            tmp.replace(unsaved)
            tmp.write_bytes(gzip.compress(made.read_bytes(), 1))
            tmp.replace(snap)

    def run_game(self, scripts, timeout, snap):
        """In the original game (or the engine's windowed one, `--env app`): the scripts, packed into a runner mod with
        game/runner.nut, run at its main menu."""
        with game_place() if self.env == "game" else contextlib.nullcontext() as place:
            return self.run_game_in(place, scripts, timeout, snap)

    def run_game_in(self, place, scripts, timeout, snap):
        shown, app = self.show, self.env == "app"
        runner = self.dir / "zzz_bbtales_runner.zip"
        autoplay = (ENGINE / "bb-engine/src/harness.rs").read_text().split('const AUTOPLAY: &str = r#"', 1)[1].split('"#;', 1)[0]
        names = []
        with zipfile.ZipFile(runner, "w", zipfile.ZIP_DEFLATED) as z:
            z.write(HERE / "game/runner.nut", "scripts/!mods_preload/zzz_bbtales_runner.nut")
            z.writestr("bbtales/0_autoplay.nut", autoplay)
            for i, sc in enumerate(scripts, 1):
                sc, file = sc if isinstance(sc, tuple) else (sc, None)
                name = f"bbtales/{i}_{sc.name}"
                # The game's include runs a script in the root table: a tale is a method of its env, called as one
                # (a native .call() would report its error twice); on its first line, so line numbers stay its own.
                z.writestr(name, f"local env = ::__Tales.env({quote(file)}); env.tale <- function () {{ "
                           f"{sc.read_text()}\n}}; env.tale();\n" if file else sc.read_text())
                names.append(name[:-4])
                self.names[name] = str(sc)
            logs = self.dir / "logs"
            if WINDOWS and not str(logs).isascii():
                logs = Path(short_path(logs))  # the original's page opens no file by another URL
            z.writestr("bbtales/_launch.nut", f"::__Tales.Runner <- {{Mode = {quote(self.mode)}, Seed = {quote(self.seed)}, "
                       f"Origin = {quote(self.origin)}, MaxFrames = 2000000, Show = {str(shown).lower()}, Realtime = {str(self.realtime).lower()}, "
                       f"Sound = {str(self.sound).lower()}, "
                       f"Load = {quote('bbtales_snapshot') if self.loaded else 'null'}, "
                       f"Snapshot = {quote('bbtales_snapshot') if snap and not self.loaded else 'null'}, "
                       f"Scripts = [{', '.join(map(quote, ['bbtales/0_autoplay'] + names))}], "
                       f"LogsDir = {quote(logs.as_posix())}}};\n")
        install = self.dir / "install" if app else place / "install"
        data = install / "data"
        shutil.rmtree(data, ignore_errors=True)
        data.mkdir(parents=True)
        if not app:
            game_win32(install / "win32")
            if WINDOWS:
                cmd, sh_env = sh(HERE / "game/win32/build.sh", install / "win32")
                subprocess.run(cmd, env=sh_env, check=True)
        for name in () if app else ("cursors",):
            if not linked(install / name, GAME_INSTALL / name):
                link(install / name, GAME_INSTALL / name)
        for p in [*self.data.iterdir(), *self.mods, runner]:
            link(data / p.name, p.resolve() if p.is_symlink() else p)
        docs = self.dir / "app" if app else game_docs(place)
        game_log = docs / "log.html"
        game_log.unlink(missing_ok=True)
        shutil.rmtree(docs / "savegames", ignore_errors=True)
        self.take_saves(docs / "savegames")
        if self.loaded:
            (docs / "savegames").mkdir(parents=True, exist_ok=True)
            unpack_snapshot(snap, docs / "savegames")
        display, held = free_display(os.getpid() * 64 + self.idx)  # held until this launch ends
        if app:
            docs.mkdir(parents=True, exist_ok=True)
            settings = {"video.fullscreen": "false", "video.width": "1600", "video.height": "900",
                        "video.vsync": str(self.realtime).lower(), **self.config}
            (docs / "settings.txt").write_text("".join(f"{k} = {v}\n" for k, v in settings.items()))
            cwd, cmd = None, [BIN_APP, "--data", data, "--mods", "--saves", docs / "savegames", "--logs", docs,
                       "--settings", docs / "settings.txt", "--no-steam"] + ([] if self.sound else ["--mute"])
            (self.dir / "app.sh").write_text("#!/bin/sh\nexec " + " ".join(shlex.quote(str(a)) for a in cmd) + "\n")
            (self.dir / "app.sh").chmod(0o755)
            # The page natives bbtales_ui has (t.js, t.shot), shots where its go. Frames as fast as made, as the
            # original's with vblank off: a test's time is in frames.
            env = {"BB_ENGINE_SEED": "1", "BB_FRAME_CAP": "1000", **engine_env(), "BB_ERROR_DIALOG": "0",
                   "BB_TALES_SHOTS": str(self.dir / "logs"),
                   "BBGAME_APP": str(self.dir / "app.sh"), "BBGAME_OUT": str(self.dir / "game_out.txt"),
                   "BBGAME_DISPLAY": display, "BBGAME_SHOW": "1" if shown else "",
                   "BBGAME_SOUND": "1" if self.sound else "", "BBGAME_SIZE": f"{settings['video.width']}x{settings['video.height']}"}
            (self.dir / "logs").mkdir(exist_ok=True)
        else:
            env = dict(os.environ, BBGAME_PFX=str(place / "pfx"), BBGAME_INSTALL=str(install),
                       BBGAME_OUT=str(self.dir / "game_out.txt"),
                       BBGAME_DISPLAY=display, BBGAME_PROTON=PROTON.name,
                       BBGAME_SHOW="1" if shown else "", BBGAME_REALTIME="1" if self.realtime else "",
                       BBGAME_SOUND="1" if self.sound else "", BBGAME_LOG=str(game_log), BBGAME_SHOTS_DIR=str(self.dir / "logs"),
                       BBGAME_SIZE=f"{self.config.get('video.width', 1280)}x{self.config.get('video.height', 720)}")
            (self.dir / "logs").mkdir(exist_ok=True)
            size_game_config(place, self.config)
            cmd, cwd = [install / "win32/BattleBrothers.exe"], install / "win32"
            if WINDOWS:
                env.update(BBTALES_DOCS=short_path(docs.parent), BBTALES_SHOTS=str(self.dir / "logs"))
                if not shown:
                    env["BBTALES_HIDDEN"] = "1"
            else:
                stop_wine(place)  # a killed bbtales leaves its game's, and Proton waits for it to exit
                no_steam_start(place)
        t0 = time.monotonic()
        if WINDOWS:
            si = subprocess.STARTUPINFO()
            if not shown:  # the game's window as it's first shown
                si.dwFlags, si.wShowWindow = subprocess.STARTF_USESHOWWINDOW, subprocess.SW_HIDE
            with open(env["BBGAME_OUT"], "w") as out:
                p = child(cmd, cwd=cwd, env=env, stdout=out, stderr=out, startupinfo=si)
        else:
            p = child([HERE / "game/launch.sh"], env=env)
        exited, seen = None, 0
        cpu, busy = None, t0  # the game's CPU time at the start of the window, and that window's start
        while (rc := p.poll()) is None:
            now = time.monotonic()
            # A game with an unanswering display (Xwayland) sits all but idle: its uncapped frames otherwise keep a
            # core busy. Under 5% of a core over the window: hung.
            c = None if shown or app else game_cpu(self.dir)
            if c is None or cpu is None or c - cpu > GAME_STALL * 5:
                cpu, busy = c, now
            elif now - busy > GAME_STALL:
                log(f"bbtales: the game used no CPU for {GAME_STALL} s, killing it")
                exited = None
                now = t0 + timeout + 1
            if shown and exited:
                pass  # the window stays until the user closes it
            elif now - t0 > timeout or exited and now - exited > GAME_QUIT_GRACE:
                kill(p)
                p.wait()
                rc = 0 if exited else 124
                break
            # The game left in a broken state may never quit after the runner's EXIT: its log has every row by then.
            if not exited and game_log.exists() and game_log.stat().st_size > seen:
                with open(game_log, "rb") as f:
                    f.seek(max(0, seen - 100))
                    if b"BBTALES_RUNNER EXIT " in f.read():
                        exited = now
                        if shown:
                            log("bbtales: the tests are done, close the game's window to go on")
                seen = game_log.stat().st_size
            try:
                p.wait(0.5)
            except subprocess.TimeoutExpired:
                pass
        reap(-p.pid)
        self.rc = rc
        self.wall = time.monotonic() - t0
        if not app and not WINDOWS:
            stop_wine(place)
        self.stderr = ""
        (self.dir / "logs").mkdir(exist_ok=True)
        if game_log.exists():
            shutil.copy(game_log, self.dir / "logs/log.html")
        if (docs / "savegames").exists():
            shutil.copytree(docs / "savegames", self.dir / "saves", dirs_exist_ok=True)
        events = game_events(game_log.read_text(errors="replace") if game_log.exists() else "")
        (self.dir / "events.log").write_text(events)
        if self.rc == 0:
            m = re.search(r"^RUNNER EXIT (\d+)", events, re.M)
            self.rc = int(m[1]) if m else 2
        return self

    def run_code(self, scripts, timeout):
        """In codetest's interpreter: the vanilla boot and the mods (self.mods: the vfs), then
        code/scenario.nut runs bbtales.nut and the files as the engine's runner does."""
        import codetest
        with open(scripts[0], "a") as head:
            head.write(f"::__Tales.Launch <- {{mode = {quote(self.mode)}, seed = {quote(self.seed)}, "
                       f"origin = {quote(self.origin)}, timeout = {timeout}}};\n")
        cmd = [codetest.interpreter(), str(CODETEST / "loader.nut"), str(CODETEST), str(CODETEST / "scenario.nut"),
               "--scenario", "0", str(HERE / "bbtales.nut"),
               *(a for s in scripts for a in ([f"={s[1]}", str(s[0])] if isinstance(s, tuple) else [str(s)]))]
        t0 = time.monotonic()
        # Straight to the log: its tests show as they finish.
        with open(self.dir / "events.log", "w") as log:
            try:
                self.stderr = run_child(cmd, timeout + 30, stdout=log, cwd=self.mods).stderr
            except subprocess.TimeoutExpired:
                self.stderr = "timed out"
        out = (self.dir / "events.log").read_text(errors="replace")
        self.wall = time.monotonic() - t0
        (self.dir / "stderr.txt").write_text(self.stderr)
        self.rc = 0 if "RUNNER TIME done" in out else 124 if "RUNNER TIMEOUT" in out or self.stderr == "timed out" else 2
        return self

    def unwrap(self, s):
        for w, f in self.names.items():
            s = s.replace(w, f)
        return s


def lock_file(f, wait=True):
    """Takes f's exclusive lock, it goes with the process. False when it's taken and not to be waited for."""
    if not WINDOWS:
        import fcntl
        try:
            fcntl.flock(f, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))
            return True
        except BlockingIOError:
            return False
    import msvcrt
    while True:
        try:
            msvcrt.locking(f.fileno(), msvcrt.LK_LOCK if wait else msvcrt.LK_NBLCK, 1)
            return True
        except OSError:  # LK_LOCK gives up after 10 s
            if not wait:
                return False


def thread_locks():
    """The locks `bb.py queue` gave this run, one a thread: their fds, to close as the threads go idle."""
    named = [x.split("=", 1) for x in os.environ.get("AP_SLOT_FDS", "").split(",") if x]
    # Not those a program between us has closed: the number may be another file's by now.
    return [int(fd) for fd, path in named if os.path.realpath(f"/proc/self/fd/{fd}") == path]


def free_display(start):
    """A display number no launch on this machine has, as text, the first free from `start` on, and the lock holding it."""
    if WINDOWS:
        return "", None
    place = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
    for n in range(start, start + 30000):
        n = 200 + n % 30000
        held = open(place / f"bbtales-{n}.lock", "w")
        if lock_file(held, wait=False):
            # A game outliving its killed bbtales: its KWin holds the socket's lock.
            socket = place / f"bbgame-{n}.lock"
            if not socket.exists():
                return str(n), held
            with open(socket) as f:
                if lock_file(f, wait=False):
                    return str(n), held
        held.close()
    raise RuntimeError("no free display number")


def game_cpu(run_dir):
    """User+system ticks, 100 a second, of the launch's BattleBrothers.exe processes (None while there are none)."""
    if WINDOWS:  # of the job: the game is a grandchild (game/win32/bbtales.c)
        import ctypes
        t = (ctypes.c_int64 * 6)()  # JOBOBJECT_BASIC_ACCOUNTING_INFORMATION: user, kernel, ... 100 ns each
        ok = ctypes.WinDLL("kernel32").QueryInformationJobObject(kill_children_on_exit(), 1, t, ctypes.sizeof(t), None)
        return (t[0] + t[1]) // 10**5 if ok else None
    total, own = None, f"BBGAME_OUT={run_dir}/".encode()  # other copies of bbtales may run the game too
    for d in Path("/proc").iterdir():
        try:
            if d.name.isdigit() and (d / "comm").read_text().startswith("BattleBrothers") \
                    and own in (d / "environ").read_bytes():
                f = (d / "stat").read_text().rsplit(")", 1)[1].split()
                total = (total or 0) + int(f[11]) + int(f[12])
        except OSError:
            pass
    return total


def game_win32(dst):
    """A place's install/win32: symlinks to the Steam install's win32/, but its exe unpacked by Steamless (no DRM
    wrapper) and steam_api.dll emulated (steam_emu), so no Steam client needed. Rebuilt when the Steam exe or the
    emulator release changes, by the sha256s stored beside them."""
    src = GAME_INSTALL / "win32"
    sha = hashlib.sha256((src / "BattleBrothers.exe").read_bytes()).hexdigest()
    stamp, emu_stamp = dst / "BattleBrothers.exe.sha256", dst / "steam_api.dll.sha256"
    if not dst.is_symlink() and all(f.exists() and f.read_text().strip() == v for f, v in
                                    ((stamp, sha), (emu_stamp, STEAM_EMU[1]))):
        return
    if not (STEAMLESS / "Steamless.CLI.exe").exists():
        sys.exit(f"bbtales: --env game needs Steamless in {STEAMLESS} (docs/original_game.md, \"Setup\")")
    log("bbtales: unpacking the game's exe with Steamless")
    tmp = dst.parent.with_name("unpack")
    shutil.rmtree(tmp, ignore_errors=True)
    tmp.mkdir(parents=True)
    shutil.copy(src / "BattleBrothers.exe", tmp)
    wine = [] if WINDOWS else [HERE / "intel_gpu.sh", "wine"]
    r = subprocess.run([*wine, STEAMLESS / "Steamless.CLI.exe", "--quiet", tmp / "BattleBrothers.exe"],
                       cwd=STEAMLESS, env=dict(os.environ, WINEPREFIX=str(STEAMLESS.parent / "pfx"), WINEDEBUG="-all"),
                       capture_output=True, text=True, errors="replace")
    unpacked = tmp / "BattleBrothers.exe.unpacked.exe"
    if not unpacked.exists():
        sys.exit(f"bbtales: Steamless didn't unpack the game's exe:\n{r.stdout}{r.stderr}")
    if dst.is_symlink():
        dst.unlink()
    shutil.rmtree(dst, ignore_errors=True)
    dst.mkdir(parents=True)
    for p in src.iterdir():
        if p.name not in ("BattleBrothers.exe", "steam_api.dll"):
            link(dst / p.name, p)
    unpacked.replace(dst / "BattleBrothers.exe")
    steam_emu(dst)
    stamp.write_text(sha + "\n")
    emu_stamp.write_text(STEAM_EMU[1] + "\n")


def tool(name, url, sha):
    """work/tools/<name>/<the url's file>, downloaded once."""
    path = WORK / "tools" / name / url.rsplit("/", 1)[1]
    if not path.exists():
        log(f"bbtales: downloading {name}")
        path.parent.mkdir(parents=True, exist_ok=True)
        download(url, path.with_suffix(".part"))
        path.with_suffix(".part").replace(path)
    if hashlib.sha256(path.read_bytes()).hexdigest() != sha:
        sys.exit(f"bbtales: {path} isn't the {name} release expected (sha256 {sha}), remove it to download again")
    return path


def steam_emu(win32):
    """gbe_fork's steam_api.dll in win32/, offline, owning the DLCs Steam installed; the exe's check of the original
    dll's size patched out."""
    arc = tool("gbe_fork", *STEAM_EMU)
    subprocess.run([tool("7zip", *SEVENZIP) if WINDOWS else "7z", "e", "-y", f"-o{win32}", arc, "release/regular/x86/steam_api.dll"], check=True, capture_output=True)
    s = win32 / "steam_settings"
    s.mkdir()
    (s / "steam_appid.txt").write_text("365360\n")
    # The game's steam_api predates interface lookup by name: the emulator needs the versions it was built against.
    names = re.findall(rb"(?<![A-Za-z_])((?:Steam|STEAM)[A-Za-z_]*?\d{3})\0", (GAME_INSTALL / "win32/steam_api.dll").read_bytes())
    (s / "steam_interfaces.txt").write_text("".join(n.decode() + "\n" for n in sorted(set(names))))
    (s / "configs.main.ini").write_text("[main::connectivity]\ndisable_networking=1\noffline=1\n")
    # Steam installs exactly the DLCs the account owns; the scripts' hasDLC and the exe ask BIsSubscribedApp for them.
    dlcs = re.findall(r'"dlcappid"\s+"(\d+)"', (GAME_INSTALL.parent.parent / "appmanifest_365360.acf").read_text())
    (s / "configs.app.ini").write_text("[app::dlcs]\nunlock_all=0\n" + "".join(f"{d}={d}\n" for d in sorted(set(dlcs))))
    # cmp eax, <the original dll's size>; je: any other steam_api.dll makes the game exit(0).
    exe = win32 / "BattleBrothers.exe"
    b, check = exe.read_bytes(), bytes.fromhex("3d50500300740d")
    if b.count(check) != 1:
        sys.exit(f"bbtales: the steam_api.dll size check isn't in {exe} once, see docs/original_game.md")
    b = b.replace(check, bytes.fromhex("3d50500300eb0d"))
    if WINDOWS:
        # It asks SHELL32 for My Documents, bbtales.dll answers instead.
        if b.count(b"SHELL32.dll\0") != 1:
            sys.exit(f"bbtales: {exe} doesn't import SHELL32.dll once, see docs/original_game.md")
        b = b.replace(b"SHELL32.dll\0", b"bbtales.dll\0")
        # Achievements and stats go beside it, not to the user's AppData.
        (s / "configs.user.ini").write_text("[user::saves]\nlocal_save_path=./gse_saves\n")
    exe.write_bytes(b)


def no_steam_start(place):
    """The DRM wrapper starts SteamExe when it finds no Steam; started in the sandbox, its GPU probe wakes the dGPU."""
    reg = place / "pfx/pfx/user.reg"
    if reg.exists():
        reg.write_text(re.sub(r'^"SteamExe"=.*$', r'"SteamExe"="C:\\\\bbtales-no-steam\\\\Steam.exe"',
                              reg.read_text(errors="surrogateescape"), flags=re.M), errors="surrogateescape")


def game_events(page):
    """log.html of the original as the engine runner's events.log: ROW lines, SCRIPT_ERROR blocks, RUNNER lines."""
    out = []
    for chunk in page.split('<div class="row ')[1:]:
        cls = chunk.split('"', 1)[0]
        tag = m[1] if (m := re.search(r'<div class="tag">([^<]*)</div>', chunk)) else ""
        start = chunk.find('<div class="text">')
        if start < 0:
            continue
        body, _, stack = chunk[start + 18:].partition('<div class="stacktrace-container')
        text = re.sub(r"(</div>\s*)+(</body>\s*</html>\s*)?$", "", body.strip()).replace("\n", "<br>")
        if text.startswith("BBTALES_RUNNER "):
            out.append("RUNNER " + text[len("BBTALES_RUNNER "):])
            if text.startswith("BBTALES_RUNNER EXIT "):
                break  # what follows is the runner's own quit, e.g. Legends' errors on a world finished directly
        elif stack and cls in ("error", "critical"):
            out.append("SCRIPT_ERROR " + text)
            for kind, value in re.findall(r'<div class="(value|valueVar)">(.*?)</div>', stack, re.S):
                out.append(("  at " if kind == "value" else "     ") + html.unescape(re.sub(r"<[^>]*>", "", value)).strip())
        else:
            out.append(f"ROW {cls} {tag or '-'} {text}")
    return "\n".join(out) + "\n"


def quote(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


# --- Results ---

class Test:
    def __init__(self, name):
        self.name, self.status, self.lines, self.frames = name, None, [], 0
        self.cut = False  # the launch stopped in it
        self.expect = []  # t.expectErrors(): its script errors containing one of these are no ERROR
        self.wall = self.cpu = None
        self.start = None  # its wall stamp at the begin
        self.xfail = None  # why it fails by design


def parse(launch: Launch, partial=False):
    """Tests in order, problems outside tests, timings and the runner's state; `partial`: of a launch still
    running, without its unfinished test."""
    tests, outside, times, runner = [], [], {}, []
    cur = None
    path = launch.dir / "events.log"
    text = path.read_text(errors="replace") if path.exists() else ""
    # A running launch may be mid-line.
    lines = text.splitlines()[:-1] if partial and not text.endswith("\n") else text.splitlines()
    i = 0

    def sink(entry):
        if cur and entry[0] == "error" and any(x in entry[1].partition("\n")[0] for x in cur.expect):
            entry = ("expected", entry[1])
        # Outside tests: whether a test began before it (BETWEEN) or not (SETUP).
        (cur.lines if cur else outside).append(entry if cur else (*entry, bool(tests)))

    while i < len(lines):
        line = launch.unwrap(lines[i])
        i += 1
        if line.startswith("SCRIPT_ERROR "):
            block = [line]
            while i < len(lines) and lines[i].startswith("  "):
                block.append(launch.unwrap(lines[i]))
                i += 1
            sink(("error", "\n".join(block)))
            continue
        if line.startswith("RUNNER "):
            body = line[7:]
            if body.startswith("TIME "):
                k, v = body[5:].rsplit(" ", 1)
                times[k] = float(v)
            elif body.startswith(("STOPPED", "TIMEOUT", "COMPILE_ERROR", "SCRIPT_FAILED")):
                runner.append(body)
                sink(("error", "RUNNER " + body))
            continue
        if not line.startswith("ROW "):
            continue
        _, cls, tag, text = (line.split(" ", 3) + [""] * 4)[:4]
        # The exe's one tag with a space, of an uncaught error without a stack.
        if tag == "Script" and text.startswith("Error "):
            tag, text = "Script Error", text[len("Error "):]
        text = text.replace("<br>", "\n")
        if not text.startswith("BBTALES_"):
            text = html.unescape(re.sub(r"<[^>]*>", "", text))
        cls = cls.capitalize()
        where = tag if cls in tag.split() else f"{cls} {tag}"
        if text.startswith(("BBTALES_BEGIN ", "BBTALES_END ")):
            text, _, stamp = text.partition(" @ ")
            stamp = {k: float(v) for k, v in re.findall(r"(\w+)=([\d.]+)", stamp)}
        if text.startswith("BBTALES_BEGIN "):
            cur = Test(text[len("BBTALES_BEGIN "):])
            cur.start = stamp.get("wall")
            begun = stamp
            tests.append(cur)
        elif text.startswith("BBTALES_END ") and cur:
            m = re.match(r"BBTALES_END .* (PASS|FAIL|ERROR|SKIP) frames=(\d+)", text)
            cur.status, cur.frames = m[1], int(m[2])
            for k in ("wall", "cpu"):
                if k in stamp and k in begun:
                    setattr(cur, k, round(stamp[k] - begun[k], 3))
            # The code env is one thread that never waits: its CPU time is its wall time.
            if cur.wall is None and cur.cpu is not None and launch.env == "code":
                cur.wall = cur.cpu
            cur = None
        elif text.startswith("BBTALES_ASSERT "):
            sink(("assert", text.split(" | ", 1)[1]))
        elif text.startswith("BBTALES_XFAIL ") and cur:
            cur.xfail = text.split(" | ", 1)[1]
        elif text.startswith("BBTALES_SKIP "):
            sink(("skip", text.split(" | ", 1)[1]))
        elif text.startswith("BBTALES_PROBE "):
            sink(("probe", text.split(" | ", 1)[1]))
        elif text.startswith("BBTALES_EXPECT ") and cur:
            cur.expect.append(text.split(" | ", 1)[1])
        elif text.startswith("BBTALES_LOG "):
            sink(("log", text.split(" | ", 1)[1]))
        elif text.startswith("BBTALES_PADDING "):
            sink(("padding", text.split(" | ", 1)[1]))
        elif text.startswith("BBTALES_RNG "):
            sink(("rng", text.split(" | ", 1)[1]))
        elif text.startswith(("BBTALES_INTERNAL",)):
            sink(("error", text))
        elif cls in ("Error", "Critical"):
            sink(("error", f"[{where}] {text}"))
        elif cls == "Warning":
            sink(("warning", f"[{where}] {text}"))
    if cur and cur.status is None and partial:
        tests.pop()
    elif cur and cur.status is None:
        cur.status = "ERROR"
        cur.cut = True
    return tests, outside, times, runner


def known_errors():
    return [re.compile(l) for l in (HERE / "known_errors.txt").read_text().splitlines() if l.strip() and not l.startswith("#")]


def label(f: Path):
    """A tale file as `<mod>/<stem>`: the matrix's and the totals' key."""
    parts = f.resolve().parts[:-1]
    i = max((i for i, x in enumerate(parts) if x == "tales"), default=len(parts)) - 1
    return "/".join([x for x in parts[i:] if x != "tales"] + [stem(f)])


TTY = sys.stdout.isatty()


def color(s, code):
    return f"\033[{code}m{s}\033[0m" if TTY else s


def short(s):
    """Paths under the current dir as relative ones, the rest as file names."""
    for here in (str(Path.cwd()) + os.sep, Path.cwd().as_posix() + "/"):  # the game's paths have / on Windows too
        s = s.replace(here, "")
    return re.sub(r"(?<![\w.])(?:[A-Z]:[\\/]|/)(?:[^\s\\/|:]+[\\/])+", "", s)


def test_rows(launch, tests, known, verbose):
    """[(tale file, test, status, why skipped, rows)] of parsed tests."""
    files = {stem(f): f for f in launch.files}
    rows = []
    for t in tests:
        # The page's known errors (vanilla UI's own) don't fail a test either.
        errors = [x for x in t.lines if x[0] == "error"
                  and not (x[1].startswith(("[Error JS]", "[Error UI]")) and any(r.search(x[1]) for r in known))]
        # A skipped test's own error is the Unsupported it raised.
        if t.status == "SKIP":
            errors = [x for x in errors if "unsupported in env " not in x[1].partition("\n")[0]]
        # As pytest: a failed check is FAIL, any error ERROR (the runner's own assert row of one ends in " | -"),
        # the first of them decides.
        first = next((x for x in t.lines if x in errors or x[0] == "assert"), None)
        status = t.status if not first else "ERROR" if first[0] == "error" or first[1].endswith(" | -") else "FAIL"
        if t.xfail is not None and status != "SKIP":
            status = "XFAIL" if status in ("FAIL", "ERROR") else "XPASS"
            t.lines.insert(0, ("log", f"{status}: {t.xfail}"))
        file, _, name = t.name.partition("::")
        why = next((x[1] for x in t.lines if x[0] == "skip"), "") if status == "SKIP" else ""
        # A skipped test's error is the Unsupported it raised.
        lines = [indent(f"{kind.upper()} {short(text)}", 3) for kind, text in t.lines
                 if not (status == "SKIP" and kind == "error") and (kind != "skip" or verbose > 1)
                 and (kind in ("probe", "assert", "error", "log") or verbose > 1 and kind in ("skip", "rng", "expected") or verbose > 2)]
        rows.append((files.get(file, Path(file)), name, status, why, lines, t))
    return rows


def live_rows(launch, verbose):
    """The tests a running launch has finished so far. Asked for every 0.2 s: the log, megabytes of it in a long
    launch, is parsed only once another test has ended."""
    path = launch.dir / "events.log"
    if not path.exists():
        return []
    with open(path, "rb") as f:
        f.seek(launch.live_read)
        new = f.read()
    new = new[:new.rfind(b"\n") + 1]
    launch.live_read += len(new)
    if b"BBTALES_END " in new:
        known = known_errors() + [re.compile(r) for f in launch.files for r in allowed_errors(f)]
        launch.live_rows = test_rows(launch, parse(launch, partial=True)[0], known, verbose)
    return launch.live_rows


# Pseudo-tests of a launch's first file: script errors before its first test (mod loading, campaign start), and
# after one began (campaign reloads, the runner's end).
SETUP, BETWEEN = "setup", "between tests"


def wanted(launch, f):
    """The names of the file's tests the launch was to run."""
    full = lambda n: f"{stem(f)}::{n}"
    only = launch.only
    return [n for n in test_names(f) if not only or (full(n) in only if isinstance(only, list) else only in full(n))]


def brief(error):
    """A mod's error before or between tests as its message, where it was raised and the first caller from elsewhere,
    as that is a library's raise: the rest is in -v."""
    head, *rest = error.splitlines()
    frames = [l for l in rest if l.lstrip().startswith("at ")]
    root = lambda l: l.partition("(")[2].split("/")[0]
    shown = frames[:1] + [l for l in frames[1:] if root(l) not in (root(frames[0]), "NATIVE:-1)")][:1]
    more = len(frames) - len(shown)
    return "\n".join([head, *shown] + [f"  ... {more} more frames"] * (more > 0))


def echoed(error, errors):
    """The game's "Failed to execute script file" of an error already shown."""
    m = re.search(r'Failed to execute script file .*Reason: "(.*)"', error)
    return bool(m) and any(x.startswith(f"SCRIPT_ERROR {m[1]}") for _, x in errors)


def report(launch, verbose, strict_boot):
    """The launch's results, [(tale file, test, status, why skipped, rows, Test)], and its crash's lines, if any.
    -vv prints them raw, launch by launch."""
    tests, outside, times, runner = parse(launch)
    known = known_errors() + [re.compile(r) for f in launch.files for r in allowed_errors(f)]
    tail = ["stderr tail:"] + ["   " + l for l in launch.stderr.strip().splitlines()[-15:]] if launch.stderr.strip() else []
    stopped = next((r[len("STOPPED "):] for r in runner if r.startswith("STOPPED")), None)
    # The runner's own stop before the tests is the mods' or the tales' doing: the campaign didn't start.
    no_start = not tests and stopped is not None and launch.rc in (2, 3)
    crash, cut_name = [], None
    if not no_start and (launch.rc != 0 or "done" not in times):
        why = {124: "TIMEOUT: the launch hung", 2: "BOOT/LOAD FAILURE", 3: "FRAME FAILURE",
               0: "the runner stopped without its RUNNER TIME done"}.get(launch.rc, f"CRASH rc={launch.rc}")
        crash = [f"!! {why}" + (f": {stopped}" if stopped else ""), *tail]
        # A test it cut short has no status: the crash is a bug of the engine, the game or bbtales.
        if tests and tests[-1].cut:
            cut = tests.pop()
            cut_name = cut.name.partition("::")[2]
            crash.append(f"in {cut.name}:")
            crash += [indent(f"{k.upper()} {short(x)}", 3) for k, x in cut.lines if k in ("assert", "error", "log")]
        crash += [indent(f"{k.upper()} {short(x)}", 3) for k, x, a in outside if a and k == "error"]
    rows = test_rows(launch, tests, known, verbose)
    # At the end: the live display has shown the rows before them already.
    for after, name in ((False, SETUP), (True, BETWEEN)):
        errors = [(k, x) for k, x, a in outside if a == after and k == "error" and not (crash and after)
                  and not any(r.search(x) for r in known)]
        if not ((errors and strict_boot) or (no_start and not after)):
            continue
        lines = [indent(f"ERROR {short(x if verbose else brief(x))}", 3) for _, x in errors
                 if verbose or not echoed(x, errors)] + ([indent(l, 3) for l in tail] if no_start else [])
        rows.append((launch.files[0], name, "ERROR", "", lines, Test(name)))
    # A test the launch was to run and never began, its campaign's reload failing say, is an ERROR too
    done = {r[1] for r in rows} | {cut_name}
    why = stopped or next((x.splitlines()[0] for k, x, _ in reversed(outside) if k == "error"), "the launch ended before it")
    rows += [(f, n, "ERROR", f"not run: {why}", [indent(f"ERROR not run: {short(why)}", 3)], Test(n))
             for f in launch.files for n in wanted(launch, f) if n not in done]
    if verbose > 1:
        tm = " ".join(f"{k}={v:.1f}s" for k, v in times.items())
        print(f"\n== {launch.title()}\n   rc={launch.rc} wall={launch.wall:.1f}s {tm}")
        out = [indent(p, 3) for p in crash]
        if verbose > 2:
            out += [indent(f"{k.upper()} {short(x)}", 3) for k, x, _ in outside if k != "error"]
        for f, name, status, why, lines, t in rows:
            took = "".join(f", {v:.3f}s {k}" for k, v in (("wall", t.wall), ("cpu", t.cpu)) if v is not None)
            out.append(f"   {status:5} {stem(f)}::{name}  ({t.frames} frames{took})")
            out += [indent(l, 6) for l in lines]
        print("\n".join(out))
        sys.stdout.flush()
    return rows, crash


PYTEST = {"PASS": ("PASSED", 32), "FAIL": ("FAILED", 31), "ERROR": ("ERROR", 31), "SKIP": ("SKIPPED", 33),
          "XFAIL": ("XFAIL", 33), "XPASS": ("XPASS", 31), "CRASH": ("CRASHED", 31)}


WIDTH = shutil.get_terminal_size((80, 24)).columns


def render(name, statuses, pct=None):
    """A tale file's line of . F E s, wrapped to the terminal, the progress at its right edge when done."""
    room = max(10, WIDTH - 8 - len(name) - 1)
    out = []
    for i in range(0, max(1, len(statuses)), room):
        chunk = statuses[i:i + room]
        line = f"{name if i == 0 else ' ' * len(name)} " + "".join(color(*Live.MARKS[st]) for st in chunk)
        out.append(line + (" " * (room - len(chunk) + 1) + f"[{pct:3d}%]" if pct is not None else ""))
    return out


class Live:
    """A tale file's results as pytest prints them while they come: its name, then a . F E s per test (or with -v a
    line per test), the progress at the terminal's right edge."""
    MARKS = {"PASS": (".", 32), "FAIL": ("F", 31), "ERROR": ("E", 31), "SKIP": ("s", 33), "XFAIL": ("x", 33),
             "XPASS": ("X", 31), "CRASH": ("!", 31)}

    def __init__(self, name, verbose, progress):
        self.name, self.verbose, self.progress, self.n, self.pct = name, verbose, progress, 0, progress(0)
        self.room = max(10, WIDTH - 8 - len(name) - 1)
        if not verbose:
            print(f"{name} ", end="", flush=True)

    def add(self, rows):
        for _, test, status, why, _, _ in rows:
            self.mark(status, test, why=why if status != "ERROR" else "")

    def mark(self, status, test, step=1, why=""):
        pct = self.progress(step)
        if self.verbose:
            word, c = PYTEST[status]
            why = f" ({why})" if why else ""
            head = f"{self.name}::{test} {word}{why}"
            print(f"{self.name}::{test} {color(word, c)}{why}" + " " * max(1, WIDTH - 7 - len(head)) + f"[{pct:3d}%]")
        else:
            if self.n and self.n % self.room == 0:
                print(f" [{self.pct:3d}%]\n" + " " * len(self.name), end=" ")
            print(color(*self.MARKS[status]), end="", flush=True)
        self.n, self.pct = self.n + 1, pct

    def end(self, crash):
        if crash:
            self.mark("CRASH", "the launch", 0)
        if not self.verbose:
            used = self.n % self.room or (self.room if self.n else 0)
            print(" " * (self.room - used + 1) + f"[{self.pct:3d}%]")
        sys.stdout.flush()


# What a `needs` name stands for, in why a file's tests skip.
NEED_TEXT = {"ui": "the game's UI page (HTML/JS)",
             "worldgen": "world generation", "map": "the world map", "saves": "saves on disk (stages)",
             "installed": "the game's data dir"}


def skip_reason(env, lacks):
    envs = [e for e in ENVS if set(lacks) <= HAS[e]]
    return f"needs {', '.join(NEED_TEXT.get(n, n) for n in lacks)}" + (f": --env {' or '.join(envs)}" if envs else "")


def indent(s, n):
    pad = " " * n
    return "\n".join(pad + l if j == 0 else pad + "  " + l for j, l in enumerate(s.splitlines()))


def apply_overrides(specs, overrides, not_added=()):
    """Header specs with each `-r` spec replacing the one of its mod id, or added unless its id is in not_added."""
    over = {o.id: o for o in overrides}
    out = [x for x in specs if store.Spec(x).id not in over]
    ids = {store.Spec(x).id for x in specs}
    return tuple(out + [o.text for o in overrides if o.id in ids or o.id not in not_added])


def locked(st, entries, f):
    """A launch's mods as a previous run's mods.lock has them: store zips by sha256, working copies rebuilt."""
    out = []
    for x in entries:
        if x["source"] == "dev":
            e = st.dev_entry(x["id"], Path(x["dir"]) if "dir" in x else None)
            if e.version != x["version"]:
                log(f"bbtales: --lock: the working copy of {x['id']} is {e.version} now, was {x['version']}")
        elif x["source"] == "zip":
            e = store.zip_entry(x["id"], Path(x["path"]), x["sha256"])
        elif x["source"] == "stub":
            e = store.Entry(x["id"], None, None, "stub", None, None, {}, [], x["file"], stubs(f)[x["id"]])
        else:
            e = next((e for e in st.entries if e.sha == x["sha256"] and e.id == x["id"]), None)
            if not e:
                sys.exit(f"bbtales: --lock: no store zip of {x['id']} with sha256 {x['sha256']}")
        out.append(e)
    return out


def matrix(envs, results):
    """Per mod: PASS/FAIL/SKIP counts per env; tests that pass in one env and fail in another."""
    tests = sorted({k for e in envs for k in results[e]})
    print(f"\n== Envs: {' '.join(envs)} (pass/fail/skip; fail = FAIL or ERROR)")
    mods = sorted({k.split("/", 1)[0] for k in tests})
    for mod in mods:
        cells = []
        for e in envs:
            st = [v for k, v in results[e].items() if k.split("/", 1)[0] == mod]
            cells.append(f"{e} {st.count('PASS')}/{sum(x in ('FAIL', 'ERROR', 'XPASS') for x in st)}/{st.count('SKIP')}")
        print(f"   {mod:24} " + "   ".join(f"{c:18}" for c in cells))
    div = [(k, {e: results[e].get(k) for e in envs}) for k in tests]
    div = [(k, st) for k, st in div if "PASS" in st.values() and {"FAIL", "ERROR"} & set(st.values())]
    print(f"   divergences ({len(div)}):" if div else "   no divergences")
    for k, st in div:
        print(f"      {k}  " + " ".join(f"{e}={v or '-'}" for e, v in st.items()))
    return div


def prune_runs(runs, keep=100):
    # Keep the last invocations' run dirs, any touched in the last hour, and those still running
    for old in sorted(runs.iterdir())[:-keep]:
        alive = Path("/proc", old.name.rsplit("-", 1)[-1]).exists()
        with contextlib.suppress(FileNotFoundError):  # another bbtales is pruning too
            if not alive and time.time() - old.stat().st_mtime > 3600:
                shutil.rmtree(old, ignore_errors=True)


def last_noted(walls, seen, limit):
    """`walls` with `seen` in it, only the last `limit` noted: every run reads them all."""
    out = {k: v for k, v in walls.items() if k not in seen}
    out.update(seen)
    return dict(list(out.items())[-limit:])


def main():
    global GAME_DATA
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("files", nargs="*", type=Path,
                    help="tale files, or dirs searched recursively for tale_*.nut, or smoke: a campaign with the run's mods "
                         "(-r, --lang installed); default: the current dir")
    ap.add_argument("--env",
                    help="code, engine, ui, app (the engine's windowed game, hidden), game (the original, one launch at a time); several "
                         "comma-separated, or all (code, engine, ui): a matrix of the envs' statuses; or auto (default): each "
                         "test in the first of code, engine, ui that doesn't skip it, starting from the env it "
                         "ran in last time unless its file changed (work/auto_envs.json); never app or game, the costly ones; "
                         "app with --show or --watch")
    ap.add_argument("-k", "--only", help="run only tests whose name (file::test) contains this")
    ap.add_argument("-r", dest="mods", action="append", default=[], metavar="SPEC",
                    help="a mod spec (README, \"Mods\") for every launch, replacing the header's of that mod or added; "
                         "several of one mod = a run per version; '*@latest' = the newest of every third-party mod")
    ap.add_argument("--lang", default="en",
                    help="the game's languages, comma-separated, each a [lang.<code>] of the config (README, "
                         "\"Languages\"), en the game's own; all = en and every configured one: a run of everything per "
                         "language; a file whose `// langs:` has none of them runs in its first")
    ap.add_argument("--data", type=lambda p: Path(p).expanduser().resolve(), metavar="DIR",
                    help="take this data dir, its archives and installed mods, instead of the game's")
    ap.add_argument("--lock", type=Path, help="mount exactly the mods of a previous run's mods.lock (or its run dir)")
    ap.add_argument("--isolate", action="store_true", help="one launch per test (slower, no shared state)")
    ap.add_argument("--snapshot", action=argparse.BooleanOptionalAction,
                    help="campaign launches load the campaign a launch with the same seed, origin and mods saved at "
                         "its start (work/snapshots/) instead of starting one; files with beforeCampaign never do. "
                         "Default: on in engine and game unless --no-stable-rng")
    # Half the CPUs: room for the desktop and other jobs.
    ap.add_argument("-j", "--jobs", type=int,
                    help="launches run in parallel (default $AP_SLOTS or all CPUs but 2; --env game: 1, at most 4)")
    ap.add_argument("--timeout", type=float, default=300, help="seconds per launch (default 300)")
    ap.add_argument("--allow-boot-errors", action="store_true",
                    help="script errors outside tests (mod loading, campaign start) aren't an ERROR at setup or "
                         "between tests of the file")
    ap.add_argument("-v", "--verbose", action="count", default=0,
                    help="a line per test as pytest -v, full stacks of errors outside tests; -vv raw, launch by launch: mods, timings, RNG rows; -vvv also warnings")
    ap.add_argument("--no-stable-rng", action="store_true",
                    help="battles draw from the real time and the C runtime's stream, as the game does (see Isolation)")
    ap.add_argument("--sq32", action="store_true",
                    help="--env code on the engine's Squirrel 3.2 fork instead of the original's 3.0 (code/README.md)")
    ap.add_argument("--draws", action="store_true",
                    help="log every draw of the tests with its call site (BBTALES_DRAWS rows; rngdiff.py compares two runs)")
    ap.add_argument("--speed", type=speed, metavar="N|combat=N,world=M|instant",
                    help="battles' and t.days' speed times this, as Swifter; instant (default): "
                         "battles' waits skipped, the results of 1 (engine only, 1 elsewhere); "
                         "a header's speed= wins")
    ap.add_argument("--show", action="store_true",
                    help="app and game only: in a window on your screen, one launch at a time, each until you close "
                         "its window")
    ap.add_argument("--nut", type=lambda p: Path(p).expanduser(), metavar="DIR",
                    help="code only: vanilla from its decompiled scripts in DIR, for readable stack traces")
    ap.add_argument("--sound", action="store_true", help="app and game only: sound on (off by default)")
    ap.add_argument("--realtime", action="store_true",
                    help="with --show: 60 frames a second, the game's clock as a player's")
    ap.add_argument("--watch", action="store_true", help="--show --sound --realtime")
    ap.add_argument("--config", type=config_arg, default={}, metavar="FILE|KEY=VALUE,...",
                    help="the engine's settings (its settings.txt keys, e.g. video.width=1920,video.ui_scale=1.3) "
                         "over bbtales' own, for --show; the original takes video.width and video.height as its display")
    ap.add_argument("--linter", choices=["stop", "ignore", "skip"], default="stop",
                    help="what the Squirrel 3.0 lint's findings do (docs/squirrel_3_0.md): stop the run (default), only "
                         "show (ignore), or no lint (skip)")
    ap.add_argument("--no-cache", action="store_true",
                    help="run also the tests that passed before with nothing they depend on changed since "
                         "(README, \"Speed\")")
    ap.add_argument("--keep-saves", action="store_true",
                    help="keep the saves/ of launches that passed (deleted by default, ~6.5 MB each)")
    ap.add_argument("--parity", action="store_true",
                    help="the parity suite instead: probes/parity/ in engine and game, compared (parity.py)")
    args = ap.parse_args()
    if args.data:
        GAME_DATA = args.data
    be_nice()
    if WINDOWS:
        os.system("")  # the shell leaves the console taking colours and cursor moves
    if args.parity:
        os.execv(sys.executable, [sys.executable, str(HERE / "parity.py"), *[a for a in sys.argv[1:] if a != "--parity"]])
    pointed = [SMOKE if str(f) == "smoke" else f for f in args.files] or [Path(".")]
    files = []
    for f in pointed:
        files += sorted(f.rglob("tale_*.nut")) if f.is_dir() else [f]
    if not files:
        sys.exit("bbtales: no tale files found")
    args.files = [t for f in files for t in tale_columns(f)]
    if args.env is None:
        args.env = "app" if args.show or args.watch else "auto"
    auto = args.env == "auto"
    envs = list(ALL) if args.env == "all" else list(AUTO) if auto else args.env.split(",")
    snapshots = lambda env: args.snapshot if args.snapshot is not None \
        else env in ("engine", "game") and not args.no_stable_rng
    if bad := [e for e in envs if e not in ENVS]:
        sys.exit(f"bbtales: unknown env {bad[0]!r}, want {', '.join(ENVS)}, all or auto")
    if envs == ["game"] and (args.jobs or 1) > len(GAME_PLACES):
        sys.exit(f"bbtales: --env game runs at most {len(GAME_PLACES)} launches at a time, for all of bbtales on this machine")
    if args.jobs is None:
        # AP_SLOTS: how many threads the queue has given
        args.jobs = 1 if envs == ["game"] else int(os.environ.get("AP_SLOTS") or max(1, os.cpu_count() - 2))
    known = ["en", *(l for l in store.LANGS if l != "en")]
    run_langs = [l for l in known if l != "installed"] if args.lang == "all" else args.lang.split(",")
    if bad := [l for l in run_langs if l not in known]:
        sys.exit(f"bbtales: --lang {bad[0]}: no [lang.{bad[0]}] in the config (README, \"Languages\")")
    # The run's languages, then those only some files are in.
    all_langs = list(dict.fromkeys(run_langs + [l for f in args.files for l in langs_in(f, run_langs)]))
    if bad := [(f, l) for f in args.files
               for l in (langs(f) if args.lang == "all" else langs_in(f, run_langs)) if l not in known]:
        sys.exit(f"bbtales: {label(bad[0][0])} runs in {bad[0][1]}: no [lang.{bad[0][1]}] in the config")
    lang_cfg = {l: store.LANGS.get(l, {}) for l in all_langs}
    lang_data = {}
    for l in all_langs:
        ns = lang_files(l)
        lang_data[l] = (ns, shadow_data(ns, f"gamedata-{l}"))
        if args.verbose:
            print(f"Game files {l}: {' '.join(sorted(ns))}", flush=True)
    sys.path.insert(0, str(CODETEST))
    import codetest
    codetest.SQ32 = args.sq32
    codetest.interpreter()  # a rebuild says so on its own line
    where = Path(args.files[0] if len(args.files) == 1 else ".").resolve().name
    print(f"Collecting tales in {where} ...", end=" ", flush=True)
    collect_names([f.in_lang(l) for f in args.files for l in langs_in(f, run_langs)])

    def picked_by_only(f):
        return [n for n in test_names(f) if args.only in f"{stem(f)}::{n}"]

    def names(f):
        """The tests -k picks; all of a stage's tests when it picks some of a later stage: they make its saves."""
        if not args.only:
            return test_names(f)
        later = f.stages[f.stages.index(f.factors[-1]) + 1:] if f.stages else ()
        if any(picked_by_only(Tale(f, factors=f.factors[:-1] + (s,), stages=f.stages, lang=f.lang)) for s in later):
            return test_names(f)
        return picked_by_only(f)

    ntests = len({(label(f), n) for f in args.files for l in langs_in(f, run_langs) for n in names(f.in_lang(l))})
    nruns = sum(len(names(f.in_lang(l))) for f in args.files for l in langs_in(f, run_langs))
    print(f"{len(args.files)} tales, {ntests} tests" + (f" in {', '.join(run_langs)}: {nruns}" if len(run_langs) > 1 else ""),
          flush=True)
    if args.watch:
        args.show = args.sound = args.realtime = True
    if args.show and (bad := [e for e in envs if e not in ("app", "game")]):
        sys.exit(f"bbtales: --show is only for --env app and game, not {bad[0]}")
    if args.realtime and not args.show:
        sys.exit("bbtales: --realtime is only with --show")
    if args.nut and envs != ["code"]:
        sys.exit("bbtales: --nut is only for --env code")
    if args.sound and (bad := [e for e in envs if e not in ("app", "game")]):
        sys.exit(f"bbtales: --sound is only for --env app and game: {bad[0]} has none")

    built_zips = {}
    groups = {}
    skipped = {e: [] for e in envs}  # (file, what it needs[, its tests, default all]) of files no launch runs in that env
    try:
        overrides = store.parse_specs([m for m in args.mods if not m.startswith("*")])
        # Working copies `@dev` takes: the mods the run points at, those named by path, then the config's.
        own_dirs = [d for p in pointed for d in working_copies(p)]
        named = [s.path for f in args.files for s in store.parse_specs(header(f.resolve())[4], f.resolve().parent)]
        st = store.Store(own_dirs + [p for p in named + [s.path for s in overrides] if p] + DEV_DIRS)
    except store.SpecError as e:
        sys.exit(f"bbtales: {e}")
    latest = any(m.startswith("*@latest") for m in args.mods)
    by_id = {}
    for o in overrides:
        by_id.setdefault(o.id, []).append(o)
    # Several specs of one mod: a run of everything per combination, a column of the statuses each.
    combos = list(itertools.product(*by_id.values())) or [()]
    lock = None
    if args.lock:
        lf = args.lock / "mods.lock" if args.lock.is_dir() else args.lock
        lock = {(l["col"], lab): l["mods"] for l in json.loads(lf.read_text()) for lab in l["files"]}
    resolved = {}

    def installed_ids():
        """The mods in the game's data dir: zip name -> ids."""
        zips = [GAME_DATA / n for n in lang_data["installed"][0] if n.endswith(".zip")]
        return {p.name: {i for i, _ in d["ids"]} for p, d in store.read_all(zips).items()}

    def data_for(lang, entries):
        """The names a launch mounts of the game's data dir, and their dir: the installed zips of its own mods left out."""
        own = {i for e in entries for i in (e.id, *e.provides)}
        if lang != "installed" or not own:
            return lang_data[lang]
        out = {n: ids for n, ids in installed_ids().items() if ids & own}
        if packs := [n for n, ids in out.items() if ids - own]:
            sys.exit(f"bbtales: {', '.join(packs)} in {GAME_DATA} has other mods along with {', '.join(sorted(own))}")
        names = lang_data[lang][0] - set(out)
        return names, shadow_data(names, "gamedata-installed-" + hashlib.sha1("/".join(sorted(out)).encode()).hexdigest()[:8])

    def resolve(col, mods, f, variant=None):
        """The launch's mods: the header's resolved, or the lock's."""
        key = (col, mods, f.parent, variant)
        if key not in resolved:
            try:
                if lock is not None:
                    found = lock.get((col, label(f)))
                    if found is None:
                        sys.exit(f"bbtales: --lock: {label(f)} ({col}) isn't in {args.lock}")
                    entries = locked(st, found, f)
                else:
                    entries = store.resolve(st, store.parse_specs(mods, f.parent), stubs(f), variant)
                    if latest:
                        newest = [f"{e.id}{'[' + e.variant + ']' if e.variant else ''}@latest" for e in entries
                                  if e.source not in ("dev", "zip", "stub") and e.id not in st.dev]
                        entries = store.resolve(st, store.parse_specs(list(apply_overrides(mods, store.parse_specs(newest))), f.parent),
                                                stubs(f), variant)
            except store.NoVariant as e:
                entries = e  # its tests skip
            except store.SpecError as e:
                sys.exit(f"bbtales: {label(f)}: {e}")
            resolved[key] = entries
        return resolved[key]

    memory = json.loads(AUTO_ENVS.read_text()) if auto and AUTO_ENVS.exists() else {}

    def tale_hash(f):
        return hashlib.sha1(b"".join(p.read_bytes() for p in [f] + includes(f))).hexdigest()[:16]

    def remember(col, tests):
        """auto: the env of tests [(file, name)], for the next run to start them there."""
        memory = json.loads(AUTO_ENVS.read_text()) if AUTO_ENVS.exists() else {}
        memory.update({f"{label(f)}::{n}": {"env": col.split()[0], "hash": tale_hash(f)} for f, n in tests})
        tmp = AUTO_ENVS.with_suffix(f".{os.getpid()}")
        tmp.write_text(json.dumps(memory, indent=0, sort_keys=True))
        tmp.replace(AUTO_ENVS)

    def first_env(f, i):
        """The first auto env from AUTO[i] on that has what the file needs."""
        return next((e for e in AUTO[i:] if e in f.envs and set(needs(f)) <= HAS[e]), None)

    def begin(f, n):
        m = memory.get(f"{label(f)}::{n}")
        # A changed tale may run in a cheaper env now.
        i = AUTO.index(m["env"]) if m and m["hash"] == tale_hash(f) else 0
        return first_env(f, i) or first_env(f, 0)

    def with_lang_mods(mods, lang):
        """The header's mods and the language's: those the header names itself, or needing what it leaves out
        (`!stdlib`), stay out."""
        named = {store.Spec(m).id for m in mods}
        excluded = {store.Spec(m).id for m in mods if m.startswith("!")}
        out = list(mods)
        for s in store.parse_specs(lang_cfg[lang].get("mods", [])):
            try:
                reqs = store.pick(st, s).reqs.keys()
            except store.SpecError as e:
                sys.exit(f"bbtales: [lang.{lang}] mods: {e}")
            if s.id not in named and not reqs & excluded:
                out.append(s.text)
        return tuple(out)

    picked = {}  # auto: (env, file): the names of the file's tests that start in env
    cols = []
    for lang, combo in itertools.product(all_langs, combos):
        tag = " ".join([lang] * (len(run_langs) > 1) + [o.text for o in combo if len(by_id[o.id]) > 1])
        for f in args.files:
            if lang not in langs_in(f, run_langs):
                continue
            f = f.in_lang(lang)
            mode, seed, origin, fresh, mods, launch, free, fspeed = header(f)
            mods = apply_overrides(with_lang_mods(mods, lang), combo, factor_mod_ids(f))
            if lang == "installed" and mods:  # what they require is taken from there
                named = {store.Spec(m).id for m in mods}
                mods += tuple(f"!{i}" for i in sorted(set().union(*installed_ids().values()) - named))
            for env in envs:
                if env not in f.envs:
                    continue
                col = f"{env} {tag}".strip()
                if col not in cols:
                    cols.append(col)
                if lacks := [n for n in needs(f) if n not in HAS[env]]:
                    if not auto or env == envs[-1] and not first_env(f, 0):
                        skipped.setdefault(col, []).append((f, lacks))
                    continue
                if auto and not (picked.setdefault((env, f), [n for n in names(f) if begin(f, n) == env])):
                    continue
                if not names(f):  # a column -k leaves empty: its mods may not even resolve
                    continue
                # The tales of a launch share its factors.
                groups.setdefault((col, env, mode, seed, origin, fresh, mods, (f.parent, f.factors), launch, free,
                                  fspeed or args.speed or INSTANT, lang), []).append(f)

    if args.linter != "skip":
        import lint
        print("Linting tales ...", end=" ", flush=True)
        found = lint.lint(sorted({Path(p.resolve()) for f in args.files for p in [f, *includes(f)]}))
        print(f"{len(found)} found" if found else "OK", flush=True)
        for f, line, rule, msg in found:
            shown = os.path.relpath(f) if Path(f).is_relative_to(Path.cwd()) else f
            print(f"  {shown}:{line}: {msg} [{rule}]")
        if found and args.linter == "stop":
            sys.exit("bbtales: Squirrel 3.0 trouble (docs/squirrel_3_0.md): fix it, mark the line `// lint: ok`, "
                     "or run with --linter ignore")

    stamp = time.strftime("%Y%m%d-%H%M%S") + f"-{os.getpid()}"
    runs = WORK / "runs"
    launches = []
    ready = set()

    def mounted(entries, env, lang):
        """The env's binaries built (once), and what its launch of these mods mounts."""
        if env not in ready:
            ready.add(env)
            if env in ("engine", "ui"):
                ensure_engine()
            if env == "ui":
                ensure_ui_engine()
            if env == "app":
                built(ENGINE / "bb-app", "bb", "--bin", "bb", "--features", "ui")
            if env == "code":
                sys.path.insert(0, str(CODETEST))
                import codetest
                codetest.SQ32 = args.sq32
                codetest.interpreter()  # built once, before the launches ask for it at once
        zips = mount(entries, env, built_zips)
        if env == "code":
            import codetest
            zips = codetest.build_vfs(zips, HERE, args.nut, data_for(lang, entries)[1])
        return zips

    def new_launch(col, env, spec, entries, zips, fs, only, lang):
        mode, seed, origin, fresh, free, fspeed = spec
        idx = len(launches) + 1
        data_names, data = data_for(lang, entries)
        snap = snapshot_key(seed, origin, zips, fs, env, data_names) \
            if snapshots(env) and mode == "campaign" and env != "code" and not free else None
        l = Launch(idx, mode, seed, origin, fresh, zips, fs, only, runs / stamp / str(idx), snap, env)
        l.lang, l.data = lang, data
        l.stable_rng = not free and (not args.no_stable_rng or args.snapshot)
        l.draws = args.draws
        l.auto = auto
        l.speed = fspeed
        l.show, l.sound, l.realtime = args.show, args.sound, args.realtime
        l.config = args.config
        l.col, l.entries, l.spec = col, entries, spec
        l.key_of = lambda f: key_of(f, wanted(l, f), env, spec, zips, entries, lang)
        l.keys = {f: l.key_of(f) for f in fs} if cacheable else {}
        if env == "code":
            l.code_mods = " ".join(e.name for e in entries)
        launches.append(l)
        return l

    # A group's tests are split between the -j launches evenly, by their walls in earlier runs; each launch pays its
    # boot and campaign start on top.
    tests_file = WORK / "test_walls.json"
    twalls = json.loads(tests_file.read_text()) if tests_file.exists() else {}

    def overhead(env):
        return twalls.get(f"{env} *", 3.0)

    @functools.cache
    def typical(env):
        known = sorted(v for k, v in twalls.items() if k.startswith(env + " ") and not k.endswith(" *"))
        return known[len(known) // 2] if known else 1.0

    def cost(env, tests):
        return sum(twalls.get(f"{env} {label(f)}::{n}", typical(env)) for f, n in tests)

    def wanted_tests(env, files):
        return [(f, n) for f in files for n in picked.get((env, f), names(f))]

    cacheable = not (args.no_stable_rng or args.draws or args.show or args.nut)
    reuse = cacheable and not (args.no_cache or args.isolate or args.keep_saves or args.verbose > 1)
    passed = []  # (col, row) of the tests passed before, to be shown
    passed_lock = []  # the files they are of, for mods.lock

    def key_of(f, names, env, spec, mounts, entries, lang):
        """The file's passed_key(), None if its results aren't to be reused."""
        options = (args.snapshot, args.sq32, args.allow_boot_errors, args.config, auto and env == "code")
        return passed_key(f, names, env, spec, mounts, data_for(lang, entries)[0], options) if cacheable else None

    def left_to_run(col, env, spec, entries, mounts, tests, lang):
        """The tests but those passed before, which go to `passed`."""
        out = []
        for f in dict.fromkeys(f for f, _ in tests) if reuse else ():
            ns = [n for g, n in tests if g == f]
            key = key_of(f, ns, env, spec, mounts, entries, lang)
            old = passed_before(key) if key else {}
            if not spec[3] and not set(ns) <= set(old):  # they share a campaign
                old = {}
            if hit := [n for n in ns if n in old]:
                passed.extend((col, (f, n, old[n][0], f"earlier, in {old[n][1]}", [], None)) for n in hit)
                passed_lock.append({"col": col, "env": env, "files": [label(f)], "snapshot": None,
                                    "mods": [e.lock() for e in entries]})
            out += [(f, n) for n in ns if n not in old]
        return out if reuse else tests

    def keep_passed(l, rows):
        """Notes what passed in a finished launch right away: a run killed later loses none of it."""
        if any(r[1] in (SETUP, BETWEEN) for r in rows) or any(l.dir.rglob("*.png")):  # shots are to be looked at
            return
        for f in l.files if l.keys else ():
            of = [r for r in rows if r[0] == f]
            good = [r for r in of if r[2] in ("PASS", "XFAIL") and not any(k == "padding" for k, _ in r[5].lines)]
            # Not if a file it read changed under way.
            if not good or not l.spec[3] and len(good) < len(of) or not l.keys[f] or l.keys[f] != l.key_of(f):
                continue
            PASSED.mkdir(parents=True, exist_ok=True)
            with open(PASSED / l.keys[f], "a") as out:
                out.write("".join(f"{r[2]}\t{l.dir}\t{r[1]}\n" for r in good))

    todo = []  # the groups' launches to make
    for key, files in groups.items():
        col, env, mode, seed, origin, fresh, mods, sdir, _, free, fspeed, lang = key
        entries = resolve(col, mods, files[0], next(iter(lang_cfg[lang].get("variant", {})), None))
        if isinstance(entries, store.NoVariant):
            skipped.setdefault(col, []).extend((f, [str(entries)], picked.get((env, f), names(f))) for f in files)
            continue
        zips = mounted(entries, env, lang)
        spec = (mode, seed, origin, fresh, free, fspeed)
        if tests := left_to_run(col, env, spec, entries, zips, wanted_tests(env, files), lang):
            todo.append((col, env, spec, entries, zips, files, tests, lang))

    total_work = sum(overhead(env) + cost(env, ts) for _, env, *_, ts, _ in todo)
    # Within half the time limit: a launch may run twice slower than before on a loaded machine.
    target = max([min(total_work / max(1, args.jobs), args.timeout / 2)]
                 + [overhead(env) + cost(env, [t]) for _, env, *_, ts, _ in todo for t in ts])

    def chunks(env, fresh, tests):
        """The tests as the launches to run them: longest first into the least loaded of as many as fit the target.
        A fresh tale's tests go one by one, a shared campaign's tale whole."""
        jobs = min(args.jobs, len(GAME_PLACES)) if env == "game" else args.jobs
        units = [[t] for t in tests] if fresh else [[t for t in tests if t[0] == f] for f in dict.fromkeys(f for f, _ in tests)]
        if jobs < 2 or args.isolate or len(units) < 2:
            return [tests]
        k = int(max(1, min(jobs, len(units), -(-cost(env, tests) // max(target - overhead(env), 1e-6)))))
        bins, loads = [[] for _ in range(k)], [0.0] * k
        for u in sorted(units, key=lambda u: -cost(env, u)):
            i = loads.index(min(loads))
            bins[i] += u
            loads[i] += cost(env, u)
        order = {t: i for i, t in enumerate(tests)}
        return [sorted(b, key=order.get) for b in bins if b]

    def launch_tests(col, env, spec, entries, zips, files, tests, lang):
        """The launches running these tests of the files."""
        out = []
        for ts in chunks(env, spec[3], tests):
            if not ts:
                continue
            fs = [f for f in files if any(t[0] == f for t in ts)]
            # Some of a file's tests run elsewhere: these by name.
            only = args.only if ts == [(f, n) for f in fs for n in names(f)] \
                and all(args.only in f"{stem(f)}::{n}" for f, n in ts if args.only) else [f"{stem(f)}::{n}" for f, n in ts]
            l = new_launch(col, env, spec, entries, zips, fs, only, lang)
            l.est = overhead(env) + cost(env, ts)
            out.append(l)
        return out

    for col, env, spec, entries, zips, files, tests, lang in todo:
        if args.isolate:
            for f, n in tests:
                new_launch(col, env, spec, entries, zips, [f], f"{stem(f)}::{n}", lang)
        else:
            launch_tests(col, env, spec, entries, zips, files, tests, lang)

    def link_stages(ls):
        """A launch of a stage waits for the launches of its tales' stage before, in its column's run of mods."""
        for l in ls:
            for f in l.files:
                if f.stages and f.factors[-1] != f.stages[0]:
                    prev = Tale(f, factors=f.factors[:-1] + (f.stages[f.stages.index(f.factors[-1]) - 1],), lang=f.lang)
                    l.after += [p for p in launches if prev in p.files and p.lang == l.lang and p not in l.after
                                and p.col.split(" ", 1)[1:] == l.col.split(" ", 1)[1:]]

    link_stages(launches)
    multi = len(cols) > 1

    many_mods = len({label(f).rsplit("/", 1)[0] for f in args.files}) > 1

    def fname(col, f):
        return (f"[{col}] " if multi else "") + (label(f) if many_mods else stem(f))

    shown_n = [0]

    def progress(n=1):
        shown_n[0] += n
        # auto: a test shows once, in the env it ran in.
        return min(100, shown_n[0] * 100 // max(1, ntests * (len(cols) // len(envs) if auto else len(cols))))

    total = failed = reused = 0
    crashed = []  # titles of the launches that crashed: bugs of the engine, the game or bbtales
    results = {c: {} for c in cols}
    skips = {c: {} for c in cols}
    notrun = {c: {} for c in cols}  # why tests have ERROR without having run
    failures = []
    # Files print in sorted order as their results come: a file waits for those before it and its launches
    # (several with --isolate).
    pending = {}  # (col, file): launches not done
    for env in cols:
        for f, *_ in skipped.get(env, []):
            pending[(env, f)] = 0
    pending.update({(col, r[0]): 0 for col, r in passed})
    order_key = lambda k: (cols.index(k[0]), stem(k[1]), label(k[1]))
    queue = sorted((k for k in pending if names(k[1])), key=order_key)
    got = {k: ([], []) for k in pending}
    running = {}  # (col, file): its launches still running
    streamed = {}  # (col, file): (Live, names printed)

    def await_file(k):
        # Also a file's tests escalated from a cheaper env: they print after its tests there.
        if k not in got or k not in queue and names(k[1]):
            got[k] = ([], [])
            streamed.pop(k, None)
            if names(k[1]):
                queue.append(k)
                queue.sort(key=order_key)
        pending.setdefault(k, 0)

    def track(l):
        for tf in l.files:
            k = (l.col, tf)
            await_file(k)
            pending[k] += 1
            running.setdefault(k, []).append(l)

    def add_passed():
        nonlocal total, reused
        for col, r in passed:
            await_file((col, r[0]))
            got[(col, r[0])][0].append(r)
            results[col][f"{label(r[0])}::{r[1]}"] = r[2]
        total, reused = total + len(passed), reused + len(passed)
        passed.clear()

    for l in launches:
        track(l)
    add_passed()
    shown = []  # Live, names printed of the file at the queue's head

    def next_env(f, env):
        return first_env(f, AUTO.index(env) + 1) if auto else None

    def final(l, r):
        """Not a SKIP that auto runs again in the next env."""
        return not (r[2] == "SKIP" and next_env(r[0], l.env))

    def rows_of(k):
        return got[k][0] + [r for l in running.get(k, []) for r in live_rows(l, args.verbose) if r[0] == k[1] and final(l, r)]

    def close(k, rows):
        # Cut short by Ctrl-C: what it showed counts.
        results[k[0]].update({f"{label(k[1])}::{r[1]}": r[2] for r in rows})
        if got[k][1]:
            failures.append((f"CRASH of the launch of {fname(*k)}", got[k][1]))
        heads = {SETUP: f"ERROR at setup of {fname(*k)}", BETWEEN: f"ERROR between tests of {fname(*k)}"}
        failures.extend((heads.get(test, f"{fname(*k)}::{test}"), lines)
                        for _, test, st, _, lines, _ in rows if st not in ("PASS", "SKIP", "XFAIL"))

    def add_new(live, printed, rows):
        """Launches of a file in parallel finish in any order: by names, not by count."""
        new = [r for r in rows if r[1] not in printed]
        printed.update(r[1] for r in new)
        live.add(new)

    def stream(stop=False):
        """-v: each test's line as it finishes, whatever file it's in (in order with -j1: launches run in it)."""
        for k in list(queue):
            rows = rows_of(k)
            if k not in streamed:
                streamed[k] = Live(fname(*k), 1, progress), set()
            add_new(*streamed[k], rows)
            if not pending[k] or stop:
                streamed[k][0].end(got[k][1])
                close(k, rows)
                queue.remove(k)

    drawn = [0, ""]  # lines of the live region at the bottom, and its text

    def draw(stop=False):
        """On a terminal: the files done (and those before them) printed for good, the rest as a region of lines
        redrawn in place, each with its tests so far."""
        out = []
        while queue and (stop or not pending[queue[0]]):
            k = queue.pop(0)
            rows = rows_of(k)
            statuses = [r[2] for r in rows] + ["CRASH"] * bool(got[k][1])
            if statuses:
                out += render(fname(*k), statuses, progress(len(statuses)))
            close(k, rows)
        height = shutil.get_terminal_size((80, 24)).lines - 2
        # Waiting files stay out: only those with results or a launch under way.
        started = [k for k in queue if got[k][0] or any((l.dir / "events.log").exists() for l in running.get(k, []))]
        region = [l for k in started[:height] for l in render(fname(*k), [r[2] for r in rows_of(k)])]
        if len(region) > height:
            region = region[:height - 1] + [f"... {len(started)} tales under way"]
        text = "\n".join(region)
        if not out and text == drawn[1]:
            return
        up = f"\033[{drawn[0]}F" if drawn[0] else "\r"
        sys.stdout.write(up + "".join(l + "\033[K\n" for l in out + region) + "\033[J")
        sys.stdout.flush()
        drawn[:] = [len(region), text]

    def flush(stop=False):
        """Prints the head file's new results, and the files after it as far as they're done."""
        while queue and args.verbose < 2:
            k = queue[0]
            rows = rows_of(k)
            # auto: no line for a file in an env that all its tests left.
            if auto and not shown and not rows and not got[k][1]:
                if pending[k] and not stop:
                    return
                queue.pop(0)
                continue
            if not shown:
                shown[:] = [Live(fname(*k), min(args.verbose, 1), progress), set()]
            add_new(*shown, rows)
            if pending[k] and not stop:
                return
            shown[0].end(got[k][1])
            close(k, rows)
            queue.pop(0)
            shown.clear()
            if stop:
                queue[:] = [q for q in queue if not pending[q]]
                stop = False

    for env in cols:
        for f, lacks, *only in skipped.get(env, []):
            why = skip_reason(env, lacks)
            ns = only[0] if only else names(f)
            rows = [(f, n, "SKIP", why, [], 0) for n in ns]
            got[(env, f)][0].extend(rows)
            results[env].update({f"{label(f)}::{n}": "SKIP" for n in ns})
            skips[env].update({f"{label(f)}::{n}": why for n in ns})
            total += len(rows)
    # Longest first, by the walls of earlier runs (new launches first of all): the last to start are short.
    walls_file = WORK / "walls.json"
    walls = json.loads(walls_file.read_text()) if walls_file.exists() else {}
    keys = {l.idx: l.title().split("] ", 1)[1] for l in launches}
    order = sorted(launches, key=lambda l: -(l.est if l.est is not None else walls.get(keys[l.idx], float("inf"))))
    if args.jobs == 1:  # one at a time the order doesn't change the total: the output's order shows soonest
        order = sorted(launches, key=lambda l: min(queue.index(k) for k in ((l.col, f) for f in l.files) if k in queue)
                       if any((l.col, f) in queue for f in l.files) else len(queue))
    # Each after the stages before it: the pool starts launches as submitted, so a waiting one never holds them up.
    staged = []

    def put(l):
        if l not in staged:
            for p in l.after:
                put(p)
            staged.append(l)

    for l in order:
        put(l)
    order = staged
    t0 = time.monotonic()
    refresh = stream if args.verbose == 1 else draw if TTY and args.verbose == 0 else flush
    refresh()
    ran, warnings = [], {}  # a window with uneven paddings: them in its states, the tales it's in
    seen_walls, overheads = {}, {}  # the tests' walls, env: the launches' walls beyond their tests'
    held = thread_locks()
    with concurrent.futures.ThreadPoolExecutor(max(1, args.jobs)) as ex:
        futs = [ex.submit(l.run, l.data, args.timeout) for l in order]
        left = set(futs)
        try:
            while left:
                while len(held) > len(left):
                    os.close(held.pop())
                # The head file's tests show as they finish: its launch's log is read every 0.2 s.
                done, left = concurrent.futures.wait(left, timeout=0.2, return_when=concurrent.futures.FIRST_COMPLETED)
                for fut in done:
                    l = fut.result()
                    ran.append(l)
                    rows, crash = report(l, args.verbose, not args.allow_boot_errors)
                    f = sum(r[2] in ("FAIL", "ERROR", "XPASS") for r in rows) + bool(crash)
                    if crash:
                        crashed.append(f"{l.title()}: {crash[0][3:]}")
                    elif l.wall is not None and rows and None not in [r[5].start for r in rows] + [rows[-1][5].wall]:
                        # A test costs till the next one begins: the fresh campaign's reload is its too.
                        starts = [r[5].start for r in rows]
                        ends = starts[1:] + [starts[-1] + rows[-1][5].wall]
                        for (tf, name, status, *_), s, e in zip(rows, starts, ends):
                            if status != "SKIP":
                                seen_walls[f"{l.env} {label(tf)}::{name}"] = round(e - s, 3)
                        overheads.setdefault(l.env, []).append(l.wall - (ends[-1] - starts[0]))
                    if not crash:
                        keep_passed(l, rows)
                    again = {}  # auto: env: the rows skipped here it runs next, a launch per env
                    for r in rows:
                        if not final(l, r):
                            again.setdefault(next_env(r[0], l.env), []).append(r)
                    rows = [r for r in rows if final(l, r)]
                    for env, rs in again.items():
                        col, zips = env + l.col[len(l.env):], mounted(l.entries, env, l.lang)
                        tests = [(r[0], r[1]) for r in rs]
                        remember(col, tests)
                        tests = left_to_run(col, env, l.spec, l.entries, zips, tests, l.lang)
                        add_passed()
                        for nl in launch_tests(col, env, l.spec, l.entries, zips, l.files, tests, l.lang) \
                                if tests else ():
                            keys[nl.idx] = nl.title().split("] ", 1)[1]
                            link_stages([nl])
                            track(nl)
                            futs.append(ex.submit(nl.run, nl.data, args.timeout))
                            left.add(futs[-1])
                    for tf in l.files:
                        got[(l.col, tf)][0].extend(r for r in rows if r[0] == tf)
                        got[(l.col, tf)][1].extend(p for p in crash if p not in got[(l.col, tf)][1])
                        pending[(l.col, tf)] -= 1
                        running[(l.col, tf)].remove(l)
                    for tf, name, status, why, _, t in rows:
                        for window, sides in (x.split(" ", 1) for k, x in t.lines if k == "padding"):
                            if not allowed_padding(tf, window):
                                own = [c for c in window.split(".") if c not in ("ui-control", "popup-dialog")]
                                states, of = warnings.setdefault(".".join(own), ({}, {}))
                                states[sides] = of[stem(tf)] = True
                        results[l.col][f"{label(tf)}::{name}"] = status
                        if status == "SKIP":
                            skips[l.col][f"{label(tf)}::{name}"] = why
                        elif why:
                            notrun[l.col][f"{label(tf)}::{name}"] = why
                    l.ok = not f
                    # A stage's saves stay till the launches of the next one are done with them.
                    for x in [l] + l.after if not args.keep_saves else []:
                        if getattr(x, "ok", False) and not any(x in y.after and not y.done.is_set() for y in launches):
                            shutil.rmtree(x.dir / "saves", ignore_errors=True)
                    total += len(rows)
                    failed += f
                refresh()
        except KeyboardInterrupt:
            # The launches under way are killed, the rest never start: the report covers what finished.
            signal.signal(signal.SIGINT, signal.SIG_IGN)
            STOP.set()
            for fut in futs:
                fut.cancel()
            for p in list(CHILDREN):
                kill(p)
            refresh(stop=True)
            print(color("Interrupted", 31))
    walls = json.loads(walls_file.read_text()) if walls_file.exists() else {}
    walls = last_noted(walls, {keys[l.idx]: round(l.wall, 1) for l in ran}, 3000)
    tmp = walls_file.with_suffix(f".{os.getpid()}")
    tmp.write_text(json.dumps(walls))
    tmp.replace(walls_file)
    twalls = json.loads(tests_file.read_text()) if tests_file.exists() else {}
    seen_walls.update({f"{env} *": round(sorted(ws)[len(ws) // 2], 2) for env, ws in overheads.items()})
    twalls = last_noted(twalls, seen_walls, 20000)
    tmp = tests_file.with_suffix(f".{os.getpid()}")
    tmp.write_text(json.dumps(twalls))
    tmp.replace(tests_file)
    if failures:
        print("\n" + " FAILURES ".center(WIDTH, "="))
        for head, lines in failures:
            print(f" {head} ".center(WIDTH, "_"))
            print("\n".join(lines))
    if warnings:
        print("\n" + " warnings ".center(WIDTH, "="))
        for window, (states, of) in warnings.items():
            more = f" and {len(states) - 1} more" if len(states) > 1 else ""
            print(f"{color('WARNING', 33)} uneven paddings of {window}: {max(states, key=len)}{more} ({', '.join(of)})")
        print("Make them even or put `// allow-padding: .class why` into the tale's header")
    whys = {}
    for col, sk in skips.items():
        for why in sk.values():
            whys[(col if multi else "", why)] = whys.get((col if multi else "", why), 0) + 1
    if whys and args.verbose > 1:
        print("\n" + " skipped ".center(WIDTH, "="))
        print("\n".join(f"[{n}] " + (f"{col}: " if col else "") + why for (col, why), n in whys.items()))
    if len(cols) > 1 and not auto:
        matrix(cols, results)
    (runs / stamp).mkdir(parents=True, exist_ok=True)
    (runs / stamp / "mods.lock").write_text(json.dumps(
        [{"col": l.col, "env": l.env, "files": [label(f) for f in l.files],
          "snapshot": l.snapshot, "mods": [e.lock() for e in l.entries]}
         for l in launches] + passed_lock, indent=1))
    (runs / stamp / "statuses.json").write_text(json.dumps(results, indent=0, sort_keys=True))
    (runs / stamp / "skips.json").write_text(json.dumps(skips, indent=0, sort_keys=True))
    (runs / stamp / "notrun.json").write_text(json.dumps(notrun, indent=0, sort_keys=True))
    if auto:
        tales = {label(f.resolve()): f.resolve() for f in args.files}
        for col, r in results.items():
            remember(col, [(tales[lab], n) for lab, n in (k.split("::", 1) for k in r)])
    counts = [v for r in results.values() for v in r.values()]
    summary = [f"{counts.count('PASS')} passed", f"{reused} cached" if reused else "",
               f"{counts.count('FAIL')} failed" if "FAIL" in counts else "",
               f"{counts.count('ERROR')} error{'s' * (counts.count('ERROR') > 1)}" if "ERROR" in counts else "",
               f"{len(crashed)} launch{'es' * (len(crashed) > 1)} crashed" if crashed else "",
               f"{counts.count('SKIP')} skipped" if "SKIP" in counts else "",
               f"{counts.count('XFAIL')} xfailed" if "XFAIL" in counts else "",
               f"{counts.count('XPASS')} xpassed" if "XPASS" in counts else "",
               f"{len(warnings)} warning{'s' * (len(warnings) > 1)}" if warnings else ""]
    if crashed:
        print("\n" + color("\n".join(f"CRASHED {c}" for c in crashed), 31))
    bar = f" {', '.join(x for x in summary if x)} in {time.monotonic() - t0:.0f}s ".center(WIDTH, "=")
    print("\n" + color(bar, 31 if failed else 33 if counts.count("SKIP") else 32))
    print(f"runs in {runs / stamp}")
    # Thousands of files to look at: once an hour is enough.
    pruned = WORK / "pruned"
    if not pruned.exists() or time.time() - pruned.stat().st_mtime > 3600:
        pruned.touch()
        # Snapshots of mod builds since changed are never loaded again: drop those unused for 2 days
        # (~0.7 MB each).
        for d, days in (SNAPSHOTS, 2), (PASSED, 7):
            for old in d.glob("*"):
                if time.time() - old.stat().st_mtime > days * 86400:
                    old.unlink(missing_ok=True)
    prune_runs(runs)
    sys.exit(130 if STOP.is_set() else 1 if failed else 0)


if __name__ == "__main__":
    main()
