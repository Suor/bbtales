"""`// mods: installed`: a tale runs on the game's data dir as is. Needs the engine.
Run: python3 -m pytest test_installed.py"""
import subprocess, sys, textwrap, zipfile
from pathlib import Path

import pytest

import bbtales

HERE = Path(bbtales.__file__).parent
# bbtales on another data dir, its dirs of symlinks kept apart from the real one's
RUN = """\
    import sys; from pathlib import Path
    sys.path.insert(0, sys.argv[1]); data = Path(sys.argv[2]); del sys.argv[1:3]
    import bbtales; bbtales.GAME_DATA = data; shadow = bbtales.shadow_data
    bbtales.shadow_data = lambda names, name="gamedata": shadow(names, f"{data}-{name}")
    bbtales.main()
    """


def preload(id, version):
    return f'::{id} <- ::Hooks.register("{id}", "{version}", "{id}");\n'


@pytest.fixture
def data(tmp_path):
    d = tmp_path / "data"
    d.mkdir()
    for name in bbtales.lang_files("en"):
        (d / name).symlink_to(bbtales.GAME_DATA / name)
    hooks = next((HERE / "mods").glob("mod_modern_hooks-*.zip"))
    (d / hooks.name).symlink_to(hooks)
    return d


def add(data, zip, *ids):
    with zipfile.ZipFile(data / zip, "w") as z:
        for id in ids:
            z.writestr(f"scripts/!mods_preload/{id}.nut", preload(id, "1.0.0"))


def run(data, mods, expected):
    dir = data.parent
    (dir / "tale_x.nut").write_text(textwrap.dedent(f"""\
        // mode: menu
        // mods: {mods}
        test("versions", function (t) {{
            t.eq(["mod_a", "mod_b"].map(@(id) ::Hooks.getMod(id).getVersionString()), {expected});
        }});
        """))
    return subprocess.run([sys.executable, "-c", textwrap.dedent(RUN), HERE, data, "tale_x.nut"],
                          cwd=dir, capture_output=True, text=True)


def copy_of_a(data):
    pre = data.parent / "a/scripts/!mods_preload"
    pre.mkdir(parents=True)
    (pre / "mod_a.nut").write_text(preload("mod_a", "2.0.0"))


def test_installed(data):
    add(data, "mod_a.zip", "mod_a")
    add(data, "mod_b.zip", "mod_b")
    p = run(data, "installed", '["1.0.0", "1.0.0"]')
    assert p.returncode == 0, p.stdout + p.stderr


def test_a_named_mod_replaces_the_installed_one(data):
    add(data, "mod_a.zip", "mod_a")
    add(data, "mod_b.zip", "mod_b")
    copy_of_a(data)
    p = run(data, "installed mod_a@./a", '["2.0.0", "1.0.0"]')
    assert p.returncode == 0, p.stdout + p.stderr


def test_not_out_of_a_pack(data):
    add(data, "pack.zip", "mod_a", "mod_b")
    copy_of_a(data)
    p = run(data, "installed mod_a@./a", "[]")
    assert (p.returncode, p.stderr.splitlines()[-1]) == \
        (1, f"bbtales: pack.zip in {data} has other mods along with mod_a")
