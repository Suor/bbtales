"""Windows with uneven paddings are warned of. Needs the game's data.
Run: python3 -m pytest test_paddings.py"""
import re, subprocess, sys, textwrap
from pathlib import Path

import bbtales

HERE = Path(bbtales.__file__).parent

# A black button stands in a gray window, its margins are the paddings
TALE = """\
    // mode: menu
    // needs: ui
    %s
    test("a window", function (t) {
        t.js("$('body').append('<div class=\\"popup-dialog my-popup\\" style=\\"position: absolute;"
            + " top: 0; left: 0; background: %s\\"><div style=\\"width: 400px; height: 20px;"
            + " margin: %s; background: black\\"></div></div>').length");
        yield t.frames(10);
        t.js("$('.my-popup').remove().length");
    });
    """


def run(tmp_path, margin, header="", background="gray"):
    """The warnings and the last line of a run."""
    (tmp_path / "tale_x.nut").write_text(textwrap.dedent(TALE) % (header, background, margin))
    p = subprocess.run([sys.executable, HERE / "bbtales.py", "--env", "ui", "tale_x.nut"],
                       cwd=tmp_path, capture_output=True, text=True)
    assert p.returncode == 0, p.stdout + p.stderr
    warnings = re.findall(r"^WARNING (.*)$", p.stdout, re.M)
    return warnings, re.search(r"=+ (.*) in \d+s =+", p.stdout)[1]


def test_one_pixel_is_enough(tmp_path):
    assert run(tmp_path, "22px 21px 22px 22px") == (
        ["uneven paddings of .my-popup: top 22, right 21, bottom 22, left 22 (x)"],
        "1 passed, 1 warning")


def test_even_ones(tmp_path):
    assert run(tmp_path, "22px") == ([], "1 passed")


def test_a_middle_one_stands_at_no_side(tmp_path):
    assert run(tmp_path, "22px 40px") == ([], "1 passed")
    assert run(tmp_path, "22px 12px") == (
        ["uneven paddings of .my-popup: top 22, right 12, bottom 22, left 12 (x)"],
        "1 passed, 1 warning")


def test_metal_of_the_games_frame_is_not_a_padding(tmp_path):
    # 420x300 px, the metal ends at 8 px from the top and 7 px from the bottom
    frame = "url(coui://gfx/ui/skin/popup_background_600x300.png) 0 0 / 100% 100%"
    assert run(tmp_path, "148px 10px 132px 10px", background=frame) == (
        ["uneven paddings of .my-popup: top 140, right 9, bottom 125, left 9 (x)"],
        "1 passed, 1 warning")


def test_allowed(tmp_path):
    assert run(tmp_path, "22px 21px 22px 22px",
               "// allow-padding: .my-popup  as in vanilla") == ([], "1 passed")
