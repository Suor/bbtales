# How bbtales works inside

What the README leaves out: how envs pick tests, what a launch does, the engine build, the mod store, isolation and
speed in detail, the real page, parity and the repo's layout. The original game: `original_game.md`; battles the same
across envs: `determinism.md`; engine divergences: `engine_issues.md`; what made the engine faster: `speed.md`.

## Envs

`--env` picks what runs the files: `code`, `engine`, `ui`, `app`, `game` or `auto` (the default; `app` with `--show`).
Several go comma-separated; `all` is `code`, `engine` and `ui`. `app` and `game` run only when named.

`auto` runs each test once, in the cheapest env that doesn't skip it: `code`, then `engine`, `ui`, never `game`. A test
that skips is run again in the next env, with the other skipped tests of its file in one launch; one that skips in all
of them is SKIP with its last reason. A FAIL is final. `work/auto_envs.json` keeps the env each test ran in, and the
next `auto` run starts it there, or from `code` again once its file or includes changed. The output marks each file's
line with its env, `statuses.json` has each test under the env it ran in.

| Env | What | Can't do (SKIP) |
| --- | --- | --- |
| `code` | codetest (`code/`, its `scenario.nut` drives the tests frame by frame): the game's compiled scripts, the mods (`.nut` and `.cnut`) and `bbtales.nut` in the original's own Squirrel 3.0 VM (3.0.4, `code/sqbb`), over stubbed natives. The real root, main menu, world and tactical states; no world map. `--sq32`: the engine's 3.2 fork, embedded the same way | `t.days` (no world simulation), settlements and other world-map parts, battles off `tactical.plains`, main-menu scenario battles, multi-tile entities, `t.js`/`t.untilJs` |
| `engine` | modern-bb-engine headless | `t.js`/`t.untilJs` |
| `ui` | the engine with the real page in headless Chromium (The real UI page) | — |
| `app` | the engine's windowed game (`bb`, built from the engine checkout with `--features ui`) with the real page, drawn on the GPU in a KWin of its own on a virtual output, as `game`. The same runner mod as the original's (`game/runner.nut`) and the page natives of `ui`; `t.shot` is the whole frame, the map under the page | — |
| `game` | the original game, on Linux under Proton, headless, no Steam client needed (`original_game.md`) | — |

What an env can't do raises `::__Tales.Unsupported("<what>")`: the test ends as SKIP with that reason, unless an assert
failed before. `t.shot` out of `app` and `game` is an ERROR, not a SKIP: a picture without the map
and the portraits misleads.

Code runs a launch as the engine does. It boots the root state and the main menu, starts one campaign from it (or stays
in the menu), runs the tests in order with the `fresh` reloads from an in-memory save. `t.battle` runs on the flat map
with the scripted player's autoplay: the AI plays the company with `fight`, `player` is called every frame.
`t.save`/`t.load` happen at once. `t.frames`/`t.until` count frames: a frame is 16 ms of the clock and scheduled
events, or a battle frame. Log rows and script errors are reported the same.

Two or more envs end with a matrix: per mod pass/fail/skip in each env, then the divergences. A divergence is a stub's
inaccuracy (code), a map- or timing-dependent outcome, or a bug that shows only in one. `<run dir>/statuses.json` has
every test's status per env, `skips.json` the reasons of its skips, `notrun.json` of its tests' not running.

Watching: launches run one at a time; after the tests the game stays open, and bbtales goes on once you close its
window. Frames are as fast as the window lets them: VSync off, no frame cap, the virtual clock held to 16 ms
a frame, times `--speed`. `--realtime` gives the display's pace (VSync) and the game's own clock. `--config`
puts the engine's settings over bbtales' own (1600×900, UI scale 1.0); the original takes `video.width` and
`video.height` as its display (default 1280×720), and `t.shot` is that size. The window takes input and focus: it's
for looking, not for runs. Headless launches never open a window: `ui`'s Chromium has no display connection, `game`
runs on a KWin and Xwayland of its own.

