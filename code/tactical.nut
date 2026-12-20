// A minimal battle map: a flat hex grid with the tile natives scripts reach (neighbours,
// distance, direction, occupancy, zones of control, properties), placing and removing entities,
// the tactical rosters, a breadth-first navigator, the turn bar's JS. Coordinates, directions and
// zones follow the engine's `squirrel-bb/src/native/tactical_grid/`. No visibility (all is seen),
// line of sight (always clear), heights or terrain.
local CT = ::__CT;

local Step = [[0, 1], [1, 0], [1, -1], [0, -1], [-1, 0], [-1, 1]];
CT.battle <- {tiles = null, w = 0, h = 0, active = false, entities = {},
    casualty = CT.makeRoster(), survivor = CT.makeRoster(), retreat = CT.makeRoster(), temporary = CT.makeRoster()};

local function axialIdx(_q, _r) {
    local b = CT.battle;
    if (_q < 0 || _q >= b.w || _r < -(_q / 2) || _r >= b.h - _q / 2) return null;
    return (_r + _q / 2) * b.w + _q;
}
local function sign(_v) { return _v > 0 ? 1 : _v < 0 ? -1 : 0; }

local function detail() {
    return ::__ctStub("detail", {Color = null, Saturation = 1.0, Scale = 1.0, Alpha = 255, Visible = true,
        Rotation = 0.0});
}

local function zone(_tile, _key, _f, _add) {
    if (_f == 0) return;
    for (local d = 0; d < 6; d++) {
        if (!_tile.hasNextTile(d)) continue;
        local z = _tile.getNextTile(d)[_key];
        if (_add) z.push(_f);
        else { local i = z.find(_f); if (i != null) z.remove(i); }
    }
}

local Tile = {
    function getEntity() { return this.__entity; }
    function hasNextTile(_d) { return axialIdx(this.Coords.X + Step[_d][0], this.Coords.Y + Step[_d][1]) != null; }
    function getNextTile(_d) {
        local i = axialIdx(this.Coords.X + Step[_d][0], this.Coords.Y + Step[_d][1]);
        if (i == null) throw "getNextTile: off the map";
        return CT.battle.tiles[i];
    }
    function getDistanceTo(_t) {
        local dq = this.Coords.X - _t.Coords.X, dr = this.Coords.Y - _t.Coords.Y;
        return (::abs(dq) + ::abs(dr) + ::abs(dq + dr)) / 2;
    }
    function getDirectionTo(_t) {
        local dq = sign(_t.Coords.X - this.Coords.X), dr = sign(_t.Coords.Y - this.Coords.Y);
        if (dq == 0) return dr == 1 ? 0 : 3;
        if (dq == 1) return dr == -1 ? 2 : 1;
        return dr == 1 ? 5 : 4;
    }
    function isSameTileAs(_t) { return _t != null && this.ID == _t.ID; }
    function hasLineOfSightTo(_t, _h = 0) { return true; }
    // Adding or removing a zone applies to the neighbours; counts read this tile. The
    // *OtherThan ones take the allied factions, an array.
    function addZoneOfControl(_f) { zone(this, "__zoc", _f, true); }
    function removeZoneOfControl(_f) { zone(this, "__zoc", _f, false); }
    function getZoneOfControlCount(_f) { return this.__zoc.filter(@(_, f) f == _f).len(); }
    function getZoneOfControlCountOtherThan(_allied) { return this.__zoc.filter(@(_, f) _allied.find(f) == null).len(); }
    function hasZoneOfControlOtherThan(_allied) { return this.getZoneOfControlCountOtherThan(_allied) > 0; }
    function addZoneOfOccupation(_f) { zone(this, "__zoo", _f, true); }
    function removeZoneOfOccupation(_f) { zone(this, "__zoo", _f, false); }
    function getZoneOfOccupationCount(_f) { return this.__zoo.filter(@(_, f) f == _f).len(); }
    function getZoneOfOccupationCountOtherThan(_allied) { return this.__zoo.filter(@(_, f) _allied.find(f) == null).len(); }
    function hasZoneOfOccupationOtherThan(_allied) { return this.getZoneOfOccupationCountOtherThan(_allied) > 0; }
    function getDirection8To(_t) {
        local deg = (::atan2(_t.Pos.X - this.Pos.X, _t.Pos.Y - this.Pos.Y) * 57.29578).tointeger();
        if (deg < 0) deg += 360;
        if (deg < 23 || deg > 336) return 0;
        foreach (i, lim in [68, 112, 158, 202, 248, 292]) if (deg < lim) return i + 1;
        return 7;
    }
    function addVisibilityForFaction(_f) {}
    function addVisibilityForCurrentEntity() {}
    function spawnDetail(...) { return detail(); }
    function spawnObject(...) { return null; }
    function removeObject() {}
    function clear(...) {}
    function setBrush(...) {}
    function setColor(...) {}
    function getTileBetweenThisAnd(_t) { return this; }
    function getPosBetweenThisAnd(_t) { return this.Pos; }
};

