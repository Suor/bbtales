"""--env app: t.shot has the page as it is, over the map. Needs the game.
Run: python3 -m pytest test_shot.py"""
import re, subprocess, sys, textwrap
from pathlib import Path

from PIL import Image

import bbtales

HERE = Path(bbtales.__file__).parent

# Uncapped, a frame is over long before the page paints.
TALE = """\
    // mode: campaign seed=bbtest-battle
    test("shots", function (t) {
        t.js("$('body').append('<div id=\\"shot\\" style=\\"position: absolute; top: 100px;"
            + " left: 100px; width: 200px; height: 200px; z-index: 99999\\"></div>').length");
        for (local i = 0; i < 20; i++) {
            t.js("$('#shot').css('background-color', 'rgb(" + i * 10 + ", 0, 0)').length");
            yield t.frames(1);
            t.shot("frame_" + i);
        }
    });
    """


def test_the_page_is_as_the_last_frame_left_it(tmp_path):
    (tmp_path / "tale_x.nut").write_text(textwrap.dedent(TALE))
    p = subprocess.run([sys.executable, HERE / "bbtales.py", "--env", "app", "tale_x.nut"],
                       cwd=tmp_path, capture_output=True, text=True)
    assert p.returncode == 0, p.stdout + p.stderr
    [logs] = Path(re.search(r"runs in (\S+)", p.stdout)[1]).glob("*/logs")
    shots = [Image.open(logs / f"frame_{i}.png").convert("RGB") for i in range(20)]
    assert [s.getpixel((200, 200)) for s in shots] == [(i * 10, 0, 0) for i in range(20)]
    # No mark of the wait's left in the corner, and the map is under the page
    assert len({s.getpixel((1, 1)) for s in shots}) == 1
    assert len(shots[0].crop((400, 200, 1200, 700)).getcolors(1 << 24)) > 1000
