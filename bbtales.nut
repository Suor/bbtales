// bbtales prelude: test registry, scheduler and helpers. Loaded at the main menu before the
// test files. The driver calls ::__Tales.tick() once a frame, outside any try, so an error
// in test code is an uncaught script error with its stack; the driver then calls
// ::__Tales.tickFailed().

::Tales <- {
    Campaign = {}        // overrides for the new-campaign settings, see ::__Tales.startCampaign()
    Autoplay = true      // answer events with their first button on the world map
    Lang = "en"          // the run's language, --lang
    Factors = []         // the user factors of the tale's column, its `// matrix:`
    Stages = []          // the tale's `// stages:`, in order
    Stage = null         // the stage this launch runs, one of Stages
}
// Whether the tale's column has this factor: factor("legends").
::Tales.factor <- function (_name) {
    return ::Tales.Factors.find(_name) != null;
}
// The text of the run's language: tr({en = "Farmer I", ru = "Батрак I"}).
::Tales.tr <- function (_byLang) {
    return _byLang[::Tales.Lang];
}

// The host's natives (js, shot), when it has a page, are in it already.
::__Tales <- ("__Tales" in ::getroottable() ? ::__Tales : {});
foreach (k, v in {
    Tests = []
    Setups = []
    CampaignSetups = []
    Only = null          // run only tests whose full name contains this, or those of an array of full names
    File = null          // the test file being loaded
    Index = 0
    Current = null
    Started = false
    Finished = false
    Fresh = false        // reload the campaign as it started before every test
    Reload = null
    Reloaded = -1         // the Index of the test the campaign was last reloaded for
    Forked = false        // this process is a fork of the launch's, made to run one test
    Unsaved = null       // set after loading a snapshot: unsaved world state as it was at the campaign start
    StableRng = false    // --stable-rng, see stableRng()
    Seed = 0             // the current test's seed
    Reseeds = 0
    Rand0 = 1            // the state of Math.rand()'s stream, see stableRng()
    Speed = {combat = 1.0, world = 1.0, js = null}  // --speed, see speedUp()
    Instant = false      // --speed instant, see idleUntil()
    KillAfterLoading = null  // a ::Tales.killAll() called under the loading screen
    KeysFrame = null     // MSU's update of the pressed keys, see instant()
    SpeedClash = null    // why a mod's own speed-up clashes with --speed, see speedUp()
    OurAgent = null      // the AI delays --speed set
    Env = "engine"       // code | engine | ui | app | game: what runs the scenarios, see bbtales.py --env
    Auto = false         // --env auto: an env may leave to the next what that one does better
    Has = {}             // the `needs` this env satisfies, set by the driver
    Skip = null          // why the current test is skipped, set by Unsupported()
}) ::__Tales[k] <- v;

// The same gameplay settings in every env (unpinned: a probed install's in the engine, a fresh install's in the
// original's prefix, none in code), the faster choice where it changes no outcome.
foreach (k, v in {AlwaysFocusCamera = false, AdjustCameraLevel = true, ShowOverlayStats = false,
                  ShowOrientationOverlays = true, FasterPlayerMovement = true, FasterAIMovement = true, AutoLoot = false,
                  AlwaysHideTrees = true, DontAutoEndTurns = true, AutoPauseAfterCity = false, RestoreEquipment = true})
    ::Settings.getGameplaySettings()[k] = v;

// Whether a screenshot has the whole frame: the map and portraits, not only the page.
::__Tales.drawsAll <- @() ::__Tales.Env == "app" || ::__Tales.Env == "game";

// What this env can't do: `throw ::__Tales.Unsupported("t.days")` ends the test as SKIP, not as a failure.
::__Tales.Unsupported <- function (_what) {
    ::__Tales.Skip = _what;
    return "unsupported in env " + ::__Tales.Env + ": " + _what;
}

// The RNG trace (docs/determinism.md): 2-arg Math.rand draws of the current test, counted and
// hashed (Enduriel's hash, below 2^31 for the original's 32-bit integers), a mark every 2000 draws; with `log` each
// draw and reseed goes to BBTALES_DRAWS rows with its call site. The engine's scripted player logs `n` too.
::__rng <- {n = 0, h = 0, marks = [], log = false, buf = [], pinned = null, rolls = []};
{
    local rand = ::Math.rand, seed = ::Math.seedRandom;
    local t = ::__rng, math = ::Math, leaf = "__sqrat_ol_ rand_2" in ::Math, tales = ::__Tales;
    ::Math.rand = function (a = null, b = null) {
        // The dispatcher looks for the arity's native on `this`
        if (leaf && this != math) throw "No overload matching this argument list found";
        if (a == null && b == null) return rand();
        // Past the overload dispatcher where there is one: a world takes a million draws, none of them a test's.
        if (tales.Current == null) return leaf ? math["__sqrat_ol_ rand_2"](a, b) : rand(a, b);
        // Draws of these callers (::__Tales.pinBattle) answer without drawing.
        if (t.pinned != null) {
            local c = ::getstackinfos(2);
            if (c != null && c.func in t.pinned && (t.pinned[c.func] == true || t.pinned[c.func](c.locals))) return a;
        }
        // t.rolls(): queued answers, the seeded stream not drawn.
        if (t.rolls.len() > 0 && (t.rolls[0].range == null || (t.rolls[0].range[0] == a && t.rolls[0].range[1] == b))) {
            local v = t.rolls[0].v;
            t.rolls.remove(0);
            if (v < a || v > b) throw "t.rolls: " + v + " is outside Math.rand(" + a + ", " + b + ")";
            if (t.log && ::__Tales.Current != null) ::__Tales.logDraw(a + "," + b + "=" + v + " rolls");
            return v;
        }
        local r = leaf ? math["__sqrat_ol_ rand_2"](a, b) : rand(a, b), n = ++t.n;
        // As the original has it, 32-bit: Reforged's rand(1, 99999999999).
        if (b > 2147483647 && typeof b == "integer") b = (b + 2147483648) % 4294967296 - 2147483648;
        local h = (t.h * 33 + r % 65521 + (a % 65521) * 3 + (b % 65521) * 5) % 1000003;
        // A float among them.
        if (typeof h != "integer")
            h = (t.h * 33 + r.tointeger() % 65521 + (a.tointeger() % 65521) * 3
                + (b.tointeger() % 65521) * 5) % 1000003;
        t.h = h < 0 ? h + 1000003 : h;
        if (n % 2000 == 0) t.marks.push(n + ":" + t.h);
        if (t.log && ::__Tales.Current != null) ::__Tales.logDraw(a + "," + b + "=" + r);
        return r;
    };
    ::Math.seedRandom = function (_s) {
        if (::__rng.log && ::__Tales.Current != null) ::__Tales.logDraw("seed " + _s);
        return seed(_s);
    };
}

// A draw with its call site (3 frames up from Math.rand), rows of 20.
::__Tales.logDraw <- function (_what) {
    local t = ::__rng, site = "";
    for (local l = 3; l < 7; l++) {
        local i = ::getstackinfos(l);
        if (i == null) break;
        local src = i.src.slice(i.src.find("scripts/") == null ? 0 : i.src.find("scripts/"));
        site += (l > 3 ? "/" : "") + i.func + "@" + src + ":" + i.line;
    }
    // An AI pick: whose, among which scores.
    local c = ::getstackinfos(3);
    if (c != null && c.func == "pickBehavior" && "this" in c.locals) {
        local agent = c.locals["this"], scores = [];
        foreach (b in agent.m.SortedBehaviors) scores.push(b.getID() + "=" + b.getScore());
        site += " " + agent.m.Actor.getName() + " [" + ::Tales.join(",", scores) + "]";
    }
    t.buf.push(t.n + " " + _what + " " + site);
    if (t.buf.len() >= 20) ::__Tales.flushDraws();
}

::__Tales.flushDraws <- function () {
    local t = ::__rng;
    if (t.buf.len() == 0) return;
    ::logInfo("BBTALES_DRAWS " + ::Tales.join(" ; ", t.buf));
    t.buf = [];
}

// The trace's state as a wait ends: a BBTALES_RNG row.
::__Tales.rngRow <- function (_what, _from) {
    local t = ::__rng;
    ::__Tales.flushDraws();
    local marks = [];
    foreach (m in t.marks) if (m.slice(0, m.find(":")).tointeger() > _from) marks.push(m);
    ::logInfo("BBTALES_RNG " + ::__Tales.Current.t.name + " | " + _what + ": draws " + _from + ".." + t.n + " hash " + t.h
        + " marks " + ::Tales.join(" ", marks));
}

// --- Registration (called at the top level of a test file) ---

// test(name, fn) or test(name, opts, fn): the body last.
// _opts.needs: what the test needs beyond the API (e.g. ["worldgen"]), skipped where the env lacks it.
// _opts.xfail: why it fails by design (a control showing a bug's cause): a failure is XFAIL, a pass XPASS, a failure.
::__Tales.test <- function (_file, _name, _opts, _fn = null) {
    if (_fn == null) { _fn = _opts; _opts = null; }
    else if (typeof _opts != "table") throw "test(\"" + _name + "\"): the options go before the body, test(name, opts, fn)";
    // A test outside stage() blocks belongs to the last stage.
    if (::Tales.Stage != null && !::__Tales.InStage && ::Tales.Stage != ::Tales.Stages.top()) return;
    local name = _file + "::" + _name;
    if (::__Tales.Only != null && (typeof ::__Tales.Only == "array" ? ::__Tales.Only.find(name)
                                   : name.find(::__Tales.Only)) == null) return;
    ::__Tales.Tests.push({name = name, fn = _fn, needs = _opts != null && "needs" in _opts ? _opts.needs : [],
                          xfail = _opts != null && "xfail" in _opts ? _opts.xfail : null});
}

// stage(name, fn): fn registers the tests of that stage of the tale's `// stages:`, run in its launch.
::__Tales.InStage <- false;
::__Tales.stage <- function (_name, _fn) {
    if (::Tales.Stages.find(_name) == null) throw "stage(\"" + _name + "\"): no such stage in the tale's `// stages:`";
    if (_name != ::Tales.Stage) return;
    ::__Tales.InStage = true;
    try { _fn(); } catch (e) { ::__Tales.InStage = false; throw e; }
    ::__Tales.InStage = false;
}

// Runs at the main menu before New Campaign: set MSU settings, Const tweaks, ::Tales.Campaign.
::__Tales.beforeCampaign <- function (_fn) {
    ::__Tales.Setups.push(_fn);
}

// Runs once the campaign has started or loaded, before the tests and their fresh save: what each test starts with.
::Tales.setupCampaign <- function (_fn) {
    ::__Tales.CampaignSetups.push(_fn);
}

// A tale file's top level runs in this table: its test(), beforeCampaign() and setupCampaign() without new globals.
::__Tales.env <- function (_file) {
    ::__Tales.File = _file;
    return {
        test = function (_name, _a, _b = null) { ::__Tales.test(_file, _name, _a, _b); },
        stage = ::__Tales.stage
        beforeCampaign = ::__Tales.beforeCampaign
        setupCampaign = ::Tales.setupCampaign
    }.setdelegate(::getroottable());
}

