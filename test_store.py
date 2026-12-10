"""The mod store. Run: python3 -m pytest test_store.py"""
import store


def test_dev_copy_quoted_mod_name(tmp_path):
    (tmp_path / "scripts/!mods_preload").mkdir(parents=True)
    (tmp_path / "scripts/!mods_preload/mod_x.nut").write_text('::mods_registerMod("mod_x", 1.0, "X");')
    (tmp_path / "Makefile").write_text('MOD_NAME = "x_FIXED"\n')
    assert store.dev_copy(tmp_path) == ("mod_x", tmp_path, "mod_x_FIXED", "1")
