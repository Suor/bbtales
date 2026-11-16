// `bbtales.py --env code`: bbtales's own prelude (bbtales.nut) and scenario files, driven here as the
// engine's runner (engine/src/bin/bbtales.rs) drives them, frame by frame. What needs the world map or
// its simulation is redone on codetest's stubs or raises ::BBTales.Unsupported. Output: the engine's
// events.log rows on stdout, which bbtales.py parses the same way.
local CT = ::__CT;
local root = getroottable();
local scripts = ::__CT_Scripts;   // bbtales.nut, the launch's head, the scenario files
local t0 = ::__ctClock();

local oneLine = CT.oneLine;
local function mark(_what) { print(format("RUNNER TIME %s %.3f\n", _what, ::__ctClock() - t0)); }
mark("menu");

// The engine's scripted player (its harness AUTOPLAY), for a battle that has no results screen to
// leave: once it is over, the battle is left as the screen's Leave button does.
::__autoplayEngage <- false;
::__autoplayFight <- false;
::__autoplayDieAsPlayers <- false;
::__autoplayPlayer <- null;
// The engine's scripted player (scripted_player.nut) plays through input paths code doesn't model: t.battle skips.
::__botTick <- function () {};
::__botPrefer <- null;
::__autoplay <- function () {
    if (!::BBTales.inBattle()) {
        if (!::BBTales.inWorld()) return;
        local screen = ::World.State.getEventScreen();
        if (screen != null && screen.isVisible() && !screen.isAnimating()) screen.onButtonPressed(0);
        return;
    }
    local st = ::Tactical.State;
    if (!st.isBattleEnded()) {
        if (::__autoplayFight) {
            foreach (bro in ::Tactical.Entities.getInstancesOfFaction(::Const.Faction.Player)) {
                if (!bro.m.IsControlledByPlayer) continue;
                local agent = ::new("scripts/ai/tactical/agents/military_melee_agent");
                agent.setActor(bro);
                bro.setAIAgent(agent);
                bro.m.IsControlledByPlayer = false;
                bro.m.__autoplayHanded <- true;
                if (::__autoplayDieAsPlayers) {
                    local kill = bro.kill;
                    bro.kill <- function (...) {
                        this.m.IsControlledByPlayer = true;
                        vargv.insert(0, this);
                        return kill.acall(vargv);
                    };
                }
                if (bro.isTurnStarted()) agent.onTurnStarted();
            }
        }
        if (::__autoplayPlayer != null) ::__autoplayPlayer();
        else {
            local bar = ::Tactical.TurnSequenceBar, active = bar.getActiveEntity();
            if (active != null && active.isPlayerControlled()) bar.onNextTurnButtonPressed();
        }
        return;
    }
    foreach (bro in ::World.getPlayerRoster().getAll()) {
        if (!("__autoplayHanded" in bro.m)) continue;
        delete bro.m.__autoplayHanded;
        bro.m.IsControlledByPlayer = true;
        local agent = ::new("scripts/ai/tactical/player_agent");
        agent.setActor(bro);
        bro.setAIAgent(agent);
        if (bro.rawin("kill")) delete bro.kill;
    }
    // The battle's end runs its scheduled parts (gatherBrothers, the results) first.
    if (!("__autoplayEndedAt" in st.m)) st.m.__autoplayEndedAt <- CT.time.frame;
    if (CT.time.frame - st.m.__autoplayEndedAt < 10) return;
    ::__lastCombatResult <- ::Tactical.Entities.getCombatResult();
    ::__ctLeaveBattle();
}

// The results screen's Leave: tactical_state.exitTactical, its loading screen's AboutToFinish to the
// world (onReturnedFromTactical: onCombatFinished), then the tactical state finishes.
::__ctLeaveBattle <- function () {
    local ts = CT.tacticalState;
    ts.exitTactical();
    // Its loading screen, once shown, tells the world (AboutToFinish), whose answer (FullyLoaded) finishes it.
    CT.settleUI();
    CT.battle.active = false;
    ::Stash.setLocked(false);
}

// The paused world's first update after a start or a load (world_state.onUpdate): the event manager runs once,
// Legends' special events fire then.
local function updateOnce() {
    local ws = ::World.State;
    if (!ws.isPaused() || !ws.m.IsTriggeringContractUpdatesOnce || ws.getMenuStack().hasBacksteps()
        || ::LoadingScreen.isAnimating() || ::LoadingScreen.isVisible()) return;
    ws.m.IsTriggeringContractUpdatesOnce = false;
    ::World.Contracts.update(true);
    ::World.Events.update();
}