// A mod's smoke tests, named "<_prefix>: ..." (README, `::Tales`).
::Tales.smokeTests <- function (_mod, _prefix = "smoke") {
    local reg = @(_name, _fn, _needs = ["worldgen"])
        ::__Tales.test(::__Tales.File, _prefix + ": " + _name, {needs = _needs}, _fn);
    reg(_mod + " is loaded", @(t) t.eq(::Tales.hasMod(_mod), true, _mod + " registered"), []);
    reg("battle, days, save/load", ::Tales.smokeLoop());
    reg("recruits, shops, tooltips", ::__Tales.smokeTowns);
    reg("a second campaign", function (t) {
        // Reforged's origins of random backgrounds make Modular Vanilla create each settlement,
        // location and situation while the campaign starts, and drop them
        local origin = "scenario.rf_random_trio";
        if (::Const.ScenarioManager.getScenario(origin) == null) origin = "scenario.early_access";
        yield t.newCampaign({origin = origin});
        yield ::__Tales.smokeStart(t, origin);
        t.save("smoke_second");
        yield t.load("smoke_second");
        t.eq(::World.Assets.getOrigin().getID(), origin, "origin after load");
    });
}

// Origins whose own code throws on the engine alone: Legends' has `Math.rand(1, 100 <= 50)`, the
// engine refuses the bool, the original takes it.
::__Tales.BrokenOrigins <- ["scenario.legend_escaped_slaves", "scenario.legends_escaped_slaves"];

// Tests starting a campaign with each origin the game offers, split in _parts to run in parallel.
::Tales.originTests <- function (_parts = 2) {
    for (local i = 0; i < _parts; i++) {
        local part = i;
        ::__Tales.test(::__Tales.File, "origins, part " + (part + 1) + " of " + _parts,
                       {needs = ["worldgen"]}, function (t) {
            local ids = [];
            foreach (s in ::Const.ScenarioManager.m.Scenarios) {
                local id = s.getID();
                if (!s.isValid() || id == "scenario.random" || id == "scenario.tutorial") continue;
                if (t.env != "game" && ::__Tales.BrokenOrigins.find(id) != null) continue;
                ids.push(id);
            }
            ids.sort();
            ids = ids.filter(@(n, _) n % _parts == part);
            if (ids.len() > 1 && "__fork" in ::getroottable()) {
                local own = ::__Tales.forkOrigins(t, ids);
                yield t.newCampaign({origin = ids.top()});
                yield ::__Tales.smokeStart(t, own.origin);
                if (own.forked && t.fails == 0) ::__forkDone();
                return;
            }
            foreach (id in ids) {
                t.log(id);
                yield t.newCampaign({origin = id});
                yield ::__Tales.smokeStart(t, id);
            }
        });
    }
}

// The next campaign is started with each of _ids, its world made once: where the start first reads
// the origin, a fork goes on with each but the last, this process's. Returns whose each one is.
::__Tales.forkOrigins <- function (t, _ids) {
    local own = {origin = _ids.top(), forked = false}, seed = ::Math.seedRandomString;
    local pick = function () {
        foreach (i, id in _ids) {
            local last = i == _ids.len() - 1;
            own.forked = !last && ::__fork();
            if (!own.forked && !last) continue;
            own.origin = id;
            t.log(id);
            return ::Const.ScenarioManager.getScenario(id);
        }
    };
    // What a start does first.
    ::Math.seedRandomString = function (_s) {
        local s = "State" in ::World && ::World.State != null ? ::World.State.m.CampaignSettings : null;
        if (s != null) {
            ::Math.seedRandomString = seed;
            delete s.StartingScenario;
            s.setdelegate({_get = function (_key) {
                if (_key != "StartingScenario") throw null;
                s.setdelegate(null);
                s.StartingScenario <- pick();
                return s.StartingScenario;
            }});
        }
        return seed(_s);
    };
    return own;
}

// A wait checking the campaign just started: its origin and company.
::__Tales.smokeStart <- function (t, _origin) {
    t.eq(::World.Assets.getOrigin().getID(), _origin, "origin");
    t.ok(t.roster().len() > 0, _origin + ": nobody in the company");
    return t.frames(1);
}

// Tooltips the world map shows of a bro: his background, skills but the active ones, items.
::__Tales.smokeBro <- function (_bro) {
    _bro.getBackground().getTooltip();
    foreach (skill in _bro.getSkills().m.Skills)
        if (!skill.isHidden() && !skill.isType(::Const.SkillType.Active)) skill.getTooltip();
    foreach (item in _bro.getItems().getAllItems()) item.getTooltip();
}

::__Tales.smokeTowns <- function (t) {
    foreach (bro in t.roster()) ::__Tales.smokeBro(bro);
    local recruits = 0, goods = 0;
    foreach (town in ::World.EntityManager.getSettlements()) {
        town.updateRoster(true);
        town.updateShop(true);
        foreach (bro in ::World.getRoster(town.getID()).getAll()) {
            ::__Tales.smokeBro(bro);
            recruits++;
        }
        foreach (building in town.m.Buildings) {
            local stash = building != null ? building.getStash() : null;
            if (stash == null) continue;
            foreach (item in stash.getItems()) if (item != null) { item.getTooltip(); goods++; }
        }
    }
    t.ok(recruits > 0, "no recruits in the world");
    t.ok(goods > 0, "no goods in the world");
}

// The core loop of a smoke test: an AI battle won with nobody lost, 2 days, a save loaded.
::Tales.smokeLoop <- function (_spawn = "BanditRaiders") {
    return function (t) {
        ::Tales.toughen();
        local n = t.roster().len();
        local restore = ::Tales.tolerateRfAI();
        yield t.battle({spawn = _spawn, resources = 60});
        restore();
        t.probe("result", t.result);
        t.eq(t.result.survivors.enemies, 0, "won");
        t.eq(t.roster().len(), n, "nobody died");
        yield t.days(2);
        local saved = t.roster().len();  // the days may bring a recruit (Legends)
        t.save("smoke");
        yield t.load("smoke");
        t.eq(t.roster().len(), saved, "roster after load");
    };
}

// --- Value printing and comparison ---

::Tales.repr <- function (_v, _depth = 0) {
    switch (typeof _v) {
        case "string": return "\"" + _v + "\"";
        case "null": return "null";
        case "array":
            if (_depth > 4) return "[...]";
            local parts = [];
            foreach (x in _v) parts.push(::Tales.repr(x, _depth + 1));
            return "[" + ::Tales.join(", ", parts) + "]";
        case "table":
            if (_depth > 4) return "{...}";
            local keys = [];
            foreach (k, _ in _v) keys.push(k);
            keys.sort(@(a, b) a.tostring() <=> b.tostring());
            local parts = [];
            foreach (k in keys) parts.push(k + " = " + ::Tales.repr(_v[k], _depth + 1));
            return "{" + ::Tales.join(", ", parts) + "}";
        case "instance":
            try { if (_v.isNull()) return "instance:null"; } catch (e) {}
            try { if ("ClassName" in _v) return "instance:" + _v.ClassName; } catch (e) {}
            return "instance";
        default: return _v.tostring();
    }
}

::Tales.join <- function (_sep, _arr) {
    local s = "";
    foreach (i, x in _arr) s += (i > 0 ? _sep : "") + x;
    return s;
}

::Tales.equal <- function (_a, _b) {
    local ta = typeof _a, tb = typeof _b;
    if (ta == "array" && tb == "array") {
        if (_a.len() != _b.len()) return false;
        foreach (i, x in _a) if (!::Tales.equal(x, _b[i])) return false;
        return true;
    }
    if (ta == "table" && tb == "table") {
        if (_a.len() != _b.len()) return false;
        foreach (k, x in _a) if (!(k in _b) || !::Tales.equal(x, _b[k])) return false;
        return true;
    }
    return _a == _b;
}

::__Tales.hash <- function (_s) {
    local h = 5381;
    foreach (c in _s) h = (h * 33 + c) & 0x7fffffff;
    return h;
}

// --- The test context ---

