// mode: menu

test("main menu", function (t) {
    t.ok(::RootState.get("MainMenuState").m.MainMenuScreen.isVisible(), "shown");
    t.probe("rand 1..100", ::Math.rand(1, 100));
});

test("generator waits frames", function (t) {
    local before = ::Time.getRealTime();
    yield t.frames(10);
    t.ok(::Time.getRealTime() > before, "real time advanced");
});
