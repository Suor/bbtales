// bbtales's driver in the original game (bbtales.py --env game): what the engine's bbtales.rs does, from inside the game.
// Packed by bbtales.py as scripts/!mods_preload/zzz_bbtales_runner.nut of the launch's runner zip, next to bbtales/
// (the launch's config _launch.nut, the scripts to load at the main menu). A real-time event every millisecond
// fires once a frame in every state (menu, world, battle): one runner step each. Results are log rows, read from
// log.html; markers start with BBTALES_RUNNER (bbtales.py turns them into the engine's RUNNER lines).
// bbtales.nut fills it in, keeping what's here (app's natives among them).
if (!("__Tales" in ::getroottable())) ::__Tales <- {};
::include("bbtales/_launch");

// The natives of the root's tables before the harness wraps any: probes/natives records these.
::__Tales.GameNatives <- {};
foreach (k, v in ::getroottable())
    if (typeof v == "table")
        foreach (kk, vv in v)
            if (typeof vv == "function" && vv.getinfos().native) ::__Tales.GameNatives[k + "." + kk] <- vv;

::__Tales.Runner.Phase <- "boot";
::__Tales.Runner.Frames <- 0;     // frames of the current phase
::__Tales.Runner.TestFrames <- 0;
::__Tales.Runner.OneTest <- [-1, 0];  // the test's Index, its frames: a hang is a test's, not a long launch's
::__Tales.Runner.Inside <- null;  // what the last step was running: still set at the next one when it raised
::__Tales.Runner.Loaded <- false;  // the scripts are, the autoplay with them: it runs every frame from then on
::__Tales.Runner.PhaseStart <- 0.0;  // real time the current phase began

// t.js: the page's value of a JS expression, through the vanilla ConsoleScreen's eval; its calls run inline both ways.
// The windowed engine (--env ui --show) has these natives of its own.
local Page = class {
    Handle = null;
    Result = null;
    function result(_r) { this.Result = _r; }
};
::__Tales.Runner.Page <- Page();
::__Tales.Runner.page <- function () {
    local p = ::__Tales.Runner.Page;
    if (p.Handle == null) {
        p.Handle = ::UI.connect("ConsoleScreen", p);
        p.Handle.asyncCall("switchExecutionEnviroment", 0);  // ConsoleScreenIdentifier.ExecutionEnviroment.JS
    }
    return p;
}
::__Tales.Runner.js <- function (_code) {
    local p = ::__Tales.Runner.page();
    local quoted = "\"";
    foreach (c in _code)
        quoted += c == '"' ? "\\\"" : c == '\\' ? "\\\\" : c == '\n' ? "\\n" : c == '\r' ? "\\r" : c.tochar();
    p.Result = null;
    p.Handle.asyncCall("executeCommand", "(function (h) { var r; try { var v = (0, eval)(" + quoted + "\"); "
        + "r = {}; } catch (e) { r = {e: String(e)}; } "
        // An unserializable value (a jQuery object, say) is null, as in the engine's page.
        // The game cuts a number from the page to a 32-bit integer: any other goes as a string.
        + "if (!r.e) try { r = {v: v === undefined ? null : JSON.parse(JSON.stringify(v, function (k, x) { "
        + "if (typeof x != 'number' || !isFinite(x) || x === (x | 0)) return x; "
        + "return {__number: x % 1 ? String(x) : x.toFixed(1)}; }))}; } "
        + "catch (e) { r = {v: null}; } "
        + "SQ.call(h, 'result', r); })(this.mSQHandle)");
    if (p.Result == null) throw "t.js: the page didn't answer";
    if ("e" in p.Result) throw "JS: " + p.Result.e;
    return {v = "v" in p.Result ? ::__Tales.Runner.numbers(p.Result.v) : null};
}
::__Tales.Runner.numbers <- function (_v) {
    if (typeof _v == "table" && "__number" in _v) return _v.__number.tofloat();
    if (typeof _v == "table" || typeof _v == "array") foreach (k, v in _v) _v[k] = numbers(v);
    return _v;
}
// t.shot: session.sh puts the display's PNG in place once the log shows the marker, on Windows win32/bbtales.c does
// when asked by openURL. The game stands still till then, or the capture gets what the test does next (a world hidden,
// the quit's cleared scene).
::__Tales.Runner.shot <- function (_name) {
    local file = ::__Tales.Runner.LogsDir + "/" + _name + ".png";
    local windows = file[1] == ':', url = windows ? "file:///" : "file:///Z:";
    if (windows) ::__Tales.Runner.js("engine.call('openURL', 'bbtales-shot:" + _name + "'), 1");
    local seen = "(function () { var x = new XMLHttpRequest(); x.open('GET', '" + url + file + "', false); x.send(); "
        + "return x.responseText.length > 0; })()";
    ::__Tales.Runner.say("SHOT " + _name);
    local until = ::Time.getExactTime() + 10;
    while (!::__Tales.Runner.js(seen).v)
        if (::Time.getExactTime() > until) throw "t.shot: no " + file;
    return file;
}
// The windowed engine (app) has these natives of its own.
if (!("js" in ::__Tales)) {
    ::__Tales.js <- ::__Tales.Runner.js;
    ::__Tales.shot <- ::__Tales.Runner.shot;
}

