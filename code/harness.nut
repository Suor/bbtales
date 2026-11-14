// Test registry and asserts (the names and semantics of bbtales's `t`), the test world.
local CT = ::__CT;
local tests = [];
::test <- function (_name, _fn) { tests.push({name = _name, fn = _fn}); };

::__ctRepr <- function (_v) {
    local t = typeof _v;
    if (t == "string") return "\"" + _v + "\"";
    if (t == "array") return _v.len() ? "[" + _v.map(::__ctRepr).reduce(@(a, b) a + ", " + b) + "]" : "[]";
    if (t == "table") {
        local keys = [];
        foreach (k, _ in _v) keys.push(k);
        keys.sort();
        if (!keys.len()) return "{}";
        return "{" + keys.map(@(k) k + " = " + ::__ctRepr(_v[k])).reduce(@(a, b) a + ", " + b) + "}";
    }
    return "" + _v;
};
::__ctEqual <- function (_a, _b) {
    local t = typeof _a;
    if (t != typeof _b) return _a == _b;
    if (t == "array") {
        if (_a.len() != _b.len()) return false;
        foreach (i, v in _a) if (!::__ctEqual(v, _b[i])) return false;
        return true;
    }
    if (t == "table" && _a.getdelegate() == null && _b.getdelegate() == null) {
        if (_a.len() != _b.len()) return false;
        foreach (k, v in _a) if (!(k in _b) || !::__ctEqual(v, _b[k])) return false;
        return true;
    }
    return _a == _b;
};

local function where() {
    for (local i = 2; i < 12; i++) {
        local info = ::getstackinfos(i);
        if (info == null) break;
        if (info.src.find("bbtales/code/") == null && info.src != "NATIVE") return info.src + ":" + info.line;
    }
    return "?";
}

local Ctx = class {
    name = null; failures = 0; probes = null;
    constructor(_name) { name = _name; probes = []; }
    function fail(_msg) {
        failures++;
        print("  ASSERT " + where() + " " + _msg + "\n");
        return false;
    }
    function eq(_actual, _expected, _msg = null) {
        if (::__ctEqual(_actual, _expected)) return true;
        return fail((_msg != null ? _msg + ": " : "") + "expected " + ::__ctRepr(_expected) + ", got " + ::__ctRepr(_actual));
    }
    function ok(_cond, _msg = "condition") { return _cond ? true : fail(_msg); }
    function near(_actual, _expected, _eps = 0.001, _msg = null) {
        if (::fabs(_actual - _expected) <= _eps) return true;
        return fail((_msg != null ? _msg + ": " : "") + "expected ~" + _expected + ", got " + _actual);
    }
    function throws(_fn, _sub = null) {
        try { _fn(); } catch (e) {
            if (_sub == null || ("" + e).find(_sub) != null) return true;
            return fail("threw " + e + ", expected " + _sub);
        }
        return fail("didn't throw");
    }
    function probe(_key, _v) { print("  PROBE " + _key + " = " + ::__ctRepr(_v) + "\n"); }
    function log(_msg) { print("  LOG " + _msg + "\n"); }
    function roster() { return ::World.getPlayerRoster().getAll(); }
};

// A new world for each test: world_state.onInit without the campaign start, the managers the
// scripts reach through ::World on a real (hooked) world_state instance.
// A stand-in for a part of the world map: under bbtales (--env code) what it doesn't model raises
// ::BBTales.Unsupported, so the test is skipped rather than run on a null.
::__ctWorldStub <- function (_name, _fields) {
    if (!("Unsupported" in ::BBTales)) return ::__ctStub(_name, _fields);
    return _fields.setdelegate({
        function _get(_k) { throw ::BBTales.Unsupported(_name + "." + _k + ": no world map"); }
    });
}

