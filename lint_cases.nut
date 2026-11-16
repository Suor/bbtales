// lint.py's cases (test_lint.py): a line with `expect: <rule>` must give that finding, every other line none.

// Array mutators return null in 3.0
local a = [1];
a.push(2);
local b = a.push(3);                                    // expect: returns-null
local f = function (_x) { return [_x].extend([1]); };   // expect: returns-null
local g = function (_x) { return a.sort(); };           // expect: returns-null
a.sort();

// Builtins 3.0 lacks
local tbl = {x = 1};
local ks = tbl.keys();                                  // expect: missing
local vs = tbl.values();                                // expect: missing
local custom = {keys = @(_t) [], values = @(_t) []};
custom.keys(tbl);
local sum = a.reduce(@(x, y) x + y);
local sum0 = a.reduce(@(x, y) x + y, 0);                // expect: reduce-init
local n = "ff".tointeger(16);                           // expect: tointeger-base
local up = "ab".toupper();
local up1 = "ab".toupper(0, 1);                         // expect: case-range
local evens = a.filter(@(_, v) v % 2 == 0);
local small = {x = 1, y = 2}.filter(@(_, v) v < 2);     // expect: table-method
local lit = {x = 1};
local mapped = lit.map(@(v) v);                         // expect: table-method

// What a function returns, by its name: every function of that name returns a table here
local function templates(_x) { return {a = _x}; }
local got = templates(1);
local floored = got.filter(@(_, v) v == 1);             // expect: table-method
local named = templates(2).keys();                      // expect: missing
local mixed = function (_x) { return _x ? {} : [] };
local unknown = mixed(1).values();
local settings = ::Lib.getSettings().values();

// Met in the original game (2026-11-12, -13)
local callWith = function (_fn, ...) { return _fn.acall([::getroottable()].extend(vargv)); };  // expect: returns-null
local byType = {};
local types = byType.keys().sort();                     // expect: missing
local bros = [];
local counts = bros.map(@(b) 1).reduce(function (acc, n) { acc.push(n); return acc; }, []);  // expect: reduce-init

// Generators: a closure reading the generator's locals after it has yielded
test("callbacks", function (t) {
    local bro = t.roster()[0];
    yield t.battle({player = @(t) bro.getName()});      // expect: generator-closure
    yield t.until(function () {                         // expect: generator-closure
        return bro.isAlive();
    });
    local names = t.roster().map(@(b) b.getName() + bro.getName());
    ::BBT.with({x = 1}, @() bro.getName());
    yield t.battle({setup = @(_p) bro.getName()});
    local later = @() bro.getName();                    // expect: generator-closure
    yield t.frames(1);
    later();
    local now = @() bro.getName();
    now();
    yield t.frames(1);
    local orig = ::std.Flags.pack;
    ::std.Flags.pack = function (_f, _k, _d) { orig(_f, _k, _d); };
    t.save("x");
    ::std.Flags.pack = orig;
    yield t.load("x");
    foreach (i in [1, 2]) {
        ::BBT.later(@() bro.getName());                 // expect: generator-closure
        yield t.frames(1);
    }
    t.eq(t.roster().filter(@(_, b) b == bro).len(), 1, "after the last yield");
});

test("compile", function (t) {
    if (t) { t.log("x"); } return;                      // expect: compile
});
