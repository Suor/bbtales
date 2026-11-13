"""Where the runner finds the user's trees: each path overridable by its env var."""
import os
from pathlib import Path


def _path(var, default):
    return Path(os.environ.get(var, default)).expanduser()


HERE = Path(__file__).resolve().parent
WORK = HERE / "work"
BBM = _path("BBTEST_BBM", "~/projects/bbm")
# The user's mods: <mod>/Makefile builds one, <mod>/scenarios/ holds its tests.
MODS = _path("BBTEST_MODS", BBM / "mods")
STDLIB = _path("BBTEST_STDLIB", BBM / "stdlib")
# Built from these working copies with @dev, besides the dirs of MODS.
DEV_DIRS = [STDLIB, _path("BBTEST_ROSETTA", BBM / "rosetta")]
# Collected third-party zips with their indices (the store).
SOURCES = _path("BBTEST_SOURCES", BBM / "service/sources")
# modern-bb-engine on branch bbtest: the bbtest, bbtest_ui and bbtest_js examples.
ENGINE = _path("BBTEST_ENGINE", BBM / "3rdparty/modern-bb-engine")
GAME_DATA = _path("BBTEST_GAME_DATA", "~/.local/share/Steam/steamapps/common/Battle Brothers/data")
# coverage.json and report.html: what the runner found in the user's mods.
COVERAGE = _path("BBTEST_COVERAGE", MODS / "_scripts/coverage")
