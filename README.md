# bbtales — headless scenario tests for BB mods

Mocks test our model of the game, not the game. bbtales runs a mod in the real game logic instead, headless. A test
can start a campaign, fight a scripted battle, let a few world days pass, save and load. It reports probes, failed
asserts and every script error with its stack.

The game's own Squirrel scripts run on a fork of Enduriel's
[modern-bb-engine](https://github.com/Enduriel/modern-bb-engine), a Rust reimplementation of the BB engine. Our fork's
branch `bbtales` adds what tests need, 4 commits over upstream's `main`: objects hash the same run to run, so a launch
repeats; the page gets a headless host; `UiSession::engine_mut` configures the VM before the scripts run; the page's
clock follows the game's frames.

Tests live in tales: `tale_*.nut` files of `test(...)` functions. The same files run in five envs, from a bare
Squirrel interpreter that takes seconds to the original game under Proton.

## Quick start

From the repo, or `bbtales` from anywhere if it's on your PATH. `<mods>` is your mods' dir (Setup).

```bash
./bbtales.py examples/                            # every tale_*.nut under it, each test in the cheapest env that doesn't skip it (Envs), launches in parallel; no args: the current dir
./bbtales.py --env code <mods>/nicknames/tales/   # the same files in the bare interpreter, seconds
./bbtales.py --env all <mods>/fun_facts/tales/    # code, engine and ui: a status matrix
./bbtales.py -k "roster names" examples/tale_nicknames_campaign.nut   # tests whose name contains this
./bbtales.py --isolate examples/tale_battle.nut   # one game launch per test
./bbtales.py -j 8 --timeout 600 ...               # launches in parallel (default all CPUs but 2, at nice 10), seconds per launch (default 300)
./bbtales.py -r mod_reforged==0.9.2 ...           # another version than the headers pin (Mods)
./bbtales.py -r mod_reforged==0.9.2 -r mod_reforged==0.9.3 ...   # a run per version, statuses compared
./bbtales.py -r '*@latest' ...                    # compat run: every third-party mod at its newest
./bbtales.py --lock work/runs/<stamp> ...         # exactly the mod files of that run (its mods.lock)
./bbtales.py -v ...                               # a line per test, as pytest -v; -vv raw per launch: mods, timings, RNG; -vvv warnings
./bbtales.py --keep-saves ...                     # keep saves/ of passed launches too
./bbtales.py --allow-boot-errors ...              # script errors outside tests aren't ERRORs at setup
./bbtales.py --no-stable-rng ...                  # battles draw from the real time, as the game does (Isolation)
./bbtales.py --env code --sq32 ...                # code on the engine's Squirrel 3.2 fork instead of the original's 3.0
./bbtales.py --snapshot ...                       # load saved campaign starts instead of worldgen (Speed; game's default)
./bbtales.py --speed 8 ...                        # battles and t.days 8 times faster, as Swifter (Speed)
./bbtales.py --env game --watch examples/tale_battle.nut   # in a window, as a player sees it (Watching)
./bbtales.py --draws ...                          # log every draw with its call site (Determinism across envs)
./bbtales.py --parity                             # the engine against the original game (Parity)
```

The output reads as pytest's: a line per tale file with a mark per test (`.` pass, `F` fail, `E` error, `s` skip,
`!` its launch crashed), then the failures with their asserts, log rows and stacks, then the totals and the run dir.
`-vv` gives each test its frames, wall and CPU seconds: the process's CPU in the engine envs (ui and jsdom without the
page's processes), CPU alone in code (one thread, so also its wall), wall alone in the original.

Statuses, as pytest's: a failed check (`t.eq`, `t.ok`, ...) is **FAIL**, any error is **ERROR**; a test with both
gets the one that came first. Errors are a script error in the test (one the game logged and went on after too), a
wait that timed out (the launch goes on with the next test), and the ones below. **SKIP**: the env can't do it (Envs).

Script errors outside tests, unless `known_errors.txt` or the file's `// allow-errors:` lists them (or with
`--allow-boot-errors`), are pseudo-tests of the launch's first file: `<file>::setup` ("ERROR at setup of <file>"),
before its first test (mod loading, campaign start), and `<file>::between tests`, after one began (the campaign's
reloads, the runner's end). A campaign that didn't start (the runner stopped before the first test) is an ERROR at
setup with the runner's reason and stderr tail, and each test of the launch an ERROR "not run: <reason>"
(`notrun.json` in the run dir).

A crash is no test's status but a bug of the engine, the game or bbtales to fix: the engine or the game dying (a
panic, a signal, a frame failure in a test), the launch hanging past `--timeout`, the runner ending without its
`RUNNER TIME done`. Its file's line gets a `!`, FAILURES its reason, stderr tail and the cut test's output, the totals
a red `CRASHED` line per launch; the cut test and those after it have no status.

The exit code is 1 when a test fails or errors or a launch crashes. Ctrl-C stops cleanly: launches under way are
killed, the rest never start, the report covers what finished, and the exit code is 130.

## Setup

`config.py` says where your trees are. Each path has an env var; the defaults hang off the bbm root:

| | Default | What |
| --- | --- | --- |
| `BBTALES_BBM` | see `config.py` | the bbm root |
| `BBTALES_MODS` | `<bbm>/mods` | your mods: `<mod>/Makefile` builds one, `<mod>/tales/` holds its tales |
| `BBTALES_STDLIB`, `BBTALES_ROSETTA` | `<bbm>/stdlib`, `<bbm>/rosetta` | working copies built with `@dev`, besides the mods |
| `BBTALES_SOURCES` | `<bbm>/service/sources` | collected third-party zips, part of the store (Mods) |
| `BBTALES_ENGINE` | `<bbm>/3rdparty/modern-bb-engine` | the engine checkout, on branch `bbtales` |
| `BBTALES_BIN` | `<engine>/target/release` | the engine-side binaries; elsewhere they are used as they are, never rebuilt |
| `BBTALES_GAME_DATA` | the Steam install's `Battle Brothers/data` | the game's `data_*.dat` |
| `BBTALES_COVERAGE` | `<mods>/_scripts/coverage` | `coverage.json` and `report.html` |
| `BBTALES_SKIP_DATS` | `data_014.dat` | archives left out of the mounted data (Engine issues) |
| `BBTALES_PROTON` | `Proton - Experimental` | the Proton `--env game` runs under |

Every launch runs under `intel_gpu.sh`: in `bwrap`, the NVIDIA device nodes are `/dev/null` and `/dev/dri` holds only
Intel's. Opening an NVIDIA node wakes the dGPU from runtime suspend (RTD3), and on this laptop that has hung it until a
reboot; Vulkan, EGL and CEF open them just to list devices. `BBTALES_NVIDIA=1` leaves the NVIDIA GPU visible, e.g. to
compare the game's speed on it; `--env game` then renders on it (PRIME offload, `session.sh`). **It can hang the dGPU and freeze the screen until a reboot.**

The engine-side binaries are built from `engine/` here: `bbtales` (`--env engine`), `bbtales_ui` (`--env ui`) and
`bbtales_js` (`--env jsdom`). `engine/Cargo.toml` takes the engine's crates by path through `engine/modern-bb-engine`,
a symlink to the checkout. `bbtales.py` rebuilds the one it needs when it is older than any file of the checkout or
`engine/` (`config.built()`), saying so: `Rebuilding bbtales ... OK, 58s`. The command is:

```bash
RUSTC_BOOTSTRAP=1 CARGO_TARGET_DIR=<engine>/target cargo build --release --manifest-path <bbtales>/engine/Cargo.toml --bin bbtales [--features cef|jsdom]
```

