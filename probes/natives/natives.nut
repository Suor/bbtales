// mode: campaign
// include: lib.nut

// Walks the natives from the root table, calling side-effect-free getters, and logs what they return as
// `NATIVES <tag> ...` rows for natives_json.py (README beside).

test("world", function (t) {
    ::NP.run("world");
});

test("battle", function (t) {
    yield t.battle({entities = ::Tales.thugs(1), maxFrames = 6000, player = ::Tales.scripted(function () {
        ::NP.run("battle");
        return true;
    }, function (t) { return t.roster()[0]; })});
});

test("risky", function (t) {
    ::NP.begin("risky");
    ::NP.riskyCalls();
    ::NP.out("DONE");
});
