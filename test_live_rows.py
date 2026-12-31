"""The tests of a launch under way show as they end. Run: python3 -m pytest test_live_rows.py"""
import bbtales


def test_each_test_shows_once_it_ends(tmp_path):
    launch = bbtales.Launch(1, "campaign", "s", "o", False, [], [tmp_path / "tale_a.nut"], None, tmp_path)
    (tmp_path / "tale_a.nut").write_text("")
    shown = lambda: [(r[1], r[2]) for r in bbtales.live_rows(launch, 0)]
    assert shown() == []
    with open(tmp_path / "events.log", "w") as log:
        def write(text):
            log.write(text)
            log.flush()
        write("ROW info SQ BBTALES_BEGIN a::one @ wall=1\n")
        assert shown() == []
        write("ROW info SQ BBTALES_END a::one PASS fra")
        assert shown() == []
        write("mes=1 @ wall=2\nROW info SQ BBTALES_BEGIN a::two @ wall=3\n")
        assert shown() == [("one", "PASS")]
        assert shown() == [("one", "PASS")]
        write("ROW info SQ BBTALES_END a::two FAIL frames=1 @ wall=4\n")
        assert shown() == [("one", "PASS"), ("two", "FAIL")]