It runs in the checkout, so the checkout's `.cargo/config.toml` (`CEF_PATH`, cmake's policy) and toolchain apply. The
engine's target dir is shared too, with its dependencies and the CEF download. Arch's stable cargo 1.99 does. The
pinned nightly isn't needed: its one feature, `c_variadic`, is stable since 1.99, and `RUSTC_BOOTSTRAP` only lets the
leftover `#![feature]` line through. `engine/Cargo.lock` started as the engine's; the workspace's `[patch]` of
`download-cef` is repeated in `engine/Cargo.toml`. To update the engine, `git pull --recurse-submodules` in the
checkout (`squirrel-sys` is a submodule).

## Envs

`--env` picks what runs the files: `code`, `engine`, `jsdom`, `ui`, `game` or `auto` (the default). Several go
comma-separated; `all` is `code`, `engine` and `ui`. `jsdom` and `game` run only when named.

`auto` runs each test once, in the cheapest env that doesn't skip it: `code`, then `engine`, `ui`, never
`game`. A test that skips is run again in the next env, with the other skipped tests of its file in one launch; one
that skips in all of them is SKIP with its last reason. A FAIL is final. `work/auto_envs.json` keeps the env each test
ran in, and the next `auto` run starts it there, or from `code` again once its file or includes changed. The output
marks each file's line with its env, `statuses.json` has each test under the env it ran in.

| Env | What | A suite takes | Can't do (SKIP) |
| --- | --- | --- | --- |
| `code` | codetest (`code/`, its `scenario.nut` drives the tests frame by frame): the game's compiled scripts, the mods (`.nut` and `.cnut`) and `bbtales.nut` in the original's own Squirrel 3.0 VM (3.0.5, `code/sqbb`), over stubbed natives. The real root, main menu, world and tactical states; no world map. `--sq32`: the engine's 3.2 fork, embedded the same way | seconds | `t.days` (no world simulation), settlements and other world-map parts, battles off `tactical.plains`, main-menu scenario battles, multi-tile entities, `t.js`/`t.untilJs`/`t.shot` |
| `engine` | modern-bb-engine headless | ~10 s–1 min | `t.js`/`t.untilJs`/`t.shot` |
| `jsdom` | the engine with the real page in jsdom under Node ("The UI page in jsdom") | ~engine to a few × engine | — (`t.shot` gives null) |
| `ui` | the engine with the real page in headless Chromium ("The real UI page") | ~3× engine | — |
| `game` | the original game under Proton, headless, no Steam client needed ("The original game") | ~45 s a campaign launch, one launch at a time (`-j` above 1 is an error), battles in real time | — |

What an env can't do raises `::BBTales.Unsupported("<what>")`. The test ends as **SKIP** with that reason, not FAIL;
an assert that failed before still makes it FAIL. A test can skip itself with `t.skip("<what>")`, e.g. a helper that
finds a seed's brother by name. `t.env` is the env's name.

Some envs run a thing but get it wrong. A test that cares declares what it needs, and envs lacking it SKIP it: `test(name,
fn, {needs = ["worldgen"]})` for one test, `// needs: worldgen` in the header for a whole file (then it isn't launched
there at all). The needs and the envs that have them:

- `worldgen` (engine, jsdom, ui, game): a generated world: settlements, the seed's starting roster (names,
  backgrounds, items), world parties. Code starts the origin without a map, with other rolls.
- `map` (engine, jsdom, ui, game): a real battle map: terrain, heights, line of sight, the original's pathing; AI
  choices of tiles and battle outcomes that hang on them. Code's battles are on a flat 32×32 map.
- `page` (jsdom, ui, game): the UI page of any kind: `t.js`, `t.untilJs`, `t.hover`. A page test runs in both and asks
  only what both do.
- `ui` (ui, game, and jsdom too as `HAS` in `bbtales.py` stands): a real browser's page, for what jsdom lacks (layout, paint).
- `jsdom` (jsdom): the jsdom page.
- `ct` (code): codetest's own helpers, `::CT` and `::__CT` (`code/README.md`), e.g. `::CT.setDay`. For what other envs
  do on their own, use the API: `t.newCampaign` rather than `::CT.startCampaign`.

Code runs a launch as the engine does. It boots the root state and the main menu, starts one campaign from it (or
stays in the menu), runs the tests in order with the `fresh` reloads from an in-memory save. `t.battle` runs on the
flat map with the scripted player's autoplay: the AI plays the company with `fight`, `player` is called every frame.
`t.save`/`t.load` happen at once. `t.frames`/`t.until` count frames: a frame is 1/60 s of the clock and scheduled
events, or a battle frame. Log rows and script errors are reported the same. Its RNG differs from the engine's, so
rolls differ: assert behaviour, not one seed's luck.

Two or more envs end with a matrix: per mod pass/fail/skip in each env, then the **divergences**, tests that pass in
one env and fail in another. A divergence is a stub's inaccuracy (code), a map- or timing-dependent outcome, or a bug
that shows only in one. Look at each. `<run dir>/statuses.json` has every test's status per env, `skips.json` the
reasons of its skips, `notrun.json` of its tests' not running. `coverage_update.py <run dir>` derives `coverage.json`'s per-env statuses of the bugs from them
and refreshes `report.html`'s copy.

Which env when:

1. Edit, then `--env code` on the mod's suite: seconds, catches what is logic.
2. Before a commit, `--env engine` (the default) on the suite.
3. Before a release, `--env ui` on the files that touch the UI (or `--env all` on the suite), and read the
   divergences.

### Watching

`--show` runs each launch in a window on your screen, with `--env ui` or `game` only. `game` shows the original
("The original game"). `ui` shows the engine's windowed game (`bb`, built from the engine checkout with `--features
ui`) with the same runner mod as the original's (`game/runner.nut`), and the page natives of headless `ui` (`t.js`,
`t.shot`): it runs everything headless `ui` does. Its `t.shot` is the whole window's last frame, the map under the
page.

Launches run one at a time. After the tests the game stays open, and bbtales goes on once you close its window.
Frames are as fast as the window lets them: VSync off, no frame cap, the virtual clock held to a 60th of a second a
frame, times `--speed`.

- `--realtime` (only with `--show`): frames at the display's pace (VSync, 60 Hz here) and the game's own clock, as a
  player sees it.
- `--sound` (`game`, or `ui` with `--show`): sound on. It's off by default everywhere.
- `--watch` is `--show --sound --realtime`.
- `--config FILE|KEY=VALUE,...`: the engine's settings over bbtales' own (1600×900, UI scale 1.0), its
  `settings.txt` keys, e.g. `--config video.width=1920,video.height=1080,video.ui_scale=1.3`. The original takes
  `video.width` and `video.height` as its display (default 1280×720). `t.shot` is that size.

The window takes input and focus: it's for looking, not for runs. Headless launches never open a window: `ui`'s
Chromium has no display connection, `game` runs on a KWin and Xwayland of its own.

## Tales

A tale is a `tale_*.nut` file. A dir given to `bbtales.py` (the current one without args) is searched for them
recursively, skipping `work/` and dirs starting with `_`. Helpers (`lib/`), stub mod dirs and probes keep other
names, so they never run by themselves; a probe runs when named explicitly. Test ids leave the prefix out:
`tale_core.nut`'s tests are `core::…`.

```squirrel
// mode: campaign seed=my-seed origin=scenario.early_access
// mods: mod_nicknames mod_msu

