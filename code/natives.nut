// Stubs of what the game exe provides natively: root functions, ::Math, ::Time, ::World,
// ::Tactical, rosters, entity natives. Only as much as the scripts reach in tests.
local CT = ::__CT;
local root = getroottable();

::__ctClock <- clock;
// Every call of a native we don't model is counted here, as "<object>.<name>".
CT.stubCalls <- {};
local function noteStub(_name) {
    CT.stubCalls[_name] <- (_name in CT.stubCalls ? CT.stubCalls[_name] : 0) + 1;
}
// An object answering any method with a no-op returning null, noting the call.
::__ctStub <- function (_name, _fields = null) {
    local t = _fields != null ? _fields : {};
    return t.setdelegate({
        function _get(_k) {
            // A free variable read with the native as `this` (vanilla's callbacks read `Const`) is
            // the root's, as in the original
            if (_k in root) throw null;
            local full = _name + "." + _k;
            return function (...) { noteStub(full); return null; };
        }
    });
}

// A native settings object: any field may be written, unwritten ones read as null.
::__ctBag <- function () {
    return {}.setdelegate({
        function _set(_k, _v) { this.rawset(_k, _v); }
        function _get(_k) { return null; }
    });
}

// ── logging ──────────────────────────────────────────────────────────────────
local function logRow(_level, _msg, _tag = "SQ") {
    CT.log.push({level = _level, msg = _msg});
    if (CT.rowSink != null) CT.rowSink(_level, _msg, _tag);
    else if (CT.verbose || _level == "error") print(_level.toupper() + " " + _msg + "\n");
}
// The exe's own error rows about scripts (its tag `Script`).
CT.scriptRow <- @(_msg) logRow("error", _msg, "Script");
root.logInfo <- @(_m) logRow("info", "" + _m);
root.logDebug <- @(_m) logRow("debug", "" + _m);
root.logWarning <- @(_m) logRow("warning", "" + _m);
root.logError <- @(_m) logRow("error", "" + _m);
root.logBeginGroup <- @(...) null;
root.logEndGroup <- @(...) null;
root.printStack <- @(...) null;
::__ctReportError <- function (_where, _file, _err) {
    logRow("error", _where + " " + _file + ": " + _err);
    if ("lastStack" in CT) foreach (f in CT.lastStack) logRow("debug", "  at " + f);
}
// A script error the exe logs with its stack: the engine's SCRIPT_ERROR block under bbtales, a log row otherwise.
CT.scriptError <- function (_e) {
    if (CT.rowSink == null) return ::__ctReportError("script", "", _e);
    print("SCRIPT_ERROR " + CT.oneLine(_e) + "\n");
    // As the engine's runner writes the exe's: `?` for an anonymous function, ten locals, values cut at 60 characters.
    if ("lastFrames" in CT) foreach (f in CT.lastFrames) {
        print("  at " + (f.func != null ? f.func : "?") + " (" + f.src + ":" + f.line + ")\n");
        local locals = [];
        foreach (l in f.locals) {
            if (locals.len() == 10) break;
            local i = l.find("=");
            locals.push(l.len() - i - 1 > 60 ? l.slice(0, i + 61) : l);
        }
        if (locals.len()) print("     " + CT.oneLine(locals.reduce(@(a, b) a + ", " + b)) + "\n");
    }
}

