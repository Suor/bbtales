// Prints "file<TAB>test name" per test each tale registers, its top level run with every unknown global a stub.
class ::Stub {
    function _get(_k) { return ::Stub(); }
    function _set(_k, _v) { return _v; }
    function _newslot(_k, _v) { return _v; }
    function _call(...) { return ::Stub(); }
    function _nexti(_k) { return null; }
}
// Unknown keys read as a stub, assigning one makes it.
::__lenient <- {_get = @(_k) ::Stub(), _set = function (_k, _v) { this.rawset(_k, _v); }};
::getroottable().setdelegate(::__lenient);
::__names <- [];
::__inStage <- false;
::__Tales <- {
    test = function (_name, _fn, _opts = null) {
        // A test outside stage() blocks belongs to the last stage.
        if (::Tales.Stage == null || ::__inStage || ::Tales.Stage == ::Tales.Stages.top()) ::__names.push(_name);
    }
    stage = function (_name, _fn) {
        if (_name != ::Tales.Stage) return;
        ::__inStage = true;
        try { _fn(); } catch (e) { ::__inStage = false; throw e; }
        ::__inStage = false;
    }
}.setdelegate(::__lenient);
::Tales <- {
    Factors = []
    Lang = "en"
    Stages = []
    Stage = null
    factor = @(_name) ::Tales.Factors.find(_name) != null
    smokeTests = function (_mod, _prefix = "smoke") {
        foreach (name in [_mod + " is loaded", "battle, days, save/load",
                          "recruits, shops, tooltips", "a second campaign"])
            ::__Tales.test(_prefix + ": " + name, null);
    }
    originTests = function (_parts = 4) {
        for (local i = 1; i <= _parts; i++)
            ::__Tales.test("origins, part " + i + " of " + _parts, null);
    }
}.setdelegate(::__lenient);
// "@f1,f2": the next tale's factors; "~ru": its language; "^a,b": its stages, the last factor its own; "=i": the next
// file is tale i, run in a table of its own as ::__Tales.env's; the rest are includes.
local tale = null;
foreach (f in vargv) {
    if (f == "--") { ::__names = []; continue; }
    if (f.slice(0, 1) == "~") { ::Tales.Lang = f.slice(1); continue; }
    if (f.slice(0, 1) == "@") { ::Tales.Factors = f.len() > 1 ? split(f.slice(1), ",") : []; continue; }
    if (f.slice(0, 1) == "^") {
        ::Tales.Stages = f.len() > 1 ? split(f.slice(1), ",") : [];
        ::Tales.Stage = ::Tales.Stages.len() ? ::Tales.Factors.top() : null;
        continue;
    }
    if (f.slice(0, 1) == "=") { tale = f.slice(1); continue; }
    try {
        if (tale == null) dofile(f);
        else loadfile(f).call({test = ::__Tales.test, stage = ::__Tales.stage}.setdelegate(::getroottable()));
    } catch (e) { print("ERROR\t" + f + "\t" + e + "\n"); }
    if (tale != null) foreach (n in ::__names) print(tale + "\t" + n + "\n");
    tale = null;
}