// Silent even where a sound device is reachable (launch.sh hides them), unless --sound.
if (!::__Tales.Runner.Sound) foreach (ch in ::Const.Sound.Channel) ::Settings.setSoundVolume(ch, 0.0);
// Watched on the user's display (--show): a window, not fullscreen; not saved to the config.
// Frames at the display's refresh with --realtime, else uncapped as headless.
if (::__Tales.Runner.Show) {
    local vm = ::Settings.getVideoMode();
    vm.Fullscreen = false;
    vm.Borderless = false;
    vm.VSync = ::__Tales.Runner.Realtime;
    ::Settings.setVideoMode(vm);
    vm.LimitFrameRate = false;
}

::__Tales.Runner.say <- function (_s) {
    ::logInfo("BBTALES_RUNNER " + _s);
}

::__Tales.Runner.mark <- function (_what) {
    ::__Tales.Runner.say("TIME " + _what + " " + ::Time.getRealTimeF());
}

::__Tales.Runner.inWorld <- function () {
    return ("State" in ::World) && ::World.State != null && ::World.State.getPlayer() != null && !::LoadingScreen.isVisible();
}

::__Tales.Runner.menu <- function () {
    return ("RootState" in ::getroottable()) ? ::RootState.get("MainMenuState") : null;
}

// Quit as the main menu's Quit does; the log is complete only after a clean shutdown. With a campaign the world
// state is finished first: finishing the main menu alone doesn't end the game then. A shown game stays for the user.
::__Tales.Runner.quit <- function (_code) {
    ::__Tales.Runner.say("EXIT " + _code);
    ::__Tales.Runner.Phase = "done";
    if (::__Tales.Runner.Show) return;
    // A battle left running (a test timed out in it) keeps the game up, logging errors, once the world is gone.
    if (::Tales.inBattle()) ::Tactical.State.finish();
    if (("State" in ::World) && ::World.State != null) ::World.State.finish();
    ::__Tales.Runner.menu().finish();
}

::__Tales.Runner.stop <- function (_why) {
    ::__Tales.Runner.say("STOPPED " + _why);
    ::__Tales.Runner.quit(2);
}

::__Tales.Runner.loadScripts <- function () {
    foreach (s in ::__Tales.Runner.Scripts) {
        try {
            ::include(s);
        } catch (e) {
            ::__Tales.Runner.say("SCRIPT_FAILED " + s + ": " + e);
        }
    }
}

