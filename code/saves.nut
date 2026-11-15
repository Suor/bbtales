// Saves: the exe's stream and metadata classes, World.save/load and its four callbacks, the
// world entities a save holds (the player party). As the engine's `squirrel-bb/src/native/save/`
// models the original: little-endian fixed widths, a string as a u16 length and its bytes,
// values truncated to the width written, arguments converted without raising.
local CT = ::__CT;

// A number argument as the original's Sqrat binding reads it: its integers are 32-bit, a float
// is truncated, out of range or NaN gives -2147483648; any other value is 0.
local function argInt(_v) {
    local t = typeof _v;
    if (t == "integer") return _v;
    if (t != "float") return 0;
    if (_v != _v || _v >= 2147483648.0 || _v < -2147483648.0) return -2147483648;
    return _v.tointeger();
}
local function argFloat(_v) {
    local t = typeof _v;
    return t == "integer" || t == "float" ? _v.tofloat() : 0.0;
}
// A string argument: any value's text, as the original's `tostring()` gives it.
local function argString(_v) {
    if (_v == null) return "(null : 0x00000000)";
    return typeof _v == "string" ? _v : _v.tostring();
}

// `istream >> int` on the stored text: the leading integer, 0 if none, saturated to 32 bits.
local function parseInt(_s) {
    local i = 0, n = _s.len();
    while (i < n && (_s[i] == ' ' || _s[i] == '\t' || _s[i] == '\n')) i++;
    local start = i;
    if (i < n && (_s[i] == '-' || _s[i] == '+')) i++;
    while (i < n && _s[i] >= '0' && _s[i] <= '9') i++;
    local num = _s.slice(start, i);
    if (num == "" || num == "-" || num == "+") return 0;
    local neg = num[0] == '-', v = 0;
    foreach (c in num.slice(num[0] == '-' || num[0] == '+' ? 1 : 0)) {
        v = v * 10 + (c - '0');
        if (v > 2147483648) break;
    }
    v = neg ? -v : v;
    return v > 2147483647 ? 2147483647 : v < -2147483648 ? -2147483648 : v;
}
local function parseFloat(_s) {
    try { return strip(_s).tofloat(); } catch (e) { return 0.0; }
}

CT.SaveMeta <- class {
    Version = 0; Name = ""; FileName = ""; Data = null;
    constructor() { Data = {}; }
    function getVersion() { return Version; }
    function setVersion(_v) { Version = argInt(_v); }
    function getName() { return Name; }
    function getFileName() { return FileName; }
    function getCreationDate() { return "2026-01-01 00:00"; }
    function getModificationDate() { return "2026-01-01 00:00"; }
    function hasData(_k) { return argString(_k) in Data; }
    function getInt(_k) { _k = argString(_k); return _k in Data ? parseInt(Data[_k]) : 0; }
    function setInt(_k, _v) { Data[argString(_k)] <- "" + argInt(_v); }
    function getFloat(_k) { _k = argString(_k); return _k in Data ? parseFloat(Data[_k]) : 0.0; }
    function setFloat(_k, _v) { Data[argString(_k)] <- format("%g", argFloat(_v)); }
    function getString(_k) { _k = argString(_k); return _k in Data ? Data[_k] : ""; }
    function setString(_k, _v) { Data[argString(_k)] <- argString(_v); }
    function copy() {
        local m = CT.SaveMeta();
        m.Version = Version; m.Name = Name; m.FileName = FileName; m.Data = clone Data;
        return m;
    }
};

// The bytes of a save. Each string written is also kept by its offset, so reading it back at
// that offset doesn't rebuild it byte by byte; a misaligned read still sees only bytes.
CT.SaveBuffer <- class {
    Bytes = null; Strings = null;
    constructor() { Bytes = ::blob(0); Strings = {}; }
    function writeString(_s) {
        local at = Bytes.tell();
        Bytes.writen(_s.len() & 0xFFFF, 'w');
        foreach (c in _s) Bytes.writen(c, 'b');
        Strings[at] <- _s;
    }
    function need(_n) { if (Bytes.tell() + _n > Bytes.len()) throw "save data ends early"; }
    function read(_fmt, _n) { need(_n); return Bytes.readn(_fmt); }
    function readString() {
        local at = Bytes.tell(), n = read('w', 2);
        need(n);
        if (at in Strings && Strings[at].len() == n) {
            Bytes.seek(at + 2 + n);
            return Strings[at];
        }
        local s = "";
        for (local i = 0; i < n; i++) s += format("%c", Bytes.readn('b'));
        return s;
    }
};