// One frame (1/60 s of game time): a battle's (turns, AI, its end) or the world's, which only has its
// clock, scheduled events and first update here (no simulation); then the scripted player.
local function frame() {
    if (::BBTales.inBattle()) ::CT.battleFrame(1);
    else {
        CT.time.virtual += 1.0 / 60; CT.time.real += 1.0 / 60; CT.time.frame++;
        CT.updateStates();
        local due = clone CT.events;
        CT.events.clear();
        foreach (e in due) ::__ctCall(e.fn, e.env, e.data);
        if (::BBTales.inWorld()) updateOnce();
        CT.uiPump();
    }
    ::__autoplay();
}

// The root state and the main menu, as the engine has them before it runs the scripts.
::__ctBootRoot();
// The menu's tactical scenarios build their maps from templates the flat map doesn't model.
if (CT.getState("MainMenuState") != null) CT.getState("MainMenuState").scenario_menu_module_onPlayPressed = function (...) {
    throw ::BBTales.Unsupported("main-menu scenario battles: code has no maps for them");
};
foreach (i, path in scripts) {
    try { dofile(path, true); }
    catch (e) {
        print("RUNNER " + (i == 0 ? "STOPPED " : "SCRIPT_FAILED ") + oneLine(path + ": " + e) + "\n");
        if (i == 0) return;
    }
}

// --- What differs from the engine: bbtales.nut's world-map waits redone on the stubs ---

// A load at once: the screens it showed on the way (the loading screen) aren't answered afterwards, those before
// it are (an event's hidden just before).
local function load(_name) {
    local before = CT.jsCalls.len();
    ::CT.load(_name);
    CT.jsCalls.resize(before);
    CT.screenAnswers.clear();
    // Then world_state.loading_screen_onScreenShown pops every menu, an event's screen too (it has no backstep).
    ::World.State.getMenuStack().popAll(true);
}

local Ctx = ::BBTales.Context;

Ctx.days <- function (_n, _opts = null) {
    throw ::BBTales.Unsupported("t.days: no world simulation");
}

// t.battle on codetest's flat map (::CT.startBattle): same options and result, but no terrain, line of
// sight, heights or the original's pathing (see README.md, Fidelity limits).
Ctx.battle <- function (_opts = null) {
    local opts = {spawn = "BanditRaiders", resources = 100, entities = null, faction = "Bandits",
        terrain = "tactical.plains", fight = true, retreat = false, enemyRetreat = "end", player = null, setup = null, maxFrames = 36000};
    if (_opts != null) foreach (k, v in _opts) opts[k] <- v;
    // A flat map and a slower AI than the engine's: auto runs battles there.
    if (::BBTales.Auto) throw ::BBTales.Unsupported("a battle in auto: the engine has the real map");
    if (opts.terrain != "tactical.plains") throw ::BBTales.Unsupported("a battle on " + opts.terrain + ": a flat map only");
    if (opts.player == ::__botTick) throw ::BBTales.Unsupported("the engine's scripted player (input paths)");
    local entities = [];
    local faction = ::World.FactionManager.getFactionOfType(::Const.FactionType[opts.faction]).getID();
    if (opts.entities != null) {
        foreach (e in opts.entities) {
            if (!("Faction" in e)) e.Faction <- faction;
            entities.push(e);
        }
    } else {
        ::Const.World.Common.addUnitsToCombat(entities, ::Const.World.Spawn[opts.spawn], opts.resources, faction);
    }
    if ("__lastCombatResult" in root) delete root.__lastCombatResult;
    ::__autoplayEngage = true;
    ::__autoplayFight = opts.fight && opts.player == null;
    ::__autoplayDieAsPlayers = true;
    ::__autoplayPlayer = opts.player == null ? null : @() ::BBTales.callWith(opts.player, [::BBTales.ctx()]);
    // As world_state.startScriptedCombat(): its saved equipment and clock (calling it would also reseed the battle
    // from Math.rand(), which here rolls other battles than the engine's anyway).
    local ws = CT.worldState;
    if (::Settings.getGameplaySettings().RestoreEquipment) ::World.Assets.saveEquipment();
    ws.m.CombatStartTime = ::Time.getVirtualTimeF();
    ::CT.startBattle({Entities = entities, CombatID = "BBTales", TerrainTemplate = opts.terrain, IsFleeingProhibited = false},
        32, 32, opts.setup);
    local ctx = this;
    return {
        desc = "the battle to end", max = opts.maxFrames,
        check = function (w) {
            if (!opts.retreat && ::BBTales.inBattle()) ::BBTales.noRetreat();
            if (::BBTales.inBattle()) ::BBTales.answerEnemyRetreat(opts.enemyRetreat == "end");
            if (::BBTales.inBattle() && ::Tactical.State.isBattleEnded() && !("survivors" in w))
                w.survivors <- ::BBTales.survivors();
            return "__lastCombatResult" in root && !::BBTales.inBattle();
        }
        status = function () {
            if (!::BBTales.inBattle()) return "not in battle";
            return "round " + ::Time.getRound() + ", alive " + ::BBTales.repr(::BBTales.survivors())
                + ", ended " + ::Tactical.State.isBattleEnded();
        }
        done = function () {
            ::__autoplayEngage = false;
            ::__autoplayFight = false;
            ::__autoplayPlayer = null;
            ctx.result = {result = "__lastCombatResult" in root ? ::__lastCombatResult : null, frames = this.frames,
                survivors = "survivors" in this ? this.survivors : null};
        }
    };
}

