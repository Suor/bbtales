// mode: menu
// needs: ui

test("t.js returns a number as the page has it", function (t) {
    t.eq(t.js("[1, -2, 2.5, [-0.25], {a: 0.5}, '0.5', null]"), [1, -2, 2.5, [-0.25], {a = 0.5}, "0.5", null]);
    t.eq(t.js("0.75"), 0.75);
    t.near(t.js("3000000000"), 3e9, 1000);
});

test("t.untilJs takes a value the scripts can't get", function (t) {
    yield t.untilJs("(function (o) { o.self = o; return o; })({})", 10);
});