beforeCampaign(function () {
    ::BBTales.Campaign.companyName <- "Probe";                         // new-campaign settings
    ::getModSetting("mod_autopilot_new", "nets").set(false);          // MSU settings
});

test("roster names", function (t) {
    local names = [];
    foreach (bro in t.roster()) names.push(bro.getName());
    t.probe("names", names);
    t.eq(names.len(), 3, "company size");
});

test("after a battle", function (t) {
    yield t.battle({spawn = "BanditRaiders", resources = 60});
    t.eq(t.result.survivors.enemies, 0, "won");
    yield t.days(2);
    t.ok(::World.getTime().Days >= 3);
});
```

The header is comments in the first 10 lines:

- `// mode: menu` (default) or `// mode: campaign`, with options:
  - `seed=` (default `bbtest`);
  - `origin=`, a scenario ID (default `scenario.early_access`);
  - `fresh=0`: the tests share one campaign instead of each starting from its reload (Isolation);
  - `rng=free`: no stable-RNG pins (Isolation);
  - `snapshot=0`: never from a snapshot, for tests that read what the campaign's start left in memory (Speed);
  - `speed=N` or `speed=combat=N,world=M`: as `--speed`, which overrides it (Speed);
  - `launch=NAME`: files that differ only in it run in separate launches, in parallel. For splitting a long suite
    with one setup.
- `// mods: SPEC ...` — the mods of the launch, as mod specs (Mods). The file's own mod (the dir its `tales/` is in)
  is built from the working copy; every other comes from the mod store, with what each requires.
- `// include: lib/helpers.nut ...` — shared helpers: files, relative to the tale, loaded into the launch before it.
  Once per launch, however many of its files name them.
- `// needs: worldgen map ...` — what the file's tests need beyond the API. Envs lacking one don't launch the file
  and report its tests as SKIP (Envs). For one test: `test(name, fn, {needs = ["map"]})`.
- `// allow-errors: REGEX` (repeatable) — errors outside tests matching it aren't an ERROR at setup (Quick start). Like
  `known_errors.txt`, but for this launch only: for a test of an expected boot error (e.g. a missing dependency).

Files with the same header share one launch. A test's full name is `<file stem without tale_>::<name>`. In a file,
`test` and `beforeCampaign` are locals bound to `::BBTales.test` and `::BBTales.beforeCampaign`. Everything else is
plain game Squirrel: use `::` for globals. Top-level code runs at the main menu, before the campaign exists, so only
register there.

A test function is plain, or a generator when it contains `yield`. Each `yield <wait>` suspends it until the wait is
over; it then continues in a later frame. An uncaught error ends the test as ERROR, with its stack and locals in the
report. The next test still runs.

### The test context `t`

Asserts log a failure line with file:line and carry on; they return true or false.