// The original's tiles are instances of the native (Sqrat) class ::TacticalTile: their methods are its
// slots and their computed properties getters in its __getTable (setters in __setTable), read through its
// _get, so mods that replace either (Reforged 0.9) change every tile. Tiles here are tables delegating to
// it (typeof "instance" all the same), with those properties' values kept in __p.
foreach (k, v in Tile) ::TacticalTile[k] <- v;
::TacticalTile.__getTable <- {
    function IsEmpty() { return this.__p.IsEmpty; }
    function IsOccupiedByActor() { return this.__p.IsOccupiedByActor; }
};
::TacticalTile.__setTable <- {
    function IsEmpty(_v) { this.__p.IsEmpty = _v; }
    function IsOccupiedByActor(_v) { this.__p.IsOccupiedByActor = _v; }
};
::TacticalTile._get <- function (_k) {
    if (_k in ::TacticalTile.__getTable) return ::TacticalTile.__getTable[_k].call(this);
    throw null;
};
::TacticalTile._set <- function (_k, _v) {
    if (_k in ::TacticalTile.__setTable) return ::TacticalTile.__setTable[_k].call(this, _v);
    throw null;
};
::TacticalTile._typeof <- @() "instance";

// As the engine's: the tile's IsCorpseSpawned follows the "Corpse" key.
local Properties = {
    function set(_k, _v) { this.Flags[_k] <- _v; if (_k == "Corpse") this.__tile.IsCorpseSpawned = true; }
    function add(_k) { this.Flags[_k] <- true; if (_k == "Corpse") this.__tile.IsCorpseSpawned = true; }
    function get(_k) { return _k in this.Flags ? this.Flags[_k] : null; }
    function has(_k) { return _k in this.Flags; }
    function remove(_k) {
        if (_k in this.Flags) delete this.Flags[_k];
        if (_k == "Corpse") this.__tile.IsCorpseSpawned = false;
    }
};

local function makeTile(_col, _row, _id) {
    local q = _col, r = _row - _col / 2;
    local tile = {
        ID = _id, X = q, Y = r, Coords = {X = q, Y = r}, SquareCoords = {X = _col, Y = _row},
        Pos = ::createVec(_col * 0.75 * 100.0, _row * 100.0 + (_col % 2) * 50.0),
        Level = 0, Type = ::Const.Tactical.TerrainType.FlatGround, Subtype = 0, BlendPriority = 0,
        __p = {IsEmpty = true, IsOccupiedByActor = false}, IsVisibleForPlayer = true, IsVisibleForEntity = true,
        IsDiscovered = true, IsBadTerrain = false, IsSpecialTerrain = false, IsDefensibleTerrain = false,
        IsHidingEntity = false, IsCorpseSpawned = false, IsContainingItems = false,
        IsContainingItemsFlipped = false, IsMarkedForImpact = false, Items = [],
        TVHeight = 0, TVLevelDisadvantage = 0, TVTerrain = 0, TVTotal = 0,
        Properties = {Effect = null, IsMarkedForImpact = false, Flags = {}}.setdelegate(Properties),
        __entity = null, __zoc = [], __zoo = []
    }.setdelegate(::TacticalTile);
    tile.Properties.__tile <- tile.weakref();
    return tile;
}

