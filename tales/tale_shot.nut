// mode: menu

// A screenshot of the page alone, with no map nor portraits, misleads: t.shot refuses to take one.
test("t.shot works in app and game, an error elsewhere", function (t) {
    if (t.env == "app" || t.env == "game") {
        t.eq(typeof t.shot("menu"), "string", "the PNG's path");
        return;
    }
    t.throws(@() t.shot("menu"), "t.shot: --env " + t.env + " draws no map nor portraits");
});

// Only the original's page may read the PNGs.
test("t.shot takes the frame on now, not an earlier shot's", function (t) {
    if (t.env != "game") return;
    t.js("(function () { $('body').append('<div id=\"shot\" style=\"position: absolute; top: 0;"
        + " left: 0; width: 100%; height: 100%; z-index: 99999\"></div>'); return 1 })()");
    local same = [];
    for (local i = 0; i < 12; i++) {
        t.js("(function () { $('#shot').css('background-color', 'rgb(" + i * 20 + ", 0, 0)');"
            + " return 1 })()");
        yield t.frames(120);
        local file = t.shot("frame_" + i), drive = file.find("/") == 0 ? "Z:" : "";  // Z: is / under Proton
        t.js("(function () { var x = new XMLHttpRequest();"
            + " x.open('GET', 'file:///" + drive + file + "', false); x.send();"
            + " window.ShotWas = window.Shot; window.Shot = x.responseText; return 1 })()");
        if (t.js("window.Shot === window.ShotWas")) same.push(i);
    }
    t.js("(function () { $('#shot').remove(); return 1 })()");
    t.eq(same, []);
});
