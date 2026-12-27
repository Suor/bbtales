"""Tale headers: `// matrix:` expanded as tox's, continuation lines, lines of factors.
Run: python3 -m pytest test_matrix.py"""
import os
import textwrap
from pathlib import Path

import pytest

import bbtales
from bbtales import Tale, expand, head, header, tale_columns


def tale(tmp_path, text):
    f = tmp_path / "tale_x.nut"
    f.write_text(textwrap.dedent(text))
    return f


def test_expand():
    assert expand("{code,engine}-{vanilla, legends}, ui-reforged x") == [
        "code-vanilla", "code-legends", "engine-vanilla", "engine-legends", "ui-reforged", "x"]


def test_matrix(tmp_path):
    f = tale(tmp_path, """\
        // matrix: {code,engine}-{vanilla,legends}
        //       ui-legends
        test("t", @(t) null);
        """)
    assert [(t.factors, sorted(t.envs)) for t in tale_columns(f)] == [
        (("vanilla",), ["code", "engine"]), (("legends",), ["code", "engine", "ui"])]
    assert [bbtales.stem(t) for t in tale_columns(f)] == ["x[vanilla]", "x[legends]"]


def test_no_matrix(tmp_path):
    f = tale(tmp_path, "// mods: a b\n")
    assert [(t.factors, t.envs) for t in tale_columns(f)] == [((), frozenset(bbtales.ENVS))]


def test_factor_lines(tmp_path):
    f = tale(tmp_path, """\
        // mode: campaign seed=s
        //       legends: origin=scenario.y
        // matrix: vanilla, reforged, legends
        // mods: a@dev b
        //       legends: mod_legends==19.4.23
        //       vanilla,reforged: c
        //   d
        // Legends: a plain comment, not a header line
        //   e
        // needs: worldgen

        // mods: f
        //   g
        test("t", @(t) null);
        // mods: h
        """)
    vanilla, reforged, legends = tale_columns(f)
    assert [header(t)[4] for t in (vanilla, legends)] == [
        ("a@dev", "b", "c", "d", "f", "g"), ("a@dev", "b", "mod_legends==19.4.23", "d", "f", "g")]
    assert [header(t)[:3] for t in (vanilla, legends)] == [
        ("campaign", "s", "scenario.early_access"), ("campaign", "s", "scenario.y")]
    assert head(f, "mods") == ["a@dev b", "d", "f", "g"]
    assert bbtales.needs(legends) == ["worldgen"]
    assert bbtales.factor_mod_ids(f) == {"mod_legends", "c"}


def test_unknown_factor(tmp_path):
    f = tale(tmp_path, """\
        // matrix: code-vanilla, legends
        // mods: a
        //       code: b
        """)
    with pytest.raises(SystemExit, match="'code' is no user factor"):
        header(tale_columns(f)[0])


def test_overrides_not_added():
    specs = ("a", "mod_legends==19.4.23")
    over = bbtales.store.parse_specs(["mod_legends==19.5", "z"])
    assert bbtales.apply_overrides(specs, over, {"mod_legends"}) == ("a", "mod_legends==19.5", "z")
    assert bbtales.apply_overrides(("a",), over, {"mod_legends"}) == ("a", "z")


def test_tale_keys(tmp_path):
    f = tale(tmp_path, "// matrix: a, b\n")
    a, b = tale_columns(f)
    assert (a == b, a == Tale(f, factors=("a",)), len({a, b, Tale(f, factors=("a",))})) == (False, True, 2)
    assert (a.resolve().factors, type(a.parent)) == (("a",), type(f))


def test_stages(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(bbtales.CODETEST))
    f = tale(tmp_path, """\
        // stages: old -> dev
        // matrix: a, b
        // mods: m@dev
        //       old-a: m==1
        //       old: n
        stage("old", function () {
            test("make", @(t) null);
        });
        test("check", @(t) null);
        stage("dev", function () {
            test("also check", @(t) null);
        });
        """)
    cols = tale_columns(f)
    assert [(t.factors, t.stages) for t in cols] == [
        (("a", "old"), ("old", "dev")), (("a", "dev"), ("old", "dev")),
        (("b", "old"), ("old", "dev")), (("b", "dev"), ("old", "dev"))]
    assert [header(t)[4] for t in cols] == [("m@dev", "m==1", "n"), ("m@dev",), ("m@dev", "n"), ("m@dev",)]
    assert [bbtales.test_names(t) for t in cols] == [["make"], ["check", "also check"]] * 2
    assert [bbtales.needs(t) for t in cols[:2]] == [["saves"], ["saves"]]


def test_many_tales(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(bbtales.CODETEST))
    files = []
    for i in range(300):
        files.append(tmp_path / f"tale_{i}.nut")
        files[-1].write_text(f'test("t{i}", @(t) null);\n')
    bbtales.collect_names(files)
    assert [bbtales.test_names(f) for f in files] == [[f"t{i}"] for i in range(300)]


def test_run_langs(tmp_path):
    any_, ru = tmp_path / "tale_any.nut", tmp_path / "tale_ru.nut"
    any_.write_text("// mode: menu\n")
    ru.write_text("// mode: menu\n// langs: ru de\n")
    runs = [["en"], ["ru"], ["en", "de"], ["en", "fr"]]
    assert [bbtales.langs_in(any_, r) for r in runs] == runs
    assert [bbtales.langs_in(ru, r) for r in runs] == [["ru"], ["ru"], ["de"], ["ru"]]


def test_names_by_lang(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(bbtales.CODETEST))
    f = Tale(tale(tmp_path, """\
        test("any", @(t) null);
        if (::Tales.Lang == "en") test("en only", @(t) null);
        """))
    bbtales.collect_names([f.in_lang("en"), f.in_lang("ru")])
    assert [bbtales.test_names(f.in_lang(l)) for l in ["en", "ru"]] == [["any", "en only"], ["any"]]


@pytest.mark.parametrize("line", ["old", "old -> old", "old -> code", "old -> a b"])
def test_bad_stages(tmp_path, line):
    f = tale(tmp_path, f"// stages: {line}\n")
    with pytest.raises(SystemExit, match="stages: one line"):
        tale_columns(f)


def test_prune_runs_spares_running(tmp_path):
    names = [f"20260101-0000{i:02}-{pid}" for i, pid in
             enumerate([os.getpid(), 99999999] + [99999999] * 20)]
    for name in names:
        (tmp_path / name).mkdir()
        os.utime(tmp_path / name, (0, 0))
    bbtales.prune_runs(tmp_path, 20)
    assert sorted(p.name for p in tmp_path.iterdir()) == [names[0]] + names[2:]


def test_short_paths():
    here = Path.cwd()
    assert bbtales.short(f"{here.as_posix()}/work/a.png, {here / 'work/b.png'}") == f"work/a.png, {Path('work/b.png')}"
    assert bbtales.short(r"at /mods/x/tales/tale_x.nut : 3, C:/mods/x/tale_y.nut, C:\bb\mods\x\tale_z.nut:4") == \
        "at tale_x.nut : 3, tale_y.nut, tale_z.nut:4"
