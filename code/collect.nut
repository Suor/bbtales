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
::__Tales <- {test = function (_name, _fn, _opts = null) { ::__names.push(_name); }}.setdelegate(::__lenient);
::Tales <- {
    Factors = []
    factor = @(_name) ::Tales.Factors.find(_name) != null
    smokeTests = function (_mod, _prefix = "smoke") {
        ::__Tales.test(_prefix + ": " + _mod + " is loaded", null);
        ::__Tales.test(_prefix + ": battle, days, save/load", null);
    }
}.setdelegate(::__lenient);
// "@f1,f2": the next tale's factors; "=i": the next file is tale i, run in a table of its own as ::__Tales.env's;
// the rest are includes.
local tale = null;
foreach (f in vargv) {
    if (f == "--") { ::__names = []; continue; }
    if (f.slice(0, 1) == "@") { ::Tales.Factors = f.len() > 1 ? split(f.slice(1), ",") : []; continue; }
    if (f.slice(0, 1) == "=") { tale = f.slice(1); continue; }
    try {
        if (tale == null) dofile(f);
        else loadfile(f).call({test = ::__Tales.test}.setdelegate(::getroottable()));
    } catch (e) { print("ERROR\t" + f + "\t" + e + "\n"); }
    if (tale != null) foreach (n in ::__names) print(tale + "\t" + n + "\n");
    tale = null;
}
