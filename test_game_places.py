"""Launches of the original game take places of their own. Run: python3 -m pytest test_game_places.py"""
import os, subprocess

import pytest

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


@pytest.mark.skipif(bbtales.WINDOWS or not (bbtales.PROTON / "files/bin/wineserver").exists(), reason="no Proton")
def test_wine_left_in_a_place_is_stopped(tmp_path):
    prefix = tmp_path / "pfx/pfx"
    prefix.mkdir(parents=True)
    env = {**os.environ, "WINEPREFIX": str(prefix)}
    wineserver = bbtales.PROTON / "files/bin/wineserver"
    subprocess.run([wineserver, "-p"], env=env, check=True)  # as after a killed bbtales: it stays up on its own
    bbtales.stop_wine(tmp_path)
    assert subprocess.run([wineserver, "-w"], env=env, timeout=5).returncode == 0
