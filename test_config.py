"""link(): what bbtales mounts stays the game's file, on Windows without symlinks too.
Run: python3 -m pytest test_config.py"""
from config import link, linked


def test_link_file(tmp_path):
    src, dst = tmp_path / "src.dat", tmp_path / "dst.dat"
    src.write_text("one")
    link(dst, src)
    assert (linked(dst, src), dst.read_text()) == (True, "one")


def test_link_dir(tmp_path):
    src, dst = tmp_path / "src", tmp_path / "dst"
    src.mkdir()
    (src / "a").write_text("one")
    link(dst, src)
    assert (linked(dst, src), (dst / "a").read_text()) == (True, "one")
    dst.unlink()
    assert (src / "a").read_text() == "one"


def test_link_to_another(tmp_path):
    a, b, dst = tmp_path / "a", tmp_path / "b", tmp_path / "dst"
    a.write_text("one")
    b.write_text("other")
    link(dst, a)
    assert linked(dst, b) is False
    link(dst, b)
    assert (dst.read_text(), a.read_text()) == ("other", "one")


def test_file_replaced(tmp_path):
    """Steam updates a file by a new one in its place."""
    src, dst, new = tmp_path / "src", tmp_path / "dst", tmp_path / "new"
    src.write_text("one")
    link(dst, src)
    new.write_text("newer")
    new.replace(src)
    if not linked(dst, src):
        link(dst, src)
    assert dst.read_text() == "newer"
