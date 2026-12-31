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
           ("mod_x", "1.0.3", "zz_x_1.0.zip", z, {"mod_msu": ">=1.2", "mod_modern_hooks": "*"})


def read_src(tmp_path, src):
    import zipfile
    with zipfile.ZipFile(tmp_path / "x.zip", "w") as z:
        z.writestr("scripts/!mods_preload/mod_x.nut", src)
    return store.read_zip(tmp_path / "x.zip")


def test_read_conflicts_of_an_included_file(tmp_path):
    import zipfile
    with zipfile.ZipFile(tmp_path / "x.zip", "w") as z:
        z.writestr("scripts/!mods_preload/mod_x.nut", """
            ::X <- {H = ::Hooks.register("mod_x", "1.0.0", "X")};
            ::include("mod_x/mod_conflicts");
        """)
        z.writestr("mod_x/mod_conflicts.nut", """
            ::X.H.conflictWith([
                "mod_a",
                // "mod_b",
                "mod_c [Does the same]"
            ]);
        """)
    assert store.read_zip(tmp_path / "x.zip")["conflicts"] == {
        "mod_a": "*", "mod_c": "* [Does the same]"}


def test_read_modern_hooks(tmp_path):
    assert read_src(tmp_path, """
        local bad = ["mod_c", "mod_d < 2.0.9"];
        local mod = ::Hooks.register("mod_x", "1.0.0", "X");
        mod.require("mod_modern_hooks >= 0.6.0 (Modern Hooks (new))", "mod_a [Get it, please]",
                    "mod_b = 1.0.0 (B) [Only this]", "vanilla" + " >= 1.5.1-5",
                    "dlc_desert", "dlc_unhold");
        mod.conflictWith("mod_e [Use X (not E) instead]", "mod_f(<=1.01)");
        mod.conflictWith(bad);
        mod.queue(">mod_g", function () {});
    """) == {
        "ids": [["mod_x", "1.0.0"]],
        "reqs": {"mod_modern_hooks": ">=0.6.0", "mod_a": "*", "mod_b": "==1.0.0"},
        "conflicts": {"mod_e": "* [Use X (not E) instead]", "mod_f": "<=1.01", "mod_c": "*",
                      "mod_d": "<2.0.9"},
        "game": ">=1.5.1-5", "dlc": ["dlc_desert", "dlc_unhold"], "compiled": False}


def test_read_version_chosen_by_hooks(tmp_path):
    assert read_src(tmp_path, """
        local mod = {ID = "mod_x", Version = "Hooks" in getroottable() ? "1.4.1": 1.41};
        ::mods_registerMod(mod.ID, mod.Version, "X");
    """)["ids"] == [["mod_x", "1.4.1"]]


def test_read_mods_queue(tmp_path):
    """A version on load order is a conflict with those it leaves out, as in mod_hooks."""
    assert read_src(tmp_path, """
        ::mods_registerMod("mod_x", 1.0, "X");
        ::mods_queue("mod_x", "mod_a(>=1.2), mod_b(2.0), vanilla(>=1.5.0-15), dlc_desert, "
            + "!mod_c, !mod_d(<16.0.0), >mod_e(>=3.0), <mod_f(1.0), >mod_g, <mod_h",
            function () {});
    """) == {
        "ids": [["mod_x", "1"]],
        "reqs": {"mod_a": ">=1.2", "mod_b": "==2.0", "mod_hooks": "*"},
        "conflicts": {"mod_c": "*", "mod_d": "<16.0.0", "mod_e": "<3.0", "mod_f": "!=1.0"},
        "game": ">=1.5.0-15", "dlc": ["dlc_desert"], "compiled": False}


def test_read_registering_nothing(tmp_path):
    hook = '::mods_hookNewObject("skills/traits/night_owl_trait", function(o) {});'
    assert [read_src(tmp_path, src)["reqs"] for src in (hook, "local x = 1;")] == [
        {"mod_hooks": "*"}, {}]


def test_read_several_specs_of_one(tmp_path):
    """Requirements add up, any of the conflicts is enough."""
    assert read_src(tmp_path, """
        local mod = ::Hooks.register("mod_x", "1.0.0", "X");
        mod.require("mod_a >= 1.0", "mod_a < 2.0", "mod_a", "vanilla >= 1.5.1-5",
                    "vanilla < 1.5.3");
        mod.conflictWith("mod_b < 1.0 [Old]", "mod_b > 3.0", "mod_b < 1.0 [Old]");
    """) == {
        "ids": [["mod_x", "1.0.0"]],
        "reqs": {"mod_a": ">=1.0,<2.0", "mod_modern_hooks": "*"},
        "conflicts": {"mod_b": ["<1.0 [Old]", ">3.0"]},
        "game": ">=1.5.1-5,<1.5.3", "dlc": [], "compiled": False}


