# Engine issues and divergences that matter for mod tests

The engine is not the original game. Here is where the difference showed, with the probes and the evidence. The
short list is first; `upstream/probes/` holds probes of several.

## In short

- Without `--env ui` the UI is a stub client: the mods' `ui/` JS and CSS never run. JS→Squirrel callbacks
  can be called by hand (`screen.onButtonPressed(0)`).
- `typeof x = y` doesn't compile in the engine's 3.2. Legends 19.4.23 has one, so bbtales mounts a patched copy
  (`ZIP_PATCHES` in `bbtales.py`, `work/patched/`).
- `World.getRoster(id)` of a missing id returns null in the engine and raises in the original. `::Tales.recruit` handles
  it.
- `Math.min`/`max` given a non-number read it as 0 here: `Math.min(9, null)` is 0, the original's 9.
- No Fangshire DLC here: the starting stash lacks its helm, which shifts the RNG.
- The AI playing the company reports `PlayerRetreated` (3) even after a win: assert on `t.result.survivors`.
- Modern Hooks' "error and quit" doesn't quit headless: assert on `::Hooks.Popup.m.ForceQuit`, allow the errors.
- An error inside a script a native calls (`create()` under `::new(...)`, an `acall`) is a `SCRIPT_ERROR` a `try` around
  the native never sees: the native returns (`::new` the half-built instance) and the caller goes on.
- Unreachable objects are collected only when a battle ends, so weak refs to things destroyed in battle stay non-null
  until then.
- Reforged 0.8.18's experimental AI logs `onRemovedFromMap activeEntity null` in some AI battles headless:
  `::Tales.tolerateRfAI()`.
- A script error at a file's top level is logged (`Failed to execute script file`) and the load goes on, as in the
  original: `::new` of that class gives null.
- `tofloat()` keeps 64 bits while float literals are f32, so `require("stdlib >= 2.6")` fails at boot.
- `setBrightness` scales the current color, as the original's: `0.1` then `1.0` leaves a sprite dark.

## The engine