// The exe's state machine (as the engine's squirrel-bb `state_stack.rs`): `add` makes a state, tells
// its siblings (`onSiblingAdded`) and queues its `onInit` for the next update; `finish` flags it, the
// update finishes it (`onFinish`); show/hide run onShow/onHide.
CT.states <- [];        // {name, st, finishing}, in the order added
CT.pendingInit <- [];
local function callIfHas(_obj, _name, _args) {
    local f;
    try { f = _obj[_name]; } catch (e) { return; }
    _args.insert(0, _obj);
    return f.acall(_args);
}
local function stateNatives(_st, _name) {
    local vis = {v = false};
    foreach (k, v in {
        isVisible = @() vis.v,
        show = function () { vis.v = true; callIfHas(_st, "onShow", []); },
        hide = function () { vis.v = false; callIfHas(_st, "onHide", []); },
        finish = function () {
            foreach (c in CT.states) if (c.st == _st) { c.finishing = true; return; }
        },
        add = @(_n, _script) CT.addState(_n, _script),
        get = @(_n) CT.getState(_n),
        getName = @() _name,
        getParent = @() _st == CT.root ? null : CT.root,
        hasChildren = @() _st == CT.root && CT.states.len() > 0,
        finishChildren = function () { foreach (c in CT.states) c.finishing = true; CT.updateStates(); },
        sendMessageToSiblings = function (_msg) {
            foreach (c in clone CT.states) if (c.st != _st) callIfHas(c.st, "onSiblingSentMessage", [_name, _msg]);
        },
        // The AI's background task (Const.AI.ParallelizationMode), run once a battle frame.
        setBackgroundTaskCallback = function (_fn) { CT.backgroundTask <- _fn; },
        isBackgroundTaskSuspended = @() false,
        updateScene = @() null, renderScene = @() null, toFront = @() null, toBack = @() null
    }) _st[k] <- v;
    return vis;
}
CT.addState <- function (_name, _script) {
    local st = ::new(_script);
    stateNatives(st, _name);
    CT.states.push({name = _name, st = st, finishing = false});
    foreach (c in clone CT.states) if (c.st != st) callIfHas(c.st, "onSiblingAdded", [_name]);
    CT.pendingInit.push(st);
    return st;
};
CT.getState <- function (_name) {
    foreach (c in CT.states) if (c.name == _name) return c.st;
    return null;
};
// `_raise`: an error propagates (a battle's or a campaign's start fails), else it's reported.
CT.initPending <- function (_raise = false) {
    while (CT.pendingInit.len()) {
        local st = CT.pendingInit.remove(0);
        if (_raise) st.onInit();
        else try { st.onInit(); } catch (e) { ::__ctReportError("state", st.ClassName + ".onInit", e); }
    }
};
// Pump the UI until every call and connection is answered, as frames would.
CT.settleUI <- function () {
    for (local i = 0; i < 10; i++) {
        if (!CT.screenAnswers.len() && !CT.newConnections.len() && CT.bar.seen == CT.jsCalls.len()) return;
        CT.uiPump();
        CT.updateStates();
    }
};
// The update pass: flagged states are finished.
CT.updateStates <- function () {
    CT.initPending();
    foreach (c in clone CT.states) {
        if (!c.finishing) continue;
        CT.states.remove(CT.states.find(c));
        try { c.st.onFinish(); } catch (e) { ::__ctReportError("state", c.st.ClassName + ".onFinish", e); }
    }
};
// The root state, booted as the exe does: its onInit (Modern Hooks' and the mods' hooks: their
// root_state.onInit callbacks, MSU's persistent settings), shown, then the main menu's onInit. Modern
// Hooks defers vanilla's root and menu onInit until its JS connects: it is answered here at once.
::__ctBootRoot <- function () {
    local root = ::new("scripts/root_state");
    local vis = stateNatives(root, "RootState");
    CT.root <- root;
    ::RootState <- root;
    try { root.onInit(); } catch (e) { ::__ctReportError("root", "root_state.onInit", e); }
    vis.v = true;
    try { root.onShow(); } catch (e) { ::__ctReportError("root", "root_state.onShow", e); }
    for (local i = 0; i < 3; i++) {
        CT.initPending();
        try { CT.uiPump(); } catch (e) { ::__ctReportError("root", "UI", e); }
    }
    if (::Cursor != null) { ::Cursor.m.X = 0; ::Cursor.m.Y = 0; }  // the exe moves it before any script reads it
};

// The test world's per-run parts: rosters, world entities, battle, clock.
::__ctResetWorld <- function () {
    foreach (id, r in CT.world.rosters) r.clear();
    CT.world.entities.clear();
    CT.world.player = null;
    // Under bbtales a launch's saves (fresh=1's) outlive a new campaign, as on disk.
    if (!("Unsupported" in ::BBTales)) CT.saves.clear();
    CT.battle.active = false;
    CT.battle.entities.clear();
    foreach (r in [CT.battle.casualty, CT.battle.survivor, CT.battle.retreat, CT.battle.temporary]) r.clear();
    CT.time.virtual = 0.0;
    if (!("root" in CT)) ::__ctBootRoot();
    // A previous world quits to the main menu (exitGame: its loading screen tells the menu, which shows
    // and sends FullyLoaded, which finishes the world); one that doesn't is dropped.
    local old = CT.getState("WorldState");
    if (old != null) {
        CT.settleUI();
        try { old.exitGame(); } catch (e) { ::__ctReportError("world", "exitGame", e); }
        CT.settleUI();
        foreach (c in clone CT.states) if (c.name == "WorldState") CT.states.remove(CT.states.find(c));
    }
};

