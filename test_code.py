"""The code env's script errors as the game's. Run: python3 -m pytest test_code.py"""
import re, subprocess, sys, textwrap
from pathlib import Path

HERE = Path(__file__).resolve().parent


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