## What a launch does

1. Mounts only the language's files of the game's data dir (README, "Languages") and the launch's mod zips. The
   files go through `work/gamedata-<lang>/`, symlinks to the install's. The zips in the game's data dir are never mounted. Saves and
   `log.html` go to the launch's run dir; nothing is written to the game's dirs or the original's savegames.
2. Boots the main menu, then loads `bbtales.nut`, the engine's scripted player
   (`bb-engine/tests/testdata/scripted_player.nut`) and each tale. Each is compiled on its own, with the game's f32
   float math. A compile error is reported with file:line, and the other files still run.
3. Campaign mode: runs the `beforeCampaign` functions, presses New Campaign → Start with the seed and origin, answers
   the origin's intro event, pauses the world. MSU's new-campaign settings screen, if shown, is saved as is.
4. Runs the tests one after another, one scheduler step per frame (16 ms of game time).

The run dir is `work/runs/<stamp>/<n>/`; `saves/` (6.5 MB a save) is deleted once the launch is reported, unless it
failed or `--keep-saves` is given. The last 100 invocations are kept, any
touched in the last hour and those still running, so parallel runs don't delete each other's.

The GPU: every launch runs under `intel_gpu.sh`: in `bwrap`, the NVIDIA device nodes are `/dev/null` and `/dev/dri`
holds only Intel's. Opening an NVIDIA node wakes the dGPU from runtime suspend (RTD3), and on this laptop that has hung
it until a reboot; Vulkan, EGL and CEF open them just to list devices. `BBTALES_NVIDIA=1` leaves the NVIDIA GPU
visible, e.g. to compare the game's speed on it; `--env game` then renders on it (PRIME offload, `session.sh`). **It
can hang the dGPU and freeze the screen until a reboot.**

## The engine

[Our fork](https://github.com/Suor/modern-bb-engine) of modern-bb-engine. It adds what
tests need over upstream's `main`: objects hash the same run to run, so a launch repeats; the page gets a headless
host; `UiSession::engine_mut` configures the VM before the scripts run; the page's clock follows the game's frames; and
fixes where the engine diverged from the original.

The engine-side binaries are built from `engine/`: `bbtales` (`--env engine`) and `bbtales_ui` (`--env ui`).
`engine/Cargo.toml` takes the engine's crates by path through `engine/modern-bb-engine`, the clone itself or, with
`engine` set, a symlink to it bbtales makes. Without a checkout and with `engine` unset, bbtales clones the fork there
(`config.built()`). It rebuilds the binary it needs when it is older than any file of the checkout or `engine/`,
saying so: `Rebuilding bbtales ... OK, 58s`. The command is:

```bash
RUSTC_BOOTSTRAP=1 CARGO_TARGET_DIR=<engine>/target cargo build --release --manifest-path <bbtales>/engine/Cargo.toml --bin bbtales [--features cef]
```

It runs in the checkout, so the checkout's `.cargo/config.toml` (`CEF_PATH`, cmake's policy) and toolchain apply. The
engine's target dir is shared too, with its dependencies and the CEF download. Arch's stable cargo 1.99 does. The
pinned nightly isn't needed: its one feature, `c_variadic`, is stable since 1.99, and `RUSTC_BOOTSTRAP` only lets the
leftover `#![feature]` line through. `engine/Cargo.lock` started as the engine's; the workspace's `[patch]` of
`download-cef` is repeated in `engine/Cargo.toml`. To update the engine, `git pull --recurse-submodules` in the
checkout (`squirrel-sys` and `bb-test` are submodules, `bb-engine` takes `bb-test-core` from the latter).

## The mod store

A working copy is zipped with all its dirs but `tales/`, `tests/`, `docs/` and such, minus what git ignores, so any mod
works as is. The mod registers itself in `scripts/!mods_preload/`
(`::Hooks.register` or `::mods_registerMod`).