def test_conflict_specs():
    assert store.conflict_specs({"a": "*", "b": ["<1.0 [Old]", ">3.0"], "c": "* [Use d]"}) == [
        ["a", "*", None], ["b", "<1.0", "Old"], ["b", ">3.0", None], ["c", "*", "Use d"]]


def test_game_version():
    """The game's fourth number is the hooks' pre-release: 1.5.1.5 is `1.5.1-5`."""
    assert [store.match(v, ">=1.5.1-5") for v in ("1.5.1-4", "1.5.1-5", "1.5.1-15", "1.5.2-1")] == \
           [False, True, True, True]


def test_cache_of_another_format(tmp_path, monkeypatch):
    monkeypatch.setattr(store, "CACHE", store.HERE / "work/test_store_index.json")
    z = mod_zip(tmp_path / "x.zip", "mod_x", "1.0")
    try:
        store.read_all([z])
        store.CACHE.write_text(store.CACHE.read_text().replace("mod_msu", "mod_stale"))
        assert store.read_all([z])[z]["reqs"] == {"mod_stale": ">=1.2", "mod_modern_hooks": "*"}
        monkeypatch.setattr(store, "FORMAT", store.FORMAT + 1)
        assert store.read_all([z])[z]["reqs"] == {"mod_msu": ">=1.2", "mod_modern_hooks": "*"}
    finally:
        store.CACHE.unlink(missing_ok=True)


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


def override(monkeypatch, over, entry, data):
    monkeypatch.setitem(store.REGISTRY.setdefault("mods", {}), "mod_x", over)
    return store.overridden(entry, data)


READ = {"reqs": {"mod_a": ">=1.0", "mod_b": "*"}, "conflicts": {"mod_c": "*"}, "game": ">=1.5.8",
        "dlc": ["dlc_desert"]}


def test_override_replaces_and_drops(monkeypatch):
    over = {"reqs": {"mod_b": False, "mod_d": "*", "mod_a": ">=2"},
            "conflicts": {"mod_c": False, "mod_e": "<2.0 [Breaks hiring]"}, "game": "*",
            "dlc": [], "default": "legends"}
    assert override(monkeypatch, over, store.Entry("mod_x", "1.0", None, "nexus"), READ) == {
        "reqs": {"mod_a": ">=2", "mod_d": "*"}, "conflicts": {"mod_e": "<2.0 [Breaks hiring]"},
        "game": "*", "dlc": []}
    assert READ["reqs"] == {"mod_a": ">=1.0", "mod_b": "*"}


def test_override_version_and_declared(monkeypatch):
    over = {"reqs": {i: "{declared},<={version}" for i in ("mod_a", "mod_b", "mod_c")}}
    e = store.Entry("mod_x", "1.0.3", None, "nexus")
    assert override(monkeypatch, over, e, {"reqs": READ["reqs"]}) == {
        "reqs": {"mod_a": ">=1.0,<=1.0.3", "mod_b": "<=1.0.3", "mod_c": "<=1.0.3"}}
    e = store.Entry("mod_x", None, None, "dev")
    assert override(monkeypatch, over, e, {"reqs": READ["reqs"]}) == {
        "reqs": {"mod_a": ">=1.0", "mod_b": "*", "mod_c": "*"}}


def test_override_of_versions(monkeypatch):
    """A section of versions is of the author's releases: a working copy or a fixed build of the
    same version may have it fixed."""
    over = {"<1.3": {"reqs": {"mod_y": "*"}, "broken": "Eats saves"}}
    fixed = {"reqs": {"mod_y": "*"}, "broken": "Eats saves"}
    entries = [store.Entry("mod_x", "1.2", None, "nexus", name="mod_x-1.2.zip"),
               store.Entry("mod_x", "1.3", None, "nexus", name="mod_x-1.3.zip"),
               store.Entry("mod_x", "1.2", None, "dev", name="mod_x-1.2.zip"),
               store.Entry("mod_x", "1.2", None, "local", name="mod_x_1.2-hackflow-fix-3.zip"),
               store.Entry("mod_x", "1.2", None, "local", name="mod_x_1.2_FIXED.zip")]
    assert [override(monkeypatch, over, e, {"reqs": {}}) for e in entries] == \
           [fixed] + [{"reqs": {}}] * 4


def dev_mod(d):
    (d / "scripts/!mods_preload").mkdir(parents=True)
    (d / "scripts/!mods_preload/mod_x.nut").write_text('::Hooks.register("mod_x", "1.0", "X");')
    (d / "brushes").mkdir()
    (d / "brushes/i_x.brush").write_text("brush")
    return store.Entry("mod_x", "1.0", None, "dev", name="mod_x_1.0.zip", dir=d)