::__Tales.Context <- {
    name = null
    fails = 0
    result = null      // what the last wait produced: the battle's outcome
    env = null         // ::__Tales.Env
    state = null       // a table of the test's own, for its callbacks (README, pitfalls)

    // End the test as SKIP: what it needs this env can't do.
    function skip(_what) {
        throw ::__Tales.Unsupported(_what);
    }

    function where(_level = 3) {
        local s = ::getstackinfos(_level);
        return s == null ? "?" : s.src + ":" + s.line;
    }

    function fail(_msg) {
        this.fails++;
        ::logInfo("BBTALES_ASSERT " + this.name + " | " + _msg + " | " + this.where());
    }

    function ok(_cond, _msg = "expected true") {
        if (_cond) return true;
        this.fails++;
        ::logInfo("BBTALES_ASSERT " + this.name + " | " + _msg + " | " + this.where());
        return false;
    }

    function eq(_actual, _expected, _msg = null) {
        if (::Tales.equal(_actual, _expected)) return true;
        this.fails++;
        ::logInfo("BBTALES_ASSERT " + this.name + " | " + (_msg == null ? "" : _msg + ": ")
            + "expected " + ::Tales.repr(_expected) + ", got " + ::Tales.repr(_actual) + " | " + this.where());
        return false;
    }

    function near(_actual, _expected, _eps = 0.001, _msg = null) {
        if (::fabs(_actual - _expected) <= _eps) return true;
        this.fails++;
        ::logInfo("BBTALES_ASSERT " + this.name + " | " + (_msg == null ? "" : _msg + ": ")
            + "expected " + _expected + " +- " + _eps + ", got " + _actual + " | " + this.where());
        return false;
    }

    // The next Math.rand(min, max) draws answer _values in order, then the seeded stream goes on.
    // _opts.range = [min, max]: only draws of that range take them. Values left undrawn at the end fail the test.
    function rolls(_values, _opts = null) {
        local range = _opts != null && "range" in _opts ? _opts.range : null;
        local at = this.where();
        foreach (v in _values) ::__rng.rolls.push({v = v, range = range, at = at});
    }

    // _fn must throw; _match, if given, must be a substring of the error.
    function throws(_fn, _match = null) {
        try { _fn(); } catch (e) {
            if (_match == null || (typeof e == "string" && e.find(_match) != null)) return true;
            this.fails++;
            ::logInfo("BBTALES_ASSERT " + this.name + " | threw " + ::Tales.repr(e) + ", wanted " + _match + " | " + this.where());
            return false;
        }
        this.fails++;
        ::logInfo("BBTALES_ASSERT " + this.name + " | did not throw | " + this.where());
        return false;
    }

    function probe(_key, _value) {
        ::logInfo("BBTALES_PROBE " + this.name + " | " + _key + " = " + ::Tales.repr(_value));
    }

    function log(_msg) {
        ::logInfo("BBTALES_LOG " + this.name + " | " + _msg);
    }

    // Script errors of this test containing _text after this are expected: no ERROR.
    function expectErrors(_text) {
        ::logInfo("BBTALES_EXPECT " + this.name + " | " + _text);
    }

    // --- Waits: `yield t.frames(10);` inside a test makes it a generator ---

    function frames(_n) {
        return {desc = _n + " frames", max = _n + 1, check = @(w) w.frames >= _n};
    }

    // _cond may take the test's `t`.
    function until(_cond, _maxFrames = 600, _desc = "a condition") {
        return {desc = _desc, max = _maxFrames, check = @(w) ::Tales.callWith(_cond, [::Tales.ctx()])};
    }

    // Run the world map for _n days (fractions fine). Quiet by default: the company can't be
    // attacked meanwhile. The world is paused again afterwards.
    function days(_n, _opts = null) {
        local opts = {quiet = true, events = false, speed = 4.0};
        if (_opts != null) foreach (k, v in _opts) opts[k] <- v;
        opts.speed *= ::__Tales.Speed.world;
        local player = ::World.State.getPlayer();
        local wasAttackable = player.isAttackable();
        if (opts.quiet) player.setAttackable(false);
        local lastEvent = ::World.Events.m.LastEventTime;
        local target = ::Time.getVirtualTimeF() + _n * ::World.getTime().SecondsPerDay;
        local from = ::__rng.n;
        ::World.State.m.LastWorldSpeedMult = opts.speed;
        ::World.setSpeedMult(opts.speed);
        return {
            // Twice the frames the days take at this speed, plus room for events.
            desc = _n + " days", max = (_n * ::World.getTime().SecondsPerDay * 120 / opts.speed).tointeger() + 600,
            check = function (w) {
                local ws = ::World.State;
                // Random events, which may start a battle, are held off; special ones (ambitions) still come
                if (!opts.events) ::World.Events.m.LastEventTime = ::Time.getVirtualTimeF();
                if (ws.isPaused() && !ws.getEventScreen().isVisible() && !::Tales.inBattle()) {
                    ws.setAutoPause(false);
                    ws.setPause(false);
                }
                // Events reset LastWorldSpeedMult (setNormalTime), and world_state.onUpdate
                // then holds the world clock to it while the virtual clock keeps our speed.
                if (!ws.isPaused()) {
                    ws.m.LastWorldSpeedMult = opts.speed;
                    ::World.setSpeedMult(opts.speed);
                }
                return ::Time.getVirtualTimeF() >= target;
            }
            status = function () {
                local ws = ::World.State, ev = ::World.Events.m.ActiveEvent;
                return "day " + ::World.getTime().Days + ", paused " + ws.isPaused()
                    + ", event " + (ev == null ? "none" : ev.getID()) + ", event screen " + ws.getEventScreen().isVisible()
                    + ", menu backsteps " + ws.getMenuStack().hasBacksteps();
            }
            done = function () {
                ::World.State.setPause(true);
                ::__Tales.rngRow(_n + " days", from);
                if (opts.quiet) ::World.State.getPlayer().setAttackable(wasAttackable);
                if (!opts.events) ::World.Events.m.LastEventTime = lastEvent;
            }
        };
    }

    // A scripted battle next to the company, on the world map. Options:
    //   spawn = "BanditRaiders" (a ::Const.World.Spawn key), resources = 100
    //   entities = [...] instead of spawn: entries as addUnitsToCombat makes them
    //   faction = "Bandits" (a ::Const.FactionType key), terrain = "tactical.plains"
    //   fight = true: the AI plays the company too; false: it ends its turns
    //   retreat = false: the company's AI may not retreat (vanilla's player AI is the
    //     auto-retreat one, so it walks off the map early otherwise)
    //   enemyRetreat = "end": answer vanilla's "The Enemy Retreats" dialog with "It's over";
    //     "chase": with "Run them down!"
    //   player = function (t) {} called every battle frame but those --speed instant skips to play the company instead (`t` optional)
    //   enemyAttacks = true: they attacked us, their AI nearly always advances then; else it may defend
    //   setup = function (_properties) {} to tweak the combat properties
    //   seed = N: the battle's draws, its map's too, start from N instead of the test's stream
    //   location = a world location to storm instead: the company moves onto it and enters it, as a click does, and
    //     fights its defenders on its map; the world then runs the aftermath (destroyed, looted, its flags). Spawn,
    //     entities, faction, terrain, enemyAttacks and setup don't apply
    // After `yield`, t.result = {result = ::Const.Tactical.CombatResult.X, frames = N,
    // survivors = {player = N, enemies = N}} (counted as the battle ended). With fight = true
    // the game may report PlayerRetreated on a win: the company isn't player-controlled then.
    function battle(_opts = null) {
        local opts = {spawn = "BanditRaiders", resources = 100, entities = null, faction = "Bandits",
            terrain = "tactical.plains", fight = true, retreat = false, enemyRetreat = "end", player = null, setup = null,
            location = null, maxFrames = 36000, seed = null, enemyAttacks = false};
        if (_opts != null) foreach (k, v in _opts) opts[k] <- v;
        if (opts.seed != null) {
            ::__Tales.Seed = opts.seed;
            ::__Tales.Reseeds = 1;
            ::Math.seedRandom(opts.seed);
        }
        local from = ::__rng.n, unpin = ::__Tales.StableRng ? ::__Tales.pinBattle() : null;
        local st = ::World.State;
        st.m.IsAutosaving = false;
        local p = opts.location != null ? null : st.getLocalCombatProperties(st.getPlayer().getPos(), true);
        if (p != null) {
            p.Entities = [];
            p.Parties = [];
            p.TerrainTemplate = opts.terrain;
            p.CombatID = "BBTales";
            local faction = ::World.FactionManager.getFactionOfType(::Const.FactionType[opts.faction]).getID();
            if (opts.entities != null) {
                foreach (e in opts.entities) {
                    if (!("Faction" in e)) e.Faction <- faction;
                    p.Entities.push(e);
                }
            } else {
                ::Const.World.Common.addUnitsToCombat(p.Entities, ::Const.World.Spawn[opts.spawn], opts.resources, faction);
            }
            if (opts.setup != null) opts.setup(p);
        }
        if ("__lastCombatResult" in ::getroottable()) delete ::__lastCombatResult;
        ::__Tales.KillAfterLoading = null;
        ::__autoplayEngage = true;
        ::__autoplayFight = opts.fight && opts.player == null;
        ::__autoplayDieAsPlayers = true;
        ::__autoplayPlayer = opts.player == null ? null : @() ::Tales.callWith(opts.player, [::Tales.ctx()]);
        // Not Math.rand(): its stream moves with the UI's setDirty calls.
        if (unpin != null && st.m.CombatSeed == 0) st.m.CombatSeed = ::Math.rand(1, 32767);
        if (p != null) st.startScriptedCombat(p, !opts.enemyAttacks, true, true);
        else {
            local player = st.getPlayer();
            player.setPos(opts.location.getPos());
            ::World.setPlayerPos(player.getPos());
            if (!st.enterLocation(opts.location)) throw "can't enter " + opts.location.getName() + ": a menu, a town or a battle is open";
        }
        local ctx = this;
        return {
            desc = "the battle to end", max = opts.maxFrames,
            idles = true
            check = function (w) {
                if (unpin != null && ::Tales.inBattle()) {
                    ::__Tales.pinRising();
                    ::__Tales.pinBar();
                }
                if (!opts.retreat && ::Tales.inBattle()) ::__Tales.noRetreat();
                if (::Tales.inBattle()) ::__Tales.answerEnemyRetreat(opts.enemyRetreat == "end");
                if (::Tales.inBattle() && ::Tactical.State.isBattleEnded() && !("survivors" in w))
                    w.survivors <- ::Tales.survivors();
                if (!("__lastCombatResult" in ::getroottable())) return false;
                // Not RootState.get("TacticalFromWorldState"): the original logs an error for a state that is gone.
                if (::Tales.inBattle()) return false;
                return ::World.State.isVisible() && !::LoadingScreen.isVisible();
            }
            status = function () {
                if (!::Tales.inBattle()) return "not in battle, combat dialog " + ::World.State.m.CombatDialog.isVisible();
                return "round " + ::Time.getRound() + ", alive " + ::Tales.repr(::Tales.survivors())
                    + ", ended " + ::Tactical.State.isBattleEnded();
            }
            done = function () {
                ::__autoplayEngage = false;
                ::__autoplayFight = false;
                ::__autoplayPlayer = null;
                if (unpin != null) unpin();
                ::__Tales.rngRow("battle", from);
                ctx.result = {result = "__lastCombatResult" in ::getroottable() ? ::__lastCombatResult : null, frames = this.frames,
                    survivors = "survivors" in this ? this.survivors : null};
            }
        };
    }

    // Save the campaign to the launch's saves dir under _name.
    function save(_name) {
        ::World.State.saveCampaign(_name);
    }

    // Load a save made by t.save() or named by `// saves:`: back on the world map, paused, when it yields. Root-table
    // globals survive, as in the game.
    function load(_name) {
        local st = {loading = false, at = 0};
        return {
            desc = "loading " + _name, max = 6600,
            check = function (w) {
                if (!st.loading) {
                    if (!::__Tales.startLoad(_name, w.frames)) return false;
                    st.loading = true;
                    st.at = w.frames;
                    return false;
                }
                // Legends' special events fire in the world's first update, answered only after the page shows them
                return w.frames - st.at >= 10 && ::Tales.inWorld() && !::LoadingScreen.isVisible()
                    && ::World.State.m.CampaignToLoadFileName == null
                    && !::World.State.m.IsTriggeringContractUpdatesOnce && ::World.Events.m.ActiveEvent == null;
            }
            done = function () {
                if (::Tales.inWorld()) ::World.State.setPause(true);
            }
        };
    }

    // --- The UI page (bbtales.py --env ui, --env game) ---

    // The value of the JS expression _code in the page (objects and arrays as tables and
    // arrays); a JS exception raises. Calls the page makes into the scripts run inline.
    function js(_code) {
        if (!("js" in ::__Tales)) throw ::__Tales.Unsupported("t.js: no UI page (--env ui or game)");
        return ::__Tales.js(_code).v;
    }

    // Microseconds the JS expression _code takes in the page, `i` in it is the run's number: the
    // best of 5 loops of _times. By the real clock, the page's own stands still within a call.
    function perf(_code, _times = 1000) {
        return this.js("(function (now, f, n) { var best = Infinity;"
            + "for (var r = 0; r < 5; r++) { var start = now(); for (var i = 0; i < n; i++) f(i);"
            + "best = Math.min(best, now() - start); } return best * 1000 / n;"
            + "})(window.__bbRealNow || Date.now, function (i) { return (" + _code + "); }, "
            + _times + ")");
    }

    // A wait: until the JS expression _code is truthy in the page.
    function untilJs(_code, _maxFrames = 600) {
        return this.until(@(t) t.js("!!(" + _code + ")"), _maxFrames, "JS " + _code);
    }

    // A PNG of the frame as last painted, <run dir>/logs/<_name>.png; its path.
    function shot(_name) {
        if (::__Tales.drawsAll()) return ::__Tales.shot(_name);
        // Not Unsupported: --env auto would skip the test silently
        throw "t.shot: --env " + ::__Tales.Env
            + " draws no map nor portraits, run with --env app or game";
    }

    // A wait: quits the campaign to the main menu and starts a new one through it, as a launch starts its
    // campaign (past the origin's intro, paused). Saves made before stay. _opts: origin, seed.
    function newCampaign(_opts = null) {
        local opts = {origin = "scenario.early_access", seed = "bbtest-new"};
        if (_opts != null) foreach (k, v in _opts) opts[k] <- v;
        if (::__Tales.Env == "code") {
            // codetest starts it at once, and drops the saves on the way
            local saves = clone ::__CT.saves;
            ::CT.startCampaign(opts.origin, opts.seed);
            foreach (k, v in saves) ::__CT.saves[k] <- v;
            ::World.State.setPause(true);
            return this.frames(1);
        }
        local st = {phase = "quit", at = 0, seen = false};
        ::World.State.exitGame();
        return {
            desc = "a new campaign", max = 12000,
            check = function (w) {
                switch (st.phase) {
                    case "quit":
                        local mm = ::RootState.get("MainMenuState").m.MainMenuScreen;
                        if (::Tales.inWorld() || ::LoadingScreen.isVisible() || !mm.isVisible() || mm.isAnimating()) return false;
                        ::__Tales.newCampaign();
                        st.phase = "new";
                        return false;
                    case "new":
                        ::__Tales.startCampaign(opts.seed, opts.origin);
                        st.phase = "starting";
                        return false;
                    case "starting":
                        if (("MSU" in ::getroottable()) && ::MSU.SettingsScreen.isVisible()) ::MSU.SettingsScreen.onSaveButtonPressed({});
                        if (!::Tales.inWorld() || ::LoadingScreen.isVisible()) return false;
                        st.phase = "intro";
                        st.at = w.frames;
                        return false;
                    case "intro":
                        // past the origin's intro event, answered by the autoplay; an origin may have none
                        local shown = ::World.State.getEventScreen().isVisible();
                        st.seen = st.seen || shown;
                        return !shown && (st.seen || w.frames - st.at >= 90);
                }
            }
            status = @() "phase " + st.phase
            done = function () {
                if (::Tales.inWorld()) ::World.State.setPause(true);
            }
        };
    }

    // Hovers the page's first element matching the jQuery selector _sel, as the mouse does (its tooltip
    // shows after the delay); t.unhover(_sel) leaves it.
    function hover(_sel) {
        // MSU closes in half a second a tooltip whose element the mouse, by its last move, isn't over.
        this.js("(function (e) { var r = e[0] && e[0].getBoundingClientRect(); if (r) e.trigger($.Event('mousemove', "
            + "{clientX: r.left + r.width / 2, clientY: r.top + r.height / 2})); e.trigger('mouseenter'); })($("
            + ::__Tales.jsString(_sel) + ").first())");
    }
    function unhover(_sel) { this.js("$(" + ::__Tales.jsString(_sel) + ").first().trigger('mouseleave')"); }

    // --- World shortcuts ---

    function roster() { return ::World.getPlayerRoster().getAll(); }
}

