// mode: campaign seed=bbtest-parity-days
// mods: mod_msu stdlib@dev

test("two days", function (t) {
    yield t.days(2);
});