::__Tales.Runner.step <- function () {
    local r = ::__Tales.Runner;
    r.Frames++;
    switch (r.Phase) {
        case "boot":
            if (r.Frames == 1) r.mark("boot");
            local mm = r.menu();
            if (mm == null || mm.m.MainMenuScreen == null || !mm.m.MainMenuScreen.isVisible() || mm.m.MainMenuScreen.isAnimating())
                return;
            r.Phase = "menu";
            r.Frames = 0;
            // No mouse moves over the headless window: the world's hover tooltip needs a position.
            ::Cursor.setPosition(640, 360);
            return;
        case "menu":
            if (r.Frames < 30) return;
            r.mark("menu");
            // The game sends extra empty replies to the page's request 57, whatever it is: a battle
            // hangs if that's its first turn's.
            ::__Tales.js("engine._RequestId = Math.max(engine._RequestId, 100)");
            r.loadScripts();
            r.Loaded = true;
            if (r.Mode != "campaign") return r.startTests();
            ::__Tales.runBeforeCampaign();
            r.fades(false);
            r.Frames = 0;
            r.PhaseStart = ::Time.getRealTimeF();
            if (r.Load != null) {
                r.Phase = "load";
                return;
            }
            ::__Tales.newCampaign();
            r.Phase = "new";
            return;
        case "load":
            // world_state ignores a load within 4 s of real time after the game's start: its last load is set long
            // past as it's added, before its onInit loads.
            local add = ::RootState.add;
            ::RootState.add = function (_name, _script) {
                local o = add.call(this, _name, _script);
                if (_name == "WorldState" && o != null) o.m.CampaignLoadTime = -100.0;
                return o;
            };
            // A snapshot (bbtales.py --snapshot): the campaign a launch with the same seed, origin and mods saved.
            ::RootState.get("MainMenuState").campaign_menu_module_onLoadPressed(r.Load);
            r.PhaseStart = ::Time.getRealTimeF();
            r.Phase = "starting";
            return;
        case "new":
            r.mark("start");
            try { ::__Tales.startCampaign(r.Seed, r.Origin); } catch (e) { return r.stop(e); }
            r.Phase = "starting";
            return;
        case "starting":
            if (r.inWorld()) {
                r.mark("world");
                r.Phase = "intro";
                r.Frames = 0;
                r.PhaseStart = ::Time.getRealTimeF();
                if (r.Load != null) r.campaignStarted();  // a save has no intro event
                return;
            }
            if (("MSU" in ::getroottable()) && ::MSU.SettingsScreen.isVisible()) ::MSU.SettingsScreen.onSaveButtonPressed({});
            if (::Time.getRealTimeF() - r.PhaseStart > 120) r.stop("the campaign didn't start in 120 s");
            return;
        case "intro":
            // Past the origin's intro event (shown 1 s of real time in), answered by the autoplay.
            local since = ::Time.getRealTimeF() - r.PhaseStart;
            // And past Legends' special events, retried 4 s of real time later: else the fresh save holds them due.
            local ev = ::World.Events, due = ev.m.ActiveEvent != null;
            if ("SpecialEvents" in ev.m) foreach (id in ev.m.SpecialEvents) due = due || ev.getEvent(id).isValid();
            if (since < 1.5 || ((::World.State.getEventScreen().isVisible() || due) && since < 10)) return;
            return r.campaignStarted();
        case "tests":
            if (::__Tales.Finished) {
                r.mark("done");
                r.say("FRAMES " + r.TestFrames);
                return r.quit(0);
            }
            r.TestFrames++;
            if (r.OneTest[0] != ::__Tales.Index) r.OneTest = [::__Tales.Index, 0];
            if (r.OneTest[1]++ >= r.MaxFrames)
                return r.stop("a test not finished after " + r.OneTest[1] + " frames");
            r.holdTimeout();
            r.Inside = "tick";
            ::__Tales.tick();
            r.Inside = null;
            return;
    }
}

