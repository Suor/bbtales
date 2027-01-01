// mode: menu
// mods: mod_msu==1.9.0 stdlib@dev

test("data/ lists a mod by its file's name", function (t) {
    t.eq(::IO.enumerateFiles("data/").filter(@(_, f) f.find("data/mod_msu") == 0), ["data/mod_msu-1.9.0"]);
});
