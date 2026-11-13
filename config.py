"""Where the runner finds the user's trees: each path overridable by its env var."""
import os, subprocess, sys
from pathlib import Path


def _path(var, default):
    return Path(os.environ.get(var, default)).expanduser()


HERE = Path(__file__).resolve().parent
WORK = HERE / "work"
BBM = _path("BBTEST_BBM", "~/projects/bbm")
# The user's mods: <mod>/Makefile builds one, <mod>/tales/ holds its tests (tale_*.nut).
MODS = _path("BBTEST_MODS", BBM / "mods")
STDLIB = _path("BBTEST_STDLIB", BBM / "stdlib")
# Built from these working copies with @dev, besides the dirs of MODS.
DEV_DIRS = [STDLIB, _path("BBTEST_ROSETTA", BBM / "rosetta")]
# Collected third-party zips with their indices (the store).
SOURCES = _path("BBTEST_SOURCES", BBM / "service/sources")
# modern-bb-engine on branch bbtest: the checkout engine/ (bbtest's binaries) builds against.
ENGINE = _path("BBTEST_ENGINE", BBM / "3rdparty/modern-bb-engine")
GAME_DATA = _path("BBTEST_GAME_DATA", "~/.local/share/Steam/steamapps/common/Battle Brothers/data")
# coverage.json and report.html: what the runner found in the user's mods.
COVERAGE = _path("BBTEST_COVERAGE", MODS / "_scripts/coverage")


def engine_bin(name, *features):
    """A binary of engine/, rebuilt by cargo when its or the engine's sources changed."""
    crate = HERE / "engine"
    link = crate / "modern-bb-engine"
    if not link.is_symlink() or os.readlink(link) != str(ENGINE):
        link.unlink(missing_ok=True)
        link.symlink_to(ENGINE)
    # Run from the engine checkout for its .cargo/config.toml (CEF_PATH, cmake's policy) and toolchain;
    # its target dir shares the engine's dependencies and CEF download.
    target = ENGINE / "target"
    env = dict(os.environ, RUSTC_BOOTSTRAP="1", CARGO_TARGET_DIR=str(target))
    p = subprocess.run(["cargo", "build", "--release", "--manifest-path", crate / "Cargo.toml", "--bin", name,
                        *[a for f in features for a in ("--features", f)]],
                       cwd=ENGINE, env=env, capture_output=True, text=True)
    if p.returncode:
        sys.exit(p.stderr)
    return target / "release" / name