// ── root natives ─────────────────────────────────────────────────────────────
root.isSomethingToSee <- @() false;
root.isDevmode <- @() false;
root.isReleaseBuild <- @() true;
root.isSteamBuild <- @() true;
root.isScenarioDemo <- @() false;
root.isModified <- @() false;
root.isFirstCharacter <- @(...) false;
root.hasDLC <- @(_id) true;
root.hasAchievement <- @(...) false;
root.updateAchievement <- @(...) null;
root.getPersistentStat <- @(...) 0;
root.setPersistentStat <- @(...) null;
root.storeStatistics <- @(...) null;
root.doesBrushExist <- @(...) true;
root.reloadTextures <- @(...) null;
// Of a string Squirrel 3.0's own hash, its chars are signed; of an object its identity.
root.toHash <- function (_obj) {
    if (_obj == null) return 0;
    if (typeof _obj == "bool") return _obj ? 1 : 0;
    if (typeof _obj == "integer" || typeof _obj == "float") return _obj.tointeger();
    if (typeof _obj != "string") return _obj.tostring();
    local len = _obj.len(), hash = len, step = (len >> 5) | 1;
    for (local i = 0; len >= step; i++) {
        local c = _obj[i] & 0xFF;
        if (c > 127) c = c | 0xFF00;
        hash = hash ^ ((hash << 5) + (hash >>> 2) + c);
        len -= step;
    }
    return hash;
};
root.hexStringToInt <- function (_s) {
    local v = 0;
    foreach (c in _s.tolower()) v = v * 16 + (c >= 'a' ? c - 'a' + 10 : c - '0');
    return v;
};
root.removeFromBeginningOfText <- function (_prefix, _text) {
    return _text.find(_prefix) == 0 ? _text.slice(_prefix.len()) : _text;
};
// `%name%` placeholders from a [[name, value], ...] list.
root.buildTextFromTemplate <- function (_text, _vars) {
    foreach (v in _vars) _text = ::String.replace(_text, "%" + v[0] + "%", "" + v[1]);
    return _text;
};
root.createColor <- function (_s) {
    // R/G/B/A as the exe's color has them, 0-255 from "[#]rrggbb[aa]" (hex_skill rolls until they sum over 150)
    local c = {Hex = _s, r = 0, g = 0, b = 0, a = 1, R = 0, G = 0, B = 0, A = 255, varyRGB = function (...) {}};
    local hex = typeof _s == "string" && _s.len() > 0 && _s[0] == '#' ? _s.slice(1) : _s;
    if (typeof hex == "string" && hex.len() >= 6)
        foreach (i, k in ["R", "G", "B", "A"]) if (hex.len() >= 2 * i + 2) c[k] = ::hexStringToInt(hex.slice(2 * i, 2 * i + 2));
    return c;
};
root.createColorRGB <- function (_r, _g, _b) { return {r = _r, g = _g, b = _b, a = 1}; };
root.createColorWhite <- @() {r = 1, g = 1, b = 1, a = 1};
root.createVec <- function (_x, _y) {
    return {X = _x, Y = _y, function len() { return ::sqrt(X * X + Y * Y); }};
};
root.getVecDistance <- @(_a, _b) ::sqrt(::pow(_a.X - _b.X, 2) + ::pow(_a.Y - _b.Y, 2));
root.createTileTransition <- @() ::__ctStub("TileTransition");
root.crash <- function (...) { throw "crash()"; };
root.execute <- @(...) null;

// ── ::String ─────────────────────────────────────────────────────────────────
root.String <- {
    function replace(_s, _from, _to) {
        local out = "", i = 0, n = _from.len();
        if (n == 0) return _s;
        for (local j; (j = _s.find(_from, i)) != null; i = j + n) out += _s.slice(i, j) + _to;
        return out + _s.slice(i);
    }
    function contains(_s, _sub) { return _s.find(_sub) != null; }
    function remove(_s, _sub) { return this.replace(_s, _sub, ""); }
};

