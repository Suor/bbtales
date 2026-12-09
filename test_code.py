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
        ("", "", "ERROR [Error Script] Error wrong number of parameters"),
        ("", "", "ERROR SCRIPT_ERROR boom")]
