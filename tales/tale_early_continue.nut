// mode: campaign seed=bbtest-battle fresh=1

// The results may come up before the battle's loading screen has faded out, when it's over at once. The screen
// can't be shown again till then, and the scripted player presses Continue once: too early, the battle is never left

local isFading = false;

test("a battle over at once is left", function (t) {
    local battle = t.battle({entities = ::Tales.thugs(1), maxFrames = 1500, player = function (t) {
        if (::Tactical.State.isInLoadingScreen()) return;
        local results = ::Tactical.State.m.TacticalCombatResultScreen, shown = results.onScreenShown;
        results.onScreenShown <- function () {
            shown.call(this);
            ::LoadingScreen.m.Animating = isFading = true;
        };
        ::Tales.killAll();
    }});
    yield t.until(@() isFading, 1500, "the results are shown");
    yield t.frames(5);
    ::LoadingScreen.m.Animating = false;
    yield battle;
    t.eq(t.result.survivors.enemies, 0);
});