// ── ::Math: the script RNG is deterministic (xorshift32), seeded by seedRandom ─
local rng = {state = 2463534242};
local function next32() {
    local x = rng.state;
    x = x ^ ((x << 13) & 0xFFFFFFFF);
    x = x ^ (x >>> 17);
    x = x ^ ((x << 5) & 0xFFFFFFFF);
    rng.state = x & 0xFFFFFFFF;
    return rng.state;
}
local function num(_v) { local t = typeof _v; return t == "integer" || t == "float" ? _v : 0; }
root.Math <- {
    function rand(_min = null, _max = null) {
        // The exe's overload dispatcher finds the arity's native on `this`
        if (this != ::Math) throw "No overload matching this argument list found";
        if (_min == null) return next32() & 0x7FFFFFFF;
        // the exe takes integer bounds: float ones truncate
        _min = _min.tointeger(); _max = _max.tointeger();
        // as the exe's: an empty or inverted range gives its min, without a roll
        if (_max <= _min) return _min;
        // next32() and the span as unsigned: 3.0's 32-bit ints read their upper half as negative
        local r = next32(), n = _max - _min + 1;
        if (n <= 0) return _min + ((r ^ 0x80000000) >= (n ^ 0x80000000) ? r - n : r);
        return _min + (r >= 0 ? r % n : ((r >>> 1) % n * 2 + (r & 1)) % n);
    }
    function seedRandom(_seed) { rng.state = (_seed & 0xFFFFFFFF) || 1; }
    function seedRandomString(_s) { this.seedRandom(::__CT.classHash(_s)); }
    // As the exe's: abs/min/max are integer functions (floats truncate first), floor/ceil
    // return floats (vanilla divides by Math.floor(...) results that may be 0).
    // A non-number argument reads as 0, as the exe's Sqrat bindings (Legends passes null to min).
    function abs(_v) { _v = num(_v).tointeger(); return _v < 0 ? -_v : _v; }
    function absf(_v) { return ::fabs(num(_v)); }
    function floor(_v) { return ::floor(num(_v)); }
    function ceil(_v) { return ::ceil(num(_v)); }
    function round(_v) { _v = num(_v); return (_v < 0 ? _v - 0.5 : _v + 0.5).tointeger(); }
    function max(_a, _b) { _a = num(_a).tointeger(); _b = num(_b).tointeger(); return _a > _b ? _a : _b; }
    function min(_a, _b) { _a = num(_a).tointeger(); _b = num(_b).tointeger(); return _a < _b ? _a : _b; }
    function maxf(_a, _b) { _a = num(_a); _b = num(_b); return (_a > _b ? _a : _b).tofloat(); }
    function minf(_a, _b) { _a = num(_a); _b = num(_b); return (_a < _b ? _a : _b).tofloat(); }
    function pow(_a, _b) { return ::pow(_a, _b); }
    function getAngleTo(_a, _b) { return ::atan2(_b.Y - _a.Y, _b.X - _a.X); }
};

// ── ::Time: a virtual clock the tests move ───────────────────────────────────
CT.time <- {virtual = 0.0, real = 0.0, round = 0, frame = 0};
root.Time <- {
    // Whole milliseconds, as the original's; the F variants are seconds.
    function getVirtualTime() { return (CT.time.virtual * 1000).tointeger(); }
    function getVirtualTimeF() { return CT.time.virtual; }
    function getRealTime() { return (CT.time.real * 1000).tointeger(); }
    function getRealTimeF() { return CT.time.real; }
    function getExactTime() { return CT.time.real; }
    function getDelta() { return 0.016; }
    function getVirtualDelta() { return 0.016; }
    function getVirtualSpeed() { return 1.0; }
    function setVirtualSpeed(_s) {}
    function setVirtualTime(_t) { CT.time.virtual = _t; }
    function getFPS() { return 60; }
    function getFrame() { return CT.time.frame; }
    function getRound() { return CT.time.round; }
    function setRound(_r) { CT.time.round = _r; }
    function scheduleEvent(_type, _delay, _fn, _data) { CT.events.push({type = _type, fn = _fn, data = _data, env = this}); }
    function hasEventScheduled(_type = null) {
        foreach (e in CT.events) if (_type == null || e.type == _type) return true;
        return false;
    }
    function clearEvents(...) { CT.events.clear(); }
};
CT.events <- [];
::TimeUnit <- {Virtual = 0, Real = 1, Rounds = 2};
// The exe's enum in the const table (schrat reads getconsttable().CloudType).
::getconsttable().CloudType <- {Default = 0, Fog = 1, StaticFog = 2, SunHighlights = 3, Custom = 4};

