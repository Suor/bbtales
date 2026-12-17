"""The mod store. Run: python3 -m pytest test_store.py"""
import store


def test_dev_copy_quoted_mod_name(tmp_path):
    (tmp_path / "scripts/!mods_preload").mkdir(parents=True)
    (tmp_path / "scripts/!mods_preload/mod_x.nut").write_text('::mods_registerMod("mod_x", 1.0, "X");')
    (tmp_path / "Makefile").write_text('MOD_NAME = "x_FIXED"\n')
    assert store.dev_copy(tmp_path) == ("mod_x", tmp_path, "mod_x_FIXED", "1")


def mod_zip(path, id, version):
    import zipfile
    with zipfile.ZipFile(path, "w") as z:
        z.writestr(f"scripts/!mods_preload/{id}.nut", f'::Hooks.register("{id}", "{version}", "X").require("mod_msu >= 1.2");')
    return path


def test_zip_spec(tmp_path):
    z = mod_zip(tmp_path / "zz_x_1.0.zip", "mod_x", "1.0.3")
    s = store.Spec("mod_x@./zz_x_1.0.zip", tmp_path)
    assert (s.id, s.source, s.path, s.text) == ("mod_x", "zip", z, f"mod_x@{z}")
    e = store.pick(None, s)
    assert (e.id, e.version, e.name, e.path, e.reqs) == \
           ("mod_x", "1.0.3", "zz_x_1.0.zip", z, [["mod_msu", ">=1.2"], ["mod_modern_hooks", ""]])


def test_zip_spec_wrong_id(tmp_path):
    mod_zip(tmp_path / "x.zip", "mod_x", "1.0")
    try:
        store.pick(None, store.Spec("mod_y@./x.zip", tmp_path))
    except store.SpecError as err:
        assert str(err) == f"mod_y@{tmp_path / 'x.zip'}: the zip registers mod_x, not mod_y"
    else:
        raise AssertionError("no SpecError")


def test_zip_lock(tmp_path):
    z = mod_zip(tmp_path / "x.zip", "mod_x", "1.0")
    lock = store.pick(None, store.Spec("mod_x@./x.zip", tmp_path)).lock()
    assert lock == {"id": "mod_x", "variant": None, "version": "1.0", "source": "zip", "sha256": store.sha256(z),
                    "file": "x.zip", "path": str(z)}
    assert store.zip_entry(lock["id"], z, lock["sha256"]).sha == lock["sha256"]
    mod_zip(z, "mod_x", "1.1")
    try:
        store.zip_entry(lock["id"], z, lock["sha256"])
    except store.SpecError as err:
        assert str(err) == f"--lock: {z} has changed since, its sha256 isn't {lock['sha256']}"
    else:
        raise AssertionError("no SpecError")


def test_registry_requires_own_version(tmp_path, monkeypatch):
    monkeypatch.setitem(store.REGISTRY.setdefault("mods", {}), "mod_x",
                        {"requires": ["mod_x_assets <={version}", "mod_y if <1.0"]})
    mod_zip(tmp_path / "x.zip", "mod_x", "1.0.3")
    e = store.pick(None, store.Spec("mod_x@./x.zip", tmp_path))
    assert store.extra_reqs(e) == [["mod_x_assets", "<=1.0.3"]]


def dev_mod(d, makefile):
    (d / "scripts/!mods_preload").mkdir(parents=True)
    (d / "scripts/!mods_preload/mod_x.nut").write_text('::Hooks.register("mod_x", "1.0", "X");')
    (d / "brushes").mkdir()
    (d / "brushes/i_x.brush").write_text("brush")
    (d / "Makefile").write_text(makefile)
    return store.Entry("mod_x", "1.0", None, "dev", name="mod_x_1.0.zip", dir=d)


def test_build_dev_by_content(tmp_path):
    e = dev_mod(tmp_path / "x", "SOURCES = brushes scripts\n")
    first = store.build_dev(e, tmp_path / "built")
    (tmp_path / "x/brushes/i_x.brush").write_text("brush, rebuilt")
    second = store.build_dev(e, tmp_path / "built")
    import zipfile
    assert (first.name, second.name) == ("mod_x_1.0.zip", "mod_x_1.0.zip")
    assert zipfile.ZipFile(first).read("brushes/i_x.brush") == b"brush"
    assert zipfile.ZipFile(second).read("brushes/i_x.brush") == b"brush, rebuilt"


def test_build_dev_make_fails(tmp_path):
    e = dev_mod(tmp_path / "x", "include ../nowhere/Makefile.common\n")
    try:
        store.build_dev(e, tmp_path / "built")
    except store.SpecError as err:
        assert str(err).startswith(f"{tmp_path / 'x'}: make can't tell its SOURCES: Makefile:1: ../nowhere/Makefile.common")
    else:
        raise AssertionError("no SpecError")
