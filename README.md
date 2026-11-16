# bbtales

Runs tales (scripted rng-fixed scenarios) for Battle Brothers mods, checks that mods behave. A test can start a campaign, fight a battle, let a few world days pass, save and load, take a screenshot, basically anything. Run headless on a [chopped up fork](https://github.com/Suor/modern-bb-engine/tree/bbtales) of Enduriel's [modern-bb-engine](https://github.com/Enduriel/modern-bb-engine), squirrel cli or the actual game. 

Uses lots of optimizations and speedups, chooses a best way to run each tale, so seconds to minutes for a suite is to be expected. Slower on an actual game, but we best effort there too, i.e. no vsync, Swifter like campaign and battle x speeds. 

## Quick start

A tale is a file of tests, can put it next to your mod, i.e. `tales/tale_basics.nut`:

```squirrel
// mode: campaign
// mods: mod_nicknames mod_reforged

test("wins a battle, lives a day", function (t) {
    yield t.battle({entities = ::BBT.thugs(2)});
    t.eq(t.result.survivors.enemies, 0, "won");
    yield t.days(1);
});

// ... may include more tests in a file
```

Then run:

```bash
bbtales.py                                    # every tale_*.nut under the current dir
bbtales.py -k "roster names" -v               # only containing a str, verbose mode
bbtales.py --env all                          # code, engine and ui side by side
bbtales.py -r mod_reforged==0.9.3 ...         # another version than the headers pin (Mods)
bbtales.py tale_battle.nut --show             # show the run in the modern engine
bbtales.py tale_battle.nut --show --env game  # show the run in the original game
```

Dependencies are loaded automatically, a tale might add extra mods to check compatibility or a tailored behavior. 

## Envs

| Env | What | A test takes |
| --- | --- | --- |
| `code` | the game's scripts in its Squirrel 3.0, natives stubbed, no world map | ~0.4 s |
| `engine` | modern-bb-engine no browser | ~0.6 s |
| `ui` | the engine + Chromium | ~1 s |
| `app` | the engine's with full rendering | ~4.5 s |
| `game` | the original game | ~5–10 s |

By default a test goes to the cheapest env that can run it: `code`, then `engine`, then `ui`. Where an env can't do something, the next one is run. `app` is mostly needed for looking at it and `game` for comparing with actual game, a rare recheck.

`--env all` runs code, engine and ui side by side and shows **divergences**, tests that pass in one and fail in another.

### Watching

`app` and `game` only, one launch at a time:

| Flag | What |
| --- | --- |
| `--show` | on your screen, the game stays open until you close it |
| `--sound` | sound on |
| `--realtime` | the game's own pace, as a player sees it |
| `--watch` | all three |
| `--config video.width=1920,...` | the engine's settings, e.g. the window size |

## Setup

What bbtales takes from your machine:

- **The game**, Steam's install, found by itself.
- **Rust's cargo**, for `engine`, `ui` and `app`. The first run needing the engine clones
  [our fork](https://github.com/Suor/modern-bb-engine/tree/bbtales) of it and builds it, the CEF download included;
  later runs rebuild it when it changes.
- **Mod zips** your tales depend on: put them into bbtales' own `mods/` dir, or point `sources` to a collection of them.
- **Your mod**: the dir whose `tales/` holds the tale, built as its `Makefile`'s `make zip` would.
- **Steamless**, for `--env game` only: it unpacks the game's exe. Set up once, under Wine with Wine Mono:

  ```sh
  mkdir -p work/tools/steamless && cd work/tools/steamless
  curl -LO https://github.com/atom0s/Steamless/releases/download/v3.1.0.5/Steamless.v3.1.0.5.-.by.atom0s.zip
  unzip -d v3.1.0.5 Steamless.v3.1.0.5.-.by.atom0s.zip
  cp v3.1.0.5/Plugins/{Steamless.API,SharpDisasm}.dll v3.1.0.5/  # Wine Mono looks for them beside the exe
  WINEPREFIX=$PWD/pfx wineboot -u  # installs Wine Mono into the prefix
  ```

Where the defaults don't fit, set them in `~/.config/bbtales/config.toml` or `bbtales.toml` in the bbtales dir, the
latter wins:

```toml
# All optional, the defaults are in the comments
dev = ["~/bb/stdlib", "~/bb/mods/*"]   # more working copies for `id@dev`, globs fine; none
sources = "~/bb/sources"               # collected mod zips with their indices; work/sources
engine = "~/bb/modern-bb-engine"       # the engine checkout, branch bbtales; engine/modern-bb-engine
bin = "~/bb/bin"                       # prebuilt engine binaries, never rebuilt; <engine>/target/release
game_data = "~/games/bb/data"          # the game's data_*.dat; found through Steam's libraries
dats = "all"                           # archives mounted, as --dats; "game"
proton = "Proton 9.0"                  # the Proton --env game runs under; "Proton - Experimental"
coverage = "~/bb/coverage"             # coverage_update.py's dir; none
vanilla_scripts = "~/bb/scripts-base"  # decompiled vanilla scripts for codetest --nut; scripts-base
```

## Tales

A tale is a `tale_*.nut` file. A dir given to `bbtales.py` (the current one without args) is searched for them
recursively, skipping `work/` and dirs starting with `_`. Helpers (`lib/`) and stub mod dirs keep other names, so they
never run by themselves.

```squirrel
// mode: campaign seed=my-seed origin=scenario.early_access
// mods: mod_nicknames mod_msu

beforeCampaign(function () {
    ::BBTales.Campaign.companyName <- "Probe";  // new-campaign settings
});

test("roster names", function (t) {
    local names = [];
    foreach (bro in t.roster()) names.push(bro.getName());
    t.probe("names", names);
    t.eq(names.len(), 3, "company size");
});

test("after a battle", function (t) {
    yield t.battle({entities = ::BBT.thugs(2)});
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
  - `rng=free`: battles draw as the game has them, unpinned (Isolation);
  - `snapshot=0`: never from a snapshot, for tests that read what the campaign's start left in memory (Speed);
  - `speed=N` or `speed=combat=N,world=M`: as `--speed`, and wins over it (Speed);
  - `launch=NAME`: files that differ only in it run in separate launches, in parallel. For splitting a long suite
    with one setup.
- `// mods: SPEC ...` — the mods of the launch (Mods). The file's own mod is built from your working copy, every other
  comes from the mod store, with what each requires.
- `// include: lib/helpers.nut ...` — shared helpers: files, relative to the tale, loaded into the launch before it.
  Once per launch, however many of its files name them.
- `// needs: worldgen map ...` — what the file's tests need beyond the API; envs lacking one don't launch the file and
  report its tests as SKIP. For one test: `test(name, fn, {needs = ["map"]})`. The needs:
  - `worldgen` (engine, ui, game): a generated world: settlements, the seed's starting roster, world parties;
  - `map` (engine, ui, game): a real battle map: terrain, heights, line of sight, pathing, and outcomes hanging on
    them. Code's battles are on a flat 32×32 map;
  - `page` (ui, game): the UI page: `t.js`, `t.untilJs`, `t.hover`;
  - `ui` (ui, game): what the page draws (layout, paint);
  - `ct` (code): codetest's own helpers, `::CT` and `::__CT` (`code/README.md`).
- `// allow-errors: REGEX` (repeatable) — errors outside tests matching it aren't an ERROR at setup. For a test of an
  expected boot error, e.g. a missing dependency.

Files with the same header share one launch. A test's full name is `<file stem without tale_>::<name>`, e.g.
`core::roster names`. Everything else is plain game Squirrel: use `::` for globals. Top-level code runs at the main
menu, before the campaign exists, so only register there.

A test function is plain, or a generator when it contains `yield`. Each `yield <wait>` suspends it until the wait is
over. An uncaught error ends the test as ERROR, with its stack and locals in the report. The next test still runs.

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
| `t.env` | `"code"`, `"engine"`, `"ui"`, `"app"` or `"game"` |
| `t.state` | a table of the test's own, empty at its start: state for its callbacks (Pitfalls) |
| `t.skip(what)` | end the test as SKIP: this env can't do `what` |

Waits, each `yield`ed:

| | |
| --- | --- |
| `t.frames(n)` | `n` frames, 1/60 s of game time each |
| `t.until(fn, maxFrames = 600, desc = "a condition")` | until `fn()` (or `fn(t)`) is true; a test error after `maxFrames` |
| `t.days(n, opts = null)` | run the world map for `n` days (fractions fine), then pause it again. `opts`: `quiet = true` (the company can't be attacked meanwhile), `speed = 4.0`. Events are answered (`::BBTales.Autoplay`). A day is ~1600 frames ≈ 0.5 s at speed 4 |
| `t.load(name)` | load a save made by `t.save(name)`; back on the world map, paused. Root-table globals survive, as in the game |
| `t.battle(opts = null)` | a scripted battle next to the company, back on the world map when it yields (below) |
| `t.newCampaign(opts = null)` | quit to the main menu and start a new campaign through it, past the origin's intro, paused. `opts`: `origin = "scenario.early_access"`, `seed = "bbtest-new"`. Saves made before stay. Later tests still reload the launch's first campaign (`fresh`) |

In the page (`ui`, `app`, `game`):

| | |
| --- | --- |
| `t.js(code)` | the value of the JS expression `code` in the page (objects and arrays as tables and arrays); a JS exception raises |
| `t.untilJs(code, maxFrames = 600)` | a wait: until `code` is truthy in the page |
| `t.hover(selector)`, `t.unhover(selector)` | the mouse onto (off) the page's first element matching the jQuery selector; a tooltip shows after its delay |
| `t.shot(name)` | a PNG of the page, `<run dir>/logs/<name>.png`; returns its path (in `app` and `game`, the whole frame) |

The page's timers follow the game's frames: `setTimeout(f, 500)` runs 30 frames later. In `ui` a page
error (`console.error`, an uncaught exception) fails the test. A wait timing out takes a screenshot (`timeout_<n>.png`).

### `t.battle`

- `spawn = "BanditRaiders"` (a `::Const.World.Spawn` key) with `resources = 100`;
- or `entities = [{ID = ::Const.EntityType.BanditThug, Variant = 0, Row = 0, Script =
  "scripts/entity/tactical/enemies/bandit_thug"}, ...]`, where `Faction` defaults to the `faction`'s
  (`::BBT.thugs(n)` and `::BBT.unit()` make them);
- `faction = "Bandits"`, a `::Const.FactionType` key;
- `terrain = "tactical.plains"`;
- `setup = function (_props) {}` to change the combat properties;
- `maxFrames = 36000`.

Who plays the company:

- `fight = true` (default): the AI, a `military_melee_agent` per brother. `retreat = false` (default) stops it from
  walking off the map: vanilla's player-faction AI is the auto-retreat one.
- `fight = false`: the brothers end their turns at once.
- `player = ::__botTick`: a scripted player through the real input paths, mouse clicks on tiles and turn bar buttons.
  It uses its first usable attack on the nearest enemy (`::__botPrefer = ["actives.x", ...]` first), else walks up to
  it. Not in code: SKIP there.
- `player = function (t) {}`: your own, called every battle frame. `::BBT.scripted` makes one from steps.
- `enemyRetreat = "end"` (default) answers "The Enemy Retreats" with "It's over"; `"chase"` with "Run them down!".

Brothers who fall die as a player's brothers do: off the roster, items released. After the yield `t.result =
{result, frames, survivors = {player, enemies}}`. `result` is `::Const.Tactical.CombatResult`, but assert on
`survivors`: the AI playing the company reports `PlayerRetreated` even after a win.

### `::BBTales`

- `::BBTales.Campaign` — overrides of the new-campaign settings (`companyName`, `banner`, `combatDifficulty`,
  `economicDifficulty`, `budgetDifficulty`, `ironman`, `explorationDifficulty`, `lateGameCrisis`,
  `permanentDestruction`, `seed`, `origin`). Set them in `beforeCampaign`.
- `::BBTales.Autoplay = true` — on the world map, events are answered with their first button. Set false to handle
  `::World.State.getEventScreen()` yourself.
- `::BBTales.inBattle()`, `::BBTales.inWorld()`, `::BBTales.survivors()`, `::BBTales.repr(v)`,
  `::BBTales.equal(a, b)`.
- `::BBTales.ctx()` — the current test's `t`, for code that isn't given it.
- `::BBTales.smokeTests(mod, prefix = "smoke")` — a mod's smoke tests: `<prefix>: <mod> is loaded` and `<prefix>:
  battle, days, save/load` (the company toughened wins an AI battle with nobody lost, 2 days pass, a save loads). A
  smoke tale is its header and this call.

### Helpers: `::BBT`

The helpers every mod's tales need, the same in every env. A mod's `tales/lib/` keeps only its own.

Bros:

| | |
| --- | --- |
| `::BBT.toughen(bros = null, repair = false)` | the roster (or `bros`): +60 melee and ranged defense, +200 HP, +30 melee and ranged skill, +200 resolve, at full HP. `repair`: gear at full condition, so a battle's wear is the repair it needs |
| `::BBT.byId(id)`, `::BBT.byName(name)` | a bro of the roster, or null |
| `::BBT.hire(background = "farmhand_background", place = null, name = null)` | a new bro in the company, made as a settlement makes recruits |
| `::BBT.hireTough(background = "farmhand_background", place = null, name = null, repair = false)` | the same, toughened |
| `::BBT.recruit(background = "farmhand_background")` | a recruit outside the company (a roster of its own), to inspect what a background rolls |
| `::BBT.equip(bro, item)` | equip an item or a script's, unequipping what holds or blocks its slot; throws if it won't go on |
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
| `::BBT.set(setting, values, raw = false)` | MSU settings (`setting(name)` gives one) set to `values`; returns the function restoring them. `raw` sets `Value` directly |
| `::BBT.with(setting, values, fn, raw = false)` | `fn()` with the settings set, restored after, also when it throws |
| `::BBT.catchErrors(out)` | `::logError` messages collected into the array `out` instead of logged, until the returned function is called |
| `::BBT.dropErrors(text)`, `::BBT.tolerateRfAI()` | `::logError` messages containing `text` dropped (Reforged's AI noise), until the returned function is called |
| `::BBT.withoutRfAI(errors)` | `errors` (of `::BBT.catchErrors`) without Reforged's AI noise |
| `::BBT.tryCall(fn)` | what `fn()` throws, or null |
| `::BBT.hasMod(id)` | the mod is registered, through Modern Hooks or mod_hooks |
| `::BBT.uniq(arr, sort = false)` | the distinct elements in their first order, or sorted |

## Pitfalls

A tale runs in envs that differ under the hood, and some code works in one and breaks in another. Here's what
tripped us so far.

- **Write Squirrel 3.0**, the original game's: tales run there too (`code`, `game`), while the engine runs 3.2. What
  3.0 lacks, the closures a test may not make, and the lint every run starts with: `docs/SQUIRREL_3_0.md`.
- **Drive the game, not another mod's internals.** Reach a third-party mod's code through what the player or the game
  does: fire the event, open the screen, fight the battle. Don't call its internal methods or set its flags. A test
  that imitates the mod's own wiring passes after the mod changes it; it checks our model of the mod rather than the
  mod. Call internals only where no game path reaches the code, and say why in a comment.
- **Assert behaviour, not one seed's luck**: code's RNG differs from the engine's, so its rolls do too.
- An uncaught script error in a state's hook (e.g. an AI behavior throwing in `tactical_state.onProcessAI`) is logged
  and the game goes on: the test errors, the launch's other tests run. An AI's repeats every think and the turn hangs,
  so bound such a battle with `maxFrames`.
- An error thrown through a native `acall` (Elite Few's and other mods' wrappers) is a `SCRIPT_ERROR` even when the
  test catches it: a test throwing it deliberately expects it with `t.expectErrors`.
- `::Tactical.State` methods can't be reassigned on the instance, and `t.battle`'s `player` isn't called after the
  battle ended. To read `CombatResultLoot`, use a `::Time.scheduleEvent(::TimeUnit.Real, ...)` ticker.
- The loot screen is never taken: items dropped in battle don't reach the stash.
- `t.battle` entities with a `Party` (for mods hooking `setupEntity`) must carry it as a `WeakTableRef`, as
  `world_state.startCombat` does: `actor.kill()` calls `Party.isNull()`.
- A company toughened with HP alone loses a 2H brother in an AI battle even at +300 HP. `::BBT.toughen` makes most
  hits miss instead.
- In the page, popups and screens animate (300 ms fades, ~18 frames). A test acting on a popup should wait for
  `isVisible() && !isAnimating()`; acting mid-fade hits vanilla races.
- The engine is not the original, and a few differences matter for tests, e.g. weak refs to things destroyed in battle
  stay non-null until it ends: `docs/ENGINE_ISSUES.md`.

## Mods

A spec names a mod by the id its preload registers, as pip names a package:

| | |
| --- | --- |
| `mod_reforged` | the newest release in the store (pre-releases, `-dev`/`-beta`, only when named) |
| `mod_reforged==0.9.3`, `mod_reforged~=0.9`, `mod_msu>=1.8,<1.9` | a version spec; `~=0.9` = the newest 0.9.x, `~=0.9.3` = >=0.9.3 and 0.9.x |
| `mod_breditor[legends]`, `mod_reforged[russian]==0.8.18` | a variant: builds sharing an id, told apart by file name (`mods/registry.toml`) |
| `mod_nicknames@dev`, `stdlib@../stdlib` | your working copy (the tale's own mod, `dev` in Setup, or that dir, relative to the tale or `~`) |
| `mod_reforged@latest` | the newest of any kind, pre-releases too |
| `mod_legacy@nexus:972/8336`, `mod_msu@sha:617af64b` | that Nexus file, that zip |
| `!stdlib` | never mounted, though required: a missing-dependency test |
| `mod_ap_probe` | a test-only mod dir next to the tale (`tales/mod_ap_probe/`), zipped as is |

The store is bbtales' `mods/` dir plus `sources`. What a mod requires is added by itself, transitively, the newest
release satisfying every requirement; a requirement only your working copy meets fails with a hint to name `id@dev`.

`-r SPEC` (repeatable) replaces the header's spec of that id for every launch, or adds it. Several `-r` of one id run
everything once per spec, and the matrix compares them. `-r '*@latest'` replaces every third-party mod by its newest:
a compat run. Every run writes `<run dir>/mods.lock`, `--lock <run dir or file>` mounts exactly those mods again.

Version policy:

- Bug-repro tests pin every third-party mod they involve with `==`, at the version they reproduced on. Smoke and core
  tests pin too, so a normal run doesn't change by itself. `-r '*@latest'` is the compat check.
- Frameworks (Modern Hooks, MSU, stdlib) come in through `require`, unpinned. A header names one only when the mod
  under test uses it without requiring it: MSU as an optional dependency, mod_hooks for `::mods_*` mods.
- `stdlib@dev` in every header for now. The released stdlib 2.6 registers through mod_hooks and fails with Modern
  Hooks alone, and its float registration breaks `require("stdlib >= 2.6")`. The working copy has the fix (`1a4ed01`),
  unreleased: drop `@dev` once a release has it.

## Isolation

Tests of one launch share the game: the world, the roster, globals, hooks they install. Here's what keeps them apart.

- Every test starts with `::Math.seedRandom(hash(test name))`, and its battles follow that seed too, the same in every
  env (`docs/DETERMINISM.md`).
- **Fresh** (the default in campaign mode): the campaign is saved right after it starts and loaded again before each
  test. So a test goes the same alone (`-k`, `--isolate`) as in its file, at any place in it. Roster, world and time
  are reset; root-table globals, hooks and `::BBTales` state are not. It also exercises the mods' save/load code.
- `fresh=0` opts out: the file's tests share one campaign, for tests that read what earlier ones left.
- `rng=free` (or `--no-stable-rng` for a whole run) lets battles draw on real time and the C runtime, as the game
  does: for tests of the real-time races the pins close.
- `--isolate`: one launch per test, each paying the boot and campaign start, ~2–4 s.
- Don't change globals (`::Const`, hooks) in a test without undoing it. Prefer `beforeCampaign` for setup every test
  of the file needs.

## Speed

- `--speed N` (or `combat=N,world=M`, or `speed=` in the mode line; default 1) speeds battles and `t.days` up as
  Swifter does. `--speed 4` while iterating, 1 for the final run. A mod doing the same (Swifter itself) ends the test
  with that reason: put `speed=1` on such a tale's mode line.
- `--snapshot` (the default in `game`): a campaign launch loads the campaign start an earlier launch with the same
  seed, origin and mods saved, ~0.4 s instead of 2–5 s. Files with `beforeCampaign` or `snapshot=0` never do.
- `-j N` launches run in parallel, all CPUs but 2 by default; `game` takes one at a time.

## Results

A run's dir is `work/runs/<stamp>/`, printed at the end, a dir per launch in it:

- `events.log`: every log row, script error and runner line;
- `logs/log.html` in the original's format;
- `saves/`, kept only when the launch failed or with `--keep-saves`.

When envs disagree, each wait's end logs an `RNG` line of the test's draws; `--draws` logs every draw with its call
site, and `rngdiff.py <launch dir A> <launch dir B>` prints the first one where two runs part (`docs/DETERMINISM.md`).

How it all works inside: `docs/INTERNALS.md`.
