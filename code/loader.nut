// Entry point, run by codetest.py in sqbb with cwd = the run's vfs (its vfs.layers: vanilla + mods):
//   squirrel loader.nut <codetest dir> <test file> <name filter> <verbose 0|1>
// BB's module system (include/inherit/new/isKindOf/IO), the exe's natives as stubs, the
// vanilla boot (scripts/preload), then the test file.
local HERE = vargv[0], TEST = vargv[1], FILTER = vargv[2], VERBOSE = vargv[3] == "1";

// Errors are reported where caught, with the stack they were raised at kept here.
seterrorhandler(function (_e) {
    local stack = [];
    for (local i = 2; i < 16; i++) {
        local info = ::getstackinfos(i);
        if (info == null) break;
        stack.push(info.func + " " + info.src + ":" + info.line);
    }
    ::__CT.lastStack <- stack;
});

local CT = ::__CT <- {
    files = {}, included = {}, scopes = {}, protos = {}, byHash = {}, counts = {},
    loadStack = [], errors = [], log = [], booting = false, verbose = VERBOSE, debughook = null, rowSink = null
};
foreach (f in ::__CT_FILES) CT.files[f] <- true;
// bbtales.py --env code: every log row as the engine's events.log has it, the boot's too.
if (FILTER == "--scenario") CT.rowSink = function (_level, _msg) {
    print("ROW " + _level + " SQ " + ::__CT.oneLine(_msg) + "\n");
};
CT.oneLine <- function (_s) {
    local s = "" + _s, out = "", i = 0, j;
    while ((j = s.find("\n", i)) != null) { out += s.slice(i, j) + "<br>"; i = j + 1; }
    return out + s.slice(i);
};

local function norm(_path) {
    local p = strip(_path);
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
local adoptBase;
local function include(_path) {
    local n = norm(_path);
    if (n in CT.included) return;
    if (!(n in CT.files)) throw "script not found: " + n;
    CT.included[n] <- true;
    CT.loadStack.push(n);
    local scope = {};
    CT.scopes[n] <- scope;
    try {
        local fn = loadfile(n + ".nut", true);
        fn.call(scope);
    } catch (e) {
        CT.loadStack.pop();
        throw e;
    }
    CT.loadStack.pop();
    // Modern Hooks finds a file's class through a debug hook on its `main` returning; the
    // hook reads `this` two frames up, which the wrapper below provides.
    if (CT.debughook != null) {
        local hook = CT.debughook;
        (function () { hook('r', n + ".nut", 0, "main"); }).call(scope);
    }
    adoptBase(n);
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

local function prototype(_path) {
    local n = norm(_path);
    if (n in CT.protos) return CT.protos[n];
    include(n);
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

local function inherit(_parent, _body) {
    local parent = prototype(_parent);
    local pn = norm(_parent), pb = basename(pn);
    ensureM(_body);
    _body.SuperName <- pb;
    _body[pb] <- copyLevels(parent);
    if (CT.loadStack.len()) {
        local child = CT.loadStack.top();
        _body.ClassNameHash <- classHash(child);
        _body.ClassName <- basename(child);
        CT.protos[child] <- _body;
        CT.byHash[_body.ClassNameHash] <- child;
    }
    return _body;
}

local function newInstance(_path) {
    local n = norm(_path);
    local leaf = prototype(n);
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
    if (create != null) create.call(inst);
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
// An error in one file is recorded and the boot goes on, unlike the game.
CT.booting = true;
local _include = include;
root.include <- function (_path) {
    if (!CT.booting) return _include(_path);
    try { _include(_path); }
    catch (e) {
        CT.errors.push({file = norm(_path), error = e, stack = CT.loadStack.len() ? CT.loadStack.top() : ""});
        ::__ctReportError("boot", norm(_path), e);
    }
}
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
