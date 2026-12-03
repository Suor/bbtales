// mode: menu
// mods: stdlib@dev

test("rolls answer the next draws, then the seeded stream goes on", function (t) {
    ::Math.seedRandom(7);
    local first = ::Math.rand(1, 100);
    ::Math.seedRandom(7);
    t.rolls([33, 34]);
    t.eq([::Math.rand(1, 100), ::Math.rand(1, 100), ::Math.rand(1, 100)], [33, 34, first], "[rolls, rolls, seeded]");
});

test("rolls with a range: other draws pass them by", function (t) {
    t.rolls([5], {range = [1, 10]});
    ::Math.rand(0, 1);
    t.eq(::Math.rand(1, 10), 5);
});

test("a roll outside the draw's range throws", function (t) {
    t.rolls([50]);
    t.throws(@() ::Math.rand(1, 10), "t.rolls: 50 is outside Math.rand(1, 10)");
});

test("rolls left undrawn fail the test (deliberate failure)", function (t) {
    t.rolls([1, 2]);
    t.eq(::Math.rand(1, 6), 1);
});
