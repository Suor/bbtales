# bbtales - scenario tests, repros, screenshots

Runs tales (scripted rng-fixed scenarios) for Battle Brothers mods. A tale can start a campaign, fight a battle, let a few world days pass, save and load, take a screenshot, basically anything. Run headless on a [chopped up fork](https://github.com/Suor/modern-bb-engine) of Enduriel's [modern-bb-engine](https://github.com/Enduriel/modern-bb-engine), squirrel cli or the actual game. 

Uses lots of optimizations and speedups, chooses a best way to run each tale, so seconds to minutes for a suite is to be expected. Slower on an actual game, but we do best effort there too.

The things I use it for, from more obvious to less:

- scenario tests for mods, including savegame compat,
- probing how shit works in game or in a certain mod, 
- repro a bug from a vague description,
- updating screenshots for my mods,
- fixing corrupted savegames,
- balancing new content via running hordes of battle simulations.

One also can just play the modern-bb-engine, I do with my fork. It's faster and more predictable.


## Quick start

A tale is a file of tests, can put it next to your mod, i.e. `tales/tale_basics.nut`:

```squirrel
// mode: campaign
// mods: mod_yours@dev

test("wins a battle, lives a day", function (t) {
    yield t.battle({entities = ::Tales.thugs(2)});
    t.eq(t.result.survivors.enemies, 0, "won");
    yield t.days(1);
});

// ... may include more tests in a file
```

`// mods: installed` instead takes everything in the game's data dir as is, or in another one: `--data DIR`.

Then run `bbtales.py`.

One loading your save and making a screenshot, `bbtales.py --env app` runs it:

```squirrel
// mode: campaign
// mods: installed
// saves: my_company.sav

test("my company loads", function (t) {
    yield t.load("my_company");
    t.eq(t.roster().len(), 12);
    t.shot("company");
});
```

More to start from is in [tales/examples](tales/examples), they need no mods.

What fails is told after the run, an error with its stack and locals:

```
[code] basics FE                                                         [100%]

=================================== FAILURES ===================================
_________________________ [code] basics::a wrong value _________________________
   ASSERT the numbers: expected [1, 2, {a = 4}], got [1, 2, {a = 3}] | tale_basics.nut:4
___________________________ [code] basics::an error ____________________________
   ERROR SCRIPT_ERROR the index 'getName' does not exist
       at ? (tale_basics.nut:9)
          bro=Null, t=Table, this=Table
   ...
```

More ways to run:

```bash
bbtales.py                                    # every tale_*.nut under the current dir
bbtales.py -k "roster names" -v               # only containing a str, verbose mode
bbtales.py --env all                          # code, engine and ui side by side
bbtales.py -r mod_reforged==0.9.3 ...         # another version than the headers pin (Mods)
bbtales.py tale_battle.nut --show             # show the run in the modern engine
bbtales.py tale_battle.nut --show --env game  # show the run in the original game
bbtales.py smoke --env game --lang installed   # your installed mods start a campaign and play it
```

Dependencies are loaded automatically, a tale might add extra mods to check compatibility or a tailored behavior. 

## Envs

| Env | What | A call with one campaign test takes |
| --- | --- | --- |
| `code` | the game's scripts in its Squirrel 3.0, natives stubbed, no world map | ~0.7 s |
| `engine` | modern-bb-engine no browser | ~0.7 s, ~3 s without a saved start |
| `ui` | the engine + Chromium | ~4 s, starts each campaign anew |
| `app` | the engine's with full rendering | ~9 s |
| `game` | the original game | ~11 s |

By default a test goes to the cheapest env that can run it: `code`, then `engine`, then `ui`. Where an env can't do something, the next one is run. `app` is mostly needed for looking at it and `game` for comparing with actual game, a rare recheck. To watch the run use `--watch` or `--show`.

`--env all` runs code, engine and ui side by side and shows **divergences**, tests that pass in one and fail in another. `--env engine,game` compares with the original.

## Setup

What bbtales takes from your machine:

- **The game**, Steam's install, found by itself.
- **Python 3.12+**.
- **The engine** is downloaded by the first run, 150–190 MB, for Windows and Linux (glibc 2.39+: Ubuntu 24.04,
  Debian 13) on x86-64. Elsewhere, or to change it, it's built, see "Building the engine".
- **Mod zips** your tales depend on: put them into `bbtales/mods/`, or use `sources` config option.
- **Your mod**: run bbtales on its dir, or on a dir of mods.

Where the defaults don't fit, set them in `~/.config/bbtales/config.toml` or `bbtales.toml` in the bbtales dir, the
latter wins. `bbtales.example.toml` has them all, commented out:

```toml
# All optional
dev = ["~/bb/stdlib", "~/bb/mods/*"]   # working copies `id@dev` may load besides the run's own (default: none)
sources = "~/bb/sources"               # collected mod zips with their indices (default: work/sources)
engine = "~/bb/modern-bb-engine"       # the engine checkout (default: downloaded built)
bin = "~/bb/bin"                       # prebuilt engine binaries, never rebuilt (default: <engine>/target/release)
game_data = "~/games/bb/data"          # the game's data_*.dat (default: found through Steam)
proton = "Proton 9.0"                  # the Proton --env game runs under (default: "Proton - Experimental")
```

### Building the engine

Clone [our fork](https://github.com/Suor/modern-bb-engine) with `--recurse-submodules` and set `engine` to it, or put it
into `engine/modern-bb-engine`. What it's built with: its
[building.md](https://github.com/Suor/modern-bb-engine/blob/main/docs/building.md), and for the `code` env gcc that
makes 32-bit programs (`g++-multilib`), on Windows that one is downloaded. The first run builds the engine, later ones
rebuild it when it changes. With clang and lld around, in Linux, all its binaries are built by them and the profile in
`engine/vm.profdata`, for 10–14 % less CPU (`engine/pgo/pgo.py` makes the profile anew).

### Making a release

Needed when `engine/`, `code/sq30/` or `code/sqbb/` change, the rest comes by `git pull`. Publish the engine's release
first if it has changed too, its `docs/packaging.md` tells how, and set `ENGINE_TAG` in `config.py`. Then raise
`VERSION` there, commit, tag the commit with it and push the tag alone: Github builds a draft. Publish the draft, and
only then push `main`. Forgotten, the `check` workflow fails on the next push.

## Tales

A tale is a `tale_*.nut` file. A dir given to `bbtales.py` (the current one without args) is searched for them
recursively.

```squirrel
// mode: campaign seed=my-seed origin=scenario.early_access
// mods: mod_nicknames@dev mod_msu

beforeCampaign(function () {
    ::Tales.Campaign.companyName <- "Probe";  // new-campaign settings
});

test("roster names", function (t) {
    local names = [];
    foreach (bro in t.roster()) names.push(bro.getName());
    t.probe("names", names);
    t.eq(names.len(), 3, "company size");
});

test("after a battle", function (t) {
    yield t.battle({entities = ::Tales.thugs(2)});
    t.eq(t.result.survivors.enemies, 0, "won");
    yield t.days(2);
    t.ok(::World.getTime().Days >= 3);
});
```

The header is the comments before the tale's code, all optional:

```squirrel
// mode: menu                          the tests run at the main menu, no campaign: fast, for hooks and screens
// mode: campaign seed=x origin=y      a campaign starts first, the tests play it; options on the same line:
//     seed=my-seed                    the world's seed (default: bbtest)
//     origin=scenario.druid           the origin, a scenario ID, a mod's too (default: scenario.early_access)
//     fresh=0                         the tests share one campaign, not each its own fresh copy (Isolation)
//     rng=free                        battles roll as the game does, unpinned (Isolation)
//     snapshot=0                      generate the world each time, never load a saved start (Speed)
//     speed=4, speed=combat=4,world=2, speed=instant as --speed, and wins over it (Speed)
//     launch=slow                     only to isolate: shares games with no file but those of this launch=
// mods: mod_x@dev mod_msu             the mods loaded (Mods), what they require comes by itself
// include: lib/helpers.nut            shared helpers, relative to the tale, loaded once before it
// saves: my_company.sav               your saves to t.load(), relative to the tale, no spaces in names
// needs: worldgen map                 envs lacking one skip the file's tests, see below
// langs: ru                           runs only in these languages (Languages); none: in any
// allow-errors: REGEX                 errors at setup matching it are fine, e.g. a missing dependency's
// allow-padding: .my-popup why        no warning of this window's paddings, see below
// matrix: vanilla, legends            runs the tale once per column (Matrix)
// stages: old -> dev                  launches one after another, the saves of each go to the next (Matrix)
```

The needs, for a file or one test (`test(name, {needs = ["map"]}, fn)`: the options before the body):

- `worldgen` (engine, ui, app, game): a generated world, settlements, the seed's roster, world parties.
- `map` (engine, ui, app, game): a real battle map and moves on it as the game's (path costs,
  zone of control stops); code's battles are on a flat 32×32 one, its moves take the shortest
  path at once.
- `ui` (ui, app, game): the UI page: `t.js`, `t.untilJs`, `t.hover`.
- `saves` (engine, ui, app, game): saves on disk, what `// stages:` and `// saves:` need.

`test(name, {xfail = "why"}, fn)`: a test failing by design, e.g. a control showing a bug's cause without the mod. Its
failure or error is XFAIL (`x`), not a failure; its pass is XPASS (`X`), a failure: the marker is stale.

Top-level code runs at the main menu, before any campaign: only register tests there.

A test function is plain, or a generator when it contains `yield`. Each `yield <wait>` suspends it until the wait is
over. An uncaught error ends the test as ERROR, with its stack and locals in the report. The next test still runs.

### Matrix

`// matrix:` names its columns as tox's env list: split by commas or spaces, `{a,b}` in one their product, factors
joined by `-`. A factor that is a bbtales env (code, engine, ui, app, game) runs that env in it only, the others are
yours. A header line indented further continues the one above; one starting `f1,f2:` counts only in columns with one of
those factors, yours only (another name stops the run):

```squirrel
// matrix: vanilla, reforged, legends  or {code,engine}-{vanilla,legends}
// mods: mod_x@dev mod_hooks
//       reforged: mod_reforged==0.9.3
//       legends: mod_legends==19.4.23
```

Its tests show as `drive[legends]::name` (`-k 'drive[legends]'` picks them) and draw from the same seeds in every
column. `::Tales.factor("legends")` tells the column's factor, at the top level too: a test registered only there. `-r`
of a mod that only factor lines name replaces it where they do, adds it nowhere else.

`// stages:` runs a column as launches one after another, each a factor of its own, e.g. to save under an older
version of a mod and load under yours. Saves `t.save()` makes in a stage go to the launches of the next one, before
their tests start; `t.load()` finds them. A factor line's `a-b` takes both factors:

```squirrel
// mode: campaign
// stages: old -> dev
// matrix: v21, v22
// mods: mod_x@dev
//       old-v21: mod_x==2.1
//       old-v22: mod_x==2.2

stage("old", function () {
    test("a company to load", function (t) { /* ... */ t.save("company"); });
});

test("loads under dev", function (t) { yield t.load("company"); /* ... */ });
```

`stage(name, fn)` registers fn's tests in that stage; tests outside one go to the last. `-k` picking a test of a
later stage runs the stages before it whole. `::Tales.Stage` names the launch's. A stage's tests show as
`drive[v21-old]::name`. Saves are on disk in every env but code, where these tales skip.

### The test context `t`

Asserts log a failure line with file:line and carry on; they return true or false.

| | |
| --- | --- |
| `t.eq(actual, expected, msg = null)` | deep equality for arrays and tables, `==` otherwise |
| `t.ok(cond, msg)` | |
| `t.near(actual, expected, eps = 0.001, msg = null)` | floats |
| `t.throws(fn, substring = null)` | `fn` must throw (an error containing `substring`) |
| `t.fail(msg)` | |
| `t.probe(key, value)` | a `PROBE key = value` line in the report; values printed by `::Tales.repr` (sorted tables, quoted strings) |
| `t.log(msg)` | shown in the report |
| `t.expectErrors(text)` | the test's script errors containing `text` after this are expected: no ERROR, shown at `-vv` |
| `t.roster()` | `::World.getPlayerRoster().getAll()` |
| `t.save(name)` | save the campaign under `name`, to the launch's `saves/` |
| `t.result` | what the last wait produced (a battle's outcome) |
| `t.env` | `"code"`, `"engine"`, `"ui"`, `"app"` or `"game"` |
| `t.state` | a table of the test's own, empty at its start: state for its callbacks (Pitfalls) |
| `t.skip(what)` | end the test as SKIP: this env can't do `what` |
| `t.rolls(values, opts = null)` | the next `Math.rand(min, max)` draws answer `values` in order, then the seeded stream goes on. `opts`: `range = [1, 100]`, only draws of that range take them. A value outside a draw's range throws; values never drawn by the test's end fail it |

Waits, each `yield`ed:

| | |
| --- | --- |
| `t.frames(n)` | `n` frames, 16 ms of game time each |
| `t.until(fn, maxFrames = 600, desc = "a condition")` | until `fn()` (or `fn(t)`) is true; a test error after `maxFrames` |
| `t.days(n, opts = null)` | run the world map for `n` days (fractions fine), then pause it again. `opts`: `quiet = true` (the company can't be attacked meanwhile), `events = false` (random events fire meanwhile; special ones, as ambitions, always do), `speed = 4.0`. Events are answered (`::Tales.Autoplay`). A day is ~1600 frames ≈ 0.5 s at speed 4 |
| `t.load(name)` | load a save made by `t.save(name)`, in this launch or a stage before, or one of `// saves:`; back on the world map, paused. Root-table globals survive, as in the game |
| `t.battle(opts = null)` | a scripted battle next to the company, back on the world map when it yields (below) |
| `t.newCampaign(opts = null)` | quit to the main menu and start a new campaign through it, past the origin's intro, paused. `opts`: `origin = "scenario.early_access"`, `seed = "bbtest-new"`. Saves made before stay. Later tests still reload the launch's first campaign (`fresh`) |

In the page (`ui`, `app`, `game`):

| | |
| --- | --- |
| `t.js(code)` | the value of the JS expression `code` in the page (objects and arrays as tables and arrays); a JS exception raises |
| `t.untilJs(code, maxFrames = 600)` | a wait: until `code` is truthy in the page |
| `t.perf(code, times = 1000)` | microseconds the JS expression `code` takes, `i` in it is the run's number: the best of 5 loops of `times`. The original's clock counts whole milliseconds, so take enough `times` for a loop to last tens of them |
| `t.hover(selector)`, `t.unhover(selector)` | the mouse onto (off) the page's first element matching the jQuery selector; a tooltip shows after its delay |
| `t.shot(name)` | only in `app` and `game`, an error elsewhere (`ui` draws no map, no portraits): a PNG of the whole frame, `<run dir>/logs/<name>.png`; returns its path. `game` stands still while it's taken |

The page's timers follow the game's frames: `setTimeout(f, 500)` runs 30 frames later. In `game`
they go by real time, so wait for a state there, not for frames: a screen being closed. In `ui` a
page error (`console.error`, an uncaught exception) fails the test. A wait timing out names the
shown screens, in `app` and `game` also takes a screenshot (`timeout_<n>.png`).

In `ui` and `app` a mod's popup shown with paddings differing by a pixel or more is warned of after
the run (the original's old browser can't measure them):

```
WARNING uneven paddings of .my-popup: top 21, right 40, bottom 43, left 40 (ui_level_up)
```

What is seen counts: a letter's or a picture's visible edge, not its box. In the game's frames,
`popup_background_*.png`, top and bottom count from the end of the metal. A side with nothing by it
is left out. A window is known by its own classes, meant to be so is silenced by its line in
the header.

### `t.battle`

- `spawn = "BanditRaiders"` (a `::Const.World.Spawn` key) with `resources = 100`;
- or `entities = [{ID = ::Const.EntityType.BanditThug, Variant = 0, Row = 0, Script =
  "scripts/entity/tactical/enemies/bandit_thug"}, ...]`, where `Faction` defaults to the `faction`'s
  (`::Tales.thugs(n)` and `::Tales.unit()` make them);
- `faction = "Bandits"`, a `::Const.FactionType` key;
- `terrain = "tactical.plains"`;
- `enemyAttacks = false`: the company attacks; with `true` the enemy does, and nearly always advances, where one
  attacked may defend;
- `setup = function (_props) {}` to change the combat properties;
- `maxFrames = 36000`;
- `location = loc` instead: storm a world location (`::Tales.lair()` picks one) as a click on it does. The company
  moves onto it and fights its defenders on its map; the world runs the aftermath (the location destroyed, its loot,
  `LastLocationDestroyed*` flags, reputation). `spawn`, `entities`, `faction`, `terrain`,
  `enemyAttacks` and `setup` don't apply.

Who plays the company:

- `fight = true` (default): the AI, a `military_melee_agent` per brother. `retreat = false` (default) stops it from
  walking off the map: vanilla's player-faction AI is the auto-retreat one.
- `fight = false`: the brothers end their turns at once.
- `player = ::__botTick`: a scripted player through the real input paths, mouse clicks on tiles and turn bar buttons.
  It uses its first usable attack on the nearest enemy (`::__botPrefer = ["actives.x", ...]` first), else walks up to
  it. Not in code: SKIP there.
- `player = function (t) {}`: your own, called every battle frame. `::Tales.scripted` makes one from steps.
- `enemyRetreat = "end"` (default) answers "The Enemy Retreats" with "It's over"; `"chase"` with "Run them down!".

Brothers who fall die as a player's brothers do: off the roster, items released. After the yield `t.result =
{result, frames, survivors = {player, enemies}}`. `result` is `::Const.Tactical.CombatResult`, but assert on
`survivors`: the AI playing the company reports `PlayerRetreated` even after a win.

### `::Tales`

- `::Tales.Campaign` — overrides of the new-campaign settings (`companyName`, `banner`, `combatDifficulty`,
  `economicDifficulty`, `budgetDifficulty`, `ironman`, `explorationDifficulty`, `lateGameCrisis`,
  `permanentDestruction`, `seed`, `origin`). Set them in `beforeCampaign`.
- `::Tales.Autoplay = true` — on the world map, events are answered with their first button. Set false to handle
  `::World.State.getEventScreen()` yourself.
- `::Tales.Lang` — the run's language (Languages), `"en"` by default; `::Tales.tr({en = "Farmer I", ru = "Батрак I"})`
  — the text in it, for strings the translation changes.
- `::Tales.Factors` — the user factors of the tale's column (`// matrix:`), `::Tales.factor(name)` — whether it has one.
- `::Tales.inBattle()`, `::Tales.inWorld()`, `::Tales.survivors()`, `::Tales.repr(v)`,
  `::Tales.equal(a, b)`.
- `::Tales.ctx()` — the current test's `t`, for code that isn't given it.
- `::Tales.smokeTests(mod, prefix = "smoke")` — a mod's smoke tests: `<mod> is loaded`; `battle, days, save/load`
  (the company toughened wins an AI battle with nobody lost, 2 days pass, a save loads); `recruits, shops, tooltips`
  (every town's are rolled anew, their tooltips built); `a second campaign` (another start in the session, by an
  origin of random backgrounds where there is one, saved and loaded).
- `::Tales.originTests(parts = 2)` — a campaign started with every origin the game offers: for mods adding origins or
  changing how a company, bros or settlements are made.

A smoke tale is its header and these calls, its matrix every overhaul the mod supports, at their newest versions:

```squirrel
// mode: campaign seed=bbtest-battle fresh=1
// matrix: vanilla, reforged, hardened, legends-19, legends-20
// mods: mod_x@dev stdlib@dev
//       reforged: mod_reforged
//       hardened: mod_hardened
//       19: mod_legends~=19.4
//       20: mod_legends

::Tales.smokeTests("mod_x");
```

### Helpers: `::Tales`

The helpers every mod's tales need, the same in every env. A mod's `tales/lib/` keeps only its own.

Bros:

| | |
| --- | --- |
| `::Tales.toughen(bros = null, repair = false)` | the roster (or `bros`): +60 melee and ranged defense, +200 HP, +30 melee and ranged skill, +200 resolve, at full HP. `repair`: gear at full condition, so a battle's wear is the repair it needs |
| `::Tales.byId(id)`, `::Tales.byName(name)` | a bro of the roster, or null |
| `::Tales.hire(background = "farmhand_background", place = null, name = null)` | a new bro in the company, made as a settlement makes recruits |
| `::Tales.hireTough(background = "farmhand_background", place = null, name = null, repair = false)` | the same, toughened |
| `::Tales.recruit(background = "farmhand_background")` | a recruit outside the company (a roster of its own), to inspect what a background rolls |
| `::Tales.equip(bro, item)` | equip an item or a script's, unequipping what holds or blocks its slot; throws if it won't go on |
| `::Tales.talentCount(bro)` | how many of the bro's attributes have talent stars |
| `::Tales.thugs(n, row = 0)`, `::Tales.unit(type, script, row = 0)` | `t.battle` entities: bandit thugs; one `::Const.EntityType[type]` of `scripts/entity/tactical/<script>` |

World:

| | |
| --- | --- |
| `::Tales.townWith(building)` | the first enterable settlement with that building (`"building.crowd"`), or null |
| `::Tales.visit(town, building)` | enter the town and open the building as a click does; returns the town screen |
| `::Tales.lair(faction = "Bandits")` | the weakest lair of a `::Const.FactionType` the company can attack, for `t.battle({location})`, or null |

In battle:

| | |
| --- | --- |
| `::Tales.hostiles()` | living units hostile to the company (not allies, its animals or its summons) |
| `::Tales.attack(actor)` | its first attack skill, a strong reference as `kill()` wants |
| `::Tales.killAll(killer = null, fatality = None)` | every hostile killed by `killer`'s attack, again for any a death brings in. `killer` is a living bro by default: mods hooking `kill()` want one |
| `::Tales.freeNear(actor, except = [])` | an empty tile next to the actor, IDs in `except` excluded |
| `::Tales.freeTile(used)` | the first empty tile of the map's middle not in the table `used` (added there) |
| `::Tales.spawn(script, tile, faction)` | an entity on the tile, with its random equipment |
| `::Tales.scripted(steps, killer = null, until = null)` | a `t.battle` `player`. Runs `steps` (a function or an array) one per frame while a player turn is on; a step returning false is retried. Then ends the company's turns for good, or, with `killer`, waits until `until()` holds and calls `::Tales.killAll(killer())`. Steps, `killer` and `until` may take `t` |
| `::Tales.wait(n)` | a step of `::Tales.scripted` waiting `n` frames |

Settings, errors and the rest:

| | |
| --- | --- |
| `::Tales.set(setting, values, raw = false)` | MSU settings (`setting(name)` gives one) set to `values`; returns the function restoring them. `raw` sets `Value` directly |
| `::Tales.with(setting, values, fn, raw = false)` | `fn()` with the settings set, restored after, also when it throws |
| `::Tales.catchErrors(out)` | `::logError` messages collected into the array `out` instead of logged, until the returned function is called |
| `::Tales.dropErrors(text)`, `::Tales.tolerateRfAI()` | `::logError` messages containing `text` dropped (Reforged's AI noise), until the returned function is called |
| `::Tales.withoutRfAI(errors)` | `errors` (of `::Tales.catchErrors`) without Reforged's AI noise |
| `::Tales.tryCall(fn)` | what `fn()` throws, or null |
| `::Tales.hasMod(id)` | the mod is registered, through Modern Hooks or mod_hooks |
| `::Tales.uniq(arr, sort = false)` | the distinct elements in their first order, or sorted |
| `::Tales.join(sep, arr)` | the elements of `arr` joined by `sep` into a string |

## Pitfalls

A tale runs in envs that differ under the hood, and some code works in one and breaks in another. Here's what
tripped us so far.

- **Write Squirrel 3.0**, the original game's: tales run there too (`code`, `game`), while the engine runs 3.2. What
  3.0 lacks, the closures a test may not make, and the lint every run starts with: `docs/squirrel_3_0.md`.
- **Drive the game, not another mod's internals.** Reach a third-party mod's code through what the player or the game
  does: fire the event, open the screen, fight the battle. Don't call its internal methods or set its flags. A test
  that imitates the mod's own wiring passes after the mod changes it; it checks our model of the mod rather than the
  mod. Call internals only where no game path reaches the code, and say why in a comment.
- **Assert behaviour, not one seed's luck**: code's RNG differs from the engine's, so its rolls do too. Fix the roll
  the behaviour hinges on with `t.rolls`.
- An uncaught script error in a state's hook (e.g. an AI behavior throwing in `tactical_state.onProcessAI`) is logged
  and the game goes on: the test errors, the launch's other tests run. An AI's repeats every think and the turn hangs,
  so bound such a battle with `maxFrames`.
- An error thrown through a native `acall` (Elite Few's and other mods' wrappers) is a `SCRIPT_ERROR` even when the
  test catches it: a test throwing it deliberately expects it with `t.expectErrors`.
- `::Tactical.State` methods can't be reassigned on the instance, and `t.battle`'s `player` isn't called after the
  battle ended. To read `CombatResultLoot`, use a `::Time.scheduleEvent(::TimeUnit.Real, ...)` ticker.
- A tile's `SquareCoords.Y` grows up the screen.
- The loot screen is never taken: items dropped in battle don't reach the stash.
- `t.battle` entities with a `Party` (for mods hooking `setupEntity`) must carry it as a `WeakTableRef`, as
  `world_state.startCombat` does: `actor.kill()` calls `Party.isNull()`.
- A company toughened with HP alone loses a 2H brother in an AI battle even at +300 HP. `::Tales.toughen` makes most
  hits miss instead.
- In the page, popups and screens animate (300 ms fades, ~18 frames). A test acting on a popup should wait for
  `isVisible() && !isAnimating()`; acting mid-fade hits vanilla races.
- The engine is not the original, and a few differences matter for tests, e.g. weak refs to things destroyed in battle
  stay non-null until it ends: `docs/engine_issues.md`.

## Mods

A spec names a mod by the id its preload registers, as pip names a package:

| | |
| --- | --- |
| `mod_reforged` | the newest release in the store (pre-releases, `-dev`/`-beta`, only when named) |
| `mod_reforged==0.9.3`, `mod_reforged~=0.9`, `mod_msu>=1.8,<1.9` | a version spec; `~=0.9` = the newest 0.9.x, `~=0.9.3` = >=0.9.3 and 0.9.x |
| `mod_breditor[legends]`, `mod_reforged[russian]==0.8.18` | a variant: builds sharing an id, told apart by file name (`mods/registry.toml`, a language's in the config: Languages) |
| `mod_reforged[default]` | with `--lang`: not the language's build but the plain one, as of all it requires |
| `mod_nicknames@dev`, `stdlib@../stdlib` | your working copy: of a mod the run points at or in `dev` (Setup), or at that dir, relative to the tale or `~` |
| `mod_fixes@../fixes_1.2.zip` | that zip, as is under its own name, relative to the tale or `~` |
| `mod_reforged@latest` | the newest of any kind, pre-releases too |
| `mod_legacy@nexus:972/8336`, `mod_msu@sha:617af64b` | that Nexus file, that zip |
| `installed` | all the mods in the game's data dir as they are, Live Console aside; those named along with it replace the installed ones: `installed mod_x@dev` |
| `!stdlib` | never mounted, though required: a missing-dependency test |
| `mod_ap_probe` | a test-only mod dir next to the tale (`tales/mod_ap_probe/`), zipped as is |

The store is bbtales' `mods/` dir plus `sources`. What a mod requires is added by itself, transitively, the newest
release satisfying every requirement; a requirement only your working copy meets fails with a hint to name `id@dev`.

`-r SPEC` (repeatable) replaces the header's spec of that id for every launch, or adds it. Several `-r` of one id run
everything once per spec, and the matrix compares them. `-r '*@latest'` replaces every third-party mod by its newest:
a compat run. Every run writes `<run dir>/mods.lock`, `--lock <run dir or file>` mounts exactly those mods again.

Version policy:

- Bug-repro tests pin every third-party mod they involve with `==`, at the version they reproduced on.
- Other tests take a mod's newest release, unpinned (`legends: mod_legends`); an older line still worth checking gets a
  column of its own (`legends19: mod_legends~=19.4`, its newest). A new release failing them is ours to fix: the runs
  are local, not CI. `-r '*@latest'` adds pre-releases.
- Frameworks (Modern Hooks, MSU, stdlib) come in through `require`, unpinned. A header names one only when the mod
  under test uses it without requiring it: MSU as an optional dependency, mod_hooks for `::mods_*` mods.
- `stdlib@dev` in every header for now. The released stdlib 2.6 registers through mod_hooks and fails with Modern
  Hooks alone, and its float registration breaks `require("stdlib >= 2.6")`. The working copy has the fix (`1a4ed01`),
  unreleased: drop `@dev` once a release has it.

## Languages

The game's translations aren't bbtales': each is a `[lang.<code>]` of the config (`bbtales.example.toml`), `en` the
game's own.

```toml
[lang.en]
files = ["data_*.dat", "gfx", "-data_014.dat", "-data_022.dat"]   # default: ["data_*.dat", "gfx"]

[lang.ru]
files = ["data_014.dat", "data_022.dat?"]   # over en's
variant = {russian = "-russian"}            # its builds of mods: a variant by file name, for every mod
mods = ["mod_rus_menu_fix", "mod_rosetta"]  # added to a tale not naming it, nor leaving out (`!x`) what it needs
```

`files` are names in the game's data dir, in order: a name or glob adds, `-name` leaves out, `name?` adds only if
there (a name missing stops the run). `files = "steam"`, not a list, is what the game's Steam depots installed (vanilla,
DLCs, `gfx`).
en's default mounts every archive and the loose fonts, a translation's too: with one installed, leave it out of en.
Another language's files go over en's.

`--lang ru` runs everything in it: each mod as its `[russian]` build where the store has one that fits the
requirements, else its default one. `--lang en,ru` runs everything once per language, a column each; `--lang all` in
`en` and every configured one. A file with `// langs: ru` runs only in those, in its first if the run has none of them;
`--lang all` stops if the config lacks one. The variant is known to every run, so `mod_msu[russian]` in a header works
without `--lang` too. Each language's launches get a data dir of their own, `work/gamedata-<code>`: symlinks to its
files, printed at the start of a run.

`installed`, built in, is not a translation but the game's data dir as it is, the player's mods too, and never in
`--lang all`. `// mods: installed` runs a tale in it, `--lang installed` does the ones naming no language, e.g. `smoke`:
the bbtales' `tale_smoke.nut` (`bbtales.py smoke`), a campaign started and played with the run's mods.

## Isolation

Tests of one launch share the game: the world, the roster, globals, hooks they install. Here's what keeps them apart.

- Every test starts with `::Math.seedRandom(hash(test name))`, and its battles follow that seed too, the same in every
  env (`docs/determinism.md`).
- **Fresh** (the default in campaign mode): the campaign is saved right after it starts and each
  test plays it as loaded from there. So a test goes the same alone (`-k`, `--isolate`) as in its
  file, at any place in it. It also exercises the mods' save/load code.
  In `engine` the campaign is loaded once and each test runs in a fork of the launch, so nothing it
  does reaches the next one. In the other envs the campaign is loaded again before each: roster,
  world and time are reset; root-table globals, hooks and `::Tales` state are not.
- `fresh=0` opts out: the file's tests share one campaign, for tests that read what earlier ones left.
- `rng=free` (or `--no-stable-rng` for a whole run) lets battles draw on real time and the C runtime, as the game
  does: for tests of the real-time races the pins close.
- `--isolate`: one launch per test, each paying the boot and campaign start, ~2–4 s.
- Don't change globals (`::Const`, hooks) in a test without undoing it. Prefer `beforeCampaign` for setup every test
  of the file needs.

## Speed

- `--speed instant` (the default; in `engine` only, the other envs run it at 1): `t.battle` goes as at 1, draw for
  draw, but the frames it only waits in (for the AI's delays, moves, the camera) run no scripts, a `player`
  neither. `t.until` and `t.frames` run every frame. `speed=1` on the mode line is for counting a battle's frames.
- `--speed N` (or `combat=N,world=M`, or `speed=` in the mode line) speeds battles and `t.days` up as Swifter does.
  It may make another battle: at 4 and up a unit still in flight lands after the next one has moved. A mod doing the
  same (Swifter itself) ends the test with that reason: put `speed=1` on such a tale's mode line.
- `--snapshot` (the default in `engine` and `game`): a campaign launch loads the campaign start an
  earlier launch with the same seed, origin and mods saved, ~0.4 s instead of 2–5 s. Files with
  `beforeCampaign` or `snapshot=0` never do.
- `-j N` launches run in parallel, by default `$AP_SLOTS`, the threads `bb.py queue` has given, or all CPUs but 2;
  `game` one by default, 4 at most. The tests of the files
  sharing a header are split between them evenly, by their walls in earlier runs (`work/test_walls.json`), each launch
  paying its boot and campaign start on top.

- Tests that passed aren't run again till something they depend on changes: the tale, its includes and saves, a mod,
  bbtales, the engine, the game's files, the options. The summary counts them as cached, `-v` tells the run dir
  of each. A launch's passes are kept once it ends, so a run killed halfway goes on from there. `--no-cache`
  runs everything, to look for flaky tests say. Always run: probes (files not named `tale_*`), tales of stages, with
  `rng=free` or `t.shot`, and everything with `--isolate`, `--keep-saves`, `--draws`, `--show`, `--nut`,
  `--no-stable-rng` or `-vv`.

## Results

A run's dir is `work/runs/<stamp>/`, printed at the end, a dir per launch in it:

- `events.log`: every log row, script error and runner line;
- `logs/log.html` in the original's format;
- `saves/`, kept only when the launch failed or with `--keep-saves`.

Vanilla's lines in stack traces are the compiled scripts'. `--env code --nut DIR` runs vanilla from decompiled scripts
in DIR instead, so the lines and locals are readable.

When envs disagree, each wait's end logs an `RNG` line of the test's draws; `--draws` logs every draw with its call
site, and `rngdiff.py <launch dir A> <launch dir B>` prints the first one where two runs part (`docs/determinism.md`).

How it all works inside: `docs/internals.md`.