// Units alive on the battlefield: the player's faction and every hostile one.
::Tales.survivors <- function () {
    local out = {player = 0, enemies = 0};
    foreach (faction, units in ::Tactical.Entities.getAllInstances()) {
        foreach (u in units) {
            if (u == null || !u.isAlive()) continue;
            if (faction == ::Const.Faction.Player) out.player++;
            else if (!u.isAlliedWithPlayer()) out.enemies++;
        }
    }
    return out;
}

// The brothers the autoplay handed to the AI never pick the Retreat behaviour.
::__Tales.noRetreat <- function () {
    foreach (bro in ::Tactical.Entities.getInstancesOfFaction(::Const.Faction.Player)) {
        if (!("__autoplayHanded" in bro.m)) continue;
        bro.getAIAgent().getProperties().BehaviorMult[::Const.AI.Behavior.ID.Retreat] = 0.0;
    }
}

// Vanilla's "The Enemy Retreats" dialog, which holds the battle until answered.
::__Tales.answerEnemyRetreat <- function (_end) {
    local st = ::Tactical.State, dialog = st.m.TacticalDialogScreen;
    if (!st.m.IsEnemyRetreatDialogShown || !dialog.isVisible() || dialog.isAnimating()) return;
    if (_end) st.tactical_retreat_screen_onYesPressed();
    else st.tactical_retreat_screen_onNoPressed();
}

::Tales.inBattle <- function () {
    return ("State" in ::Tactical) && ::Tactical.State != null;
}

// --- Driver hooks ---

::__Tales.runBeforeCampaign <- function () {
    foreach (fn in ::__Tales.Setups) fn();
}

::__Tales.newCampaign <- function () {
    ::RootState.get("MainMenuState").m.MainMenuScreen.getMainMenuModule().onNewCampaignButtonPressed();
}

// An origin's intro waits a second of real time, which envs pace unevenly (the original's world generation outlasts
// it): it's due at once, as it is there.
{
    local schedule = ::Time.scheduleEvent;
    ::Time.scheduleEvent = function (_unit, _delay, _fn, _tag) {
        local c = ::getstackinfos(2);
        if (_unit == ::TimeUnit.Real && c != null && c.src.find("scenarios/world/") != null) _delay = 0;
        return schedule.call(::Time, _unit, _delay, _fn, _tag);
    };
}

::__Tales.startCampaign <- function (_seed, _origin) {
    local s = {companyName = "BBTales Company", banner = "banner_04", combatDifficulty = 1,
        economicDifficulty = 1, budgetDifficulty = 1, ironman = false, explorationDifficulty = false,
        lateGameCrisis = ::Const.World.GreaterEvilType.Random, permanentDestruction = false,
        seed = _seed, origin = _origin};
    foreach (k, v in ::Tales.Campaign) s[k] <- v;
    if (s.origin != "scenario.random" && ::Const.ScenarioManager.getScenario(s.origin) == null)
        throw "unknown origin " + s.origin + " (the game would start the tutorial instead)";
    ::RootState.get("MainMenuState").m.MainMenuScreen.getNewCampaignMenuModule().onStartButtonPressed(s);
}

// A save doesn't keep these, and they decide whether and which faction updates (drawing from the RNG) while
// paused: a new campaign runs them until the first unpause, a loaded one doesn't.
::__Tales.unsaved <- function () {
    return {updatesWhilePaused = ::World.State.m.IsRunningUpdatesWhilePaused,
        nextFaction = ::World.FactionManager.m.NextFactionToUpdate};
}

::__Tales.onCampaignStarted <- function () {
    ::World.State.setPause(true);
    local u = ::__Tales.Unsaved;
    if (u == null) ::logInfo("BBTALES_UNSAVED " + ::Tales.repr(::__Tales.unsaved()));
    else {
        ::World.State.m.IsRunningUpdatesWhilePaused = u.updatesWhilePaused;
        ::World.FactionManager.m.NextFactionToUpdate = u.nextFaction;
        // Loaded from the start save already: the first test's reload would load it again.
        ::__Tales.Reloaded = 0;
    }
    foreach (fn in ::__Tales.CampaignSetups) fn();
    if (::__Tales.Fresh) ::World.State.saveCampaign("bbtales_fresh");
}

// Loads _name once the world can take it (or after 260 frames, whatever it's in); true once started.
// The world ignores a load within 4 s of real time after the last one: that clock is reset first.
::__Tales.startLoad <- function (_name, _frames) {
    if (_frames < 260 && (!::Tales.inWorld() || ::Tales.inBattle() || ::World.State.isInLoadingScreen())) return false;
    ::World.State.m.CampaignLoadTime = -100.0;
    ::World.State.campaign_menu_module_onLoadPressed(_name);
    return true;
}

// Fresh mode: load the save made at campaign start. Returns true while it's under way.
::__Tales.reloading <- function () {
    if (!::__Tales.Fresh || ::__Tales.Reloaded >= ::__Tales.Index) return false;
    local r = ::__Tales.Reload;
    if (r == null) r = ::__Tales.Reload = {phase = "wait", frames = 0};
    r.frames++;
    if (r.phase == "wait") {
        // A battle the last test left is left as the game leaves one: a load shown over it would only end it.
        if (::Tales.inBattle()) {
            if (!::Tactical.State.m.IsBattleEnded && !::World.State.isInLoadingScreen()) ::Tactical.State.exitTactical();
            if (r.frames > 6000) throw "bbtales: leaving the last test's battle took over 6000 frames";
            return true;
        }
        if (!::__Tales.startLoad("bbtales_fresh", r.frames)) return true;
        r.phase = "loading";
        r.frames = 0;
        return true;
    }
    // With the UI page the load waits for the loading screen's fade-in first. The original's test then sees the
    // world after its first update (world_state.onUpdate: the event manager once, Legends' special events fire).
    if (r.frames < 10 || !::Tales.inWorld() || ::LoadingScreen.isVisible()
        || ::World.State.m.CampaignToLoadFileName != null || ::World.State.m.IsTriggeringContractUpdatesOnce) {
        if (r.frames > 6000) throw "bbtales: reloading the fresh campaign took over 6000 frames";
        return true;
    }
    ::World.State.setPause(true);
    ::World.State.m.CombatProperties = null;  // of a battle not begun yet: with it no location is entered
    ::__Tales.Reload = null;
    ::__Tales.Reloaded = ::__Tales.Index;
    return false;
}

::__Tales.start <- function () {
    ::logInfo("BBTALES_START " + ::__Tales.Tests.len() + " tests");
    ::__Tales.Started = true;
    if (::__Tales.StableRng) {
        ::__Tales.stableRng();
        ::__Tales.pinMSU();
    }
    if (::__Tales.Speed.combat != 1.0) ::__Tales.speedUp(::__Tales.Speed.combat);
    if (::__Tales.Instant) ::__Tales.instant();
    if (::__Tales.Tests.len() == 0) ::__Tales.finish();
}

// Battles at Swifter's combat speed: the virtual clock where tactical_state sets it (1 unpaused, 1.5 fleeing), the
// AI's turn and evaluation delays and the turn bar's slides. Only tactical_state sets Time's speed; the engine's
// World.setSpeedMult sets it too, through the root table, and keeps its own. Scripts read back the speed they set.
// A mod doing the same (Swifter) would stack with it: a speed vanilla never sets, or AI delays not vanilla's, end the
// test (speedClash).
::__Tales.VanillaAgent <- {NewTurnDelayWithFasterMovement = 200, NewTurnDelay = 800, NewEvaluationDelay = 800,
    CameraAdditionalDelay = 400};  // vanilla config/ai.nut