local Reading = ["readU8", "readI8", "readU16", "readI16", "readU32", "readI32", "readF32", "readBool", "readString",
    "beginRead", "endRead"];
local Writing = ["writeU8", "writeI8", "writeU16", "writeI16", "writeU32", "writeI32", "writeF32", "writeBool",
    "writeString", "beginWrite", "endWrite"];

CT.SaveOutputStream <- class {
    Buf = null; Meta = null; OnEnd = null;
    constructor(_buf, _meta, _onEnd = null) { Buf = _buf; Meta = _meta; OnEnd = _onEnd; }
    function writeU8(_v) { Buf.Bytes.writen(argInt(_v), 'b'); }
    function writeI8(_v) { Buf.Bytes.writen(argInt(_v), 'b'); }
    function writeU16(_v) { Buf.Bytes.writen(argInt(_v), 'w'); }
    function writeI16(_v) { Buf.Bytes.writen(argInt(_v), 'w'); }
    function writeU32(_v) { Buf.Bytes.writen(argInt(_v), 'i'); }
    function writeI32(_v) { Buf.Bytes.writen(argInt(_v), 'i'); }
    function writeF32(_v) { Buf.Bytes.writen(argFloat(_v), 'f'); }
    function writeBool(_v) { Buf.Bytes.writen(_v ? 1 : 0, 'b'); }
    function writeString(_v) { Buf.writeString(argString(_v)); }
    function getMetaData() { return Meta; }
    function getFileName() { return Meta.FileName; }
    // A storage is written between beginWrite() and endWrite(), which stores it.
    function beginWrite() { Buf = CT.SaveBuffer(); }
    function endWrite() { if (OnEnd != null) OnEnd(this); }
};
CT.SaveInputStream <- class {
    Buf = null; Meta = null;
    constructor(_buf, _meta) { Buf = _buf; Meta = _meta; }
    function readU8() { return Buf.read('b', 1); }
    function readI8() { return Buf.read('c', 1); }
    function readU16() { return Buf.read('w', 2); }
    function readI16() { return Buf.read('s', 2); }
    // The original's integers are 32-bit: a U32 at or above 2^31 reads back negative.
    function readU32() { return Buf.read('i', 4); }
    function readI32() { return Buf.read('i', 4); }
    function readF32() { return Buf.read('f', 4); }
    function readBool() { return Buf.read('b', 1) != 0; }
    function readString() { return Buf.readString(); }
    function getMetaData() { return Meta; }
    function getFileName() { return Meta.FileName; }
    function beginRead() {}
    function endRead() {}
};
// The original's stream class has both directions; the engine raises on the other one's.
foreach (n in Reading) CT.SaveOutputStream[n] <- (function (n) {
    return function (...) { throw n + ": the stream is being written"; };
})(n);
foreach (n in Writing) CT.SaveInputStream[n] <- (function (n) {
    return function (...) { throw n + ": the stream is being read"; };
})(n);

// ── PersistenceManager: the named storages saves and mods' data (MSU's) are kept in ──
CT.saves <- {};
local function opened(_save) {
    local buf = CT.SaveBuffer();
    buf.Bytes = clone _save.buf.Bytes;
    buf.Bytes.seek(0);
    buf.Strings = _save.buf.Strings;
    return CT.SaveInputStream(buf, _save.meta.copy());
}
::PersistenceManager.queryStorages <- function () {
    local out = [];
    foreach (s in CT.saves) out.push(s.meta.copy());
    return out;
};
::PersistenceManager.createStorage <- function (_name) {
    local meta = CT.SaveMeta();
    meta.Name = meta.FileName = _name;
    return CT.SaveOutputStream(CT.SaveBuffer(), meta, function (_out) {
        CT.saves[_name] <- {meta = _out.Meta.copy(), buf = _out.Buf};
    });
};
::PersistenceManager.loadStorage <- @(_name) _name in CT.saves ? opened(CT.saves[_name]) : null;
::PersistenceManager.deleteStorage <- function (_name) { if (_name in CT.saves) delete CT.saves[_name]; };
::PersistenceManager.deleteStorages <- function () { CT.saves.clear(); };

