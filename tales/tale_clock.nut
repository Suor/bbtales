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
