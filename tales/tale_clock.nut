// mode: campaign seed=bbtest-battle fresh=1

// The envs keep the game's clock their own way, the tests see the same.

test("a load of an earlier save sets the clock back", function (t) {
    local now = @() ::Math.round(::Time.getVirtualTimeF());
    t.save("early");
    local saved = now();
    yield t.days(1);
    t.ok(now() > saved + 60, "a day on: " + now());
    yield t.load("early");
    t.eq(now(), saved);
});

test("an event a test schedules is seen at once", function (t) {
    local has = @() ::Time.hasEventScheduled(::TimeUnit.Virtual);
    local seen = [has()];
    ::Time.scheduleEvent(::TimeUnit.Virtual, 1, @(_) null, null);
    seen.push(has());
    t.eq(seen, [false, true]);
});

test("an event a battle's player schedules is seen at once", function (t) {
    t.state.seen <- null;
    yield t.battle({player = function (t) {
        if (t.state.seen == null) {
            ::Time.scheduleEvent(::TimeUnit.Virtual, 100, @(_) null, null);
            t.state.seen = ::Time.hasEventScheduled(::TimeUnit.Virtual);
        }
        ::Tales.killAll();
    }});
    t.eq(t.state.seen, true);
});

// Has an event of the next round tell how far the clock is from the frame before it, a long one
local function watchRound(_waits) {
    local bar = ::Tactical.State.m.TacticalScreen.m.TurnSequenceBar, round = bar.initNextRound, from = null;
    ::Time.scheduleEvent(::TimeUnit.Rounds, 1, function (_) {
        _waits.push(::format("%.3f", ::Time.getVirtualTimeF() - from));
    }, null);
    bar.initNextRound <- function () {
        from = ::Time.getVirtualTimeF();
        round.call(this);
        for (local i = 0; i < 3000000; i++) {}
    }
}
local function watching(_waits) {
    return ::Tales.scripted(@() watchRound(_waits), @() ::Tales.hostiles()[0], @() _waits.len() > 0);
}

test("a round's events read their frame's clock, however long it is", function (t) {
    local waits = t.state.waits <- [];
    yield t.battle({player = watching(waits)});
    t.eq(waits, ["0.016"]);
});
