"""`// mods: installed`: a tale runs on the game's data dir as is. Needs the engine.
Run: python3 -m pytest test_installed.py"""
import subprocess, sys, textwrap, zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest

import bbtales

HERE = Path(bbtales.__file__).parent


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
    return subprocess.run([sys.executable, HERE / "bbtales.py", "--data", data, "tale_x.nut"],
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


def test_runs_at_once_link_the_same_dir(tmp_path, monkeypatch):
    """`bb.py health` starts the engine and the original together, right after the mods have changed."""
    data = tmp_path / "data"
    data.mkdir()
    names = [f"{i}.zip" for i in range(200)]
    for n in names:
        (data / n).write_text(n)
    monkeypatch.setattr(bbtales, "GAME_DATA", data)
    with ThreadPoolExecutor(4) as pool:
        for part in (names, names[:100], names[100:]) * 5:
            dirs = [f.result() for f in [pool.submit(bbtales.shadow_data, part) for _ in range(4)]]
            assert sorted(p.name for p in dirs[0].iterdir()) == sorted(part)