// ── settings, UI, sound: no-ops ──────────────────────────────────────────────
// The installed exe's version (scripts-base may be older, see README).
root.GameInfo <- {
    function getVersionNumber() { return "1.5.2.3"; }
    function getVersion() { return "1.5.2.3"; }
    function getID() { return 0; }
    function getVersionName() { return ""; }
    function getBuildName() { return "codetest"; }
    function getRevisionNumber() { return 0; }
    function getBuildDate() { return ""; }
    function getCompany() { return "Overhype Studios"; }
};
root.Sound <- ::__ctStub("Sound");
root.Music <- ::__ctStub("Music");
root.Settings <- ::__ctStub("Settings", {
    function getGameplaySettings() { return CT.gameplay; }
    function getTempGameplaySettings() { return CT.tempGameplay; }
    function getControlSettings() { return CT.controls; }
    function getVideoMode() { return {UIScale = 1.0, Width = 1920, Height = 1080}; }  // tooltip.mouseHoverTile divides by UIScale
});
CT.gameplay <- ::__ctBag();
// As the original's executable starts them; bbtales.nut pins the gameplay ones.
CT.tempGameplay <- {FasterAIMovement = false, FasterPlayerMovement = false, HideTrees = false,
                    HighlightBlockedTiles = false, ShowOverlayStats = false, CameraLocked = false, ShowTracking = true};
CT.controls <- {UseHardwareCursor = false, UseDragStyleScrolling = true};
root.PersistenceManager <- ::__ctStub("PersistenceManager");
// JS handles: every Squirrel->JS call is recorded in CT.jsCalls as {handle, fn, args}.
CT.jsCalls <- [];
// The script object of each connected JS module, by handle name, to call back as its JS would.
CT.jsModules <- {};
// Connections not yet answered by the pump (CT.uiPump), as handle names.
CT.newConnections <- [];
local jsHandle;
jsHandle = function (_name) {
    local h = {
        function asyncCall(_fn, _data = null) {
            CT.jsCalls.push({handle = _name, fn = _fn, args = _data});
            // A screen's JS reports onScreenAnimating within the show/hide call, as in the original.
            if ((_fn == "show" || _fn == "hide") && _name.find("/") == null && _name in CT.jsModules)
                ::__ctCallIf(CT.jsModules[_name], "onScreenAnimating");
        }
        function call(_fn, _data = null) { CT.jsCalls.push({handle = _name, fn = _fn, args = _data}); return null; }
        function connectToModule(_id, _obj) {
            CT.jsModules[_name + "/" + _id] <- _obj;
            CT.newConnections.push(_name + "/" + _id);
            return jsHandle(_name + "/" + _id);
        }
    };
    return ::__ctStub("JS " + _name, h);
}
root.UI <- ::__ctStub("UI", {
    function connect(_name, _obj) { CT.jsModules[_name] <- _obj; CT.newConnections.push(_name); return jsHandle(_name); }
    function disconnect(...) {}
});

