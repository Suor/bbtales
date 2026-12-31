import os

import bbtales


def test_a_run_another_bbtales_has_removed(tmp_path):
    for name in ["1-0", "2-0", "3-0"]:
        (tmp_path / name).mkdir()
        os.utime(tmp_path / name, (0, 0))

    class Racing:  # the first run is gone by the time it's looked at
        def iterdir(self):
            found = list(tmp_path.iterdir())
            (tmp_path / "1-0").rmdir()
            return found

    bbtales.prune_runs(Racing(), keep=1)
    assert [p.name for p in tmp_path.iterdir()] == ["3-0"]