// ── world entities: the player party and what else World.spawnEntity makes ─────
CT.world.entities <- [];
CT.world.player <- null;
CT.world.tile <- null;
// The harness's settlement stand-ins, which a load re-registers as settlements' onInit would.
CT.world.settlements <- [];

local function labels() {
    local all = {};
    return {
        function addLabel(_n) {
            all[_n] <- {Visible = true, Text = "", Offset = null, Color = null, BackgroundColor = null,
                        BackgroundVisible = false, HAlign = 0, VAlign = 0, Size = 0, Z = 0};
            return all[_n];
        }
        function getLabel(_n) { return all[_n]; }
        function hasLabel(_n) { return _n in all; }
        function removeLabel(_n) { if (_n in all) delete all[_n]; }
    };
}

// A world entity of `_script` with the exe's natives, made as the exe makes it: the script
// (create), natives, then onInit; onAfterInit only for a new one, not a loaded one.
::__ctMakeWorldEntity <- function (_script, _id = null, _faction = 0, _fresh = true) {
    local e = CT.newInstance(_script);
    local bottom = e;
    while (bottom.getdelegate() != null) bottom = bottom.getdelegate();
    local fog = {visible = false, ignoreCollision = false};
    local extra = labels();
    extra.isVisibleInFogOfWar <- @() fog.visible;
    extra.setVisibleInFogOfWar <- function (_v) { fog.visible = _v; };
    extra.isIgnoringCollision <- @() fog.ignoreCollision;
    extra.setIgnoreCollision <- function (_v) { fog.ignoreCollision = _v; };
    extra.isActor <- @() false;
    foreach (k, v in extra) if (!bottom.rawin(k)) bottom[k] <- v;
    local stub = ::__ctStub("world_entity");
    foreach (k in ["registerThinker", "unregisterThinker", "setVisibility", "setAttackable", "setMovementSpeed",
                   "setDestination", "setPath", "setOrigin", "spawnParticleEffect", "getVisibility", "onUpdateTick",
                   "move", "fadeAndDie", "getDirection8To", "getDirectionTo", "getDirectionToPos", "getDistanceTo",
                   "getRelativePos", "getZOffset", "setZOffset", "isImportant", "setImportant", "isOutOfRange",
                   "isRenderedTop", "setRenderedTop", "isVisible", "setVisible", "isVisibleToEntity",
                   "isStoringColor", "moveSpriteScale", "removeAllLabels"])
        if (!bottom.rawin(k)) bottom[k] <- stub[k];
    local data = ::__ctInjectEntityNatives(e, _faction, _id);
    data.tile = CT.world.tile;
    CT.world.entities.push(e);
    if (_script == "scripts/entity/world/player_party") CT.world.player = e;
    e.onInit();
    if (_fresh) ::__ctCallIf(e, "onAfterInit");
    data.initialized = true;
    return e;
};

local function scriptOf(_e) { return CT.byHash[_e.ClassNameHash]; }

// ── World.save / World.load ──────────────────────────────────────────────────
CT.saveCallbacks <- {beforeSave = null, save = null, beforeLoad = null, load = null};
foreach (n, field in {setOnBeforeSaveCallback = "beforeSave", setOnSaveCallback = "save",
                      setOnBeforeLoadCallback = "beforeLoad", setOnLoadCallback = "load"})
    ::World[n] <- (function (field) { return function (_fn) { CT.saveCallbacks[field] = _fn; }; })(field);

::World.getPlayerEntity <- function () { return CT.world.player; };
::World.spawnEntity <- function (_script, _x = 0, _y = 0) { return ::__ctMakeWorldEntity(_script); };
::World.getAllEntitiesAtPos <- function (_pos, _radius) { return clone CT.world.entities; };