// ── entity natives (the C++ base every tactical entity's script table sits on) ─
local nextEntityID = {v = 1};
CT.renderers <- {};
local function sprite(_name) {
    return ::__ctStub("sprite", {
        Visible = true, Color = ::createColor("#ffffff"), Saturation = 1.0, Alpha = 255, Scale = 1.0,
        HasBrush = false, Brush = {Name = "", TextureName = ""}, ID = _name, Rotation = 0.0, Mirror = false,
        IgnoreAmbientColor = false, IsFadingDone = true,
        function setBrush(_b) { this.Brush = {Name = _b, TextureName = ""}; this.HasBrush = true; }
        function getBrush() { return this.Brush; }
        function resetBrush() { this.HasBrush = false; }
        function setBrightness(...) {}
        function setHorizontalFlipping(_f) { this.__flipped <- _f; }
        function isFlippedHorizontally() { return "__flipped" in this && this.__flipped; }
    });
}
::__ctInjectEntityNatives <- function (_e, _faction = 0, _id = null) {
    if (_id == null) _id = nextEntityID.v++;
    else if (_id >= nextEntityID.v) nextEntityID.v = _id + 1;
    local sprites = {}, data = {id = _id, faction = _faction, tile = null, initialized = false, storingColor = false};
    local natives = {
        function getID() { return data.id; }
        function getFaction() { return data.faction; }
        function setFaction(_f) { data.faction = _f; }
        function setFactionEx(_f) { data.faction = _f; }
        function isInitialized() { return data.initialized; }
        function isPlacedOnMap() { return data.tile != null; }
        function getTile() { if (data.tile == null) throw "entity not on map"; return data.tile; }
        function setTile(_t) { data.tile = _t; }
        function isActor() { return true; }
        function isDiscovered() { return true; }
        function setDiscovered(...) {}
        function isHiddenToPlayer() { return false; }
        function addSprite(_n) { sprites[_n] <- sprite(_n); return sprites[_n]; }
        function insertSprite(_n, ...) { return addSprite(_n); }
        function getSprite(_n) { if (!(_n in sprites)) sprites[_n] <- sprite(_n); return sprites[_n]; }
        function hasSprite(_n) { return _n in sprites; }
        function removeSprite(_n) { if (_n in sprites) delete sprites[_n]; }
        function getPos() { return ::createVec(0, 0); }
        function getSpriteOffset(_n) { return ::createVec(0, 0); }
        function removeFromMap() { data.tile = null; }
        // A render callback runs once a battle frame (CT.battleFrame); an offset move is done once its time is up.
        function setRenderCallbackEnabled(_on) {
            if (_on) CT.renderers[data.id] <- _e.weakref();
            else if (data.id in CT.renderers) delete CT.renderers[data.id];
        }
        function moveSpriteOffset(_n, _from, _to, _ms, _start) {
            return (CT.time.virtual - _start) * 1000 >= _ms;
        }
        // One flag per unit (the colours themselves aren't modelled): darkflight's AI waits on it.
        function storeSpriteColors() { data.storingColor = true; }
        function restoreSpriteColors() { data.storingColor = false; }
        function isStoringColor() { return data.storingColor; }
    };
    // On the base level, like the original's natives: what a script level defines wins.
    local bottom = _e;
    while (bottom.getdelegate() != null) bottom = bottom.getdelegate();
    local stub = ::__ctStub("entity");
    foreach (k, v in natives)
        if (!bottom.rawin(k)) bottom[k] <- v;
    foreach (k in ["setDirty", "setAlpha", "fadeIn", "fadeOut", "fadeTo", "setSpriteOffset",
                   "setBlockSight", "setSpriteOcclusion",
                   "setAlwaysApplySpriteOffset", "setPreventOcclusion", "setVisibleInFogOfWar",
                   "updateVisibility", "clearVisibility", "createOverlay", "setOverlayIcons",
                   "setOverlayValues", "fadeToStoredColors", "setSpriteColorization",
                   "setSpriteScaling", "setSpriteRenderToTexture", "copySpritesFrom", "setZ",
                   "setPos", "die", "setSpriteRenderToTexture"])
        if (!bottom.rawin(k)) bottom[k] <- stub[k];
    bottom.self <- @() _e;
    return data;
}

// A native's call of a script callback: through `acall`, so an error is logged as the exe's sq_call logs it, and
// the native goes on.
::__ctCall <- function (_fn, _env, ...) {
    return ::__ctCallv(_fn, _env, vargv);
}
::__ctCallv <- function (_fn, _env, _args) {
    local a = [_env];
    a.extend(_args);
    CT.handled <- false;
    try { return _fn.acall(a); }
    catch (e) {
        CT.goOn(e);
        // A call failing before the callee runs (its arity) skips the error handler: the exe logs it without a stack.
        if (!CT.handled) logRow("error", "" + e, "Script Error");
    }
}

// Run `_obj`'s `_name` if it has one, as the exe's ignore-missing calls: `in` sees only an
// object's own level, not the inherited methods.
::__ctCallIf <- function (_obj, _name) {
    local f;
    try { f = _obj[_name]; } catch (e) { return; }
    return ::__ctCall(f, _obj);
}

