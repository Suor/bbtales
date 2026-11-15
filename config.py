"""Where the runner finds the user's trees: each path overridable by its env var."""
import functools, os, subprocess, sys, time
from pathlib import Path


def _path(var, default):
    return Path(os.environ.get(var, default)).expanduser()


HERE = Path(__file__).resolve().parent
WORK = HERE / "work"
BBM = _path("BBTALES_BBM", "~/projects/bbm")
# The user's mods: <mod>/Makefile builds one, <mod>/tales/ holds its tests (tale_*.nut).
MODS = _path("BBTALES_MODS", BBM / "mods")
STDLIB = _path("BBTALES_STDLIB", BBM / "stdlib")
# Built from these working copies with @dev, besides the dirs of MODS.
DEV_DIRS = [STDLIB, _path("BBTALES_ROSETTA", BBM / "rosetta")]
# Collected third-party zips with their indices (the store).
SOURCES = _path("BBTALES_SOURCES", BBM / "service/sources")
# modern-bb-engine on branch bbtales: the checkout engine/ (bbtales's binaries) builds against.
ENGINE = _path("BBTALES_ENGINE", BBM / "3rdparty/modern-bb-engine")
# The engine's binaries: rebuilt from ENGINE when stale, unless BBTALES_BIN points elsewhere.
BIN_DIR = _path("BBTALES_BIN", ENGINE / "target/release")
GAME_DATA = _path("BBTALES_GAME_DATA", "~/.local/share/Steam/steamapps/common/Battle Brothers/data")
# coverage.json and report.html: what the runner found in the user's mods.
COVERAGE = _path("BBTALES_COVERAGE", MODS / "_scripts/coverage")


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
            sys.exit(f"bbtales: no {path} in BBTALES_BIN")
        return path
    if path.exists() and path.stat().st_mtime >= _sources_mtime():
        return path
    print(f"Rebuilding {out} ...", end=" ", flush=True)
    t0 = time.monotonic()
    link = HERE / "engine/modern-bb-engine"
    if not link.is_symlink() or os.readlink(link) != str(ENGINE):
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
    print(f"OK, {time.monotonic() - t0:.0f}s", flush=True)
    return path