// No map: a few named stand-ins for the settlements descriptions and events name.
CT.standInSettlements <- function () {
    // Their m: the settlement script's own defaults, with the fields mods add to it.
    local m = ::__CT.protos["scripts/entity/world/settlement"].m;
    return CT.world.settlements = ["Grauwitz", "Hollenburg", "Ammerbach"].map(@(_n) ::__ctWorldStub("settlement", {
        m = ::__CT.deepClone(m),
        function getName() { return _n; }
        function getNameOnly() { return _n; }
        function getID() { return ::__CT.classHash(_n); }
        function getSize() { return 2; }
        function isMilitary() { return false; }
        function isSouthern() { return false; }
        function isIsolatedFromRoads() { return false; }
    }));
};

// A world without a campaign: world_state's managers made as its onInit makes them, but neither its
// UI nor init (no startNewCampaign).
::__ctNewWorld <- function () {
    ::__ctResetWorld();
    local ws = CT.addState("WorldState", "scripts/states/world_state");
    CT.pendingInit.remove(CT.pendingInit.find(ws));
    CT.worldState <- ws;
    ::World.State <- ::WeakTableRef(ws);
    // As world_state.onInit registers them.
    ::World.setOnLoadCallback(ws.onDeserialize.bindenv(ws));
    ::World.setOnBeforeLoadCallback(ws.onBeforeDeserialize.bindenv(ws));
    ::World.setOnSaveCallback(ws.onSerialize.bindenv(ws));
    ::World.setOnBeforeSaveCallback(ws.onBeforeSerialize.bindenv(ws));
    foreach (field, script in {
        Entities = "scripts/entity/world/entity_manager", Factions = "scripts/factions/faction_manager",
        Combat = "scripts/entity/world/combat_manager", Contracts = "scripts/contracts/contract_manager",
        Events = "scripts/events/event_manager", Ambitions = "scripts/ambitions/ambition_manager",
        Retinue = "scripts/retinue/retinue_manager", Crafting = "scripts/crafting/crafting_manager",
        Statistics = "scripts/statistics/statistics_manager", Flags = "scripts/tools/tag_collection",
        Assets = "scripts/states/world/asset_manager"
    }) {
        try { ws.m[field] = ::new(script); }
        catch (e) { ::__ctReportError("world", script, e); }
    }
    local m = ws.m;
    // The screens are script objects over JS handles, which UI.connect stubs.
    try { ws.onInitUI(); } catch (e) { ::__ctReportError("world", "onInitUI", e); }
    m.Entities.m.Settlements = CT.standInSettlements();
    ::World.EntityManager <- ::WeakTableRef(m.Entities);
    ::World.FactionManager <- ::WeakTableRef(m.Factions);
    ::World.Combat <- ::WeakTableRef(m.Combat);
    ::World.Contracts <- ::WeakTableRef(m.Contracts);
    ::World.Events <- ::WeakTableRef(m.Events);
    ::World.Ambitions <- ::WeakTableRef(m.Ambitions);
    ::World.Retinue <- ::WeakTableRef(m.Retinue);
    ::World.Crafting <- ::WeakTableRef(m.Crafting);
    ::World.Statistics <- m.Statistics;
    ::World.Flags <- m.Flags;
    ::World.Assets <- ::WeakTableRef(m.Assets);
};

// A file's setup, run after the new world (e.g. ::CT.startCampaign).
local beforeEach = [];
::beforeEach <- function (_fn) { beforeEach.push(_fn); };

