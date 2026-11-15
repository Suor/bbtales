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
::BBTales <- {
    test = function (_name, _fn, _opts = null) { ::__names.push(_name); }
    smokeTests = function (_mod, _prefix = "smoke") {
        test(_prefix + ": " + _mod + " is loaded", null);
        test(_prefix + ": battle, days, save/load", null);
    }
}.setdelegate(::__lenient);
foreach (f in vargv) {
    if (f == "--") { ::__names = []; continue; }
    if (f.slice(0, 1) == "=") { foreach (n in ::__names) print(f.slice(1) + "\t" + n + "\n"); continue; }
    try { dofile(f); } catch (e) { print("ERROR\t" + f + "\t" + e + "\n"); }
}