::__ctSpawn <- function (_script, _faction = 0) {
    // The native roster's create bypasses the script `new`, which mod_hooks wraps with its "new" hooks.
    local e = CT.newInstance(_script);
    local data = ::__ctInjectEntityNatives(e, _faction);
    e.onInit();
    ::__ctCallIf(e, "onAfterInit");
    data.initialized = true;
    return e;
}

// An instance, as the native roster: mod_hooks wraps a table roster's `create` in place on every
// World.getRoster(id) call, nesting its "new" hooks once more per call.
local Roster = class {
    members = null;
    constructor() { this.members = []; }
    function getAll() { return clone this.members; }
    function getSize() { return this.members.len(); }
    function get(_i) { return _i >= 0 && _i < this.members.len() ? this.members[_i] : {}; }
    function create(_script) { local e = ::__ctSpawn(_script); this.members.push(e); return e; }
    function add(_e) { this.members.push(_e); }
    function remove(_e) {
        foreach (i, m in this.members) if (m == _e) { this.members.remove(i); return; }
    }
    function clear() { this.members.clear(); }
    function getMembers() { return this.members; }
};

local function makeRoster() { return Roster(); }

CT.makeRoster <- makeRoster;

// ── ::World: rosters, time, flags; the script-made parts (Assets, State) come from the
// harness's world setup ───────────────────────────────────────────────────────
CT.world <- {rosters = {}, paused = false};
local function clockNow() {
    local t = CT.time.virtual, spd = 105.0, sod = t % spd;
    return {Time = t, SecondsPerDay = spd, SecondsPerHour = spd / 24, SecondsPerMinute = spd / 1440,
            SecondsOfDay = sod, Days = (t / spd).tointeger(), Hours = (sod / (spd / 24)).tointeger(),
            Minutes = 0, IsDaytime = true, TimeOfDay = 2, IsPaused = CT.world.paused};
}
// As the original's: one native (Sqrat) instance, a live view of the clock; its properties are
// getters in the class's __getTable (mods enumerate it), only IsPaused is writable.
local WorldTime = class {
    __getTable = {}
    function _get(_k) { if (_k in this.__getTable) return this.__getTable[_k](); throw null; }
    function _set(_k, _v) { if (_k != "IsPaused") throw null; CT.world.paused = _v; }
};
foreach (k, _ in clockNow()) WorldTime.__getTable[k] <- (function (k) { return @() clockNow()[k]; })(k);
local worldTime = WorldTime();
root.World <- ::__ctStub("World", {
    function getTime() { return worldTime; }
    function getPlayerRoster() { return this.getRoster(1); }
    function getTemporaryRoster() { return this.getRoster(2); }
    function getGuestRoster() { return this.getRoster(3); }
    function getRoster(_id) {
        if (!(_id in CT.world.rosters)) CT.world.rosters[_id] <- makeRoster();
        return CT.world.rosters[_id];
    }
    function createRoster(_id) { return this.getRoster(_id); }
    function deleteRoster(_id) { if (_id in CT.world.rosters) delete CT.world.rosters[_id]; }
    function getAllRosters() {
        local out = [];
        foreach (r in CT.world.rosters) out.push(r);
        return out;
    }
    function isDaytime() { return true; }
    function getMapSize() { return {X = 140, Y = 140}; }
    function getEntityByID(_id) { return null; }
    function getSpeedMult() { return 1.0; }
    function setSpeedMult(...) {}
    function getGlobalVisibilityMult() { return 1.0; }
    function getCamera() { return ::__ctStub("World.camera"); }
    function getWeather() {
        return ::__ctStub("World.weather", {createCloudSettings = @() ::__ctBag(), createBirdSettings = @() ::__ctBag()});
    }
});
root.Tactical <- ::__ctStub("Tactical", {
    function isActive() { return false; }
    function getEntityByID(_id) { return null; }
});

