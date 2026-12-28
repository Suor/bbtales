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
assert(n);
assert(n, "no n");                                      // expect: assert-message
::assert(n, "no n");                                    // expect: assert-message
local own = {assert = @(_x, _msg) _x};
own.assert(n, "no n");
local up = "ab".toupper();
local up1 = "ab".toupper(0, 1);                         // expect: case-range
local evens = a.filter(@(_, v) v % 2 == 0);
local doubled = a.map(@(v) v * 2);
local indexed = a.map(@(v, i) v + i);                   // expect: map-params
local optional = a.map(@(v, i = 0) v + i);
local rest = a.map(function (...) { return vargv.len(); });
local unknown = function (_list) { return _list.map(@(v, i) i); };  // expect: map-params
local ownMap = {map = @(_f) _f(1, 2)};
ownMap.map(@(v, i) v + i);
a.apply(@(v, i) v + i);                                 // expect: map-params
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

// A local set once keeps its kind past a branch
local byId = {};
if (a.len() > 1) byId.x <- 1;
local ids = byId.keys();                                // expect: missing

// Objects: what a receiver is decides whose method a call reaches
::CTX <- {world = {rosters = {}}};
local rs = ::CTX.world.rosters.values();                 // expect: missing
::Lib <- {};
::Lib.Map <- class {
    Items = null;
    constructor() { this.Items = []; }
    function values() { return this.Items; }
    function keys() { return this.Items.map(@(i) i); }
}
::Lib.Page <- class {
    Settings = null;
    Rows = null;
    constructor() { this.Settings = ::Lib.Map(); this.Rows = {}; }
    function getSettings() { return this.Settings; }
    function getRows() { return this.Rows; }
}
::Lib.SubPage <- class extends ::Lib.Page {
    function count() { return this.getSettings().values().len(); }
}
local page = ::Lib.Page();
local all = page.getSettings().values();
local sorted = page.getSettings().values().sort();      // expect: returns-null
local rowKeys = page.getRows().keys();                  // expect: missing
local sub = ::Lib.SubPage();
local subRows = sub.getRows().filter(@(k, v) v);        // expect: table-method
local proto = {items = [], function filter(_f) { return this.items; }, function map(_f) { return []; }};
local own = proto.filter(@(k, v) v);
local delegated = {}.setdelegate(proto);
local viaDelegate = delegated.filter(@(k, v) v);
this.goblin_item <- this.inherit("scripts/items/item", {
    m = {Tags = null, Parts = null},
    function create() { this.m.Tags = {}; this.m.Parts = []; }
    function getTags() { return this.m.Tags; }
    function addPart(_p) { return this.m.Parts.push(_p); }  // expect: returns-null
});
local item = ::new("scripts/items/item");

// Engine objects (natives.json)
local rosterSize = ::World.getPlayerRoster().getAll().push(1);  // expect: returns-null
local bro = ::Tactical.getEntityByID(1);
local skillsOfBro = bro.getSkills();
local entityFilter = ::Tactical.getEntityByID(1).filter(@(k, v) v);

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
    ::Tales.with({x = 1}, @() bro.getName());
    yield t.battle({setup = @(_p) bro.getName()});
    local later = @() bro.getName();                    // expect: generator-closure
    yield t.frames(1);
    later();
    local now = @() bro.getName();
    now();
    yield t.frames(1);
    local step = @() bro.getName();                     // expect: generator-closure
    yield t.battle({player = ::Tales.scripted([step])});
    local check = @() bro.isAlive();                    // expect: generator-closure
    yield t.until(check);
    local name = @(b) b.getName() + bro.getName();
    names = t.roster().map(name);
    yield t.frames(1);
    local orig = ::std.Flags.pack;
    ::std.Flags.pack = function (_f, _k, _d) { orig(_f, _k, _d); };
    t.save("x");
    ::std.Flags.pack = orig;
    yield t.load("x");
    foreach (i in [1, 2]) {
        ::Tales.later(@() bro.getName());                 // expect: generator-closure
        yield t.frames(1);
    }
    t.eq(t.roster().filter(@(_, b) b == bro).len(), 1, "after the last yield");
});

test("copied sums", function (t) {
    local k = @(n) n, o = {x = 5}, w = 20;
    local a = 3 * k(w), b = a;                          // expect: copied-sum
    local c = 1, d = (w + k([1, 2].len())), e = d;      // expect: copied-sum
    local f = o.x << 1,                                 // expect: copied-sum
          g = f;
    local h = 3 * w; local i = h;
    local j = 3 * w, l = j + 1, m = j;
    local n = k(w * 3), p = n, q = "a - b", r = q, s = -w, u = s;
    local v = w && k, x = v, y = o.x, z = y;
    t.log([a, b, c, d, e, f, g, h, i, j, l, m, n, p, q, r, s, u, v, x, y, z]);
});

test("compile", function (t) {
    if (t) { t.log("x"); } return;                      // expect: compile
});