::__Tales.VanillaSpeeds <- [0.0, 0.1, 1.0, 1.5];  // vanilla tactical_state's Time.setVirtualSpeed
::__Tales.speedUp <- function (_k) {
    local ours = {};
    foreach (key, vanilla in ::__Tales.VanillaAgent) {
        if (::Const.AI.Agent[key] != vanilla)
            ::__Tales.SpeedClash = "Const.AI.Agent." + key + " is " + ::Const.AI.Agent[key] + ", not vanilla's " + vanilla;
        ::Const.AI.Agent[key] = ::Math.round(::Const.AI.Agent[key] / _k);
        ours[key] <- ::Const.AI.Agent[key];
    }
    ::__Tales.OurAgent = ours;
    local setV = ::Time.setVirtualSpeed, getV = ::Time.getVirtualSpeed, setW = ::World.setSpeedMult;
    local st = {world = false, speed = getV.call(::Time)};
    ::Time.setVirtualSpeed = function (_v) {
        if (!st.world && ::__Tales.VanillaSpeeds.find(_v.tofloat()) == null && ::__Tales.SpeedClash == null)
            ::__Tales.SpeedClash = "Time.setVirtualSpeed(" + _v + ") from " + ::Tales.repr(::getstackinfos(2).src);
        st.speed = _v;
        setV.call(::Time, st.world ? _v : _v * _k);
    };
    ::Time.getVirtualSpeed = @() st.speed;
    ::World.setSpeedMult = function (_v) {
        st.world = true;
        setW.call(::World, _v);
        st.world = false;
    };
    if ("js" in ::__Tales) ::__Tales.js(::__Tales.Speed.js);
}

// --speed instant: the runner gives a battle's waits frames with no scripts run (the engine's idle_frame), at the
// same clock steps, so everything comes at its time and in its order.
::__Tales.instant <- function () {
    if (!("MSU" in ::getroottable())) return;
    // An event due every frame would leave no frame idle.
    local schedule = ::Time.scheduleEvent;
    ::Time.scheduleEvent = function (_unit, _delay, _fn, _tag) {
        if (_fn != ::MSU.System.Keybinds.__frameUpdate) return schedule.call(::Time, _unit, _delay, _fn, _tag);
        ::__Tales.KeysFrame = _fn;
    };
}

// The virtual time (ms) before which the battle only waits: for the AI's delay, the camera's, a move under way.
// 0: it doesn't. MOVING: till the move's next phase, the engine knows when; WALKING: the same if along a path.
::__Tales.MOVING <- 1000000000;
::__Tales.WALKING <- 1000000001;
::__Tales.idleUntil <- function () {
    local c = ::__Tales.Current;
    if (c == null || c.wait == null || !("idles" in c.wait)) return 0;
    if (!("State" in ::Tactical) || ::Tactical.State == null || ::LoadingScreen.isVisible()) return 0;
    local st = ::Tactical.State.m, bar = ::Tactical.TurnSequenceBar, all = ::Tactical.Entities;
    if (st.IsBattleEnded || st.IsGamePaused || st.IsAIPaused || st.IsAutoRetreat || all.m.IsDirty
        || bar.m.IsInitNextRound || all.isCombatFinished()) return 0;
    local e = bar.getActiveEntity(), a = e == null || !e.isAlive() ? null : e.getAIAgent();
    if (a == null || !a.m.IsTurnStarted || a.m.IsFinished) return 0;
    local ID = ::Const.AI.Behavior.ID, now = ::Time.getVirtualTime(), thinks = a.m.IsEvaluating;
    local moving = ::Tactical.getNavigator().IsTravelling;
    local idle = a.m.ActiveBehavior != null && a.m.ActiveBehavior.getID() == ID.Idle;
    // agent.think() doesn't wait to idle in these cases
    if (idle && !thinks) {
        local last = ::Const.Tactical.Common.LastAIBehaviorID;
        if (e.getActionPoints() == e.getActionPointsMax()) return 0;
        if (!bar.isLastEntityPlayerControlled() && !moving && (last == ID.EngageMelee || last == ID.EngageRanged))
            return 0;
    }
    local until = thinks ? a.m.NextEvaluationTime : a.m.NextActionTime;
    if (until <= now && moving) {
        if (thinks) until = ::__Tales.MOVING;
        else if (a.m.IsCameraReady && !idle) until = ::__Tales.WALKING;
    }
    local dir = ::Tactical.CameraDirector;
    if (dir.isDelayed()) until = ::Math.max(until, (dir.m.DelayUntil * 1000).tointeger());
    if (!dir.isIdle()) {
        local next = dir.m.Events[0];
        if (next.State == ::Const.Tactical.CameraEventState.Focus || dir.m.IsPaused) return 0;
        until = ::Math.min(until, next.Time.tointeger());
    }
    if (e.isPlayerControlled()) {
        // The foes' next idle sound, a draw
        local s = ::Const.Sound, n = 0;
        for (local f = ::Const.Faction.Player + 1; f < all.m.Instances.len(); f++) n += all.m.Instances[f].len();
        local delay = ::Math.maxf(s.IdleSoundMinDelay, s.IdleSoundBaseDelay - s.IdleSoundReducedDelay * n);
        until = ::Math.minf(until, 1000.0 * (all.m.LastIdleSound + delay)).tointeger();
    }
    return until > now ? until : 0;
}

// _n idle frames passed: they count as the test's.
::__Tales.idled <- function (_n) {
    local c = ::__Tales.Current;
    c.frames += _n;
    c.wait.frames += _n;
}

::__Tales.finish <- function () {
    ::logInfo("BBTALES_FINISH");
    ::__Tales.Finished = true;
}

// Draws the per-test seed doesn't cover depend on the frames since the launch's start and on every draw before:
// the game reseeds from the real time when a battle's units are spawned and when it ends, and Math.rand() (a battle's
// seed among others) is the C runtime's stream, which seedRandom doesn't reset. These make both follow the test's seed.
::__Tales.stableRng <- function () {
    local seed = ::Math.seedRandom;
    ::Math.seedRandom = function (_s) {
        if (_s == ::Time.getRealTime()) _s = ::__Tales.Seed + ::__Tales.Reseeds++;
        return seed(_s);
    };
    // A stream of its own, as the C runtime's is: UI-driven draws (setDirty's ContentID) don't shift the 2-arg ones.
    // MINSTD by Schrage's method, below 2^31 for the original's 32-bit integers.
    if ("__sqrat_ol_ rand_0" in ::Math) ::Math["__sqrat_ol_ rand_0"] = function () {
        local x = ::__Tales.Rand0;
        x = 16807 * (x % 127773) - 2836 * (x / 127773);
        if (x <= 0) x += 2147483647;
        ::__Tales.Rand0 = x;
        return x % 32768;
    };
}

// What a battle draws on frame timing or the wall clock, pinned (docs/determinism.md); returns the
// function undoing it. With StableRng, which pins the combat seed and the wall-clock reseeds.
::__Tales.pinBattle <- function () {
    local s = ::Const.Sound, ai = ::Const.AI, ws = ::World.State, mapGen = ::MapGen.get;
    local old = [s.IdleSoundBaseDelay, s.IdleSoundMinDelay, ai.AllottedTimePerEvaluationRun, ws.m.IsRunningUpdatesWhilePaused];
    // Idle sounds pick a unit on gaps of virtual time between turns.
    s.IdleSoundBaseDelay = 1.0e9;
    s.IdleSoundMinDelay = 1.0e9;
    // The AI yields its evaluation after 5 ms of the wall clock: it thinks to the end in one call instead.
    ai.AllottedTimePerEvaluationRun = 1.0e9;
    // A new campaign's factions update every paused frame, and the frames to the battle's start are the UI's.
    ws.m.IsRunningUpdatesWhilePaused = false;
    // The AI waits for the camera, which starts from where the battle before left it: from the corner instead.
    local camera = ::Tactical.getCamera();
    camera.Zoom = 1.0;
    camera.setPos(::createVec(0, 0));
    // The map draws from the stream as it was when the tactical state began: from the test's seed instead, reseeded at
    // the battle's template (its patches get theirs from it too).
    local seeded = {done = false};
    ::MapGen.get <- function (_t) {
        if (!seeded.done) {
            seeded.done = true;
            ::Math.seedRandom(::__Tales.Seed + ::__Tales.Reseeds++);
        }
        return mapGen.call(this, _t);
    };
    // Ghosts redraw their jitter whenever a sprite animation ends; the loading screen picks its tip when the UI asks;
    // a player's agent thinks in the background while the player's input is awaited, its pick unused; Reforged's Soul
    // Link looks for whom to link with as the page asks what effects to show.
    ::__rng.pinned = {onRender = true, loading_screen_onQueryData = true, pickBehavior = function (_locals) {
        local agent = _locals["this"];
        return agent.getID() == ::Const.AI.Agent.ID.Player && !::Tactical.State.isAutoRetreat();
    }, getLink = function (_) {
        // getLink, hasLink, isHidden: over this and Math.rand
        local asked = ::getstackinfos(5);
        return asked != null && asked.func == "isHidden";
    }};
    return function () {
        s.IdleSoundBaseDelay = old[0];
        s.IdleSoundMinDelay = old[1];
        ai.AllottedTimePerEvaluationRun = old[2];
        ::World.State.m.IsRunningUpdatesWhilePaused = old[3];
        ::MapGen.get = mapGen;
        ::__rng.pinned = null;
    };
}

// The turn bar learns of the battle's end at once, not on a 50 ms real-time event that lets the frame rate decide
// whether another round starts (a draw).
::__Tales.pinBar <- function () {
    local screen = ::Tactical.State.m.TacticalScreen;
    if (screen == null) return;
    local bar = screen.m.TurnSequenceBar;
    if (bar == null || ("__pinned" in bar)) return;
    bar.__pinned <- true;
    ::__Tales.pinSlides(bar);
    local update = bar.update;
    bar.update <- function () {
        if (::Tactical.Entities.isCombatFinished()) this.m.IsBattleEnded = true;
        return update.call(this);
    };
}

// While one rises from the dead, or waits for the camera to, the next turn begins as long after the last one's end as
// the page's turn bar holds it at normal speed. Till he's up, a second of virtual time later, he can't be attacked nor
// do foes know him, and he may push a man off his tile, so who acts within it is a part of the battle. The page slides
// the bar by the wall clock, and the engine without the page doesn't. With nobody rising turns begin as they come.
::__Tales.pinRising <- function () {
    local all = ::Tactical.Entities.get();
    if ("__pinned" in all) return;
    all.__pinned <- {waiting = [], rising = [], pushed = []};
    local rise = all.__pinned;
    local wait = function (_info, _waits) {
        local at = rise.waiting.find(_info);
        if (_waits && at == null) rise.waiting.push(_info);
        if (!_waits && at != null) rise.waiting.remove(at);
    };
    local add = all.addInstance, resurrect = all.resurrect, onResurrect = all.onResurrect;
    all.addInstance <- function (_actor) {
        add.call(this, _actor);
        local riseFromGround = _actor.riseFromGround;
        _actor.riseFromGround <- function (_speedMult = 1.0) {
            riseFromGround.call(this, _speedMult);
            if (this.m.IsRaising) rise.rising.push(::WeakTableRef(this));
        };
    };
    all.resurrect <- function (_info, _delay = 0) {
        wait(_info, _info.Tile != null && _info.Tile.IsCorpseSpawned);
        return resurrect.call(this, _info, _delay);
    };
    all.onResurrect <- function (_info, _force = false) {
        local man = _info.Tile.IsEmpty ? null : _info.Tile.getEntity();
        local ret = onResurrect.call(this, _info, _force);
        // With his tile freed he's called for again, without a free one next to it he's put off to the next round.
        local pushes = man != null && (_info.Tile.IsEmpty || ::Tactical.getNavigator().isTravelling(man));
        if (pushes) rise.pushed.push(::WeakTableRef(man));
        wait(_info, ret == null && pushes);
        return ret;
    };
    rise.busy <- function () {
        this.rising = this.rising.filter(@(_, e) !e.isNull() && e.isAlive() && e.m.IsRaising);
        this.pushed = this.pushed.filter(@(_, e) !e.isNull() && e.isAlive()
            && ::Tactical.getNavigator().isTravelling(e));
        return this.waiting.len() + this.rising.len() + this.pushed.len() > 0;
    };
    // The original ends a rise as it draws him, so not off the screen.
    rise.frame <- function () {
        foreach (e in this.rising) if (!e.isNull() && e.isAlive() && e.m.IsRaising
            && ::Time.getVirtualTimeF() - e.m.RenderAnimationStartTime
                >= ::Const.Combat.ResurrectAnimationTime * e.m.RenderAnimationSpeed) e.onRender();
    };
}

