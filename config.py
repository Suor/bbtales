"""Where the runner finds things: defaults that work anywhere, each overridable in bbtales.toml (README, "Setup")."""
import functools, glob, os, re, subprocess, sys, time, tomllib
from pathlib import Path

HERE = Path(__file__).resolve().parent
WORK = HERE / "work"
# The repo's own file over the user's.
CONFIG = {}
for _f in (Path("~/.config/bbtales/config.toml").expanduser(), HERE / "bbtales.toml"):
    if _f.exists():
        CONFIG.update(tomllib.loads(_f.read_text()))


def _path(key, default):
    v = CONFIG.get(key)
    return Path(v).expanduser() if v else default


def steam_app(appid):
    """The install dir of a Steam app, from the libraries Steam knows of."""
    vdf = Path("~/.local/share/Steam/steamapps/libraryfolders.vdf").expanduser()
    for lib in re.findall(r'"path"\s+"([^"]+)"', vdf.read_text() if vdf.exists() else ""):
        acf = Path(lib) / f"steamapps/appmanifest_{appid}.acf"
        if acf.exists():
            return acf.parent / "common" / re.search(r'"installdir"\s+"([^"]+)"', acf.read_text())[1]
    return None


# Working copies `id@dev` builds, besides the tales' own mods and header paths; globs fine.
DEV_DIRS = [Path(p) for d in CONFIG.get("dev", []) for p in sorted(glob.glob(os.path.expanduser(d)))]
# Collected third-party zips with their indices: the store, besides mods/.
SOURCES = _path("sources", WORK / "sources")
# modern-bb-engine on branch bbtales: the checkout engine/ (bbtales's binaries) builds against.
ENGINE = _path("engine", HERE / "engine/modern-bb-engine")
FORK = "https://github.com/Suor/modern-bb-engine"
# The engine's binaries: rebuilt from ENGINE when stale, unless `bin` points elsewhere.
BIN_DIR = _path("bin", ENGINE / "target/release")
GAME_DATA = _path("game_data", (steam_app(365360) or Path("~/.local/share/Steam/steamapps/common/Battle Brothers")
                                .expanduser()) / "data")


def engine_bin(name, *features):
    """A binary of engine/."""
    return built(HERE / "engine", name, "--bin", name, *[a for f in features for a in ("--features", f)])


@functools.cache
def _sources_mtime():
    newest = 0
    for root in (ENGINE, HERE / "engine"):
        for dp, dirs, files in os.walk(root):
            dirs[:] = [d for d in dirs if d not in ("target", "node_modules", ".git")]
            newest = max([newest] + [os.lstat(os.path.join(dp, f)).st_mtime for f in files])
    return newest


def built(crate, out, *args):
    """BIN_DIR/out, rebuilt by `cargo build --release` of a crate under engine/ when older than the sources."""
    path = BIN_DIR / out
    if BIN_DIR != ENGINE / "target/release":
        if not path.exists():
            sys.exit(f"bbtales: no {path} in the config's bin")
        return path
    if not (ENGINE / "Cargo.toml").exists():
        if "engine" in CONFIG:
            sys.exit(f"bbtales: no engine checkout at {ENGINE}, the config's `engine`")
        print(f"Cloning the engine into {ENGINE} ...", flush=True)
        if subprocess.run(["git", "clone", "-b", "bbtales", "--recurse-submodules", FORK, ENGINE]).returncode:
            sys.exit("bbtales: cloning the engine failed")
    # Any other cargo build puts its own variant here: `cargo test` one without the features asked for
    ours = path.with_name(out + ".bbtales")
    def variant():
        st = path.stat()
        return f"{st.st_ino} {st.st_mtime_ns} {' '.join(args)}"
    if path.exists() and path.stat().st_mtime >= _sources_mtime() \
            and ours.exists() and ours.read_text() == variant():
        return path
    print(f"Rebuilding {out} ...", end=" ", flush=True)
    t0 = time.monotonic()
    link = HERE / "engine/modern-bb-engine"
    if link != ENGINE and (not link.is_symlink() or os.readlink(link) != str(ENGINE)):
        link.unlink(missing_ok=True)
        link.symlink_to(ENGINE)
    # Run from the engine checkout for its .cargo/config.toml (CEF_PATH, cmake's policy) and toolchain;
    # its target dir shares the engine's dependencies and CEF download.
    env = dict(os.environ, RUSTC_BOOTSTRAP="1", CARGO_TARGET_DIR=str(ENGINE / "target"))
    p = subprocess.run(["cargo", "build", "--release", "--manifest-path", crate / "Cargo.toml", *args],
                       cwd=ENGINE, env=env, capture_output=True, text=True)
    if p.returncode:
        sys.exit(f"FAILED\n{p.stderr}")
    path.touch()  # cargo leaves a binary its sources' edits don't change as it was
    ours.write_text(variant())
    print(f"OK, {time.monotonic() - t0:.0f}s", flush=True)
    return path