local function resize(_w, _h) {
    local b = CT.battle;
    b.w = _w; b.h = _h; b.tiles = ::array(_w * _h);
    for (local row = 0; row < _h; row++)
        for (local col = 0; col < _w; col++) {
            local id = row * _w + col;
            b.tiles[id] = makeTile(col, row, id);
        }
}

local function tileAt(_x, _y = null) {
    if (_y == null) { _y = _x.Y; _x = _x.X; }
    local i = axialIdx(_x, _y);
    if (i == null) throw "Tactical: tile (" + _x + ", " + _y + ") is off the map";
    return CT.battle.tiles[i];
}

// What an entity's natives do on a battle map: its tile, position, leaving the map, dying.
local function onMap(_e) {
    local bottom = _e;
    while (bottom.getdelegate() != null) bottom = bottom.getdelegate();
    local st = {tile = null};
    bottom.getTile <- function () { if (st.tile == null) throw "entity not on map"; return st.tile; };
    bottom.isPlacedOnMap <- @() st.tile != null;
    bottom.getPos <- @() st.tile != null ? st.tile.Pos : ::createVec(0, 0);
    bottom.__ctPlace <- function (_t) {
        st.tile = _t;
        _t.__entity = _e;
        _t.IsEmpty = false;
        _t.IsOccupiedByActor = _e.isActor();
        CT.battle.entities[_e.getID()] <- _e;
    };
    local unplace = function () {
        if (st.tile == null) return;
        st.tile.__entity = null;
        st.tile.IsEmpty = true;
        st.tile.IsOccupiedByActor = false;
        st.tile = null;
        local id = _e.getID();
        if (id in CT.battle.entities) delete CT.battle.entities[id];
    };
    bottom.__ctUnplace <- unplace;
    bottom.removeFromMap <- function () {
        if (st.tile == null) return;
        ::__ctCallIf(_e, "onRemovedFromMap");
        unplace();
    };
    bottom.die <- function () {
        ::__ctCallIf(_e, "onFinish");
        unplace();
    };
    bottom.setTile <- function (_t) { unplace(); bottom.__ctPlace(_t); };
}