- **No UI/JS** without `--env ui`. Headless, the UI is a stub client that answers the scripts' calls. The
  mods' `ui/` JS and CSS never run, so JS-side bugs and anything the page computes are untestable there.
  Squirrel→JS calls happen and must not fail; JS→Squirrel callbacks can be called by hand
  (`screen.onButtonPressed(0)` and the like). The windowed build (`cargo build --release -p bb-app --features ui`,
  ~2 min, downloads CEF) has `--at FRAMES SQ` and `--at-page FRAMES JS` for scripted runs. On this machine it didn't
  run headless, though. Under `kwin_wayland --virtual` Chromium gets no GPU ("Chromium couldn't draw the UI on the
  GPU"). On the desktop's `:0` it booted to the menu and then presented no frames (display off), so `--at` never
  fired. The engine's own window tests use a headless gamescope, which isn't installed.
  The stub client (`squirrel-bb/src/ui_client/`, `native/ui_bridge.rs`):

  1. Squirrel→JS calls (`JSHandle.asyncCall`/`call`): recorded in an ordered log and answered as the vanilla JS would
     for the generic lifecycle (`onScreenConnected`, `onScreenShown`/`Hidden`, `onModuleShown`/`Hidden` on the next
     pump); both return `null`, as in the original. bbtales's scenarios can't read that log (codetest's `::__CT.jsCalls`
     can).
  2. JS→Squirrel callbacks the scripts depend on are emulated: the turn sequence bar's three first-slot callbacks (what
     starts a turn, `ui_client/turn_sequence_bar.rs`; the code approach had to emulate the same JS in Squirrel), Modern
     Hooks' loader handshake (`queryData`, `resumeOnInit`), MSU's `connectBackend` late JS. Any other callback (a button,
     a tooltip query, a settings save) a test calls by hand on the screen's Squirrel object.
  3. Tooltips' Squirrel side: `TooltipEvents` and the mods' hooks on it return the tooltip data (called by the test).
  4. Not there: the mods' JS and CSS, anything the page computes or decides (BUGS.md #4 of Autopilot, stale status
     icons; button visibility; DOM bindings such as Fun Facts' per-row tooltips; layout, images, fonts, text fitting),
     screenshots, input that only the page routes (keys handled in JS: the wait-all popup's Enter/Esc).

- **`typeof x = y` doesn't compile** (`can't assign expression`). The engine's Squirrel 3.2 compiler marks every unary
  expression as non-assignable; the game's 3.0 compiles it (as the value `y`). Legends 19.4.23's
  `scripts/entity/world/camp/buildings/hunter_building.nut:73` has `typeof _m = "integer"` (since 2023), so Legends
  didn't boot. bbtales mounts a copy with that expression replaced by `"integer"` (`ZIP_PATCHES` in `bbtales.py`,
  copies in `work/patched/`, same file name). It is the only compile error in Legends' 4229 scripts (checked with the
  engine's `sq_check` example).
- **`World.getRoster(id)` of an id without a roster** returns null in the engine. The original raises (`the index
  '9999' does not exist`), so `getRoster(id) || createRoster(id)` works only in the engine. `::Tales.recruit` and
  background_perks' Legends tests catch it.

  Legacy mod_hooks (hackflow's shim, Legends') fires `mods_hookNewObject` hooks in `create()` only of the rosters its
  `World.getRoster`/`getPlayerRoster` wrappers return, not of `World.createRoster`'s. With it loaded, the engine
  answers a missing id through that wrapper, so a recruit made after the fallback got the hooks only in the engine
  (Elite Few's master talent, VAP's perks; `probes/parity/ef_roster_hooks.nut`). `::Tales.recruit` now creates through
  `getRoster` after `createRoster`, as settlements make their recruits.
- **`Math.min`/`max` given a non-number** (null, bool, string, table) read it as 0 here. The original's `Var<int>` leaves
  it unset: the second argument reads a stale address (tens of millions, it varies per launch), the first takes the
  second's value. So `min(9, null)` and `min(null, 9)` are 9 there, 0 here; `max(9, null)` is that address. Legends'
  `getRosterTierCombat` (`mod_legends/hooks/scenarios/world/starting_scenario.nut:89`) passes null for an origin
  without `RosterTierMaxCombat`: early access takes 1 brother into battle here, 6 in the original. `minf`/`maxf`/`abs`/`absf`
  read the same address, as a tiny float for the `f` ones (probed 2026-12-03). Upstream 0.4.0 raises a script error
  there instead (`feat!: natives check their arguments' types`); branch `math-null-args` of the engine checkout makes
  `min`/`max` read them as the original does, a PR draft.
- **A mod's `.nut` older than the game's `.cnut` is ignored**, as in the original (`docs/modding.md` of the engine).
  Legends 19.4.23's `scripts/preload.nut` and `root_state.nut` (dated 2026-06-15) lose to the game's of the Nov 9
  update. The log warns `"data_001.dat" (the game's own) overrides 2 files of "mod_legends-19.4.23.zip"`. Not a
  divergence; Legends boots and plays anyway.
- **A translation's `.dat` replaces the game's scripts.** The Russian `data_014.dat` overrides ~2000 of them, so one
  older than the game breaks it: May 2026's fails to boot after the Nov 9 update with `the index 'BanditMarauder' does
  not exist`. Each language mounts only its own files (README, "Languages").
- **No Fangshire DLC here** (`dlc_fangshire`, `data_002`). The starting stash lacks the Fangshire helm, which shifts
  the RNG from there on. That is why the engine's `parity` test fails here on 155 campaign probe keys (all menu
  probes match): not an engine bug.
- **MSU 1.8.0 vs vanilla 1.5.2.** MSU logs an error adding `IsSpent` to `perk_quick_hands`, which vanilla now has
  (listed in `known_errors.txt`). The same would happen in the real game.
- **Battles with the AI playing the company** report `PlayerRetreated` (3) even after a win when the enemy routs. The
  company isn't player-controlled then; the engine's draw-exact test `bandit_raiders_on_the_plains` expects 3 too, as
  the original game does. Assert on `t.result.survivors` instead.
- `harness::run_past_intro` never settles with MSU/stdlib loaded: they keep real-time events scheduled. bbtales waits
  for the intro event screen instead.
- Frames are fixed 16 ms of game time each, not wall time. Real-time throttles (e.g. the world ignoring a load within
  4 s of the last one) count in frames.
- The engine's known missing natives are listed in the checkout's `parity/missing_natives.txt`, accepted differences
  in `parity/divergences.txt`. A mod calling a missing native gets a script error.
- **Modern Hooks' "error and quit" doesn't quit.** A failed dependency check (e.g. a mod without stdlib) logs its
  errors and raises the popup with `ForceQuit`. Headless there is no popup to quit from: the boot goes on and the
  mods' queues still run. Assert on `::Hooks.Popup.m.ForceQuit` and allow the errors with `// allow-errors:`.
- An error inside a script that a native calls (e.g. `create()` under `::new(...)`) is logged as a `SCRIPT_ERROR`
  even when the test catches it with `try`, and so fails the test. Don't probe-instantiate scripts that need
  arguments (e.g. `perk_hackflows_potential`). A throwing `create()` doesn't even reach the `try`: `::new` returns
  the instance as `create()` left it, at boot as after, in the engine as in the original (probed 2026-11-15).
- **Unreachable objects are collected only when a battle ends**, or a campaign is left or loaded. The original
  collects every 60 s (`docs/differences.md` of the engine). A shield destroyed in battle stays alive until the battle
  is over, so a weak reference to it isn't null. A mod that checks `isNull()` on such references sees it all battle
  long (Fun Facts' F3).
- Reforged 0.8.18's experimental AI fixes log `onRemovedFromMap activeEntity null. Brigand Thug (N)` in some AI
  battles headless (3 of 8 bandit battles without other mods): a launch error. Whether the original logs it too
  wasn't checked; wrap `::logError` to tolerate it (`::Tales.tolerateRfAI()`).
- Mods using the old `::mods_*` API (e.g. Black Pyramid, Fun Facts) need a `mod_hooks`. The newest is hackflow's shim
  21.2 (`mod_hooks_hackflow_21.2.zip`); Legends brings its own. Reforged 0.8.18 boots from its
  `mod_framework-0.8.17-russian.zip` (`mod_modular_vanilla[russian]==0.8.6`) + `mod_reforged_core` + `_assets`;
  Legends 19.4.23 from its release zips. Rosetta 0.4.0 boots. The game is English here, so
  `::Rosetta.activate("ru")` switches the language by hand.
- A script error at a script file's top level (a `!mods_preload` file, the `scripts/` sweep, `::include`, the file of
  a class `::new` or `inherit` loads) is logged with `Failed to execute script file` and the boot goes on, in the
  engine as in the original: the file counts as loaded with what it defined, a `try` around the include never sees
  the error, `::new` of its class gives null, `inherit` from it an empty parent. A file that doesn't compile, or that
  `::include` doesn't find, is logged with `Failed to load script file` and skipped alike (`work/probe_top/`,
  2026-11-15). NgGH and SSU's config files fail this way with Legends 19.4.23 in both. Once the menu is up, an error
  in a state's hook is logged and the frames go on, as in the original (`ScriptErrors::GoOn`): Autopilot's KB1 tests
  fail alike in both, with the same stuck turns and errors (2026-11-15).
