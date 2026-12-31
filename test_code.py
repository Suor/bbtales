"""The code env's script errors as the game's. Run: python3 -m pytest test_code.py"""
import re, subprocess, sys, textwrap
from pathlib import Path

HERE = Path(__file__).resolve().parent


def test_no_tests_no_launch(tmp_path):
    (tmp_path / "tale_x.nut").write_text('// mode: menu\ntest("t", @(t) null);\n')
    p = subprocess.run([sys.executable, HERE / "bbtales.py", "--env", "code", "-k", "nothing", "tale_x.nut"],
                       cwd=tmp_path, capture_output=True, text=True)
    run = Path(re.search(r"^runs in (.*)$", p.stdout, re.M)[1])
    assert sorted(d.name for d in run.iterdir() if d.is_dir()) == []


def test_deferred_errors(tmp_path):
    (tmp_path / "tale_deferred.nut").write_text(textwrap.dedent("""\
        // mode: menu
        test("arity", function (t) {
            ::Time.scheduleEvent(::TimeUnit.Real, 1, function (_a, _b) {}, null);
            yield t.frames(2);
        });
        test("throws", function (t) {
            ::Time.scheduleEvent(::TimeUnit.Real, 1, function (_a) { throw "boom"; }, null);
            yield t.frames(2);
        });
        """))
    p = subprocess.run([sys.executable, HERE / "bbtales.py", "--env", "code", "-v", "tale_deferred.nut"],
                       cwd=tmp_path, capture_output=True, text=True)
    assert re.findall(r"^(deferred::\w+) (\w+)|^   (ERROR .*)", p.stdout, re.M) == [
        ("deferred::arity", "ERROR", ""), ("deferred::throws", "ERROR", ""),
        ("", "", "ERROR [Script Error] wrong number of parameters"),
        ("", "", "ERROR SCRIPT_ERROR boom")]


def test_to_hash(tmp_path):
    # The original's own values
    (tmp_path / "tale_hash.nut").write_text(textwrap.dedent("""\
        // mode: menu
        test("hash", function (t) {
            local long = "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJ";
            t.eq(["abc", "", "a", "tactical.combat", long, "\\xe9t\\xe9", 5, -5.7, true, null]
                    .map(::toHash),
                [200823, 0, 128, -350123897, 1001279716, 68405824, 5, -5, 1, 0]);
        });
        """))
    p = subprocess.run([sys.executable, HERE / "bbtales.py", "--env", "code", "-v", "tale_hash.nut"],
                       cwd=tmp_path, capture_output=True, text=True)
    assert re.findall(r"^hash::\w+ (\w+)", p.stdout, re.M) == ["PASSED"], p.stdout


def test_stdlib_stream_starts_the_same(tmp_path):
    (tmp_path / "tale_rng.nut").write_text(textwrap.dedent("""\
        // mode: menu
        // mods: stdlib@dev
        foreach (name in ["first", "second"])
            test(name, @(t) t.eq([::std.rng.nextInt(), ::std.rng.nextInt()], [309194597, 1655174491]));
        """))
    p = subprocess.run([sys.executable, HERE / "bbtales.py", "--env", "code", "-v", "tale_rng.nut"],
                       cwd=tmp_path, capture_output=True, text=True)
    assert re.findall(r"^rng::(\w+) (\w+)", p.stdout, re.M) == [("first", "PASSED"), ("second", "PASSED")], p.stdout