// The rosters a save holds, by id: player (1) and guests (3) first, then the made ones;
// the temporary roster (2) isn't saved.
local function savedRosters() {
    local ids = [];
    foreach (id, _ in CT.world.rosters) if (id != 1 && id != 2 && id != 3) ids.push(id);
    // Mods pass string ids too (Clever Recruiter its mod id)
    ids.sort(@(a, b) typeof a == typeof b ? a <=> b : typeof a <=> typeof b);
    local out = [1, 3];
    out.extend(ids);
    return out;
}

// The order of the original's World.save (the engine's `save/original/export.rs`): metadata,
// onBeforeSave, the time, the rosters' units each with its onSerialize, the world entities'
// onSerialize, then onSave (the world state's managers).
::World.save <- function (_file, _label = null) {
    local meta = CT.SaveMeta();
    meta.Name = _label != null ? _label : _file;
    meta.FileName = _file;
    meta.setInt("modified", 0);
    local buf = CT.SaveBuffer(), out = CT.SaveOutputStream(buf, meta), cb = CT.saveCallbacks;
    if (cb.beforeSave != null) ::__ctCall(cb.beforeSave, ::World, out);
    buf.Bytes.writen(CT.time.virtual, 'f');
    local ents = CT.world.entities;
    buf.Bytes.writen(ents.len(), 'w');
    foreach (e in ents) {
        buf.writeString(scriptOf(e));
        buf.Bytes.writen(e.getID(), 'i');
        buf.Bytes.writen(e.getFaction(), 'i');
    }
    local rosters = savedRosters();
    buf.Bytes.writen(rosters.len(), 'w');
    foreach (id in rosters) {
        local units = ::World.getRoster(id).getAll();
        buf.Bytes.writen(id, 'i');
        buf.Bytes.writen(units.len(), 'w');
        foreach (u in units) {
            buf.writeString(scriptOf(u));
            buf.Bytes.writen(u.getID(), 'i');
            buf.Bytes.writen(u.getFaction(), 'i');
            u.onSerialize(out);
        }
    }
    foreach (e in ents) e.onSerialize(out);
    if (cb.save != null) ::__ctCall(cb.save, ::World, out);
    CT.saves[_file] <- {meta = meta, buf = buf};
    return true;
};

// The world cleared, onBeforeLoad, units re-made with their saved ids (create, onInit, then
// onDeserialize), the world entities' onDeserialize, then onLoad.
::World.load <- function (_file) {
    if (!(_file in CT.saves)) throw "no save named " + _file;
    local inp = opened(CT.saves[_file]), buf = inp.Buf, cb = CT.saveCallbacks;
    foreach (id, r in CT.world.rosters) r.clear();
    foreach (id in savedRosters()) if (id != 1 && id != 3) ::World.deleteRoster(id);
    CT.world.entities.clear();
    CT.world.player = null;
    if (cb.beforeLoad != null) ::__ctCall(cb.beforeLoad, ::World, inp);
    if (::World.EntityManager != null) ::World.EntityManager.m.Settlements.extend(CT.world.settlements);
    CT.time.virtual = buf.read('f', 4);
    local ents = [];
    for (local n = buf.read('w', 2), i = 0; i < n; i++) {
        local script = buf.readString(), id = buf.read('i', 4), faction = buf.read('i', 4);
        ents.push(::__ctMakeWorldEntity(script, id, faction, false));
    }
    for (local n = buf.read('w', 2), i = 0; i < n; i++) {
        local roster = ::World.getRoster(buf.read('i', 4));
        for (local m = buf.read('w', 2), j = 0; j < m; j++) {
            local script = buf.readString(), id = buf.read('i', 4), faction = buf.read('i', 4);
            local u = CT.newInstance(script);
            local data = ::__ctInjectEntityNatives(u, faction, id);
            u.onInit();
            data.initialized = true;
            u.onDeserialize(inp);
            roster.add(u);
        }
    }
    foreach (e in ents) e.onDeserialize(inp);
    if (cb.load != null) ::__ctCall(cb.load, ::World, inp);
    return true;
};
