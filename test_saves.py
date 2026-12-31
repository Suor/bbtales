"""`// saves:`: a tale loads the player's own save. Needs the engine.
Run: python3 -m pytest test_saves.py"""
import re, shutil, subprocess, sys, textwrap
from pathlib import Path

import bbtales

HERE = Path(bbtales.__file__).parent
MAKE = """\
    // mode: campaign seed=one
    beforeCampaign(@() ::Tales.Campaign.companyName <- "Old Hands");
    test("saves", function (t) {
        ::World.Assets.addMoney(777 - ::World.Assets.getMoney());
        t.save("mine");
    });
    """
LOAD = """\
    // mode: campaign seed=another
    // saves: player/mine.sav
    test("loads", function (t) {
        yield t.load("mine");
        t.eq([::World.Assets.getName(), ::World.Assets.getMoney()], ["Old Hands", 777]);
        yield t.days(0.1);
    });
    """


def run(dir, tale, *args):
    (dir / "tale_x.nut").write_text(textwrap.dedent(tale))
    return subprocess.run([sys.executable, HERE / "bbtales.py", *args, "tale_x.nut"],
                          cwd=dir, capture_output=True, text=True)


def test_loads_a_save_of_the_player(tmp_path):
    p = run(tmp_path, MAKE, "--env", "engine", "--keep-saves")
    assert p.returncode == 0, p.stdout + p.stderr
    [sav] = Path(re.search(r"runs in (\S+)", p.stdout)[1]).glob("*/saves/mine.sav")
    (tmp_path / "player").mkdir()
    shutil.copy(sav, tmp_path / "player")
    p = run(tmp_path, LOAD)
    assert p.returncode == 0, p.stdout + p.stderr


def test_a_missing_save_is_told(tmp_path):
    p = run(tmp_path, LOAD)
    assert p.stderr.strip().splitlines()[-1] == f"bbtales: {tmp_path}/tale_x.nut: no save {tmp_path}/player/mine.sav"


def test_a_missing_include_is_told(tmp_path):
    p = run(tmp_path, '// mode: menu\n// include: lib/gone.nut\ntest("x", @(t) t.ok(true));\n', "--env", "engine")
    assert p.stderr.strip().splitlines()[-1] == f"bbtales: {tmp_path}/tale_x.nut: no include {tmp_path}/lib/gone.nut"
