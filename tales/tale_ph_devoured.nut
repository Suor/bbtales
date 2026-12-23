// mode: campaign seed=bbtest-battle fresh=1
// mods: mod_pandoras_hobby@~/projects/bbm/3rdparty/pandoras_hobby mod_reforged@~/projects/bbm/3rdparty/reforged_russian stdlib@dev

test("a brother swallowed whole leaves the roster when the battle ends", function (t) {
    local n = ::World.getPlayerRoster().getSize();
    local swallow = function () {
        local bro = ::World.getPlayerRoster().getAll().top();
        bro.getFlags().set("Devoured", true);  // as swallow_whole_skill does
        bro.removeFromMap();
    };
    yield t.battle({entities = ::Tales.thugs(1),
        player = ::Tales.scripted(swallow, @() ::World.getPlayerRoster().getAll()[0])});
    t.eq(::World.getPlayerRoster().getSize(), n - 1);
});
