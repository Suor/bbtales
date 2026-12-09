// Entry point, run by codetest.py in sqbb with cwd = the run's vfs (its vfs.layers: vanilla + mods):
//   squirrel loader.nut <codetest dir> <test file> <name filter> <verbose 0|1>
// BB's module system (include/inherit/new/isKindOf/IO), the exe's natives as stubs, the
// vanilla boot (scripts/preload), then the test file.
local HERE = vargv[0], TEST = vargv[1], FILTER = vargv[2], VERBOSE = vargv[3] == "1";
::__ctStubDir(HERE + "/");

// The exe's error handler logs the error with its stack. Squirrel calls it where an error leaves a native's call
// (`acall`, `call`, the exe's calls into the scripts) uncaught within it, once per such call, a caller's `try` aside.
// The stack as the exe's: this env's stubs are native frames, one per stub a script calls or a stub calls through
// `call`/`acall` (a native calling another), the natives they call inside them; this env's driver and frame loop
// at its bottom aren't there at all. scenario.nut's other functions are the engine's scripted player's port.
local driver = HERE + "/scenario.nut";
seterrorhandler(function (_e) {
    local all = ::__ctFrames(2), frames = [], stack = [], stub = false, viaNative = false, bottom = true;
    all.reverse();
    foreach (f in all) {
        local mine = f.src.find(HERE + "/") == 0;
        if (bottom && (f.src == "NATIVE" || mine && (f.src != driver || f.func == "main" || f.func == "frame"))) continue;
        bottom = false;
        if (mine && f.src != driver) {
            if ((!stub || viaNative) && frames.len()) frames.push({func = "unknown", src = "NATIVE", line = -1, locals = []});
            stub = true;
            viaNative = false;
        }
        else if (stub && f.src == "NATIVE") viaNative = true;
        else {
            stub = false;
            frames.push(f);
        }
    }
    frames.reverse();
    foreach (f in frames) stack.push((f.func != null ? f.func : "?") + " " + f.src + ":" + f.line);
    ::__CT.lastFrames <- frames;
    ::__CT.lastStack <- stack;
    ::__CT.handled <- true;
    if ("scriptError" in ::__CT) ::__CT.scriptError(_e);
});

local CT = ::__CT <- {
    files = {}, included = {}, failed = {}, scopes = {}, protos = {}, byHash = {}, counts = {},
    errors = [], log = [], booting = false, verbose = VERBOSE, debughook = null, rowSink = null
};
foreach (f in ::__CT_FILES) CT.files[f] <- true;
// bbtales.py --env code: every log row as the engine's events.log has it, the boot's too.
if (FILTER == "--scenario") CT.rowSink = function (_level, _msg, _tag) {
    print("ROW " + _level + " " + _tag + " " + ::__CT.oneLine(_msg) + "\n");
};
CT.oneLine <- function (_s) {
    local s = "" + _s, out = "", i = 0, j;
    while ((j = s.find("\n", i)) != null) { out += s.slice(i, j) + "<br>"; i = j + 1; }
    return out + s.slice(i);
};

local function norm(_path) {
    local p = _path;
    if (p.find("\\") != null) p = ::String.replace(p, "\\", "/");
    return p.len() > 4 && p.slice(-4) == ".nut" ? p.slice(0, -4) : p;
}
local function basename(_path) {
    local parts = split(_path, "/");
    return parts.len() ? parts.top() : _path;
}
// The original's: h = h * 37 + byte over the path, in wrapping 32-bit signed arithmetic.
local function classHash(_path) {
    local h = 0;
    foreach (c in _path) {
        h = h * 37 + (c > 127 ? c - 256 : c);
        // 3.2's ints are 64-bit: wrap to 32 bits, sign-extended.
        if (_intsize_ == 8) h = (h << 32) >> 32;
    }
    return h;
}
CT.norm <- norm; CT.basename <- basename; CT.classHash <- classHash;

local deepClone;
deepClone = function (_v) {
    local t = typeof _v;
    if (t == "table") {
        local c = clone _v;
        foreach (k, v in c) {
            local vt = typeof v;
            if (vt == "table" || vt == "array") c[k] = deepClone(v);
        }
        return c;
    }
    if (t == "array") {
        local c = clone _v;
        foreach (i, v in c) {
            local vt = typeof v;
            if (vt == "table" || vt == "array") c[i] = deepClone(v);
        }
        return c;
    }
    return _v;
}