The store is `mods/*.zip` plus the collected zips of `sources` (`gh_assets/`, `nexus/`, `local/`, `discord/`, with
their `*.jsonl` indices). They are read once into `work/store_index.json`: ids, versions, requirements and
conflicts per zip, by path, size, mtime and `store.FORMAT`.
Of the same id, variant and version the first wins: `mods/`, GitHub, Nexus, local, Discord.
Files named `*_TMP*` are local builds, not releases. Your own mods count as released only from Nexus, GitHub, `mods/`,
or a local file named as `make zip` names a release (`mod_<MOD_NAME>_<version>.zip`), not `_MODIFIED`/`_FIX1` builds.

Resolving a launch:

1. Each header spec picks one entry; the tale's own mod, named bare, is its working copy. `-r SPEC` replaces the
   header's spec of that id, or adds it.
2. What the chosen mods require is added, transitively:
   - Modern Hooks' `::Hooks.register` + `require("id op ver", ...)`;
   - mod_hooks' `::mods_registerMod` + `::mods_queue(id, "id(op ver), ...")`: `>id`/`<id` order only;
   - conflicts, the game's version and DLCs are read too, but play no part here;
   - a mod calling `::Hooks` requires Modern Hooks, one using only `::mods_*` requires mod_hooks.

   A requirement already met by a chosen zip adds nothing (Legends registers mod_hooks itself). Otherwise it takes
   the newest release satisfying every requirement on that id.
3. A requirement no release meets but the working copy does fails with a hint to name `id@dev`. Nothing falls back to
   a working copy silently.
4. What zips don't say or say wrong is in `mods/registry.toml`: requirements, variants,
   `match` (an id for zips with a
   compiled preload), `version_file`, and `version = "declared"`. The last takes the Nexus declared version or the
   file name's, for mods registering a bogus one: Fantasy Bros registers 1, Black Pyramid 1.4.4 registers 1.3, Legacy
   2.13 registers 2.12.2.

Store zips mount under the name a player has them (index copies lose their hash or id prefix, `work/store/`), so the
load order is the game's.

## Isolation

- The per-test seed makes a test's rolls not depend on how many draws the tests before it made. The world state the
  earlier tests left still changes what happens: e.g. with `fresh=0`, `tale_battle.nut`'s scripted-player battle takes
  2871 frames after the other two battles (each toughened the same brothers again) and 2031 frames alone.
- The `fresh` reload comes once, before the first test: each test then runs in a fork of the launch.
  It's there for the first too, because a campaign as started and the same reloaded differ: the
  same AI battle went otherwise on the started one, and a brother's FunFacts `Version` was 1 before any load and 3
  after. It costs ~0.15 s a launch (rough estimate: all suites in the engine, 149 launches, took 1836 s of launch walls
  against 1813.8 s with the first test unreloaded and `fresh` opt-in; 2026-11-13). A launch from a snapshot skips that
  reload: its campaign is the start save freshly loaded already.