// Frames run uncapped (vblank off in session.sh), so the virtual clock is sped up by the frame rate over 62.5: a frame
// advances it by 16 ms, as in the engine, and battles and world days take as many frames as there.
// Speeds the scripts set and read stay theirs; the natives get them times the factor, re-applied every frame.
// During the tests the virtual clock is also set every frame to what the engine's reads: 16 ms times the speed a
// frame, from where the scripts last set it (the jitter of the frames' real time would decide faction and AI delays).
::__Tales.Runner.Clock <- {k = 1.0, last = null, dt = null, speed = ::Time.getVirtualSpeed(), world = ::World.getSpeedMult(), viaWorld = null,
    exact = false, v0 = null, n = 0, baseSpeed = 0.0, frame = -1};
{
    local setV = ::Time.setVirtualSpeed, setW = ::World.setSpeedMult, setT = ::Time.setVirtualTime, c = ::__Tales.Runner.Clock;
    local load = ::World.load;
    // A load sets the clock to the save's time itself, past setVirtualTime
    ::World.load = function (_name) { local ret = load.call(::World, _name); c.v0 = null; return ret; };
    ::Time.setVirtualTime = function (_t) {
        c.v0 = _t.tofloat();
        c.n = 0;
        c.frame = ::Time.getFrame();
        setT.call(::Time, _t);
    };
    // Events scheduled before the runner's, as a round's, run before it, when the clock has gone by the last frame's real
    // time: far, if it was long.
    local ahead = @() c.exact && !::__Tales.Runner.Realtime && c.v0 != null && c.frame != ::Time.getFrame();
    local next = @() c.v0 + (c.n * c.baseSpeed + c.speed) * 0.016;
    local getT = ::Time.getVirtualTime, getF = ::Time.getVirtualTimeF;
    ::Time.getVirtualTime = @() ahead() ? (next() * 1000).tointeger() : getT.call(::Time);
    ::Time.getVirtualTimeF = @() ahead() ? next() : getF.call(::Time);
    c.nativeSpeed <- ::Time.getVirtualSpeed;
    ::Time.setVirtualSpeed = function (_v) { c.speed = _v; c.viaWorld = false; setV.call(::Time, _v * c.k); };
    ::Time.getVirtualSpeed = @() c.speed;
    ::World.setSpeedMult = function (_v) { c.speed = c.world = _v; c.viaWorld = true; setW.call(::World, _v * c.k); };
    ::World.getSpeedMult = @() c.world;
    c.tick <- function () {
        if (::__Tales.Runner.Realtime) return;
        local now = ::Time.getRealTimeF();
        // A frame's time is known only once it's over: the factor is from recent frames' average, so jitter evens out.
        if (c.last != null && now > c.last) {
            c.dt = c.dt == null ? now - c.last : c.dt * 0.9 + (now - c.last) * 0.1;
            c.k = ::Math.minf(16.0, ::Math.maxf(1.0, 0.016 / c.dt));
            // The frame under way already has its real time: its own factor, should the natives move by it.
            if (c.exact) c.k = ::Math.minf(32.0, ::Math.maxf(0.1, 0.016 / (now - c.last)));
        }
        c.last = now;
        if (c.exact) {
            if (c.v0 == null || c.speed != c.baseSpeed) {
                c.v0 = c.v0 == null ? getF.call(::Time) : c.v0 + c.n * c.baseSpeed * 0.016;
                c.n = 0;
                c.baseSpeed = c.speed;
            }
            c.n++;
            c.frame = ::Time.getFrame();
            setT.call(::Time, c.v0 + c.n * c.baseSpeed * 0.016);
        }
        if (c.viaWorld == true) setW.call(::World, c.world * c.k);
        else if (c.viaWorld == false) setV.call(::Time, c.speed * c.k);
    };
}