// How long the page's bar takes to a turn's start, to its slot's and to its portrait's full size, in seconds, with both
// men hidden from the player, one, none, and as a round starts. Measured at normal speed in the original and the
// engine's window, a round's with men rising: its first turn begins before they come, by a frame at most.
::__Tales.BarSlides <- {hidden = [0.12, 0.17, 0.35], half = [0.28, 0.33, 0.52], shown = [0.28, 0.49, 0.68],
    round = [0.54, 0.75, 0.94]};

// The turn bar as pinRising needs it: tells when a turn is to begin and, held, begins it itself.
::__Tales.pinSlides <- function (bar) {
    // `men`: whose turn has ended and whose is next, null for a round. `held`: the turn is ours to begin, by the call
    // `next` at `from` + `slides[next]`. `ours`: those whose calls of the page's are to be ignored. `early`: the page
    // began a round before it's known who rises in it, two frames after its start, `frame`. `pushed`: the turn has come
    // by a push back of the man before: the next one thinks while the bar still moves, in what his last turn left.
    local st = {armed = false, men = null, slides = null, from = 0.0, next = 0, held = false, id = null, ours = {},
        frame = 0, early = false, pushed = false};
    local rise = ::Tactical.Entities.get().__pinned, now = @() ::Time.getVirtualTimeF(), originals = [];
    local arm = function (_men, _pushed = false) {
        st.armed = true;
        st.men = _men;
        st.pushed = _pushed;
        st.from = now();
        st.next = 0;
        st.held = st.early = false;
        st.frame = ::Time.getFrame();
    };
    local known = @() st.men != null || ::Time.getFrame() - st.frame >= 2;
    local disarm = function () {
        st.armed = st.held = st.early = false;
    };
    local held = function () {
        if (!st.armed || st.held || !st.pushed && !rise.busy()) return st.held;
        local hidden = 0;
        if (st.men != null) foreach (e in st.men) if (bar.convertEntityToUIData(e).isHiddenToPlayer) hidden++;
        st.slides = ::__Tales.BarSlides[st.men == null ? "round" : ["shown", "half", "hidden"][hidden]];
        return st.held = true;
    };
    foreach (i, name in ["onEntityEntersFirstSlot", "onEntityEnteredFirstSlot", "onEntityEnteredFirstSlotFully"]) {
        local n = i, original = bar[name];
        originals.push(original);
        bar[name] <- function (_id) {
            if (n == 0) {
                if (!held() && st.armed && !known()) st.early = true;
                if (st.held || st.early) st.ours[_id] <- true;
                else {
                    disarm();
                    if (_id in st.ours) delete st.ours[_id];
                }
            }
            if (!(_id in st.ours)) return original.call(this, _id);
            if (n == 2) delete st.ours[_id];
            local e = n == 0 ? this.findEntityByID(this.m.AllEntities, _id) : null;
            return e == null ? null : this.convertEntityToUIData(e.entity);
        };
    }
    local initNextRound = bar.initNextRound, update = bar.update;
    bar.initNextRound <- function () {
        arm(null);
        return initNextRound.call(this);
    };
    // The turn's end, for good or to wait
    foreach (name in ["initNextTurn", "initNextTurnBecauseOfWait"]) {
        local original = bar[name];
        bar[name] <- function (...) {
            local was = this.m.IsLocked, all = this.m.CurrentEntities, men = all.len() < 2 ? null : all.slice(0, 2);
            vargv.insert(0, this);
            original.acall(vargv);
            if (!was && this.m.IsLocked && men != null) arm(men);
        };
    }
    local pushEntityBack = bar.pushEntityBack;
    bar.pushEntityBack <- function (_id) {
        local all = this.m.CurrentEntities, men = all.len() < 2 ? null : all.slice(0, 2);
        pushEntityBack.call(this, _id);
        if (men != null && all[0] != men[0]) arm(men, true);
    };
    bar.update <- function () {
        rise.frame();
        if (!held() && st.early && known()) {
            st.held = true;
            st.slides = [0, 0, 0];
        }
        if (st.held) {
            local all = this.m.CurrentEntities;
            // Dead before his slot was his: the page goes on to the next one.
            if (all.len() == 0 || st.next > 0 && all[0].getID() != st.id) disarm();
            else if (now() - st.from >= st.slides[st.next]) {
                local n = st.next++;
                st.id = all[0].getID();
                if (n == 0) st.ours[st.id] <- true;
                if (n == 2) disarm();
                originals[n].call(this, st.id);
            }
        }
        return update.call(this);
    };
}

// Keys of _t in an order both envs share: the table's own, unless a key is an object (iterated by its address in the
// original, by its creation serial in the engine): then by content.
::__Tales.keys <- function (_t) {
    local keys = [], objects = false;
    foreach (k, _ in _t) {
        keys.push(k);
        local ty = typeof k;
        if (ty != "string" && ty != "integer" && ty != "float" && ty != "bool") objects = true;
    }
    if (!objects) return keys;
    local tagged = [];
    foreach (k in keys) tagged.push([::__Tales.canon(k), k]);
    tagged.sort(@(a, b) a[0] <=> b[0]);
    keys = [];
    foreach (p in tagged) keys.push(p[1]);
    return keys;
}

// What _v is, as a string free of addresses: a game object by its class and ID, a data table by its ID or its plain
// fields.
::__Tales.canon <- function (_v, _depth = 0) {
    local ty = typeof _v;
    if (ty == "string" || ty == "integer" || ty == "float" || ty == "bool") return ty[0].tochar() + _v;
    if (ty == "array") {
        local parts = [];
        if (_depth < 3) foreach (x in _v) parts.push(::__Tales.canon(x, _depth + 1));
        return "[" + ::Tales.join(",", parts) + "]";
    }
    if (ty != "table" && ty != "instance") return ty;
    try {
        if ("ClassName" in _v) return "o" + _v.ClassName + ("getID" in _v ? ":" + _v.getID() : "");
        if ("ID" in _v) return "t" + ::__Tales.canon(_v.ID, 3) + ("Script" in _v ? _v.Script : "");
    } catch (e) {}
    if (ty == "instance") return ty;
    local keys = [];
    foreach (k, x in _v) keys.push(k);
    keys.sort(@(a, b) a.tostring() <=> b.tostring());
    local parts = [];
    foreach (k in keys) {
        local x = _v[k], tx = typeof x;
        local plain = tx == "string" || tx == "integer" || tx == "float" || tx == "bool";
        // Dynamic Spawns' picks of an upgrade differ only in the units they hold.
        local named = !plain && _depth == 0 && (tx == "table" || tx == "instance") && ("ID" in x || "ClassName" in x);
        parts.push(k + "=" + (plain ? x : named ? ::__Tales.canon(x, 1) : tx));
    }
    return "{" + ::Tales.join(",", parts) + "}";
}

// MSU's tables keyed by objects (WeightedContainer: injuries, troops), picked from at random and iterated as if in
// ::__Tales.keys order; `foreach` over a container asks MSU.Table.keys.
// Its class can't be changed once instantiated: roll()'s draw is answered with a value that lands on the item the
// draw picks in that order.
::__Tales.pinMSU <- function () {
    if (!("MSU" in ::getroottable())) return;
    ::MSU.Table.keys = @(_table) ::__Tales.keys(_table);
    ::MSU.Table.values = @(_table) ::__Tales.keys(_table).map(@(k) _table[k]);
    ::MSU.Table.rand = function (_table) {
        local key = this.randKey(_table);
        return _table.len() == 0 ? null : [key, _table[key]];
    };
    ::MSU.Table.randKey = function (_table) {
        local i = ::Math.rand(0, _table.len() - 1), keys = ::__Tales.keys(_table);
        return i < keys.len() ? keys[i] : null;
    };
    ::MSU.Table.randValue = function (_table) {
        local i = ::Math.rand(0, _table.len() - 1), keys = ::__Tales.keys(_table);
        return i < keys.len() ? _table[keys[i]] : null;
    };
    local randf = ::MSU.Math.randf;
    ::MSU.Math.randf = function (_min, _max) {
        local r = randf.call(this, _min, _max), c = ::getstackinfos(2);
        if (c == null || c.func != "roll" || !("this" in c.locals) || !(c.locals["this"] instanceof ::MSU.Class.WeightedContainer))
            return r;
        local table = c.locals["this"].Table, ex = "_exclude" in c.locals ? c.locals._exclude : null, pick = null, left = r;
        foreach (item in ::__Tales.keys(table)) {
            local w = table[item];
            if (ex != null && ex.find(item) != null) continue;
            if (left <= w && w != 0.0) { pick = item; break; }
            left -= w;
        }
        if (pick == null) return r;
        local before = 0.0;
        foreach (item, w in table) {
            if (ex != null && ex.find(item) != null) continue;
            if (item == pick) return before + w * 0.5;
            before += w;
        }
        return r;
    };
}

