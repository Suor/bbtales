// mode: menu
// needs: ui

test("t.perf times the page's code by the real clock", function (t) {
    local loop = @(n) "(function (s) { for (var k = 0; k < " + n + "; k++) s += k % 7; return s; })(i)";
    local short = t.perf(loop(1000), 2000), long = t.perf(loop(20000), 2000);
    t.eq([short > 0, long > short * 5], [true, true], short + " and " + long + " us");
});
