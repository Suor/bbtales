"""Tests passed before aren't run again till something they depend on changes.
Run: python3 -m pytest test_cache.py"""
import re, subprocess, sys, textwrap
from pathlib import Path

import pytest

import bbtales

CMD = [sys.executable, Path(bbtales.__file__).parent / "bbtales.py", "--env", "code", "-j", "1"]
FRESH = """\
    // mode: campaign seed=one
    // mods: mod_x
    test("good", @(t) t.eq(::X, 1));
    test("bad", @(t) t.eq(::X, 2));
    """
SHARED = FRESH.replace("seed=one", "seed=one fresh=0")
HANGS = """\
    // mode: campaign seed=two
    test("hangs", function (t) { while (true) yield t.frames(1); });
    """


def tale(dir, text, x=1, name="tale_x.nut"):
    preload = dir / "mod_x/scripts/!mods_preload"
    preload.mkdir(parents=True, exist_ok=True)
    (preload / "mod_x.nut").write_text(f"::X <- {x};\n")
    (dir / name).write_text(textwrap.dedent(text))


def run(dir, *args):
    """({test: status}, the tests really run) of a run."""
    out = subprocess.run([*CMD, "-v", *args], cwd=dir, capture_output=True, text=True).stdout
    [run] = re.findall(r"^runs in (\S+)", out, re.M)
    began = [n for log in sorted(Path(run).glob("*/events.log"))
             for n in re.findall(r"BBTALES_BEGIN \S+?::(.+?) @", log.read_text())]
    return dict(re.findall(r"^x::(\w+) (\w+)", out, re.M)), began


def test_only_failed_run_again(tmp_path):
    tale(tmp_path, FRESH)
    both = {"good": "PASSED", "bad": "FAILED"}
    assert run(tmp_path) == (both, ["good", "bad"])
    assert run(tmp_path) == (both, ["bad"])
    assert run(tmp_path, "-k", "good") == ({"good": "PASSED"}, [])
    assert run(tmp_path, "--no-cache") == (both, ["good", "bad"])


@pytest.mark.parametrize("env", ["code", "engine"])
def test_a_changed_mod_runs_all(tmp_path, env):
    tale(tmp_path, FRESH)
    run(tmp_path, "--env", env)
    tale(tmp_path, FRESH, x=2)
    assert run(tmp_path, "--env", env) == ({"good": "FAILED", "bad": "PASSED"}, ["good", "bad"])
    assert run(tmp_path, "--env", env) == ({"good": "FAILED", "bad": "PASSED"}, ["good"])


def test_a_shared_campaign_runs_whole(tmp_path):
    tale(tmp_path, SHARED)
    run(tmp_path)
    assert run(tmp_path) == ({"good": "PASSED", "bad": "FAILED"}, ["good", "bad"])


def test_a_killed_run_keeps_what_passed(tmp_path):
    tale(tmp_path, FRESH.replace("t.eq(::X, 2)", "t.eq(::X, 1)"))
    tale(tmp_path, HANGS, name="tale_y.nut")
    p = subprocess.Popen([*CMD, "-v"], cwd=tmp_path, stdout=subprocess.PIPE, text=True)
    for line in p.stdout:
        if line.startswith("x::bad"):
            break
    # The first launch's passes are kept by the time the next one runs
    for log in iter(lambda: list((bbtales.WORK / "runs").glob(f"*-{p.pid}/2/events.log")), None):
        if log and log[0].read_text(errors="replace").count("BBTALES_BEGIN"):
            break
    p.kill()
    p.wait()
    assert run(tmp_path, "tale_x.nut") == ({"good": "PASSED", "bad": "PASSED"}, [])
