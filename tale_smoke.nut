// mode: campaign snapshot=0
// needs: worldgen

// `bbtales.py smoke`: the run's mods (`-r`, `--lang installed`) load, start a campaign and play it.

test("mods, the world",
     {needs = ["ui"]},
     function (t) {
    local mods = [];
    if ("Hooks" in getroottable()) foreach (id, mod in ::Hooks.getMods()) mods.push(id + " " + mod.getVersionString());
    mods.sort();
    t.probe("mods", mods);
    t.shot("world");
});

test("battle, days, save/load", ::Tales.smokeLoop());