::__Tales.begin <- function (_test) {
    local t = clone ::__Tales.Context;
    t.name = _test.name;
    t.env = ::__Tales.Env;
    t.state = {};
    ::__Tales.Skip = null;
    ::__Tales.KillAfterLoading = null;
    ::__Tales.Current = {test = _test, t = t, gen = null, wait = null, frames = 0};
    // MSU makes its dummy player on first use, drawing; the original's UI uses it, the other envs may not.
    if ("MSU" in getroottable() && "getDummyPlayer" in ::MSU) ::MSU.getDummyPlayer();
    // Each test draws from its own seed, so the ones before it don't shift its rolls; the same in every column.
    local file = split(_test.name, ":")[0], env = file.find("[");
    ::__Tales.Seed = ::__Tales.hash(env == null ? _test.name : file.slice(0, env) + _test.name.slice(file.len()));
    ::__Tales.Reseeds = 1;
    ::__Tales.Rand0 = ::__Tales.Seed % 2147483646 + 1;
    ::__rng.n = 0; ::__rng.h = 0; ::__rng.marks = []; ::__rng.buf = []; ::__rng.rolls = [];
    ::Math.seedRandom(::__Tales.Seed);
    // stdlib's own stream is seeded from the clock as it loads. The same start for every test, so that arms compared
    // get the same men.
    if ("std" in getroottable() && "rng" in ::std) foreach (k, v in {x = 1, y = 234567891, z = 345678912,
            w = 456789123, c = 0}) ::std.rng[k] = v;
    // A new campaign's factions update one a frame while paused, and the frames since its start are the env's own (the
    // original shows the origin's intro after a second of real time): which one is next, from the first.
    if (::__Tales.StableRng && ::Tales.inWorld()) ::World.FactionManager.m.NextFactionToUpdate = 2;
    if (::Tales.inWorld() && !::Tales.inBattle()) ::World.State.setPause(true);
    ::logInfo("BBTALES_BEGIN " + _test.name + ::__Tales.stamp());
    if (_test.xfail != null) ::logInfo("BBTALES_XFAIL " + _test.name + " | " + _test.xfail);
    foreach (n in _test.needs) {
        if (n in ::__Tales.Has) continue;
        ::__Tales.Skip = "needs " + n;
        return;
    }
    local r = _test.fn(t);
    if (typeof r == "generator") ::__Tales.Current.gen = r;
}

::Tales.inWorld <- function () {
    return ("State" in ::World) && ::World.State != null && ::World.State.getPlayer() != null;
}

::__Tales.end <- function (_error = null) {
    local c = ::__Tales.Current;
    ::__Tales.Current = null;
    ::__Tales.flushDraws();
    ::__autoplayEngage = false;
    ::__autoplayFight = false;
    ::__autoplayPlayer = null;
    local rolls = ::__rng.rolls;
    ::__rng.rolls = [];
    if (rolls.len() > 0 && _error == null) {
        c.t.fails++;
        ::logInfo("BBTALES_ASSERT " + c.t.name + " | t.rolls: never drawn " + ::Tales.repr(rolls.map(@(r) r.v)) + " | " + rolls[0].at);
    }
    // A failed assert before the unsupported part is still a failure.
    local skip = ::__Tales.Skip;
    local status = skip != null ? (c.t.fails > 0 ? "FAIL" : "SKIP") : _error != null ? "ERROR" : c.t.fails > 0 ? "FAIL" : "PASS";
    if (skip != null) ::logInfo("BBTALES_SKIP " + c.t.name + " | " + skip);
    else if (_error != null) ::logInfo("BBTALES_ASSERT " + c.t.name + " | " + _error + " | -");
    ::logInfo("BBTALES_END " + c.t.name + " " + status + " frames=" + c.frames + ::__Tales.stamp());
}

// The engine envs stamp these lines in their binaries, their real time being the frames'.
::__Tales.stamp <- function () {
    if ("__ctClock" in getroottable()) return " @ cpu=" + ::__ctClock();
    return ::__Tales.Env == "game" || ::__Tales.Env == "app" ? " @ wall=" + ::Time.getRealTimeF() : "";
}

// Logs windows shown with uneven paddings, each once a page: a person may miss it on a screenshot.
::__Tales.checkPaddings <- function () {
    if (!("Paddings" in ::__Tales)) return;
    // The page may have been reloaded since
    if (!::__Tales.js("!!window.paddings").v) ::__Tales.js(::__Tales.Paddings.js);
    local found = ::__Tales.js("(function (seen) { return paddings('" + ::__Tales.Paddings.of + "')"
        + ".filter(function (p) { var key = JSON.stringify(p);"
        + " return p.Uneven && !seen[key] && (seen[key] = true) })"
        + ".map(function (p) { return p.Window + ' ' + ['Top', 'Right', 'Bottom', 'Left']"
        + ".filter(function (s) { return p[s] !== null })"
        + ".map(function (s) { return s.toLowerCase() + ' ' + p[s] }).join(', ') })"
        + "})(window.__paddingsSeen = window.__paddingsSeen || {})").v;
    foreach (p in found) ::logInfo("BBTALES_PADDING " + ::__Tales.Current.t.name + " | " + p);
}

// One step of the current test per frame. Not wrapped in try: see the top.
::__Tales.tick <- function () {
    if (!::__Tales.Started || ::__Tales.Finished) return;
    if (::__Tales.KeysFrame != null) {
        local update = ::__Tales.KeysFrame;
        ::__Tales.KeysFrame = null;
        update(null);
    }
    local c = ::__Tales.Current;
    if (c == null) {
        if (::__Tales.Index >= ::__Tales.Tests.len()) return ::__Tales.finish();
        if (::__Tales.Forked) return ::__Tales.finish();
        if (::__Tales.reloading()) return;
        local test = ::__Tales.Tests[::__Tales.Index++];
        if (::__Tales.Fresh && "__fork" in ::getroottable()) {
            ::__Tales.Forked = ::__fork();
            // The test was a fork's: the campaign here is as it was loaded.
            if (!::__Tales.Forked) return ::__Tales.Reloaded = ::__Tales.Index;
        }
        return ::__Tales.begin(test);
    }
    c.frames++;
    if (::__Tales.SpeedClash == null && ::__Tales.OurAgent != null)
        foreach (key, v in ::__Tales.OurAgent)
            if (::Const.AI.Agent[key] != v)
                ::__Tales.SpeedClash = "Const.AI.Agent." + key + " set to " + ::Const.AI.Agent[key] + " after --speed's " + v;
    if (::__Tales.SpeedClash != null) {
        local why = ::__Tales.SpeedClash;
        ::__Tales.SpeedClash = null;
        ::__Tales.OurAgent = null;
        return ::__Tales.end("--speed and a mod both change the battle speed (" + why + "): run without --speed, "
            + "or put speed=1 on the tale's mode line");
    }
    if (::__Tales.KillAfterLoading != null && ::Tales.inBattle() && !::LoadingScreen.isVisible())
        ::__Tales.KillAfterLoading();
    if (c.wait != null) {
        local w = c.wait;
        w.frames++;
        if (!w.check(w)) {
            if (w.frames >= w.max) {
                c.wait = null;
                local why = "status" in w ? " (" + w.status() + ")" : "";
                if ("done" in w) w.done();
                // With the UI page: what it showed then.
                if (::__Tales.drawsAll()) why += ", page: " + ::__Tales.shot("timeout_" + ::__Tales.Index);
                if ("js" in ::__Tales) {
                    why += ", shown: " + ::Tales.repr(::__Tales.js(
                        "Array.prototype.filter.call(document.querySelectorAll('body > div > div'), function (e) { return e.offsetParent !== null; })"
                        + ".map(function (e) { return e.className.split(' ')[0]; })").v);
                }
                ::__Tales.end("timed out after " + w.frames + " frames waiting for " + w.desc
                    + why);
            }
            return;
        }
        c.wait = null;
        if ("done" in w) w.done();
    }
    ::__Tales.checkPaddings();
    if (c.gen == null || c.gen.getstatus() == "dead") return ::__Tales.end();
    local w = resume c.gen;
    if (c.gen.getstatus() == "dead") return ::__Tales.end();
    if (typeof w != "table" || !("check" in w)) return ::__Tales.end("yielded " + ::Tales.repr(w) + ", not a wait (t.frames/until/days/battle)");
    w.frames <- 0;
    c.wait = w;
}

// The current test raised an uncaught error (logged above it with its stack).
::__Tales.tickFailed <- function (_msg) {
    if (::__Tales.Current == null) {
        ::logInfo("BBTALES_INTERNAL " + _msg);
        ::__Tales.finish();
        return;
    }
    ::__Tales.end("uncaught error: " + _msg);
}

// The engine's scripted player (harness AUTOPLAY): plays battles as set up by t.battle() and
// answers world events with their first button unless ::Tales.Autoplay is false.
{
    local autoplay = ::__autoplay;
    ::__autoplay = function () {
        if (::Tales.Autoplay || ::Tales.inBattle()) autoplay();
    };
}

// _s as a JS string literal.
::__Tales.jsString <- function (_s) {
    local out = "\"";
    foreach (c in _s) out += c == '"' ? "\\\"" : c == '\\' ? "\\\\" : c.tochar();
    return out + "\"";
}

// The current test's context: for callbacks, which mustn't capture the test's locals (README, pitfalls).
::Tales.ctx <- function () {
    return ::__Tales.Current == null ? null : ::__Tales.Current.t;
}

// Calls _fn with as many of _args as it declares (a callback may take the test's `t` or not).
::Tales.callWith <- function (_fn, _args) {
    local infos = _fn.getinfos();
    local n = "parameters" in infos ? infos.parameters.len() - 1 : 0;
    // Squirrel 3.0's extend() returns null, not the array.
    local args = [::getroottable()];
    args.extend(_args.slice(0, n < _args.len() ? n : _args.len()));
    return _fn.acall(args);
}

// --- Helpers for scenarios (README, "Helpers") ---

// Sturdier bros (all of the roster by default) so a battle's outcome doesn't hinge on a roll: survival from
// melee and ranged defense (most hits miss), enough HP for the rest, resolve against fleeing. _repair: their
// gear repaired too, so the condition a battle takes is the repair it needs afterwards.
::Tales.toughen <- function (_bros = null, _repair = false) {
    foreach (bro in _bros || ::World.getPlayerRoster().getAll()) {
        local b = bro.getBaseProperties();
        b.Hitpoints += 200; b.MeleeDefense += 60; b.RangedDefense += 60;
        b.MeleeSkill += 30; b.RangedSkill += 30; b.Bravery += 200;
        bro.getSkills().update();
        bro.setHitpoints(bro.getHitpointsMax());
        if (_repair) foreach (item in bro.getItems().getAllItems()) item.setCondition(item.getConditionMax());
    }
}

::Tales.byId <- function (_id) {
    foreach (bro in ::World.getPlayerRoster().getAll()) if (bro.getID() == _id) return bro;
    return null;
}

::Tales.byName <- function (_name) {
    foreach (bro in ::World.getPlayerRoster().getAll()) if (bro.getName() == _name) return bro;
    return null;
}

// A new bro in the company, made the way a settlement makes recruits; with _name, named that and untitled.
::Tales.hire <- function (_background = "farmhand_background", _place = null, _name = null) {
    local bro = ::World.getPlayerRoster().create("scripts/entity/tactical/player");
    bro.setStartValuesEx([_background]);
    if (_place != null) bro.setPlaceInFormation(_place);
    if (_name != null) { bro.setName(_name); bro.setTitle(""); }
    return bro;
}

// ::Tales.hire, toughened: a bro to fight in a test's battle.
::Tales.hireTough <- function (_background = "farmhand_background", _place = null, _name = null, _repair = false) {
    local bro = ::Tales.hire(_background, _place, _name);
    ::Tales.toughen([bro], _repair);
    return bro;
}

