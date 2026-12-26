"""--speed instant fights the battle speed 1 does, draw for draw. Needs the game.
Run: python3 -m pytest test_instant.py"""
import re, subprocess, sys, textwrap
from pathlib import Path

import pytest

import bbtales
import rngdiff

HERE = Path(bbtales.__file__).parent

# Unholds fling men about: any speed-up lets the AI think before they land.
TALE = """\
    // mode: campaign seed=bbtest-battle
    test("unholds", function (t) {
        foreach (bro in ::World.getPlayerRoster().getAll()) {
            local b = bro.getBaseProperties();
            b.Hitpoints += 300; b.MeleeDefense += 30; b.MeleeSkill += 30; b.Bravery += 200;
            bro.getSkills().update();
            bro.setHitpoints(bro.getHitpointsMax());
        }
        yield t.battle({spawn = "Unhold", resources = 290, faction = "Beasts"});
        t.probe("frames", t.result.frames);
    });
    """


def fight(tmp_path, speed):
    (tmp_path / "tale_x.nut").write_text(textwrap.dedent(TALE))
    p = subprocess.run([sys.executable, HERE / "bbtales.py", "--env", "engine", "--draws",
                        "--speed", speed, "tale_x.nut"],
                       cwd=tmp_path, capture_output=True, text=True)
    assert p.returncode == 0, p.stdout + p.stderr
    run = Path(re.search(r"runs in (\S+)", p.stdout)[1])
    log = "".join(f.read_text(errors="replace") for f in run.glob("*/events.log"))
    frames, idle = re.findall(r"frames = (\d+)", log), re.search(r"(\d+) idle", log)[1]
    return rngdiff.load(run), frames, int(idle)


def test_same_battle(tmp_path):
    drawn, frames, idle = fight(tmp_path, "1")
    drawn2, frames2, idle2 = fight(tmp_path, "instant")
    assert (drawn2, frames2) == (drawn, frames)
    assert (idle, idle2 > int(frames[0]) // 2) == (0, True)


def test_frames_in_battle_are_exact(tmp_path):
    (tmp_path / "tale_x.nut").write_text(textwrap.dedent("""\
        // mode: campaign seed=bbtest-battle
        test("every frame runs", function (t) {
            local battle = t.battle({spawn = "Unhold", resources = 290, faction = "Beasts"});
            yield t.until(@() ::Tales.inBattle());
            for (local i = 0; i < 60; i++) {
                local at = ::Time.getFrame();
                yield t.frames(10);
                t.eq(::Time.getFrame() - at, 10);
            }
            yield battle;
        });
        """))
    p = subprocess.run([sys.executable, HERE / "bbtales.py", "--env", "engine", "tale_x.nut"],
                       cwd=tmp_path, capture_output=True, text=True)
    assert (p.returncode, p.stdout[-2000:] if p.returncode else "") == (0, "")


@pytest.mark.parametrize("spec, k", [("4", (4, 4)), ("combat=2", (2, 1)),
                                     ("instant", bbtales.INSTANT)])
def test_speed(spec, k):
    assert bbtales.speed(spec) == k


@pytest.mark.parametrize("spec", ["0", "inf", "fast=2"])
def test_bad_speed(spec):
    with pytest.raises(ValueError):
        bbtales.speed(spec)