// Every native ::World and ::Tactical have in the original (parity goldens of the engine), as
// real slots: mods wrap them with `=`, which needs the slot. The ones not modelled above note
// their calls and return null.
local function fillNatives(_obj, _name, _names) {
    foreach (n in split(_names, " "))
        if (!_obj.rawin(n)) _obj[n] <- (function (full) { return function (...) { noteStub(full); return null; } })(_name + "." + n);
}
fillNatives(::World, "World", "canLoad clearScene clearTiles createRoster deleteRoster findNextRegion findNextTileOfType getAllEntitiesAndOneLocationAtPos getAllEntitiesAtPos getAllEntitiesVisibleAtPos getAllFootprintsAtPos getAllRosters getAllTilesOfRegion getCamera getDirection getEntityAtPos getEntityAtTile getEntityByID getGlobalVisibilityMult getGuestRoster getMapSize getNavigator getNumOfTilesWithType getPlayerEntity getPlayerPos getPlayerRoster getPlayerVisionRadius getRoster getSpeedMult getTemporaryRoster getTile getTileSquare getTime getWeather isDaytime isUsingFogOfWar isValidTile isValidTileSquare isVisible load move prepareRender presave queryTilesInRange render resizeScene save screenToTile setAmbientColor setFogOfWar setOnBeforeLoadCallback setOnBeforeSaveCallback setOnLoadCallback setOnSaveCallback setPlayerPos setPlayerVisionRadius setSpeedMult setVisible spawnEntity spawnFootprint spawnLocation spawnParticleEffect spawnRegionText spawnWaveSprite tileToWorld uncoverFogOfWar update updateTilesWithHeat worldToTile");
fillNatives(::Sound, "Sound", "play setAmbience setAmbienceVolume stopAmbience update");
fillNatives(::Music, "Music", "isPlaying setTrackList");
fillNatives(::Settings, "Settings", "getSoundVolume isHardwareSound load queryResolutionByIndex queryResolutionIndexByVideoMode queryResolutions save saveWithCustomVideoMode setHardwareSound setSoundVolume setVideoMode");
fillNatives(::UI, "UI", "getCursorOffsets getCursorPosition getCursorSize isCursorHardware isMouseOver setCursor setCursorHardware setCursorPosition");
fillNatives(::Tactical, "Tactical", "addEntityToMap addResource calculateTacticalValuesForTerrain clearBlockedTileHighlights clearHeat clearScene clearVisibility createBlockedTileHighlights fillHeat fillVisibility getCamera getCasualtyRoster getEntityByID getHighlighter getMapSize getNavigator getRetreatRoster getShaker getSurvivorRoster getTemporaryRoster getTile getTileSquare getWeather isActive isValidTile isValidTileSquare isVisible loadResources queryActorsInRange queryTilesInRange render resizeScene screenToTile setActive setAmbientColor setBlockedTileHighlightsVisibility setTransitions setVisible spawnAttackEffect spawnEntity spawnHeadEffect spawnIconEffect spawnParticleEffect spawnPoolEffect spawnProjectileEffect spawnSpriteEffect tileToWorld update worldToTile");

