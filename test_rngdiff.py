"""rngdiff.py compares a draw's bounds as the original has them, in 32 bits."""
import rngdiff


def run(*draws):
    return {"rng": [], "draws": [(n, what, "site") for n, what in draws]}


def test_bounds_past_32_bits_are_the_same_draw(capsys):
    engine = run((1, "1,99999999999=217063261"), (1, "seed -21475336542993"), (2, "0,2=2"))
    game = run((1, "1,1215752191=217063261"), (1, "seed -500062993"), (2, "0,2=2"))
    assert rngdiff.compare("t", engine, game) == (True, None)


def test_another_draw_is_told(capsys):
    assert rngdiff.compare("t", run((1, "1,100=5"), (2, "1,100=7")), run((1, "1,100=5"), (2, "1,100=8"))) == (False, 2)