local T = ::Tactical;
// Leaving a battle: its entities are off the map (isPlacedOnMap false), as the engine's clearScene leaves them.
T.clearScene <- function () {
    foreach (e in clone CT.battle.entities) e.__ctUnplace();
    CT.renderers.clear();
};
T.isActive <- @() CT.battle.active;
T.setActive <- function (_a) { CT.battle.active = _a; };
T.resizeScene <- function (_w, _h) { resize(_w, _h); };
T.getMapSize <- @() {X = CT.battle.w, Y = CT.battle.h};
T.isValidTile <- @(_x, _y) axialIdx(_x, _y) != null;
T.isValidTileSquare <- @(_x, _y) _x >= 0 && _y >= 0 && _x < CT.battle.w && _y < CT.battle.h;
T.getTile <- tileAt;
// No camera: every screen pixel is over the map's first tile (a hover there, as with the cursor at rest).
T.screenToTile <- @(_x, _y) ::createVec(0, 0);
T.getTileSquare <- function (_x, _y = null) {
    if (_y == null) { _y = _x.Y; _x = _x.X; }
    return CT.battle.tiles[_y * CT.battle.w + _x];
};
T.getEntityByID <- function (_id) {
    if (_id in CT.battle.entities) return CT.battle.entities[_id];
    // The exe finds any live entity by id, roster bros off the battle map too.
    foreach (r in CT.world.rosters) foreach (e in r.members) if (e.getID() == _id) return e;
    return null;
};
// An actor made as the exe makes it: created, placed on its tile, onInit, onAfterInit, onPlacedOnMap
// (onInit's skills may read the tile, e.g. serpent_racial).
T.spawnEntity <- function (_script, _x = null, _y = null, _parent = null) {
    // A part of a multi-tile entity (a lindwurm's tail) isn't modelled.
    if (_parent != null) throw "__Tales" in ::getroottable() ? ::__Tales.Unsupported("multi-tile entities (" + _script + ")") : "Tactical.spawnEntity: multi-tile entities aren't modelled";
    if (typeof _x == "table") { _y = _x.Y; _x = _x.X; }
    local e = CT.newInstance(_script);
    local data = ::__ctInjectEntityNatives(e);
    onMap(e);
    if (_x != null) e.__ctPlace(tileAt(_x, _y));
    e.onInit();
    ::__ctCallIf(e, "onAfterInit");
    data.initialized = true;
    if (_x != null) ::__ctCallIf(e, "onPlacedOnMap");
    return e;
};
T.addEntityToMap <- function (_e, _x, _y) {
    try { _e.__ctPlace; } catch (e) { onMap(_e); }
    if (_e.isPlacedOnMap()) return;
    _e.__ctPlace(tileAt(_x, _y));
    ::__ctCallIf(_e, "onPlacedOnMap");
};
// The callbacks get (tile or actor, tag). Not in the original's walk order.
// Tiles as the original filters them (the engine's `tactical_grid/query.rs`): passable, empty if
// asked, out of other factions' zones of control when allies are listed, `TVTotal` at least the
// floor the 8-argument form puts before the allies; never the centre.
T.queryTilesInRange <- function (_tile, _min, _max, _onlyEmpty, ...) {
    local n = vargv.len(), floor = n == 4 ? vargv[0] : -9000;
    local allied = vargv[n - 3], fn = vargv[n - 2], tag = vargv[n - 1];
    foreach (t in CT.battle.tiles) {
        local d = t.getDistanceTo(_tile);
        if (d > 0 && d >= _min && d <= _max && t.Type != ::Const.Tactical.TerrainType.Impassable
                && (!_onlyEmpty || t.IsEmpty) && t.TVTotal >= floor
                && (allied.len() == 0 || !t.hasZoneOfControlOtherThan(allied)))
            ::__ctCall(fn, this, t, tag);
    }
};
T.queryActorsInRange <- function (_tile, _min, _max, _fn = null, _tag = null) {
    local out = [];
    foreach (e in CT.battle.entities) {
        local d = e.getTile().getDistanceTo(_tile);
        if (e.isActor() && d >= _min && d <= _max) out.push(e);
    }
    if (_fn != null) foreach (e in out) ::__ctCall(_fn, this, e, _tag);
    return out;
};
T.getCasualtyRoster <- @() CT.battle.casualty;
T.getSurvivorRoster <- @() CT.battle.survivor;
T.getRetreatRoster <- @() CT.battle.retreat;
T.getTemporaryRoster <- @() CT.battle.temporary;
// The camera, an instance of the native ::TacticalCameraBridge as the tiles are of ::TacticalTile: its
// properties are read and written through the class's __getTable/__setTable (Hardened proxies them).
local Cam = ::TacticalCameraBridge;
foreach (k, v in {getPos = @() ::createVec(0, 0), getBestLevelForTile = @(_t) 0, isCenteredOn = @(...) true,
                  isCenteredOnTile = @(...) true, isMovingToTile = @(...) false, isInsideScreen = @(...) true,
                  isMoving = @() false})
    Cam[k] <- v;
Cam.__getTable <- {};
Cam.__setTable <- {};
foreach (k in ["Zoom", "Level", "IsFlipped"])
    Cam.__getTable[k] <- (function (k) { return function () { return this.__p[k]; }; })(k);
foreach (k in ["Zoom", "Level"])
    Cam.__setTable[k] <- (function (k) { return function (_v) { this.__p[k] = _v; }; })(k);