::__ctRunTests <- function (_filter) {
    local passed = 0, failed = 0;
    if (CT.errors.len()) print("BOOT ERRORS " + CT.errors.len() + "\n");
    print(format("BOOT %.2f s\n", ::__CT_BootTime));
    foreach (t in tests) {
        if (_filter != "" && t.name.find(_filter) == null) continue;
        local ctx = Ctx(t.name);
        ::Math.seedRandom(CT.classHash(t.name));
        local status = "PASS";
        try {
            ::__ctNewWorld();
            CT.jsCalls.clear();
            CT.bar.seen = 0;
            foreach (fn in beforeEach) fn();
            CT.lastStack <- [];
            t.fn.call(getroottable(), ctx);
            if (ctx.failures) status = "FAIL";
        } catch (e) {
            status = "ERROR";
            print("  ERROR " + e + "\n");
            if ("lastStack" in CT) foreach (f in CT.lastStack) print("    at " + f + "\n");
        }
        print(status + " " + t.name + "\n");
        if (status == "PASS") passed++; else failed++;
    }
    print("RESULT " + passed + " passed, " + failed + " failed\n");
};

// ── helpers for tests: ::CT ──────────────────────────────────────────────────
::CT <- {};
// Set the world clock to day `_d` (World.getTime().Days == _d).
::CT.setDay <- function (_d) { CT.time.virtual = _d * 105.0 + 1.0; };

// A new campaign as the main menu starts it (its new-campaign module's Start, as bbtales.nut on the
// engine): the menu's loading screen adds the world state, which gets the settings from the menu and
// runs its real, hooked onInit (managers, UI, init: startNewCampaign, show). The map parts are
// stubbed: no worldgen or settlements (named stand-ins), the player party on a stub tile, only the
// factions that need none; the origin's onSpawnAssets and onInit run.
::CT.startCampaign <- function (_origin = "scenario.early_access", _seed = "codetest") {
    ::__ctResetWorld();
    local menu = CT.getState("MainMenuState");
    if (menu == null) throw "no main menu to start a campaign from";
    local fm = CT.protos["scripts/factions/faction_manager"];
    // The factions that need no settlements; the noble houses own none.
    fm.createFactions = function () {
        ::World.EntityManager.m.Settlements = CT.standInSettlements();
        foreach (f in ["createGenericEnemy", "createNobleHouses", "createBandits", "createBarbarians",
                "createNomads", "createOrcs", "createGoblins", "createUndead", "createZombies"]) {
            try { this[f](); } catch (e) { ::__ctReportError("campaign", "faction_manager." + f, e); }
        }
        // No world simulation, with what mods add to it on the instance (mods_hookNewObject) too.
        foreach (f in ["uncoverSettlements", "runSimulation"]) this[f] <- function (...) {};
    };
    foreach (f in ["uncoverSettlements", "runSimulation"]) fm[f] = function (...) {};
    CT.protos["scripts/entity/world/entity_manager"].buildRoadAmbushSpots = function (...) {};
    ::MapGen <- {function get(_n) { return ::__ctStub("worldmap", {getMinX = @() 140, getMinY = @() 140}); }};
    local tile = ::__ctStub("world_tile", {
        Type = ::Const.World.TerrainType.Plains, TacticalType = ::Const.World.TerrainTacticalType.Plains,
        Pos = ::createVec(0, 0), Coords = {X = 0, Y = 0}, SquareCoords = {X = 0, Y = 0}, ID = 1,
        HasRoad = false, IsOccupied = false, getDistanceTo = @(_t) 0
    });
    CT.world.tile = tile;
    // The real player party, on that tile (as the origins' onSpawnPlayer spawns it).
    foreach (sc in ::Const.ScenarioManager.m.Scenarios) sc.onSpawnPlayer = function () {
        ::World.State.m.Player = ::World.spawnEntity("scripts/entity/world/player_party", 0, 0);
    };
    if ("newCampaign" in ::BBTales) {
        ::BBTales.newCampaign();
        CT.uiPump();
        ::BBTales.startCampaign(_seed, _origin);
    } else menu.m.MainMenuScreen.getNewCampaignMenuModule().onStartButtonPressed({companyName = "Codetest Company",
        banner = "banner_1", combatDifficulty = 1, economicDifficulty = 1, budgetDifficulty = 1, ironman = false,
        explorationDifficulty = false, lateGameCrisis = 0, permanentDestruction = false, seed = _seed, origin = _origin});
    // The loading screen's show is answered (onScreenShown) the pump after; its listener adds the world.
    // MSU's new-campaign settings screen, if shown on the way, is saved as is (as bbtales on the engine).
    for (local i = 0; i < 6 && CT.getState("WorldState") == null; i++) {
        if ("MSU" in getroottable() && ::MSU.SettingsScreen.isVisible()) ::MSU.SettingsScreen.onSaveButtonPressed({});
        CT.uiPump();
    }
    if (CT.getState("WorldState") == null) throw "the main menu's loading screen didn't add the world";
    local ws = CT.getState("WorldState");
    CT.worldState <- ws;
    CT.initPending(true);
    // Its onShow hides the loading screen: answered, as the engine's start waits for.
    for (local i = 0; i < 4 && ::LoadingScreen.isVisible(); i++) CT.uiPump();
    CT.time.virtual = 1.0;
};