// Loads at once: no loading screen, no 4 s guard.
Ctx.load <- function (_name) {
    local loaded = false;
    return {
        desc = "loading " + _name, max = 10,
        check = function (w) {
            if (!loaded) { load(_name); loaded = true; }
            return true;
        }
        done = function () { if (::BBTales.inWorld()) ::World.State.setPause(true); }
    };
}

// A reload this env can't do (Unsupported) skips the tests left rather than stopping the launch.
local cantReload = null;
::BBTales.reloading = function () {
    if (!::BBTales.Fresh || ::BBTales.Reloaded >= ::BBTales.Index) return false;
    ::BBTales.Reloaded = ::BBTales.Index;
    if (cantReload != null) return false;
    ::BBTales.Skip = null;
    try { load("bbtales_fresh"); }
    catch (e) {
        if (::BBTales.Skip == null) throw e;
        cantReload = "the fresh=1 reload: " + ::BBTales.Skip;
        return false;
    }
    ::World.State.setPause(true);
    // The original's runner sees the world after the frame that runs it.
    updateOnce();
    return false;
}
local begin = ::BBTales.begin;
::BBTales.begin = function (_test) {
    if (cantReload == null) return begin(_test);
    _test = clone _test;
    _test.fn = function (t) { throw ::BBTales.Unsupported(cantReload); };
    return begin(_test);
}
// A battle a test leaves unfinished (a timeout, an error, Unsupported) is left with it: its AI would run on into
// the next test. Its errors on the way out are the test's.
local end = ::BBTales.end;
::BBTales.end = function (_error = null) {
    if (::BBTales.inBattle()) try { ::__ctLeaveBattle.call(root); } catch (e) {}
    return end(_error);
}

// --- The launch: a campaign (the real, hooked startNewCampaign without a map) or the main menu (no world) ---

local L = ::BBTales.Launch;
local ok = true;
if (L.mode == "campaign") {
    try { (function () {
        ::BBTales.runBeforeCampaign();
        foreach (k, v in ::BBTales.Campaign) {
            if (k == "seed") L.seed = v;
            else if (k == "origin") L.origin = v;
        }
        ::CT.startCampaign(L.origin, L.seed);
        // As the engine's fresh world: Day 1, 0:10.
        CT.time.virtual = 105.0 + 105.0 / 12 - 8;
        mark("campaign");
        ::BBTales.onCampaignStarted();
    }).call(root); } catch (e) {
        print("RUNNER STOPPED start campaign: " + oneLine(e) + "\n");
        ok = false;
    }
}
if (!ok) return;

::BBTales.start();
local frames = 0;
while (!::BBTales.Finished) {
    if (::__ctClock() - t0 > L.timeout) {
        print("RUNNER TIMEOUT after " + L.timeout + " s\n");
        return;
    }
    // Through .call(), as the engine's frame: the error handler logs an error the frame raises.
    try { frame.call(root); } catch (e) {}
    // What the frame couldn't do (Unsupported, e.g. in a battle's player function) ends the test at once.
    local c = ::BBTales.Current;
    if (::BBTales.Skip != null && c != null) {
        if (c.wait != null && "done" in c.wait) c.wait.done();
        ::BBTales.end();
    }
    frames++;
    try { ::BBTales.tick.call(::BBTales); }
    catch (e) {
        ::BBTales.tickFailed(oneLine(e));
    }
}
mark("done");
print("RUNNER FRAMES " + frames + "\n");