// The runner's frame is an event itself, and the game lists events scheduled while it fires them only after the last one:
// to the tests one scheduled this frame would be missing until the next.
{
    local schedule = ::Time.scheduleEvent, has = ::Time.hasEventScheduled, at = {};
    ::Time.scheduleEvent = function (_unit, _delay, _fn, _tag) {
        at[_unit] <- ::Time.getFrame();
        return schedule.call(this, _unit, _delay, _fn, _tag);
    };
    ::Time.hasEventScheduled = function (_unit) {
        return has.call(this, _unit)
            || (::__Tales.Runner.Inside != null && _unit in at && at[_unit] == ::Time.getFrame());
    };
}

// A wait's frame budget assumes 60 frames a second; frames are faster here, so it lasts at least that in real time too,
// for its real-time parts (fades, loading screens, the turn bar's slides). Those take a minute or two in a battle of
// many turns: a long wait (a battle's 36000 frames) holds at most MaxHold, then times out on its frames.
::__Tales.Runner.MaxHold <- 300.0;
::__Tales.Runner.holdTimeout <- function () {
    local c = ::__Tales.Current;
    if (c == null || c.wait == null) return;
    local w = c.wait;
    if (!("__since" in w)) w.__since <- ::Time.getRealTimeF();
    local hold = ::Math.minf(w.max / 60.0, ::__Tales.Runner.MaxHold);
    if (w.frames + 1 >= w.max && ::Time.getRealTimeF() - w.__since < hold) w.frames = w.max - 2;
}

// The loading screen's fades in and out (800 ms each, real time), off while the runner starts the campaign.
::__Tales.Runner.fades <- function (_on) {
    ::__Tales.js("(function (s) { if (!s) return; if (!('bbDelay' in s)) s.bbDelay = s.mFadeInOutDelay; "
        + "s.mFadeInOutDelay = " + (_on ? "s.bbDelay" : "0") + "; })(Screens.LoadingScreen)");
}

::__Tales.Runner.campaignStarted <- function () {
    local r = ::__Tales.Runner;
    r.fades(true);
    r.mark("campaign");
    ::World.State.setPause(true);
    if (r.Snapshot != null) ::World.State.saveCampaign(r.Snapshot);
    ::__Tales.onCampaignStarted();
    r.startTests();
}

::__Tales.Runner.startTests <- function () {
    ::__Tales.Runner.Clock.exact = true;
    ::__Tales.start();
    ::__Tales.Runner.Phase = "tests";
}

::__Tales.Runner.frame <- function (_) {
    // The next frame's step is scheduled first: an error in this one must not stop the runner.
    ::Time.scheduleEvent(::TimeUnit.Real, 1, ::__Tales.Runner.frame, null);
    local r = ::__Tales.Runner;
    if (r.Phase == "done") return;
    r.Clock.tick();
    // The world ignores a load within 4 s of real time after the last one: frames are too fast for the waits on it.
    if (r.inWorld() && "CampaignLoadTime" in ::World.State.m) ::World.State.m.CampaignLoadTime = -100.0;
    if (r.Inside != null) {
        local what = r.Inside;
        r.Inside = null;
        if (what == "tick") ::__Tales.tickFailed("an uncaught script error (above)");
        else return r.stop("the " + what + " step raised (the script error above)");
    }
    if (r.Loaded) {
        r.Inside = "autoplay";
        ::__autoplay();
        r.Inside = null;
    }
    // A raising step of the launch's start would raise again every frame till the time limit
    if (r.Phase != "tests") r.Inside = "start's " + r.Phase;
    r.step();
    r.Inside = null;
}

::Time.scheduleEvent(::TimeUnit.Real, 1, ::__Tales.Runner.frame, null);

// The world's load and reset and a battle's end clear every scheduled event: the runner's is scheduled again.
{
    local clear = ::Time.clearEvents;
    ::Time.clearEvents = function () {
        clear.call(::Time);
        ::Time.scheduleEvent(::TimeUnit.Real, 1, ::__Tales.Runner.frame, null);
    };
}
