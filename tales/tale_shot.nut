// mode: menu

// A screenshot of the page alone, with no map nor portraits, misleads: t.shot refuses to take one.
test("t.shot works in app and game, an error elsewhere", function (t) {
    if (t.env == "app" || t.env == "game") {
        t.eq(typeof t.shot("menu"), "string", "the PNG's path");
        return;
    }
    t.throws(@() t.shot("menu"), "t.shot: --env " + t.env + " draws no map nor portraits");
});
