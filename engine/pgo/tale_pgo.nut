// mode: campaign seed=pgo
// matrix: vanilla, reforged, legends-20
// mods: stdlib@dev
//       reforged: mod_reforged
//       20: mod_legends

// What launches spend their time on, for the profile the engine's VM is built with (pgo.py). One
// campaign for all: a fresh test runs in a fork, which leaves without writing its profile.

test("battles", function (t) {
    foreach (spawn in ["BanditRaiders", "Zombies", "OrcRaiders"]) {
        yield t.battle({spawn = spawn, resources = 150});
        yield t.frames(10);
    }
})

test("days", function (t) {
    yield t.days(1);
})

test("recruits, shops, tooltips", ::__Tales.smokeTowns)

test("a campaign new and loaded", function (t) {
    yield t.newCampaign({origin = "scenario.early_access"});
    t.save("pgo");
    yield t.load("pgo");
})