local function ensureM(_t) {
    if (!_t.rawin("m")) _t.m <- {};
}

CT.deepClone <- deepClone;

// A script error raised under the exe's natives, called through a native boundary here, is logged by the error
// handler and the native returns to its caller, past its `try`. What this env can't do (Unsupported) still ends the test.
local function goOn(_e) {
    if ("__Tales" in getroottable() && "Skip" in ::__Tales && ::__Tales.Skip != null) throw _e;
}
CT.goOn <- goOn;
// The original names the file it looked for by the path cut at its first `.`.
local function notFound(_n) {
    local dot = _n.find(".");
    CT.scriptRow("Failed to load script file \"" + (dot == null ? _n : _n.slice(0, dot)) + ".(nut/cnut)\". Reason: File not found.");
}

local adoptBase;
// A file that fails to compile or run is logged and stays loaded with what it defined, unadopted.
local function include(_path) {
    local n = norm(_path);
    if (n in CT.included) return;
    if (!(n in CT.files)) return notFound(n);
    CT.included[n] <- true;
    local scope = {};
    CT.scopes[n] <- scope;
    local fn = null;
    try { fn = loadfile(n + ".nut", true); }
    catch (e) {
        local reason = "__ctCompileError" in getroottable() ? ::__ctCompileError() : null;
        CT.scriptRow("Failed to load script file \"" + n + ".nut\". Reason: " + (reason != null ? reason : "\"" + e + "\"") + ".");
        CT.failed[n] <- true;
        if (CT.booting) CT.errors.push({file = n, error = e});
        return;
    }
    try { fn.call(scope); }
    catch (e) {
        goOn(e);
        CT.scriptRow("Failed to execute script file \"" + n + ".nut\". Reason: \"" + e + "\".");
        CT.failed[n] <- true;
        if (CT.booting) CT.errors.push({file = n, error = e});
    }
    // Modern Hooks finds a file's class through a debug hook on its `main` returning (Squirrel calls it while an
    // error unwinds too); the hook reads `this` two frames up, which the wrapper below provides.
    if (CT.debughook != null) {
        local hook = CT.debughook;
        (function () { hook('r', n + ".nut", 0, "main"); }).call(scope);
    }
    if (!(n in CT.failed)) adoptBase(n);
}

adoptBase = function (_n) {
    if (_n in CT.protos) return CT.protos[_n];
    if (!(_n in CT.scopes)) return null;
    local name = basename(_n), scope = CT.scopes[_n];
    if (!(name in scope) || typeof scope[name] != "table") return null;
    local proto = scope[name];
    proto.ClassNameHash <- classHash(_n);
    proto.ClassName <- name;
    ensureM(proto);
    CT.protos[_n] <- proto;
    CT.byHash[proto.ClassNameHash] <- _n;
    return proto;
}

// A class, null if its file failed (logged as it loaded); a missing file is the caller's to log.
local function prototype(_path) {
    local n = norm(_path);
    if (n in CT.protos) return CT.protos[n];
    include(n);
    if (n in CT.failed) return null;
    local p = adoptBase(n);
    if (p == null) throw "script '" + n + "' did not register a class named '" + basename(n) + "'";
    return p;
}

// A class's own copy of `_level` and every level above it, linked as an instance's are.
local copyLevels;
copyLevels = function (_level) {
    local copy = clone _level;
    local m = "m" in _level && _level.rawin("m") ? deepClone(_level.m) : {};
    if (_level.rawin("SuperName")) {
        local name = _level.SuperName;
        local parent = copyLevels(_level.rawget(name));
        m.setdelegate(parent.m);
        copy.setdelegate(parent);
        copy[name] <- parent;
    } else {
        copy.setdelegate(null);
    }
    copy.m <- m;
    return copy;
}

// The class is named and registered once its file has run (adoptBase); from a failed file, an empty parent named "".
local function inherit(_parent, _body) {
    local pn = norm(_parent);
    if (!(pn in CT.files)) {
        notFound(pn);
        notFound(pn);
        CT.scriptRow("Failed to inherit from \"" + _parent + "\". Reason: Script not found.");
        return null;
    }
    local parent = prototype(pn);
    local pb = parent == null ? "" : basename(pn);
    ensureM(_body);
    _body.SuperName <- pb;
    _body[pb] <- parent == null ? {} : copyLevels(parent);
    return _body;
}