// How many of the bro's attributes have talent stars.
::Tales.talentCount <- function (_bro) {
    local n = 0;
    foreach (t in _bro.m.Talents) if (t > 0) n++;
    return n;
}

// A recruit outside the company (a roster of its own), to inspect what a background rolls.
// A roster of the test's own: after a fresh=1 reload the original crashed in create() on an earlier test's.
::Tales.recruit <- function (_background = "farmhand_background") {
    local id = 9999 + ::__Tales.Index, roster = null;
    // The original raises for a roster id it doesn't have; the engine returns null.
    try { roster = ::World.getRoster(id); } catch (e) {}
    // Then through getRoster, as a settlement makes its recruits: mod_hooks wraps its rosters' create() with the
    // mods_hookNewObject hooks, not createRoster's.
    if (roster == null) { ::World.createRoster(id); roster = ::World.getRoster(id); }
    local bro = roster.create("scripts/entity/tactical/player");
    bro.setStartValuesEx([_background]);
    return bro;
}

// Equips an item (or a script to make one) in its slot, unequipping what holds that slot or blocks it
// (a two-hander and a shield); throws if it still won't go on.
::Tales.equip <- function (_bro, _item) {
    if (typeof _item == "string") _item = ::new(_item);
    local items = _bro.getItems(), slot = _item.getSlotType();
    foreach (s in [slot, _item.getBlockedSlotType()]) {
        local old = items.getItemAtSlot(s);
        if (old != null) items.unequip(old);
    }
    local main = items.getItemAtSlot(::Const.ItemSlot.Mainhand);
    if (slot == ::Const.ItemSlot.Offhand && main != null && main.getBlockedSlotType() == ::Const.ItemSlot.Offhand)
        items.unequip(main);
    if (!items.equip(_item)) throw "can't equip " + _item.getID();
    return _item;
}

// t.battle entities: one of ::Const.EntityType[_type] from scripts/entity/tactical/<_script>; _n bandit thugs.
::Tales.unit <- function (_type, _script, _row = 0) {
    return {ID = ::Const.EntityType[_type], Variant = 0, Row = _row, Script = "scripts/entity/tactical/" + _script};
}
::Tales.thugs <- function (_n, _row = 0) {
    local out = [];
    for (local i = 0; i < _n; i++) out.push(::Tales.unit("BanditThug", "enemies/bandit_thug", _row));
    return out;
}

// --- World ---

// The first enterable settlement with the building _id, or null.
::Tales.townWith <- function (_id) {
    foreach (s in ::World.EntityManager.getSettlements())
        if (s.isEnterable() && s.hasBuilding(_id)) return s;
    return null;
}

// Enters _town and opens its building _id, as a click on it does; returns the town screen.
::Tales.visit <- function (_town, _id) {
    ::World.State.enterLocation(_town);
    local screen = ::World.State.getTownScreen();
    _town.getBuilding(_id).onClicked(screen);
    return screen;
}

// The weakest lair (fewest resources) of the faction type _faction (a ::Const.FactionType key) the company can
// attack, the nearer of equals, or null: a `t.battle` location.
::Tales.lair <- function (_faction = "Bandits") {
    local f = ::World.FactionManager.getFactionOfType(::Const.FactionType[_faction]), best = null, tile = ::World.State.getPlayer().getTile();
    if (f == null) return null;
    foreach (l in f.getSettlements()) {
        if (!l.isAlive() || !l.isAttackable() || l.isAlliedWithPlayer() || !l.isLocationType(::Const.World.LocationType.Lair)) continue;
        if (best == null || l.getResources() < best.getResources() || l.getResources() == best.getResources()
            && l.getTile().getDistanceTo(tile) < best.getTile().getDistanceTo(tile)) best = l;
    }
    return best;
}

// --- In battle ---

// Living units hostile to the company: allies, the company's animals and its summons aren't.
::Tales.hostiles <- function () {
    local out = [];
    foreach (faction, units in ::Tactical.Entities.getAllInstances()) {
        if (faction == ::Const.Faction.Player) continue;
        foreach (u in units) if (u != null && u.isAlive() && !u.isAlliedWithPlayer()) out.push(u);
    }
    return out;
}

// The first attack skill of the actor, a strong reference as the game passes to kill(): queryActives()
// gives weak ones, which die with the weapon a dying bro drops.
::Tales.attack <- function (_actor) {
    foreach (sk in _actor.getSkills().queryActives()) if (sk.isAttack()) return sk.get();
    return null;
}

// Kills every hostile by _killer's attack (a living bro by default: mods hooking kill() expect a killer),
// again for those a death brings in, so the battle ends.
::Tales.killAll <- function (_killer = null, _fatality = null) {
    // A battle won under the loading screen may hang the original on it or on the results.
    if (::LoadingScreen.isVisible()) {
        ::__Tales.KillAfterLoading = @() ::Tales.killAll(_killer, _fatality);
        return;
    }
    ::__Tales.KillAfterLoading = null;
    // The page's turn bar, sliding, may yet ask for one just killed, and get replies once the battle is closed.
    foreach (text in ["Failed to query entity data", "(reading 'find')", "mSkillsContainer.find",
                      "mStatusEffectsContainer.find"])
        ::__Tales.Current.t.expectErrors(text);
    if (_fatality == null) _fatality = ::Const.FatalityType.None;
    if (_killer == null)
        foreach (u in ::Tactical.Entities.getInstancesOfFaction(::Const.Faction.Player))
            if (u != null && u.isAlive()) { _killer = u; break; }
    local skill = _killer == null ? null : ::Tales.attack(_killer);
    for (local pass = 0; pass < 3; pass++) {
        local hs = ::Tales.hostiles();
        if (hs.len() == 0) return;
        foreach (e in hs) if (e.isAlive()) e.kill(_killer, skill, _fatality);
    }
}

// An empty tile next to _actor whose ID isn't in _except.
::Tales.freeNear <- function (_actor, _except = []) {
    local tile = _actor.getTile();
    for (local d = 0; d < 6; d++) {
        if (!tile.hasNextTile(d)) continue;
        local n = tile.getNextTile(d);
        if (n.IsEmpty && !n.IsCorpseSpawned && _except.find(n.ID) == null) return n;
    }
    return null;
}

// The first empty tile of the map's middle, scanning from its left, not in the table _used (it's added there).
::Tales.freeTile <- function (_used) {
    for (local x = 8; x < 24; x++)
        for (local y = 8; y < 24; y++) {
            local tile = ::Tactical.getTileSquare(x, y);
            if (tile.IsEmpty && !tile.IsCorpseSpawned && !(tile.ID in _used)) { _used[tile.ID] <- true; return tile; }
        }
    return null;
}

::Tales.spawn <- function (_script, _tile, _faction) {
    local e = ::Tactical.spawnEntity(_script, _tile.Coords.X, _tile.Coords.Y);
    e.setFaction(_faction);
    e.assignRandomEquipment();
    return e;
}

// The `player` of a scripted t.battle(): runs _steps (a function or an array) one per frame while a player turn
// is on, a step returning false is retried next frame. Then ends the company's turns: for good, or with _killer
// until _until() (if given) holds, then kills every hostile with _killer(). Steps, _killer and _until may take `t`.
::Tales.scripted <- function (_steps, _killer = null, _until = null) {
    if (typeof _steps == "function") _steps = [_steps];
    local st = {i = 0, done = false};
    return function () {
        if (!::Tales.inBattle() || st.done) return;
        local ts = ::Tactical.State;
        if (ts.isBattleEnded() || ::LoadingScreen.isVisible()) return;
        local bar = ::Tactical.TurnSequenceBar, e = bar.getActiveEntity();
        if (e == null || !e.isPlayerControlled() || !e.isTurnStarted()) return;
        local t = [::Tales.ctx()];
        if (st.i < _steps.len()) {
            if (::Tales.callWith(_steps[st.i], t) != false) st.i++;
            return;
        }
        if (_killer != null && (_until == null || ::Tales.callWith(_until, t))) {
            st.done = true;
            ::Tales.killAll(::Tales.callWith(_killer, t));
            return;
        }
        if (!ts.isInputLocked() && !::Time.hasEventScheduled(::TimeUnit.Virtual) && !bar.m.IsLocked)
            bar.onNextTurnButtonPressed();
    };
}

// A step of ::Tales.scripted that waits _n frames.
::Tales.wait <- function (_n) {
    local st = {left = _n};
    return @() --st.left <= 0;
}

// --- Settings and errors ---

// Sets MSU settings (_setting(name) gives one) to _values; returns a function restoring them. _raw sets
// Value directly, for sliders keeping the chosen element of their Values outside the Range bounds.
::Tales.set <- function (_setting, _values, _raw = false) {
    local old = {};
    foreach (k, v in _values) {
        local s = _setting(k);
        old[k] <- _raw ? s.Value : s.getValue();
        if (_raw) s.Value = v; else s.set(v);
    }
    return function () {
        foreach (k, v in old) {
            local s = _setting(k);
            if (_raw) s.Value = v; else s.set(v);
        }
    };
}

// Runs _fn with the settings set (::Tales.set), then restores them, also when it throws.
::Tales.with <- function (_setting, _values, _fn, _raw = false) {
    local restore = ::Tales.set(_setting, _values, _raw);
    try { local ret = _fn(); restore(); return ret; }
    catch (e) { restore(); throw e; }
}

// Collects what ::logError gets instead of logging it, until the returned function is called.
::Tales.catchErrors <- function (_out) {
    local logError = ::logError;
    ::logError = function (_msg) { _out.push(_msg); };
    return @() ::logError = logError;
}

// Drops ::logError messages containing _text until the returned function is called.
::Tales.dropErrors <- function (_text) {
    local logError = ::logError;
    ::logError = function (_m) { if (_m.find(_text) == null) logError(_m); };
    return @() ::logError = logError;
}

// Reforged's experimental AI logs this in some AI battles headless (docs/engine_issues.md).
::Tales.tolerateRfAI <- @() ::Tales.dropErrors("onRemovedFromMap activeEntity null");

// _errors (from ::Tales.catchErrors) without that Reforged noise.
::Tales.withoutRfAI <- @(_errors) _errors.filter(@(_, e) e.find("onRemovedFromMap activeEntity null") == null);

// What _fn() throws, or null.
::Tales.tryCall <- function (_fn) {
    try { _fn(); return null; } catch (e) { return e; }
}

// --- Misc ---

// The mod _id is registered, through Modern Hooks or mod_hooks.
::Tales.hasMod <- function (_id) {
    if ("Hooks" in ::getroottable() && ::Hooks.hasMod(_id)) return true;
    if ("mods_isRegistered" in ::getroottable()) return ::mods_isRegistered(_id);
    // Adam's mod_hooks alone has no mods_isRegistered
    return "mods_getRegisteredMod" in ::getroottable() && ::mods_getRegisteredMod(_id) != null;
}

// The distinct elements of _arr in their first order; _sort: sorted.
::Tales.uniq <- function (_arr, _sort = false) {
    local out = [];
    foreach (x in _arr) if (out.find(x) == null) out.push(x);
    if (_sort) out.sort();
    return out;
}