Cam._get <- function (_k) { if (_k in Cam.__getTable) return Cam.__getTable[_k].call(this); throw null; };
Cam._set <- function (_k, _v) { if (_k in Cam.__setTable) return Cam.__setTable[_k].call(this, _v); throw null; };
Cam._typeof <- @() "instance";
local camera = {__p = {Zoom = 1.0, Level = 0, IsFlipped = false}}.setdelegate(Cam);
T.getCamera <- @() camera;
// A navigator for a flat open map: shortest paths over empty tiles (breadth first, not the
// original's A* with its costs and tie-breaks); travel moves at once, step by step through
// onMovementStep, without free attacks or ZOC stops.
local nav = {path = []};
// A step whose onMovementStep throws is logged and taken, unpaid, as the original's travel takes it.
local function stepOk(_e, _t) {
    try { return _e.onMovementStep.acall([_e, _t, 0]); } catch (x) { CT.goOn(x); return true; }
}
// The original's is an instance of the native class ::TacticalNavigator; teleport is a Sqrat overload,
// dispatched by arity to its `__sqrat_ol_ teleport_<n>` slots, which mods replace (Reforged 0.9).
local navMethods = {
    createSettings = @() ::__ctBag(),
    function findPath(_from, _to, _settings, _acceptable = 0) {
        nav.path = [];
        local prev = {}, queue = [_from], goal = null;
        prev[_from.ID] <- null;
        for (local i = 0; i < queue.len() && goal == null; i++) {
            local t = queue[i];
            if (t.getDistanceTo(_to) <= _acceptable && (t.IsEmpty || t == _from)) { goal = t; break; }
            for (local d = 0; d < 6; d++) {
                if (!t.hasNextTile(d)) continue;
                local n = t.getNextTile(d);
                if (n.ID in prev || (!n.IsEmpty && n != _to)) continue;
                prev[n.ID] <- t;
                queue.push(n);
            }
        }
        if (goal == null) return false;
        local path = [];
        for (local t = goal; prev[t.ID] != null; t = prev[t.ID]) path.insert(0, t);
        nav.path = path;
        return true;
    }
    function getCostForPath(_e, _settings, _ap, _fatigue) {
        local costs = _settings.ActionPointCosts, fcosts = _settings.FatigueCosts;
        local ap = 0, fat = 0, n = 0, req = 0, freq = 0, reached = [_e.getTile()];
        foreach (t in nav.path) {
            local c = costs[t.Type], f = fcosts[t.Type];
            req += c; freq += f;
            if (n < reached.len() - 1 || ap + c > _ap || fat + f > _fatigue) continue;
            ap += c; fat += f; n++; reached.push(t);
        }
        local at = @(_back) reached[reached.len() > _back ? reached.len() - 1 - _back : 0];
        return {Tiles = n, End = at(0), LastBeforeEnd = at(1), SecondLastBeforeEnd = at(2),
            First = nav.path.len() ? nav.path[0] : at(0), ActionPointsRequired = req, ActionPoints = ap,
            FatigueRequired = freq, Fatigue = fat, IsComplete = n == nav.path.len(),
            IsMissingActionPoints = req > _ap, IsMissingFatigue = freq > _fatigue};
    }
    function getTurnsRequiredForPath(...) { return 1; }
    function clearPath() { nav.path = []; }
    function popLastWaypoint() { if (nav.path.len()) nav.path.pop(); }
    // Keeps the leading steps within `_d` of `_tile`, cut from the first one beyond.
    function clipPathToDistance(_tile, _d) {
        foreach (i, t in nav.path)
            if (t.getDistanceTo(_tile) > _d) { nav.path = nav.path.slice(0, i); return; }
    }
    function isTravelling(_e) { return false; }
    // Lands at once, as the engine's does out of the player's sight: refused onto an occupied tile or its own.
    function __teleport(_e, _tile, _onDone, _tag, _flag, _speed = 1.0) {
        if (!_tile.IsEmpty) return false;
        ::__ctCall(_e.onMovementStart, _e, _e.getTile(), 0);
        _e.setTile(_tile);
        ::__ctCall(_e.onMovementFinish, _e, _tile);
        if (_onDone != null) ::__ctCall(_onDone, ::getroottable(), _e, _tag);
        return true;
    }
    // Swaps two units at once, as two teleports the player sees (here every tile is seen): each landing calls
    // `onDone(unit, tag)`.
    function switchEntities(_a, _b, _onDone, _tag, _speed = 1.0) {
        local ta = _a.getTile(), tb = _b.getTile();
        ::__ctCall(_a.onMovementStart, _a, ta, 0);
        ::__ctCall(_b.onMovementStart, _b, tb, 0);
        _a.__ctUnplace();
        _b.__ctUnplace();
        _a.__ctPlace(tb);
        _b.__ctPlace(ta);
        foreach (p in [[_a, tb], [_b, ta]]) {
            ::__ctCall(p[0].onMovementFinish, p[0], p[1]);
            if (_onDone != null) ::__ctCall(_onDone, ::getroottable(), p[0], _tag);
        }
        return true;
    }
    function travel(_e, _ap, _fatigue) {
        local start = _e.getTile(), steps = [];
        foreach (t in nav.path) {
            if (!t.IsEmpty || !stepOk(_e, t)) break;
            steps.push(t);
        }
        nav.path = [];
        if (!steps.len()) return false;
        ::__ctCall(_e.onMovementStart, _e, start, steps.len());
        _e.setTile(steps.top());
        ::__ctCall(_e.onMovementFinish, _e, steps.top());
        return false;
    }
};
::TacticalNavigator <- class {
    IsTravelling = false;
    // The current path's steps, as the native property.
    function _get(_k) { if (_k == "NumPathWaypoints") return nav.path.len(); throw null; }
    function teleport(...) {
        vargv.insert(0, this);
        return this["__sqrat_ol_ teleport_" + (vargv.len() - 1)].acall(vargv);
    }
};
foreach (n in split("buildVisualisation clearVisualisation getLastSettings render update", " "))
    ::TacticalNavigator[n] <- (function (full) { return function (...) { ::__CT.stubCalls[full] <- (full in ::__CT.stubCalls ? ::__CT.stubCalls[full] : 0) + 1; }; })("TacticalNavigator." + n);