| | |
| --- | --- |
| `t.eq(actual, expected, msg = null)` | deep equality for arrays and tables, `==` otherwise |
| `t.ok(cond, msg)` | |
| `t.near(actual, expected, eps = 0.001, msg = null)` | floats |
| `t.throws(fn, substring = null)` | `fn` must throw (an error containing `substring`) |
| `t.fail(msg)` | |
| `t.probe(key, value)` | a `PROBE key = value` line in the report; values printed by `::BBTales.repr` (sorted tables, quoted strings) |
| `t.log(msg)` | shown in the report |
| `t.expectErrors(text)` | the test's script errors containing `text` after this are expected: no ERROR, shown at `-vv` |
| `t.roster()` | `::World.getPlayerRoster().getAll()` |
| `t.save(name)` | save the campaign under `name`, to the launch's `saves/` |
| `t.result` | what the last wait produced (a battle's outcome) |
| `t.env` | `"code"`, `"engine"`, `"jsdom"`, `"ui"` or `"game"` (Envs) |
| `t.state` | a table of the test's own, empty at its start: state for its callbacks (Writing scenarios: pitfalls) |
| `t.skip(what)` | end the test as SKIP: this env can't do `what` (raises `::BBTales.Unsupported(what)`) |

Waits, each `yield`ed:

| | |
| --- | --- |
| `t.frames(n)` | `n` frames, 1/60 s of game time each |
| `t.until(fn, maxFrames = 600, desc = "a condition")` | until `fn()` (or `fn(t)`) is true; a test error after `maxFrames` |
| `t.days(n, opts = null)` | run the world map for `n` days (fractions fine), then pause it again. `opts`: `quiet = true` (the company can't be attacked meanwhile), `speed = 4.0` (16 works too: 15 days in ~5900 frames, ~4 s). Events are answered (`::BBTales.Autoplay`), then the world unpauses at the same speed. A day is ~1600 frames ≈ 0.5 s at speed 4. A timeout reports the day, pause and event state |
| `t.load(name)` | load a save made by `t.save(name)`; back on the world map, paused. Starts once the world can take it (out of battle and the loading screen); the world's 4 s guard between loads is reset first. Root-table globals survive, as in the game |
| `t.battle(opts = null)` | a scripted battle next to the company, back on the world map when it yields (below) |
| `t.newCampaign(opts = null)` | quit to the main menu and start a new campaign through it, as a launch starts its own: past the origin's intro, paused. `opts`: `origin = "scenario.early_access"`, `seed = "bbtest-new"`. Saves made before stay. Code starts it at once (`::CT.startCampaign`). Later tests of the launch still reload the launch's first campaign (`fresh`) |

`t.battle` options:

- `spawn = "BanditRaiders"` (a `::Const.World.Spawn` key) with `resources = 100`;
- or `entities = [{ID = ::Const.EntityType.BanditThug, Variant = 0, Row = 0, Script =
  "scripts/entity/tactical/enemies/bandit_thug"}, ...]`, where `Faction` defaults to the `faction`'s;
- `faction = "Bandits"`, a `::Const.FactionType` key;
- `terrain = "tactical.plains"`;
- `setup = function (_props) {}` to change the combat properties;
- `maxFrames = 36000`.

Who plays the company:

- `fight = true` (default): the AI, a `military_melee_agent` per brother. `retreat = false` (default) stops it from
  walking off the map: vanilla's player-faction AI is the auto-retreat one and otherwise leaves early.
- `fight = false`: the brothers end their turns at once.
- `player = ::__botTick`: the engine's scripted player plays the company through the real input paths: mouse clicks
  on tiles, turn bar buttons. It waits once, then uses its first usable attack on the nearest enemy
  (`::__botPrefer = ["actives.x", ...]` first), else walks up to it. `::__botTick` isn't in code: SKIP there.
- `player = function (t) {}`: any function of your own, called every battle frame, given the test's `t` if it takes
  an argument.
- `enemyRetreat = "end"` (default) answers vanilla's "The Enemy Retreats" dialog with "It's over"; `"chase"` with
  "Run them down!". Unanswered, it holds the battle forever.

Brothers who fall die as a player's brothers do: off the roster, items released. After the yield `t.result =
{result, frames, survivors = {player, enemies}}`. `result` is `::Const.Tactical.CombatResult` (None 0,
EnemyRetreated 1, EnemyDestroyed 2, PlayerRetreated 3, PlayerDestroyed 4); `survivors` are counted as the battle
ended. A battle takes 1000–5000 frames, 0.1–1 s.

### `::BBTales`

- `::BBTales.Campaign` — overrides of the new-campaign settings the menu's Start sends (`companyName`, `banner`,
  `combatDifficulty`, `economicDifficulty`, `budgetDifficulty`, `ironman`, `explorationDifficulty`,
  `lateGameCrisis`, `permanentDestruction`, `seed`, `origin`). Set them in `beforeCampaign`.
- `::BBTales.Autoplay = true` — on the world map, events are answered with their first button. Set false to handle
  `::World.State.getEventScreen()` yourself.
- `::BBTales.inBattle()`, `::BBTales.inWorld()`, `::BBTales.survivors()`, `::BBTales.repr(v)`,
  `::BBTales.equal(a, b)`.
- `::BBTales.ctx()` — the current test's `t`, for code that isn't given it.
- `::BBTales.smokeTests(mod, prefix = "smoke")` — a mod's smoke tests, `<prefix>: <mod> is loaded` and `<prefix>:
  battle, days, save/load` (the company toughened wins an AI battle with nobody lost, 2 days pass, a save loads). A
  smoke tale is its header and this call; `bbtales.py` reads the names off the call, as it reads `test("...")`.
  `::BBTales.smokeLoop(spawn = "BanditRaiders")` is the second test's function, for other smoke sets
  (`thirdparty/lib/tp_smoke.nut`).

### Helpers: `::BBT`

`bbtales.nut` holds the helpers every mod's tales need, the same in every env. A mod's `tales/lib/` keeps only its
own: Autopilot's `::APT.pilot`, Nicknames' `fillTitle` spies, ...

Bros:

| | |
| --- | --- |
| `::BBT.toughen(bros = null, repair = false)` | the roster (or `bros`): +60 melee and ranged defense, +200 HP, +30 melee and ranged skill, +200 resolve, at full HP. `repair`: gear at full condition, so a battle's wear is the repair it needs |
| `::BBT.byId(id)`, `::BBT.byName(name)` | a bro of the roster, or null |
| `::BBT.hire(background = "farmhand_background", place = null, name = null)` | a new bro in the company, made as a settlement makes recruits |
| `::BBT.hireTough(background = "farmhand_background", place = null, name = null, repair = false)` | the same, toughened (`::BBT.toughen`) |
| `::BBT.recruit(background = "farmhand_background")` | a recruit outside the company (a roster of its own), to inspect what a background rolls |
| `::BBT.equip(bro, item)` | equip an item or a script's, unequipping what holds or blocks its slot (a two-hander, a shield); throws if it won't go on |
| `::BBT.talentCount(bro)` | how many of the bro's attributes have talent stars |
| `::BBT.thugs(n, row = 0)`, `::BBT.unit(type, script, row = 0)` | `t.battle` entities: bandit thugs; one `::Const.EntityType[type]` of `scripts/entity/tactical/<script>` |

World:

| | |
| --- | --- |
| `::BBT.townWith(building)` | the first enterable settlement with that building (`"building.crowd"`), or null |
| `::BBT.visit(town, building)` | enter the town and open the building as a click does; returns the town screen |

In battle:

| | |
| --- | --- |
| `::BBT.hostiles()` | living units hostile to the company (not allies, its animals or its summons) |
| `::BBT.attack(actor)` | its first attack skill, a strong reference as `kill()` wants |
| `::BBT.killAll(killer = null, fatality = None)` | every hostile killed by `killer`'s attack, again for any a death brings in. `killer` is a living bro by default: mods hooking `kill()` want one |
| `::BBT.freeNear(actor, except = [])` | an empty tile next to the actor, IDs in `except` excluded |
| `::BBT.freeTile(used)` | the first empty tile of the map's middle not in the table `used` (added there) |
| `::BBT.spawn(script, tile, faction)` | an entity on the tile, with its random equipment |
| `::BBT.scripted(steps, killer = null, until = null)` | a `t.battle` `player`. Runs `steps` (a function or an array) one per frame while a player turn is on; a step returning false is retried. Then ends the company's turns for good, or, with `killer`, waits until `until()` holds and calls `::BBT.killAll(killer())`. Steps, `killer` and `until` may take `t` |
| `::BBT.wait(n)` | a step of `::BBT.scripted` waiting `n` frames |

Settings, errors and the rest:

| | |
| --- | --- |
| `::BBT.set(setting, values, raw = false)` | MSU settings (`setting(name)` gives one) set to `values`; returns the function restoring them. `raw` sets `Value` directly (sliders keeping a chosen element of their `Values`) |
| `::BBT.with(setting, values, fn, raw = false)` | `fn()` with the settings set, restored after, also when it throws |
| `::BBT.catchErrors(out)` | `::logError` messages collected into the array `out` instead of logged, until the returned function is called |
| `::BBT.dropErrors(text)`, `::BBT.tolerateRfAI()` | `::logError` messages containing `text` dropped (Reforged's AI noise, Engine issues), until the returned function is called |
| `::BBT.withoutRfAI(errors)` | `errors` (of `::BBT.catchErrors`) without Reforged's AI noise |
| `::BBT.tryCall(fn)` | what `fn()` throws, or null |
| `::BBT.hasMod(id)` | the mod is registered, through Modern Hooks or mod_hooks |
| `::BBT.uniq(arr, sort = false)` | the distinct elements in their first order, or sorted |

## Writing scenarios: pitfalls

A tale runs in envs that differ under the hood, and some code works in one and breaks in another. Here's what
tripped us so far (2026-11-12).

- **Callbacks mustn't read the test's locals.** In Squirrel 3.0 (the original game, and code) a closure made in a
  test reads the test's locals, `t` among them, as null once the test has yielded. The engine reads them fine. So a
  `player`, a `t.until` condition, a `::BBT.scripted` step or an `::APT.pilot` step takes the test's
  context as its argument and keeps its state in `t.state`:

  ```squirrel
  t.state.seen <- {};
  yield t.battle({player = function (t) { t.state.seen.x <- 1; }});
  // t.state.seen here
  ```

  A closure made after the last yield and called before the next is safe. `--env game` warns of each closure in a
  yielding test that names one of its locals (a lint, `generator_captures`).
- **Write Squirrel 3.0**, the original game's. The harness, helpers and tales run there too (`--env game`), and code
  runs 3.0 as well; the engine runs 3.2, as does code with `--sq32`. Don't use what 3.0 lacks or does otherwise (three
  of these were met in the full `--env game` run):
  - `extend`, `push`, `append` return null: call them as statements, never use their value;
  - tables have no `keys()`, `values()`, `filter()`;
  - `reduce` takes no initial value;
  - no `in` on a class, nor other 3.1+ features;
  - a statement after an if-block on the same line (`if (c) { ... } return;`) doesn't compile;
  - `World.getRoster(id)` of a missing id raises (Engine issues).

  A lambda reading the enclosing function's `vargv` works in both.
- **Drive the game, not another mod's internals.** Reach a third-party mod's code through what the player or the game
  does: fire the event, open the screen, fight the battle. Don't call its internal methods or set its flags. A test
  that imitates the mod's own wiring passes after the mod changes it; it checks our model of the mod rather than the
  mod. Call internals only where no game path reaches the code, and say why in a comment.
- An uncaught script error in a state's hook once the menu is up (e.g. an AI behavior throwing in
  `tactical_state.onProcessAI`, Autopilot's KNOWN_BUGS #1) is logged and the game goes on, in the engine as in the
  original: the test errors on its `SCRIPT_ERROR`, the launch's other tests run. An AI's repeats every think and the
  turn hangs, so bound such a battle with `maxFrames`.
- Two files with the same name (e.g. `vanilla.nut` of two mods) and the same header land in one launch, and one of
  them is silently lost: the run dir keeps wrapped files by name. Give files of different mods distinct names when
  the headers can match.
- An error thrown through a native `acall` (Elite Few's and other mods' wrappers) is logged as a `SCRIPT_ERROR` even
  when the test catches it, an ERROR of the test: a test throwing it deliberately expects it with `t.expectErrors`.
- `::Tactical.State` methods can't be reassigned on the instance, and `t.battle`'s `player` isn't called after the
  battle ended. To read `CombatResultLoot`, use a `::Time.scheduleEvent(::TimeUnit.Real, ...)` ticker
  (`challenges/tales/lib/helpers.nut` of the mods).
- The loot screen is never taken: items dropped in battle don't reach the stash.
- `t.battle` entities with a `Party` (for mods hooking `setupEntity`) must carry it as a `WeakTableRef`, as
  `world_state.startCombat` does: `actor.kill()` calls `Party.isNull()`.
- A company toughened with HP alone loses a 2H brother in an AI battle even at +300 HP. `::BBT.toughen` makes most
  hits miss instead (+60 melee and ranged defense).

## Mods

A spec names a mod by the id its preload registers, as pip names a package:

| | |
| --- | --- |
| `mod_reforged` | the newest release in the store (pre-releases, `-dev`/`-beta`, only when named) |
| `mod_reforged==0.9.3`, `mod_reforged~=0.9`, `mod_msu>=1.8,<1.9` | a version spec; `~=0.9` = the newest 0.9.x, `~=0.9.3` = >=0.9.3 and 0.9.x |
| `mod_breditor[legends]`, `mod_reforged[russian]==0.8.18` | a variant: builds sharing an id, told apart by file name (`registry.toml`) |
| `mod_nicknames@dev` | your working copy (`<mods>/<dir>`, `BBTALES_STDLIB`, `BBTALES_ROSETTA`), built into `work/built/<prefix>_<version>.zip` as `make zip` names releases |
| `mod_reforged@latest` | the newest of any kind, pre-releases too |
| `mod_legacy@nexus:972/8336`, `mod_msu@sha:617af64b` | that Nexus file, that zip |
| `!stdlib` | never mounted, though required: a missing-dependency test |
| `mod_ap_probe` | a test-only mod dir next to the tale (`tales/mod_ap_probe/`), zipped as is |

The store is `mods/*.zip` plus the collected zips of `BBTALES_SOURCES` (`gh_assets/`, `nexus/`, `local/`,
`discord/`, with their `*.jsonl` indices). They are read once into `work/store_index.json`: ids, versions and
requirements per zip, by path, size and mtime. Of the same id, variant and version the first wins: `mods/`, GitHub,
Nexus, local, Discord. Files named `*_TMP*` are local builds, not releases. Your own mods count as released only from
Nexus, GitHub, `mods/`, or a local file named as `make zip` names a release (`mod_<MOD_NAME>_<version>.zip`), not
`_MODIFIED`/`_FIX1` builds.

Resolving a launch:

1. Each header spec picks one entry; the tale's own mod, named bare, is its working copy. `-r SPEC` (repeatable,
   several specs in one argument fine) replaces the header's spec of that id, or adds it. E.g. `-r
   mod_autopilot_new==2.9.0` runs Autopilot's suite on that release (`autopilot/tales/run_released.sh`).
2. What the chosen mods require is added, transitively:
   - Modern Hooks' `::Hooks.register` + `require("id op ver", ...)`;
   - mod_hooks' `::mods_registerMod` + `::mods_queue(id, "id(op ver), ...")`: `>id`/`<id` order only, `!id`
     conflicts, `vanilla` and DLCs ignored;
   - a mod calling `::Hooks` requires Modern Hooks, one using only `::mods_*` requires mod_hooks.

   A requirement already met by a chosen zip adds nothing (Legends registers mod_hooks itself). Otherwise it takes
   the newest release satisfying every requirement on that id.
3. A requirement no release meets but the working copy does fails with a hint to name `id@dev`. Nothing falls back to
   a working copy silently.
4. What zips don't say is in `mods/registry.toml`: extra requirements, variants, `match` (an id for zips with a
   compiled preload), `version_file`, and `version = "declared"`. The last takes the Nexus declared version or the
   file name's, for mods registering a bogus one: Fantasy Bros registers 1, Black Pyramid 1.4.4 registers 1.3, Legacy
   2.13 registers 2.12.2.

Store zips mount under the name a player has them (index copies lose their hash or id prefix, `work/store/`), so the
load order is the game's. Every run writes `<run dir>/mods.lock`: per launch, each mod's id, variant, version, source
and sha256. `--lock <run dir or file>` mounts exactly those again; working copies are rebuilt, and a changed version
is warned about.

Several `-r` of one id run everything once per spec, a product over such ids. The statuses get a column each
(`engine mod_reforged==0.9.2`, ...) and the matrix compares them. `-r '*@latest'` replaces every resolved
third-party mod (not yours) by its newest: a compat run.

Version policy:

- Bug-repro tests pin every third-party mod they involve with `==`, at the version they reproduced on. Smoke and core
  tests pin too, so a normal run doesn't change by itself. `-r '*@latest'` is the compat check.
- Frameworks (Modern Hooks, MSU, stdlib) come in through `require`, unpinned. A header names one only when the mod
  under test uses it without requiring it: MSU as an optional dependency, mod_hooks for `::mods_*` mods.
- `stdlib@dev` in every header for now. The released stdlib 2.6 registers through mod_hooks and fails with Modern
  Hooks alone (`Mod stdlib requires the original mod_hooks`). So a bare `stdlib` resolves to 2.6 plus the mod_hooks
  shim (`registry.toml`), a different mod set. Its float registration also breaks `require("stdlib >= 2.6")` (Engine
  issues). The working copy has the fix (`1a4ed01`), unreleased: drop `@dev` once a release has it.

## Isolation and butterflies

Tests of one launch share the game: the world, the roster, globals, hooks they install. A butterfly in one test can
change the next. Here's what keeps them apart.

- Every test starts with `::Math.seedRandom(hash(test name))`, so its rolls don't depend on how many draws the tests
  before it made. That covers the script RNG only. The world state the earlier tests left still changes what
  happens: a changed roster, a battle that moved parties, time passed. E.g. with `fresh=0`, `tale_battle.nut`'s
  scripted-player battle takes 2871 frames after the other two battles (each toughened the same brothers again) and
  2031 frames alone.
- **Fresh** (the default in campaign mode): the campaign is saved right after it starts and loaded again before each
  test, the first too. So a test goes the same alone (`-k`, `--isolate`) as in its file, at any place in it. Roster,
  world and time are reset; root-table globals, hooks and `::BBTales` state are not. It also exercises the mods'
  save/load code. The reload before the first test is there because a campaign as started and the same reloaded
  differ: the same AI battle went otherwise on the started one, and a brother's FunFacts `Version` was 1 before any
  load and 3 after. It costs ~0.15 s a launch (rough estimate: all suites in the engine, 149 launches, took 1836 s of
  launch walls against 1813.8 s with the first test unreloaded and `fresh` opt-in; 2026-11-13). A launch from a
  snapshot skips that reload: its campaign is the start save freshly loaded already.
- `fresh=0` opts out: the file's tests share one campaign. That's for tests that read what earlier ones left, or the
  campaign start as recorded (background_perks' `tale_origin_early_access.nut`: its rolls are recorded at the start,
  which other files' tests in a shared launch add to).
- `--isolate`: one launch per test. Each pays the boot and campaign start, ~2–4 s; launches run in parallel (`-j`).
  Test names are found by the regex `^\s*test\(\s*"name"`.
- `-k NAME` runs one test, still after the campaign start of its file's header.
- Don't change globals (`::Const`, hooks) in a test without undoing it. Prefer `beforeCampaign` for setup every test
  of the file needs.
- The per-test seed covers only `Math.rand(min, max)`. `Math.rand()` (a battle's seed among others) is the C runtime's
  stream, which `seedRandom` never resets and the engine's sprites draw from too. And the game reseeds from the real
  time (frames since the launch's start) when a battle's units are spawned and when it ends. So, as the game has it,
  a test's battles depend on everything before them in the launch, the campaign start included. By default both
  follow the test's seed (`::BBTales.stableRng`: the reseeds draw from it, `Math.rand()` is a stream of its own seeded
  from it), and battles are pinned (Determinism across envs). `--no-stable-rng` leaves them as the game has them.
- `rng=free` in the mode line drops the stable RNG and the battle pins for the file's launch, as `--no-stable-rng`
  does for a run, and never uses `--snapshot`. It's for tests of what happens on the real-time windows the pins
  close. E.g. the turn bar learns of a battle's end on a 50 ms real-time event, so at a low frame rate another round
  may start (a draw). Pinned, it learns at once, and a test of that race needs `rng=free`.
- A launch is the same run to run, mods included: 10 launches of `probes/parity/start_state.nut` gave identical dumps
  (2026-11-12). What it took: `docs/DETERMINISM.md`, "A launch repeats".

## Determinism across envs

A battle plays out draw for draw the same in the engine and the original game, so a divergence between them is a
real difference, not AI or RNG noise. For that `bbtales.nut` pins what a battle draws on frame timing or the wall
clock, and gives every env the same gameplay settings. `--no-stable-rng` and `rng=free` drop the pins. What is
pinned, the settings, the matched battles and what is still left: `docs/DETERMINISM.md`.

To see where two runs part:

- Each wait's end logs the test's 2-arg `Math.rand` draws as an `RNG` line of the report: a count and Enduriel's
  running hash, a mark every 2000. E.g. `RNG battle: draws 0..8788 hash 485187 marks 2000:52951 ...`. The count
  restarts with each test.
- `--draws` also logs every draw and reseed with its call site (4 frames). An AI pick comes with whose it is and every
  behaviour's score.
- `rngdiff.py <launch dir A> <launch dir B> [-k NAME]` prints the first draw where two runs part, with the draws
  before it and both stacks.

## Speed

- Launches start longest first, by their walls in earlier runs (`work/walls.json`, keyed by the launch's title; new
  ones first of all). So no long launch starts last. Results don't depend on the order.
- `--snapshot` (the default in game, unless `--no-stable-rng`; `--no-snapshot` to drop it): a campaign launch saves
  its campaign right after the start (paused, past the intro) to `work/snapshots/`. The key is the seed, origin, the
  mod zips (built ones by content) and the engine. A later launch with the same key loads it through the main menu
  instead of starting a campaign: ~0.4 s instead of 2–5 s.
  - Files with `beforeCampaign` or `snapshot=0` in the mode line never use it.
  - It keeps the stable RNG even with `--no-stable-rng`.
  - It restores the world state a save doesn't keep as it was at the campaign start (`::BBTales.Unsaved`, kept next
    to the snapshot as `<key>.nut`). A new campaign updates the factions while paused until the first unpause, a
    loaded one doesn't; and which faction updates next.
  - Statuses are those without it (the five suites, 2026-11-12; nicknames and fun_facts in game, 2026-11-14), except
    where a save doesn't load from the main menu (Black Pyramid 0.4's bug, `OTHER_MODS_RESULTS.md`; nicknames'
    `reforged_bp` is on 1.4.4 now) and nicknames' `onhired_start`, which reads what its stub mod recorded at the
    campaign start (`snapshot=0`).
  - Snapshots unused for 2 days are deleted at the end of a `--snapshot` run.
- `--speed N` (or `combat=N,world=M`, or `speed=` in a file's mode line; default 1) speeds battles and `t.days` up as
  the Swifter mod does: the virtual clock of battles, the AI's turn and evaluation delays and the turn bar's slides
  (`t.js`'s way into the page) by `combat`, `t.days`' world
  speed by `world`. Code's clock ignores speeds: only the AI delays change there. It changes no outcome measured: all
  suites (`../mods/` and `thirdparty/`, 548 tests) gave the same statuses in engine at 1, 2, 4 and 8, code at 1 and 2,
  and the battle parity probes stayed draw-exact between engine and game at 1, 4 and 8, with the same draws as at 1
  (2026-11-13, `work/speed/`). Engine suite wall, A/B twice each, on CPUs 0-11 at `-j 15`: 268/232 s at 1, 216/208 at
  2, 181/182 at 4, 174/174 at 8 (CPU 2547 s → 2043 s). The original's battles take 27 and 21 s at 4 and 8 against
  63 s at 1 (below); its boot and campaign start don't change. Recommended: `--speed 4` while iterating (most of 8's
  gain), 1 for the final run.
- The original at `--speed` 1, 4 and 8 on an idle machine (2026-11-14 22:20–22:26, runner 6297a53,
  `work/speed/idle/` phase G: the `probes/parity/vanilla_battle.nut` launch on CPUs 0-11 from its snapshot, speeds
  1 4 8, 8 4 1, 1 4 8; the battles' time is the two tests' own wall from `-vv`):

  | speed | launch wall, s | CPU, s | battles' frames | battles' real time, s | frames a second |
  |---|---|---|---|---|---|
  | 1 | 72.8, 73.1, 74.0 | 49.7, 50.1, 49.6 | 31036, 31462, 30601 | 62.8, 63.2, 64.0 | 494, 498, 478 |
  | 4 | 37.2, 36.4, 37.2 | 29.4, 28.4, 28.9 | 8632, 9442, 9773 | 27.2, 26.4, 27.1 | 318, 357, 361 |
  | 8 | 30.9, 30.8, 31.4 | 26.5, 25.1, 25.7 | 6948, 5958, 5475 | 20.9, 20.7, 21.5 | 333, 287, 255 |

  - Every launch made the same RNG draws (both battles' hashes equal at every speed).
  - At 1 the battles last the virtual clock's ~520 s in frames (~31000 × 1/60 s), at ~490 frames a second. At 4 and
    8 the real-time parts bound them (the turn bar's slides, now sped up through Modern Hooks with the portrait's
    resize; the 800 ms `TimeUnit.Real` event at a battle's end, the result screen and loading screens), so 8 gains
    little over 4. Their frame counts vary run to run.
  - The earlier run (01:31–01:46, before the turn bar's speed-up loaded in the original and with the kernel's
    split-lock mitigation on) took 95–97 s at 1, 127 s at 4 (~48 frames a second: the mitigation's ~20.6 ms frames,
    `docs/ORIGINAL_GAME.md`, Timing) and 77–79 s at 8.
- `--parity --speed 8` (the earlier run's phase B, 242 s): all four battles draw-exact between engine and game;
  `vanilla_days` parts from draw 1, where at speed 1 it matched through draw 10.
- The dGPU woke once during that run: `runtime_status` active 01:44:08–01:44:30, in phase B
  (`work/speed/idle/dgpu.log`); cause unknown.
- CPU, RAM and the choice of `-j`: `RESOURCES.md`.

## What a launch does

1. Mounts only the game's `data_*.dat` and the launch's mod zips. The `.dat` go through `work/gamedata/`, symlinks to
   the Steam install minus `BBTALES_SKIP_DATS` (default `data_014.dat`, Engine issues). The zips in the game's data
   dir are never mounted. Saves and `log.html` go to the launch's run dir; nothing is written to the game's dirs or
   the original's savegames.
2. Boots the main menu, then loads `bbtales.nut`, the engine's scripted player
   (`bb-engine/tests/testdata/scripted_player.nut`) and each tale. Each is compiled on its own, with the game's f32
   float math. A compile error is reported with file:line, and the other files still run.
3. Campaign mode: runs the `beforeCampaign` functions, presses New Campaign → Start with the seed and origin, answers
   the origin's intro event, pauses the world. MSU's new-campaign settings screen, if shown, is saved as is.
4. Runs the tests one after another, one scheduler step per frame (1/60 s of game time).

The run dir is `work/runs/<stamp>/<n>/`. It keeps:

- `events.log`: every log row, script error and runner line;
- `logs/log.html` in the original's format, which the mods' `_scripts/parse_log.py` and `_scripts/bb_log_errors.py`
  read;
- `saves/`, `stderr.txt` and the wrapped tales.

`saves/` (6.5 MB a save) is deleted once the launch is reported, unless it failed (a test, a crash or a boot error)
or `--keep-saves` is given. The last 20 invocations are kept, and any touched in the last hour, so parallel runs don't
delete each other's.

## The real UI page (`--env ui`)

`--env ui` runs every launch with the game's real UI page instead of the stub client. That's the install's and the
mods' `ui/` JS and CSS in Chromium (CEF), headless: no display, no GPU, software compositing, frames as fast as they
go. The binary is `bbtales_ui` (`engine/src/bin/bbtales_ui.rs`, built with the `cef` feature). How it works, what
differs from headless, resources: `UI_VARIANTS.md`.

| | |
| --- | --- |
| `t.js(code)` | the value of the JS expression `code` in the page (objects and arrays as tables and arrays); a JS exception raises. The page's calls into the scripts run inline |
| `t.untilJs(code, maxFrames = 600)` | a wait: until `code` is truthy in the page |
| `t.hover(selector)`, `t.unhover(selector)` | the mouse onto (off) the page's first element matching the jQuery selector: its `mouseenter` (`mouseleave`); a tooltip shows after its delay. The same in jsdom and Chromium |
| `t.shot(name)` | a PNG of the page, `<run dir>/logs/<name>.png` (with `--show`, the whole frame, map included); returns its path (null in jsdom) |

- A page error (`console.error`, an uncaught exception) is a `[Error UI]` line. In a test it fails the test; outside
  tests it fails the launch, as a script error does.
- The page's timers, animation frames, `performance.now()` and `Date` follow the game's frames from the main menu on:
  `setTimeout(f, 500)` runs 30 frames later. A wait timing out takes a screenshot (`timeout_<n>.png`) and lists the
  shown screens.
- Popups and screens animate (300 ms fades, ~18 frames), where the stub answered at once. A test that acts on a popup
  should wait for `isVisible() && !isAnimating()`. Acting mid-fade hits vanilla races the stub never shows
  (Autopilot's FOUND_BUGS, "In the real UI page").
- Example suites (`// needs: page`, run in jsdom and here): the mods' `autopilot/tales/tale_ui_page*.nut`,
  `fun_facts/tales/tale_ui_*.nut`.

## The UI page in jsdom (`--env jsdom`)

`--env jsdom` runs every launch with the game's real UI page in jsdom under Node instead of the stub client. That's
the install's and the mods' `ui/` JS, and the CSS rules that hide and show things; no layout, no paint. The binary is
`bbtales_js` (`engine/src/bin/bbtales_js.rs`, built with the `jsdom` feature). The page's script is
`engine/jsdom/page.js`, driven by `engine/src/jsdom.rs`; its `node_modules` are installed by `npm ci` on first use.
`node` comes from `PATH` (`BB_NODE` to change). How it works, what it shims, coverage, resources: `UI_VARIANTS.md`,
"Variant 1".

- `t.js(code)`, `t.untilJs(code)` and `t.hover(selector)` work as with `--env ui` (above). `t.shot` gives null:
  nothing is drawn.
- Call `::BBTales_mouseOverUI(false)` before mouse input to the tactical or world map (`onMouseInput`). jsdom can't
  tell what's under the mouse, so the cursor counts as over the page unless told, and tile hovers do nothing. Move the
  cursor (`::Cursor.setPosition`) for the scripts to notice.
- A page error (`console.error`, an uncaught exception) is an `[Error JS]` line. In a test it fails the test, outside
  tests the launch; one matching `known_errors.txt` doesn't (vanilla's own). jsdom's gaps and `console.warn` are
  `[Warning JS]` lines; `console.log` goes to `events.log` only (`JS_LOG`).
- Time is virtual, ticked by each frame's 1/60 s from the start: timers, animation frames, `Date`,
  `performance.now()`. Images "load" on the next frame, so a loading screen waits for its picture. Animations take
  their frames, as with `--env ui`.
- `BB_UI_JS_CSS=full` applies all the page's CSS with jsdom's own cascade. It's slow: Fun Facts' `core` AI battle
  launch took 67 s instead of 4.7 s (one unpinned run). `0` applies none.
- `NODE_V8_COVERAGE=<dir>` writes the page's JS coverage per launch; `./ui_js_coverage.py <dir>` sums up your mods' JS
  (functions and lines run).
- Example suites: the mods' `autopilot/tales/tale_ui_js_*.nut`, `fun_facts/tales/tale_ui_js_*.nut`.

## The original game (`--env game`)

`--env game` runs the launches in the original Battle Brothers under Proton, with nothing on the screen. That's the
Steam install's Windows build, 1.5.2.3. Use it to check what the engine may get wrong: the Squirrel 3.0 VM, the
natives, the real page. `--env engine,game` gives the divergences matrix.

What to know before running it:

- One launch at a time on the machine: `-j` above 1 is an error, parallel bbtales runs queue.
- No Steam client needed, running or not: the game's `steam_api.dll` is replaced by an emulator (below), so launches
  don't show you in game in Steam or count as playtime. The game files still come from the Steam install.
- The exe is unpacked: `work/game/install/win32/` is symlinks to the Steam install's `win32/`, but `BattleBrothers.exe`
  there is the Steam one with its DRM wrapper (SteamStub) removed by Steamless. bbtales makes it at the first launch
  and again when the Steam exe changes (its sha256 is in `BattleBrothers.exe.sha256` beside it). The prefix's
  `SteamExe` points at a missing path still, so nothing can start a Steam in the sandbox (its GPU probe wakes the
  dGPU). Steamless 3.1.0.5 runs under Wine with Wine Mono, set up once (the rest of the copy bbtales makes itself):

  ```sh
  mkdir -p work/tools/steamless && cd work/tools/steamless
  curl -LO https://github.com/atom0s/Steamless/releases/download/v3.1.0.5/Steamless.v3.1.0.5.-.by.atom0s.zip
  unzip -d v3.1.0.5 Steamless.v3.1.0.5.-.by.atom0s.zip
  cp v3.1.0.5/Plugins/{Steamless.API,SharpDisasm}.dll v3.1.0.5/  # Wine Mono looks for them beside the exe
  WINEPREFIX=$PWD/pfx wineboot -u  # installs Wine Mono into the prefix
  ```
- Steam's API is emulated: `win32/steam_api.dll` is gbe_fork's (release-2026_09_27, x86, downloaded by bbtales into
  `work/tools/gbe_fork/` and checked by sha256; `7z` extracts it), with its `steam_settings/`: app 365360, no
  networking, offline, and as owned exactly the DLCs your Steam installed (`appmanifest_365360.acf`). The game refuses
  a `steam_api.dll` of another size, so that one check is patched out of the unpacked exe (one byte). Made with the exe
  and remade when the emulator release changes (`steam_api.dll.sha256`).
- Your prefix, saves, config and log aren't touched: the install and the Proton prefix are bbtales' own, in
  `work/game/`. The display is the launch's own KWin and Xwayland, silent unless `--sound`.
- Frames run uncapped and the runner holds the virtual clock to a 60th of a second a frame, as the engine's. So world
  days and battles take about the frames they take at 60 Hz, in a fraction of the time. Real-time things (events, UI
  fades) take fewer frames. A wait times out on its frames once it has also lasted their real time at 60 Hz, at most
  60 s: a battle stuck at its start times out after its 36000 frames, as in the engine.
- Campaign launches load a snapshot of the campaign start by default (`--snapshot`, keyed by the game's exe): ~15 s
  less a launch than generating the world. The first run with a key makes them.
- `BBGAME_SHOTS=SECONDS` in the environment writes screenshots, `<run dir>/game_out.txt.shot<n>.png`.
- The page: `t.js` evaluates through the vanilla `ConsoleScreen`'s eval, its calls run inline as in the engine, no
  Modern Hooks needed. `t.shot` is the whole display (`import`), taken a few frames later, once the log shows it.

How the runner works inside the game, the isolation in detail, timings and the full-suite results:
`docs/ORIGINAL_GAME.md`.

## Parity

`./bbtales.py --parity [options]` (`parity.py`) runs `probes/parity/` in the engine and the original; options but
`--env` and files go to each run. It fails when:

- a test fails in the engine or the original (`--draws` on). `ef_roster_hooks.nut` and `recruit_reload.nut` assert
  what `::BBT.recruit` relies on in each (Engine issues);
- a battle's RNG rows (draw count and hash) differ between the two. It prints the first draw where they part, with
  both call sites (`rngdiff.py`);
- `vanilla_days.nut` parts before draw 10 (`docs/DETERMINISM.md`, "Not pinned");
- `settings.nut` fails in any of code, engine, jsdom, ui, game;
- 4 engine launches of `start_state.nut` differ in a `STATE` or `RNG` row (Isolation).

The engine's own parity goldens (`parity/` of the checkout) are captured from the original through `parity_runner.py`,
its `BB_PROBE_RUNNER`: `BB_PROBE_RUNNER=<bbtales>/parity_runner.py python3 parity/capture.py menu/vm`. It runs the
probes in the `game` env as one test (campaign probes in bbtales' fresh campaign of the seed; no UI payloads),
mounts a probe's own files (`--mod NAME=DIR`) as a stub mod, and lists what it mounted in `mods.txt`, which the
goldens' header names.

## Engine issues

The engine is not the original, and a few differences matter for tests. One line each here; probes, evidence and the
third-party mods' smoke results are in `docs/ENGINE_ISSUES.md`.

- Without `--env ui` or `jsdom` the UI is a stub client: the mods' `ui/` JS and CSS never run. JS→Squirrel callbacks
  can be called by hand (`screen.onButtonPressed(0)`).
- `typeof x = y` doesn't compile in the engine's 3.2. Legends 19.4.23 has one, so bbtales mounts a patched copy
  (`ZIP_PATCHES` in `bbtales.py`, `work/patched/`).
- `World.getRoster(id)` of a missing id returns null in the engine and raises in the original. `::BBT.recruit` handles
  it.
- `data_014.dat` (a stale Russian translation) breaks vanilla, so it's left out (`BBTALES_SKIP_DATS`): tests run in
  English vanilla 1.5.2.
- No Fangshire DLC here: the starting stash lacks its helm, which shifts the RNG.
- The AI playing the company reports `PlayerRetreated` (3) even after a win: assert on `t.result.survivors`.
- Modern Hooks' "error and quit" doesn't quit headless: assert on `::Hooks.Popup.m.ForceQuit`, allow the errors.
- An error inside a script a native calls (`create()` under `::new(...)`, an `acall`) is a `SCRIPT_ERROR` a `try` around
  the native never sees: the native returns (`::new` the half-built instance) and the caller goes on.
- Unreachable objects are collected only when a battle ends, so weak refs to things destroyed in battle stay non-null
  until then.
- Reforged 0.8.18's experimental AI logs `onRemovedFromMap activeEntity null` in some AI battles headless:
  `::BBT.tolerateRfAI()`.
- A script error at a file's top level is logged (`Failed to execute script file`) and the load goes on, as in the
  original: `::new` of that class gives null.
- `tofloat()` keeps 64 bits while float literals are f32, so `require("stdlib >= 2.6")` fails at boot.
- `DialogScreen.show` starts animating a frame late with the stub, unlike the original and the real page.
- `setBrightness` scales the current color, as the original's: `0.1` then `1.0` leaves a sprite dark.

## Layout

- `bbtales.py` — the driver: builds mods, packs tales into launches, runs them, reports.
- `bbtales.nut` — loaded into every launch first: the test registry, scheduler and helpers.
- `config.py` — where your trees are (Setup).
- `intel_gpu.sh` — what every launch runs under: only the Intel GPU visible (Setup).
- `store.py` — mod specs, the mod store and the resolver (Mods).
- `engine/` — the engine side, a crate built against the engine checkout: `bbtales`, `bbtales_ui`, `bbtales_js`
  (`src/bin/`), the jsdom page (`jsdom/`, `src/jsdom.rs`), and `sqbb_transcode/`, the engine's `.cnut` transcoder as
  a static lib for `--env code --sq32`.
- `code/` — codetest, the `code` env's interpreter and stubs (`code/README.md`).
- `game/` — `--env game`: `runner.nut`, `launch.sh`, `session.sh`.
- `known_errors.txt` — regexes of known boot errors that don't fail a run.
- `examples/` — `tale_menu_smoke.nut`, `tale_nicknames_campaign.nut`, `tale_battle.nut`. The first two each have one
  deliberately failing test, to show how failures and errors are reported, so `./bbtales.py examples/` exits 1.
- `probes/parity/` and `parity.py` — the parity suite, `--parity` (Parity). Not found by discovery: they need `game`.
- `upstream/probes/` — probes of engine divergences (Engine issues).
- `rngdiff.py RUN_A RUN_B` — where two runs of the same tests part: the first differing draw, both call sites.
- `coverage_update.py`, `ui_js_coverage.py` — bug coverage from a run's statuses (Envs); the page's JS coverage
  (jsdom).
- `thirdparty/` — smoke tests of the third-party mods themselves on the engine (Reforged 0.9, Hardened, Crock Pot,
  Black Pyramid, Clever Recruiter, Legends, Stronghold, SSU, NgGH); `lib/tp_smoke.nut` is their shared body.
- `bench/` — `ui_page.sh` (the page against headless, `UI_VARIANTS.md`), `measure.py` (wall, CPU, RSS/PSS of a
  command's process tree) and the launches measured in `RESOURCES.md` (`b_*.nut`).
- `docs/` — `DETERMINISM.md`, `ENGINE_ISSUES.md`, `ORIGINAL_GAME.md`, `HISTORY.md` (runner bugs fixed, old timings).
- `mods/` — part of the mod store: third-party zips the service's sources lack, e.g. Legends' assets (not in git).
  In git: `mods/VERSIONS.md`, what each is and where it came from, and `mods/registry.toml`, the resolver's hand facts.
- `work/` (not in git) — built mod zips, the shadow data dir, `runs/`, `patched/`, `store/` and `store_index.json`,
  `snapshots/`, `walls.json`.

A full suite using all of the above: `<mods>/nicknames/tales/`.
