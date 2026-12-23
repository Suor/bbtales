// Shared body of the third-party smoke tests: registered mods, an AI battle, days, save/load.
::TPSmoke <- {
    // Registers the standard smoke tests for a mod set; `ids` are the mods that must be registered.
    register = function (test, ids, spawn = "BanditRaiders") {
        test("registered", function (t) {
            foreach (id in ids) t.ok(::Tales.hasMod(id), id + " registered");
            t.probe("roster", ::World.getPlayerRoster().getAll().len());
        });
        test("battle, days, save/load", ::Tales.smokeLoop(spawn));
    }
};