def test_build_dev_by_content(tmp_path):
    e = dev_mod(tmp_path / "x")
    first = store.build_dev(e, tmp_path / "built")
    (tmp_path / "x/brushes/i_x.brush").write_text("brush, rebuilt")
    second = store.build_dev(e, tmp_path / "built")
    import zipfile
    assert (first.name, second.name) == ("mod_x_1.0.zip", "mod_x_1.0.zip")
    assert zipfile.ZipFile(first).read("brushes/i_x.brush") == b"brush"
    assert zipfile.ZipFile(second).read("brushes/i_x.brush") == b"brush, rebuilt"


def test_build_dev_dirs(tmp_path):
    import zipfile
    d = tmp_path / "x"
    e = dev_mod(d)
    for name in ("x/logic.nut", "tales/tale_x.nut", "_old/x.nut", ".git_/x.nut"):
        (d / name).parent.mkdir()
        (d / name).write_text("")
    names = zipfile.ZipFile(store.build_dev(e, tmp_path / "built")).namelist()
    assert names == ["brushes/i_x.brush", "scripts/!mods_preload/mod_x.nut", "x/logic.nut"]


def test_default_variant_with_its_reqs():
    """In a language a mod is its build in it; [default] is the plain one, of what it requires too."""
    s = store.Store.__new__(store.Store)
    s.dev = {}
    s.entries = [store.Entry(id, v, var, "bbtales", provides={id: v}, reqs=reqs) for id, v, var, reqs in [
        ("mod_x", "2.0", None, {"mod_lib": ">=2"}), ("mod_x", "1.0", "russian", {"mod_lib": "*"}),
        ("mod_lib", "2.0", None, {}), ("mod_lib", "1.0", "russian", {}),
        ("mod_y", "1.0", None, {}), ("mod_y", "1.0", "russian", {})]]
    def resolved(*specs):
        return [(e.id, e.version, e.variant) for e in store.resolve(s, store.parse_specs(specs), variant="russian")]
    assert resolved("mod_x", "mod_y") == [("mod_x", "1.0", "russian"), ("mod_y", "1.0", "russian"),
                                          ("mod_lib", "1.0", "russian")]
    assert resolved("mod_x[default]", "mod_y") == [("mod_x", "2.0", None), ("mod_y", "1.0", "russian"),
                                                   ("mod_lib", "2.0", None)]
    # One that requires the same goes first
    s.entries += [store.Entry(id, "1.0", None, "bbtales", provides={id: "1.0"}, reqs={"mod_lib": "*"})
                  for id in ("mod_v", "mod_w")]
    assert resolved("mod_v", "mod_w[default]") == [("mod_v", "1.0", None), ("mod_w", "1.0", None),
                                                   ("mod_lib", "2.0", None)]


def test_the_kept_list_follows_the_zips(tmp_path, monkeypatch):
    """The store's list is kept between runs and made anew once a zip or an index changes."""
    for name, value in [("HERE", tmp_path), ("WORK", tmp_path / "work"), ("SOURCES", tmp_path / "sources"),
                        ("CACHE", tmp_path / "work/index.json"), ("ENTRIES", tmp_path / "work/entries.pickle")]:
        monkeypatch.setattr(store, name, value)
    (tmp_path / "mods").mkdir()
    (tmp_path / "sources").mkdir()
    made = []
    load = store.Store._load
    monkeypatch.setattr(store.Store, "_load", lambda self, rows: made.append(1) or load(self, rows))

    def listed():
        return [(e.id, e.version, e.path) for e in store.Store().entries]

    x = mod_zip(tmp_path / "mods/mod_x_1.0.zip", "mod_x", "1.0")
    assert (listed(), listed(), len(made)) == ([("mod_x", "1.0", x)], [("mod_x", "1.0", x)], 1)
    mod_zip(x, "mod_x", "1.0.1")
    assert (listed(), listed(), len(made)) == ([("mod_x", "1.0.1", x)], [("mod_x", "1.0.1", x)], 2)
    y = mod_zip(tmp_path / "mods/mod_y_2.0.zip", "mod_y", "2.0")
    assert (listed(), len(made)) == ([("mod_x", "1.0.1", x), ("mod_y", "2.0", y)], 3)
    x.unlink()
    assert (listed(), len(made)) == ([("mod_y", "2.0", y)], 4)
    (tmp_path / "sources/gh_assets").mkdir()
    z = mod_zip(tmp_path / "sources/gh_assets/mod_z_3.0.zip", "mod_z", "3.0")
    (tmp_path / "sources/gh_assets.jsonl").write_text('{"file_name": "mod_z_3.0.zip"}\n')
    assert (listed(), len(made)) == ([("mod_y", "2.0", y), ("mod_z", "3.0", z)], 5)