- The per-test seed covers only `Math.rand(min, max)`. `Math.rand()` (a battle's seed among others) is the C runtime's
  stream, which `seedRandom` never resets and the engine's sprites draw from too. And the game reseeds from the real
  time (frames since the launch's start) when a battle's units are spawned and when it ends. So, as the game has it, a
  test's battles depend on everything before them in the launch, the campaign start included. By default both follow
  the test's seed (`::__Tales.stableRng`: the reseeds draw from it, `Math.rand()` is a stream of its own seeded from
  it), and battles are pinned (`determinism.md`).
- `rng=free` never uses `--snapshot` either. E.g. the turn bar learns of a battle's end on a 50 ms real-time event, so
  at a low frame rate another round may start (a draw). Pinned, it learns at once, and a test of that race needs
  `rng=free`.
- `--isolate` finds test names by the regex `^\s*test\(\s*"name"`.
- A launch is the same run to run, mods included: 10 launches of `probes/parity/start_state.nut` gave identical dumps
  (2026-11-12). What it took: `determinism.md`, "A launch repeats".

## Speed

- Launches start longest first, by their walls in earlier runs (`work/walls.json`, keyed by the launch's title; new
  ones first of all). So no long launch starts last. Results don't depend on the order.
- A snapshot's key is the seed, origin, the mod zips (built ones by content) and the engine. It keeps the stable RNG
  even with `--no-stable-rng`. It restores the world state a save doesn't keep as it was at the campaign start
  (`::__Tales.Unsaved`, kept next to the snapshot as `<key>.nut`): a new campaign updates the factions while paused
  until the first unpause, a loaded one doesn't; and which faction updates next. Statuses are those without it (the
  five suites, 2026-11-12; nicknames and fun_facts in game, 2026-11-14), except where a save doesn't load from the main
  menu (Black Pyramid 0.4's bug, `OTHER_MODS_RESULTS.md`) and nicknames' `onhired_start`, which reads what its stub mod
  recorded at the campaign start (`snapshot=0`). Snapshots unused for 2 days are deleted at the end of a `--snapshot`
  run.
- A test passed before is found by a key of all it depends on (`passed_key()`), a file of `work/passed/` per tale and
  key. Mod zips and the game's archives go into it by size and time, as do working copies in `code`, the rest by
  content. The key is taken again after the launch: if a file changed under way, nothing is kept. Neither is anything
  of a launch that crashed or had errors outside its tests. Tests of a `fresh=0` file are reused only all together,
  as they may read what earlier ones left. Keys unused for 7 days are deleted at the end of a run.
- `--speed` scales the virtual clock of battles, the AI's turn and evaluation delays and the turn bar's slides (`t.js`'s
  way into the page) by `combat`, `t.days`' world speed by `world`. Code's clock ignores speeds: only the AI delays
  change there. It changes no outcome measured: all suites (`../mods/` and `tales/`, 548 tests) gave the same
  statuses in engine at 1, 2, 4 and 8, code at 1 and 2, and the battle parity probes stayed draw-exact between engine
  and game at 1, 4 and 8, with the same draws as at 1 (2026-11-13, `work/speed/`). Engine suite wall, A/B twice each,
  on CPUs 0-11 at `-j 15`: 268/232 s at 1, 216/208 at 2, 181/182 at 4, 174/174 at 8 (CPU 2547 s → 2043 s).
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
    `original_game.md`, Timing) and 77–79 s at 8.
