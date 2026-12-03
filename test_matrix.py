"""Tale headers: `// matrix:` expanded as tox's, continuation lines, lines of factors.
Run: python3 -m pytest test_matrix.py"""
import textwrap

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