// The native classes the original exposes as root globals (mods hook their methods), as
// tables of noting stubs.
if (!("ControlSettings" in root)) root.ControlSettings <- {};
fillNatives(root.ControlSettings, "ControlSettings", "");
if (!("GameplaySettings" in root)) root.GameplaySettings <- {};
fillNatives(root.GameplaySettings, "GameplaySettings", "");
if (!("PersistenceManager" in root)) root.PersistenceManager <- {};
fillNatives(root.PersistenceManager, "PersistenceManager", "createStorage deleteStorage deleteStorages loadStorage queryStorages");
if (!("PersistenceStorageMetaData" in root)) root.PersistenceStorageMetaData <- {};
fillNatives(root.PersistenceStorageMetaData, "PersistenceStorageMetaData", "getCreationDate getFileName getFloat getInt getModificationDate getName getString getVersion hasData setFloat setInt setString setVersion");
if (!("TacticalCameraBridge" in root)) root.TacticalCameraBridge <- {};
fillNatives(root.TacticalCameraBridge, "TacticalCameraBridge", "addEntityOverlay cancelMovement climbBy getBestLevelForTile getPos isCenteredOn isCenteredOnPos isCenteredOnTile isInsideScreen isMoving isMovingToTile jumpTo move moveTo moveToExactly moveToPos moveToTile moveToTileSlowly quake queryEntityOverlays registerCallbacks removeEntityOverlay removeEntityOverlays render screenToWorld setLevelToHighestOnMap setPos unregisterCallbacks update updateEntityOverlays worldToScreen zoomBy zoomTo");
if (!("TacticalHighlighter" in root)) root.TacticalHighlighter <- {};
fillNatives(root.TacticalHighlighter, "TacticalHighlighter", "addOverlayIcon clear clearHighlights clearOverlayIcons highlightRangeOfSkill highlightZoneOfControl");
if (!("TacticalNavigator" in root)) root.TacticalNavigator <- {};
fillNatives(root.TacticalNavigator, "TacticalNavigator", "buildVisualisation clearPath clearVisualisation clipPathToDistance createSettings findPath getCostForPath getLastSettings getTurnsRequiredForPath isTravelling popLastWaypoint render switchEntities teleport travel update");
if (!("TacticalShaker" in root)) root.TacticalShaker <- {};
fillNatives(root.TacticalShaker, "TacticalShaker", "cancel shake");
if (!("TacticalTile" in root)) root.TacticalTile <- {};
fillNatives(root.TacticalTile, "TacticalTile", "addVisibilityForCurrentEntity addVisibilityForFaction addZoneOfControl addZoneOfOccupation clear getDirection getDirectionTo getDistanceTo getEntity getNextTile getPosBetweenThisAnd getTileBetweenThisAnd getZoneOfControlCount getZoneOfControlCountOtherThan getZoneOfOccupationCount getZoneOfOccupationCountOtherThan hasLineOfSightTo hasNextTile hasZoneOfControlOtherThan hasZoneOfOccupationOtherThan isSameTileAs removeObject removeZoneOfControl removeZoneOfOccupation setBrush setColor spawnDetail spawnObject");
if (!("TacticalWeather" in root)) root.TacticalWeather <- {};
fillNatives(root.TacticalWeather, "TacticalWeather", "buildCloudCover buildRain clear createCloudSettings createRainSettings setAmbientLightingColor setAmbientLightingPreset setAmbientLightingSaturation");
if (!("TempGameplaySettings" in root)) root.TempGameplaySettings <- {};
fillNatives(root.TempGameplaySettings, "TempGameplaySettings", "");
if (!("VideoMode" in root)) root.VideoMode <- {};
fillNatives(root.VideoMode, "VideoMode", "");
if (!("WorldCameraBridge" in root)) root.WorldCameraBridge <- {};
fillNatives(root.WorldCameraBridge, "WorldCameraBridge", "addEntityOverlay cancelMovement climbBy getPos isCenteredOnPos isInsideScreen isMovingToTile jumpTo move moveTo moveToPos moveToTile queryEntityOverlays registerCallbacks removeEntityOverlay removeEntityOverlays render screenToWorld setPos unregisterCallbacks update updateEntityOverlays worldToScreen zoomBy zoomTo");
if (!("WorldNavigationPath" in root)) root.WorldNavigationPath <- {};
fillNatives(root.WorldNavigationPath, "WorldNavigationPath", "getCurrent getLast getNext getNextNext getSize isAtWaypoint isEmpty pop pushBack pushFront");
if (!("WorldNavigator" in root)) root.WorldNavigator <- {};
fillNatives(root.WorldNavigator, "WorldNavigator", "createSettings findPath getLastSettings render update");
if (!("WorldTile" in root)) root.WorldTile <- {};
fillNatives(root.WorldTile, "WorldTile", "clear clearAllBut clearAndFade getBrush getDirection getDirectionTo getDistanceTo getNextTile getPosBetweenThisAnd getSurroundingTilesNotOfType getSurroundingTilesOfType getTileBetweenThisAnd hasDetailType hasNextTile isSameTileAs resetBrush setBrush setColor spawnDetail");
if (!("WorldWeather" in root)) root.WorldWeather <- {};
fillNatives(root.WorldWeather, "WorldWeather", "buildBirds buildCloudCover clear createBirdSettings createCloudSettings");