- **`tofloat()` keeps 64 bits, float literals are f32.** The engine's `docs/differences.md` says only extreme values
  notice. Yet `2.6 <=> "2.6".tofloat()` is -1 and `==` false, though their difference prints 0. Modern Hooks compares
  a float version registered from a literal with a requirement parsed by `tofloat`. So `require("stdlib >= 2.6")`
  fails at boot with `stdlib (stdlib) version 2.6 is outdated for ... >= 2.6` (Bro Studio); any version not exact in
  binary is affected. The standalone `squirrel` gives 0 / true. Work around with `// allow-errors:`: Modern Hooks
  doesn't quit headless, the queues still run.
- `setBrightness` scales the sprite's current color; the original's native does the same, nothing else is kept. So a
  mod's `setBrightness(0.1)` then `(1.0)` leaves it dark. Compare `sprite.Color.R/G/B` to check a look (Standout
  Enemies' SE-KB1).

## Third-party mods on the engine (2026-11-12)

`./bbtales.py -j 8 tales/`: each mod set boots, starts a campaign, wins an AI battle, runs 2 days and
saves/loads (`lib/tp_smoke.nut`), all on the newest versions (`mods/VERSIONS.md`):

| Set | Boot | Battle, days, save/load |
| --- | --- | --- |
| `mod_reforged==0.9.3` | clean | pass |
| + Hardened 1.26.3 | clean | pass |
| + Crock Pot 0.10.6 | clean | pass |
| + Hardened + Black Pyramid 1.4.4 (+ `mod_hooks`: its `black_pyramid_beasts` uses `::mods_queue`) | clean | pass |
| Clever Recruiter 2.1.8 | clean | pass |
| `mod_legends==19.4.23`, early access and `scenario.legends_noble` origins | clean after the `typeof` patch (above) | pass |
| Stronghold 2.18.1; also Legends + Stronghold + Clever Recruiter | clean | pass |
| Legends + SSU 8.5.2 | fails: `the index 'BanditVeteran' does not exist`, then `IsLowerVanity` (mod incompatibility: SSU is for Legends 19.2, which needs vanilla < 1.5.2) | — |
| Legends + NgGH 3.0.0-beta.90 | fails: `the index 'LegendFavouredEnemyGhoul' does not exist`, then `Simp` (same) | — |

No missing natives showed up in these runs. The two failures are mod incompatibilities a player gets too, so
the tales run releases that fit: `tale_smoke_nggh.nut` a fork's beta.90 on Legends 19.4 and 3.1.0 on Legends 20,
`tale_smoke_ssu.nut` the newest SSU.

## The engine's own tests on this machine

```bash
BB_ALLOW_SKIPS=1 RUSTC_BOOTSTRAP=1 cargo test --release -p bb-engine --test <name>
```

- `smoke`: the vanilla case passes (menu → campaign → battle → save → load); the corpus case skips.
- `combat_scenarios`: all 32 pass, draw-exact with the original, 10 s.
- `mod_frameworks`: all 3 skip, no reference mod corpus. The corpus is pinned file by file (SHA-256) to the
  author's own mod set in `bb-engine/src/mod_corpus.txt`. `scripts/refresh_mod_corpus.py` would copy the installed
  mods instead and rewrite that pin list, and the modded goldens would no longer match, so it wasn't made.
- `parity`: with `BB_DATA_DIR=<bbtales>/work/gamedata-en` it fails only from the missing Fangshire DLC (above) on;
  menu probes match. The goldens are of the English game: on the install's `data/` the Russian `data_014.dat` makes
  another battle map, `nav_hook_errors` finds no tile to travel to and throws, and the run waits out its 360 s.