foreach (k, v in navMethods) ::TacticalNavigator[k] <- v;
::TacticalNavigator["__sqrat_ol_ teleport_5"] <- navMethods.__teleport;
::TacticalNavigator["__sqrat_ol_ teleport_6"] <- navMethods.__teleport;
local navigator = null;
// Made at first use, after the boot's hooks on the class.
T.getNavigator <- function () {
    if (navigator == null) navigator = ::TacticalNavigator();
    return navigator;
};
foreach (n in ["getHighlighter", "getShaker", "getWeather"])
    T[n] <- (function (n) { local s = ::__ctStub("Tactical." + n); return @() s; })(n);
// Its settings are filled in by scripts (schrat's fog) before being built.
local weather = ::__ctStub("Tactical.getWeather", {createCloudSettings = @() ::__ctBag(), createRainSettings = @() ::__ctBag()});
T.getWeather <- @() weather;
// The decals of a severed head, one per layer.
T.spawnHeadEffect <- function (_tile, _layers, ...) { return _layers.map(@(_) detail()); };
// A sprite effect: scripts set it up after spawning (throw_net flips it).
T.spawnSpriteEffect <- function (...) { return detail(); };

// The turn bar's JS (turnsequencebar_module.js) as the engine's `ui_client/turn_sequence_bar.rs`
// models it: an entity added or the front one removed arms a first-slot selection, which takes
// three pumps (onEntityEntersFirstSlot starts its turn, ...EnteredFirstSlot, ...Fully unlocks).
CT.bar <- {entries = [], armed = false, sel = null, seen = 0};
local function barId(_d) { return typeof _d == "table" ? _d.id : _d; }
local function barApply(_fn, _data) {
    local b = CT.bar;
    if (_fn == "clear") { b.entries.clear(); b.armed = false; }
    else if (_fn == "addEntity") {
        local id = barId(_data);
        foreach (e in b.entries) if (e.id == id && !e.removing) return;
        b.entries.push({id = id, removing = false});
        b.armed = true;
    } else if (_fn == "insertEntity") {
        local id = barId(_data), at = typeof _data == "table" && "index" in _data ? _data.index : 1;
        foreach (e in b.entries) if (e.id == id && !e.removing) return;
        if (at <= 0 && b.entries.len()) return;
        b.entries.insert(at < 0 ? 0 : at > b.entries.len() ? b.entries.len() : at, {id = id, removing = false});
    } else if (_fn == "removeEntity") {
        local id = barId(_data);
        foreach (i, e in b.entries) {
            if (e.id != id || e.removing) continue;
            if (b.entries.slice(0, i).filter(@(_, x) !x.removing).len() == 0) b.armed = true;
            e.removing = true;
            return;
        }
    }
}
// A screen's JS answers show/hide with onScreenShown/onScreenHidden a pump later.
CT.screenAnswers <- [];
CT.uiPump <- function () {
    // New connections first, as the engine's ui_client: a screen hears onScreenConnected; Modern Hooks'
    // JS asks for its files and resumes the held-back onInits; MSU's late JS has the main menu module
    // connect its backend (MSU's own screens).
    local conns = CT.newConnections;
    CT.newConnections = [];
    foreach (n in conns) {
        local obj = CT.jsModules[n];
        if (n.find("/") == null) ::__ctCallIf(obj, "onScreenConnected");
        if (n == "ModernHooksConnection") { obj.queryData(); obj.resumeOnInit(); }
        if (n == "MainMenuScreen/MainMenuModule") ::__ctCallIf(obj, "connectBackend");
    }
    local b = CT.bar, calls = CT.jsCalls, answers = CT.screenAnswers;
    CT.screenAnswers = [];
    foreach (a in answers) ::__ctCallIf(a[0], a[1]);
    for (; b.seen < calls.len(); b.seen++) {
        local c = calls[b.seen];
        if (c.handle.len() > 22 && c.handle.slice(-22) == "/TurnSequenceBarModule") barApply(c.fn, c.args);
        else if ((c.fn == "show" || c.fn == "hide") && c.handle in CT.jsModules)
            CT.screenAnswers.push([CT.jsModules[c.handle], c.fn == "show" ? "onScreenShown" : "onScreenHidden"]);
    }
    local module = null;
    foreach (k, m in CT.jsModules) if (k.len() > 22 && k.slice(-22) == "/TurnSequenceBarModule") module = m;
    if (module == null) return;
    if (b.sel != null) {
        local s = b.sel;
        b.sel = null;
        if (s.next == "entered") {
            module.onEntityEnteredFirstSlot(s.id);
            b.sel = {id = s.id, next = "fully"};
        } else module.onEntityEnteredFirstSlotFully(s.id);
        return;
    }
    local removed = b.entries.filter(@(_, e) e.removing).len() > 0;
    b.entries = b.entries.filter(@(_, e) !e.removing);
    if (removed || !b.armed || !b.entries.len()) return;
    b.armed = false;
    local first = b.entries[0].id;
    if (module.onEntityEntersFirstSlot(first) != null) b.sel = {id = first, next = "entered"};
};
// Positions of makeTile's layout back to the tile's axial coordinates.
T.worldToTile <- function (_pos) {
    local col = ((_pos.X + 37.5) / 75.0).tointeger();
    local row = ((_pos.Y - (col % 2) * 50.0 + 50.0) / 100.0).tointeger();
    return {X = col, Y = row - col / 2};
};
T.tileToWorld <- @(_c) tileAt(_c.X, _c.Y).Pos;
// A projectile's flight time in ms (the hit is scheduled after it).
T.spawnProjectileEffect <- @(...) 100;
