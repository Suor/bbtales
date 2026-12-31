"""Launches of the original game take places of their own. Run: python3 -m pytest test_game_places.py"""
import bbtales


def test_launches_at_once_take_different_places(tmp_path, monkeypatch):
    places = [tmp_path / "game", tmp_path / "game/2"]
    monkeypatch.setattr(bbtales, "GAME_PLACES", places)
    with bbtales.game_place() as a:
        with bbtales.game_place() as b:
            assert [a, b] == places
        with bbtales.game_place() as b:  # free again
            assert b == places[1]


def test_a_launch_waits_for_a_free_place(tmp_path, monkeypatch):
    monkeypatch.setattr(bbtales, "GAME_PLACES", [tmp_path / "game"])
    first = bbtales.game_place()
    first.__enter__()
    monkeypatch.setattr(bbtales.time, "sleep", lambda _: first.__exit__(None, None, None))
    with bbtales.game_place() as place:
        assert place == tmp_path / "game"