- `--parity --speed 8` (the earlier run's phase B, 242 s): all four battles draw-exact between engine and game;
  `vanilla_days` parts from draw 1, where at speed 1 it matched through draw 10.
- The dGPU woke once during that run: `runtime_status` active 01:44:08–01:44:30, in phase B
  (`work/speed/idle/dgpu.log`); cause unknown.
- CPU, RAM and the choice of `-j`: `RESOURCES.md`.

## The real UI page

`--env ui` runs the install's and the mods' `ui/` JS and CSS in Chromium (CEF), headless: no display, no GPU, software
compositing, frames as fast as they go. The binary is `bbtales_ui` (`engine/src/bin/bbtales_ui.rs`, built with the
`cef` feature). How it works, what differs from headless, resources: `UI_VARIANTS.md`.

We also ran the page in jsdom under Node (`--env jsdom`, `UI_VARIANTS.md`, "Variant 1"; removed after `60993e5`). It
took about a third less memory (315–430 MB PSS a launch against Chromium's 463–637, `RESOURCES.md`), but no less time
or CPU, and without layout, paint and the mouse a test could fail there that passed in Chromium and the original.

## Parity

`./bbtales.py --parity [options]` (`parity.py`) runs `probes/parity/` in the engine and the original; options but
`--env` and files go to each run. It fails when:

- a test fails in the engine or the original (`--draws` on). `ef_roster_hooks.nut` and `recruit_reload.nut` assert
  what `::Tales.recruit` relies on in each (`engine_issues.md`);
- a battle's RNG rows (draw count and hash) differ between the two. It prints the first draw where they part, with
  both call sites (`rngdiff.py`);
- `vanilla_days.nut`, both envs loading the engine's campaign, parts in its first 22 draws (`determinism.md`,
  "Not pinned");
- `settings.nut` fails in any of code, engine, ui, game;
- 4 engine launches of `start_state.nut` differ in a `STATE` or `RNG` row (Isolation).

`BB_SCRIPT_PROFILE=FILE` in the environment has each process of an engine launch (a fork per test) write what its
scripts' time went to, by function and by mod, to `FILE.<pid>`.

The engine's own parity goldens (`parity/` of the checkout) are captured from the original through `parity_runner.py`,
its `BB_PROBE_RUNNER`: `BB_PROBE_RUNNER=<bbtales>/parity_runner.py python3 parity/capture.py menu/vm`. It runs the
probes in the `game` env as one test (campaign probes in bbtales' fresh campaign of the seed; no UI payloads), mounts
a probe's own files (`--mod NAME=DIR`) as a stub mod, and lists what it mounted in `mods.txt`, which the goldens'
header names.

## Layout

- `bbtales.py` — the driver: builds mods, packs tales into launches, runs them, reports.
- `bbtales.nut` — loaded into every launch first: the test registry, scheduler and helpers.
- `config.py` — where things are, from the optional `bbtales.toml`.
- `intel_gpu.sh` — what every launch runs under: only the Intel GPU visible.
- `store.py` — mod specs, the mod store and the resolver.
- `engine/` — the engine side, a crate built against the engine checkout: `bbtales`, `bbtales_ui` (`src/bin/`), and
  `sqbb_transcode/`, the engine's `.cnut` transcoder as a static lib for `--env code --sq32`.
- `code/` — codetest, the `code` env's interpreter and stubs (`code/README.md`).
- `game/` — `--env game` and `app`: `runner.nut`, `launch.sh`, `session.sh`, `win32/` for Windows.
- `known_errors.txt` — regexes of known boot errors that don't fail a run.
- `examples/` — `tale_menu_smoke.nut`, `tale_nicknames_campaign.nut`, `tale_battle.nut`,
  `tale_storm.nut`. The first two each have one
  deliberately failing test, to show how failures and errors are reported, so `./bbtales.py examples/` exits 1.
- `probes/parity/` and `parity.py` — the parity suite, `--parity`. Not found by discovery: they need `game`.
- `upstream/probes/` — probes of engine divergences (`engine_issues.md`).
- `rngdiff.py RUN_A RUN_B` — where two runs of the same tests part: the first differing draw, both call sites.
- `lint.py` — Squirrel 3.0 pitfalls in tales and mods (`squirrel_3_0.md`); `test_lint.py`, `lint_cases.nut` its test.
- `tales/` — smoke tests of mods on the engine (Reforged 0.9, Hardened, Crock Pot, Black Pyramid,
  Clever Recruiter, Legends, Stronghold, SSU, NgGH; `lib/tp_smoke.nut` is their shared body) and
  repros of bugs in mods and in the game itself.
- `bench/` — `ui_page.sh` (the page against headless, `UI_VARIANTS.md`), `measure.py` (wall, CPU, RSS/PSS of a
  command's process tree) and the launches measured in `RESOURCES.md` (`b_*.nut`).
- `docs/` — this, `determinism.md`, `engine_issues.md`, `original_game.md`, `speed.md`, `squirrel_3_0.md`,
  `history.md` (runner bugs fixed, old timings).
- `mods/` — part of the mod store: third-party zips the service's sources lack, e.g. Legends' assets (not in git).
  In git: `mods/VERSIONS.md`, what each is and where it came from, and `mods/registry.toml`, the resolver's hand facts.
- `work/` (not in git) — built mod zips, the shadow data dir, `runs/`, `patched/`, `store/` and `store_index.json`,
  `snapshots/`, `passed/`, `walls.json`.
