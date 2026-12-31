// mode: campaign seed=bbtest-battle

test("a frame the scripts are long in moves the clock as any other", function (t) {
    if (::__Tales.Env == "game") return t.skip("steady clock: the original's goes by the wall");
    ::Time.scheduleEvent(::TimeUnit.Real, 1, function (_state) {
        _state.at <- ::Time.getRealTime();
        // Half a second of the wall's (rough estimate), as an AI's turn takes on a busy machine.
        for (local i = 0; i < 60000000; i++) {}
    }, t.state);
    while (!("at" in t.state)) yield t.frames(1);
    yield t.frames(2);
    t.eq((::Time.getRealTime() - t.state.at) / 1000, 0);
});