local function newInstance(_path) {
    local n = norm(_path);
    if (!(n in CT.files)) {
        notFound(n);
        CT.scriptRow("Failed to create new instance from \"" + _path + "\". Reason: Script not found.");
        return null;
    }
    local leaf = prototype(n);
    if (leaf == null) return null;
    local chain = [leaf];
    while (chain.top().rawin("SuperName")) chain.push(chain.top().rawget(chain.top().SuperName));
    chain.reverse();

    local levels = [];
    foreach (proto in chain) {
        local table = clone proto;
        local m = proto.rawin("m") ? deepClone(proto.rawget("m")) : {};
        if (levels.len()) {
            local parent = levels.top();
            m.setdelegate(parent.m);
            table.setdelegate(parent);
            table[proto.SuperName] <- parent;
        } else {
            table.setdelegate(null);
        }
        table.m <- m;
        levels.push(table);
    }
    local inst = levels.top();
    // Ancestor levels' methods run with `this` = the whole instance, even in super-calls.
    for (local i = 0; i < levels.len() - 1; i++) {
        local level = levels[i];
        foreach (k, v in level)
            if (typeof v == "function") level[k] = v.bindenv(inst);
    }
    CT.counts[n] <- (n in CT.counts ? CT.counts[n] : 0) + 1;
    levels[0].InstanceName <- basename(n) + "@" + CT.counts[n];
    inst.ClassNameHash <- classHash(n);
    // Through the levels: a class may inherit its create (`in` sees only the leaf's own slots)
    local create = null;
    try { create = inst.create; } catch (e) {}
    // A failed create() leaves the instance half-built, and `new` gives it.
    if (create != null) try { create.call(inst); } catch (e) { goOn(e); }
    return inst;
}

local function isKindOf(_obj, _name) {
    local t = typeof _obj;
    if (t != "table") return false;
    for (local cur = _obj; cur != null; cur = cur.getdelegate()) {
        if (cur.rawin("ClassNameHash") && cur.ClassNameHash in CT.byHash
            && basename(CT.byHash[cur.ClassNameHash]) == _name) return true;
    }
    return false;
}

local root = getroottable();
// The exe makes saved entities without the script-visible `new`, which mods may wrap.
CT.newInstance <- newInstance;
root.include <- include;
root.inherit <- inherit;
root.new <- newInstance;
root.isKindOf <- isKindOf;
root.IO <- {
    function enumerateFiles(_dir) {
        if (_dir == null) return null;
        // A directory's files: the prefix ends at a path segment, as the engine's list_prefix.
        if (_dir != "" && _dir[_dir.len() - 1] != '/') _dir += "/";
        local out = [];
        foreach (f in ::__CT_FILES) if (f.find(_dir) == 0) out.push(f);
        return out.len() ? out : null;
    }
    function scriptFilenameByHash(_h) { return _h in CT.byHash ? CT.byHash[_h] : null; }
    function scriptHashByFilename(_p) {
        if (!(_p in CT.files)) return null;
        local h = classHash(_p);
        CT.byHash[h] <- _p;
        return h;
    }
};
root.setdebughook <- function (_fn) { CT.debughook = _fn; };

dofile(HERE + "/natives.nut", true);
dofile(HERE + "/saves.nut", true);
dofile(HERE + "/tactical.nut", true);
dofile(HERE + "/harness.nut", true);

// The vanilla boot: config, DLC, then every script under scripts/ in path order, which
// puts the mods' !mods_preload files first and Modern Hooks' ~~ queue runner last.
CT.booting = true;
// The game's root table has no dofile: mods gate standalone test files on it.
local _dofile = root.dofile;
delete root.dofile;
local t0 = ::__ctClock();
::include("scripts/preload");
::include("scripts/root_state");
CT.booting = false;
root.dofile <- _dofile;
::__CT_BootTime <- ::__ctClock() - t0;

// bbtales.py --env code: TEST is the scenario driver, the rest its scripts.
if (FILTER == "--scenario") {
    ::__CT_Scripts <- vargv.slice(4);
    dofile(TEST, true);
    return;
}
for (local i = 4; i < vargv.len(); i++) dofile(vargv[i], true);
dofile(TEST, true);
::__ctRunTests(FILTER);