// Save the campaign as the in-game save does (world_state.saveCampaign -> World.save).
::CT.save <- function (_name) { CT.worldState.saveCampaign(_name); };
// Load a save in place, as the in-game load menu does (world_state.loadCampaign, which hooks
// wrap), past its guard against loads within 4 s of real time.
::CT.load <- function (_name) {
    CT.time.real += 5.0;
    CT.worldState.loadCampaign(_name);
};
// Save and load back at once.
::CT.saveLoad <- function (_name = "codetest") { ::CT.save(_name); ::CT.load(_name); };

// A battle as world_state.startScriptedCombat hands it to a new tactical_state, on a flat
// `_w` x `_h` map: its onInit and init (the map, Tactical.Entities.spawn placing the company and
// `_props.Entities`, the first round). Turns go on with ::CT.battleFrame; returns the state.
::CT.startBattle <- function (_props = {}, _w = 32, _h = 32, _setup = null) {
    local p = ::Const.Tactical.CombatInfo.getClone();
    p.TerrainTemplate = "tactical.plains";
    p.Tile = CT.world.tile;
    p.Music = ::Const.Music.NobleTracks;
    p.PlayerDeploymentType = ::Const.Tactical.DeploymentType.Line;
    p.EnemyDeploymentType = ::Const.Tactical.DeploymentType.Line;
    p.IsWithoutAmbience = true;
    p.IsFleeingProhibited = true;
    foreach (k, v in _props) p[k] <- v;
    // As bbtales's t.battle: entities without a faction are the bandits'.
    local bandits = ::World.FactionManager.getFactionOfType(::Const.FactionType.Bandits).getID();
    foreach (e in p.Entities) if (!("Faction" in e)) e.Faction <- bandits;
    if (_setup != null) _setup(p);
    ::MapGen <- {function get(_n) {
        return {getMinX = @() _w, getMinY = @() _h, fill = @(...) null, campify = @(...) null};
    }};
    ::Stash.setLocked(true);
    local ts = ::CT.addTactical();
    ts.setScenario(null);
    ts.setStrategicProperties(p);
    // As world_state's combat start: the world hides, and shows again from the loading screen on the return.
    local ws = CT.getState("WorldState");
    if (ws != null && ws.isVisible()) ws.hide();
    // Its onInit, queued by the add, connects the screen, whose connected listener runs init().
    CT.initPending(true);
    return ts;
};

// The tactical state, as the root state's add makes it, its onInit queued.
::CT.addTactical <- function () {
    CT.bar.entries.clear(); CT.bar.armed = false; CT.bar.sel = null; CT.bar.seen = CT.jsCalls.len();
    // A battle a test left unfinished (an error) is dropped, without its onFinish.
    foreach (c in clone CT.states) if (c.name == "TacticalFromWorldState") CT.states.remove(CT.states.find(c));
    local ts = ::RootState.add("TacticalFromWorldState", "scripts/states/tactical_state");
    CT.tacticalState <- ts;
    return ts;
};

// One frame of the battle (1/60 s): the scheduled events due (all queued so far, delays
// ignored), the UI's JS answers, the AI's background task, tactical_state.onUpdate (the active
// entity's turn, the end of the battle).
::CT.battleFrame <- function (_n = 1) {
    for (local i = 0; i < _n; i++) {
        CT.time.virtual += 1.0 / 60; CT.time.real += 1.0 / 60; CT.time.frame++;
        CT.updateStates();
        local due = clone CT.events;
        CT.events.clear();
        foreach (e in due) e.fn(e.data);
        CT.uiPump();
        if ("backgroundTask" in CT && CT.backgroundTask != null) CT.backgroundTask();
        // Weak references read back as the entity, or null once it's gone.
        foreach (id, e in clone CT.renderers) {
            if (e == null) delete CT.renderers[id];
            else e.onRender();
        }
        CT.tacticalState.onUpdate();
    }
};

// For helpers shared with bbtales scenarios.
::BBTales <- {Autoplay = true, equal = @(a, b) ::__ctEqual(a, b), repr = @(v) ::__ctRepr(v),
    inBattle = @() ::Tactical.isActive() && ::Tactical.State != null};
