# Ideas, not tried yet

## Battles in `auto`

`code`'s AI battle is ~3.7× `engine`'s (4.66 against 1.27 s, `RESOURCES.md`), though `code` wins on a suite overall
and on memory. `auto` could run tests that fight in `engine`: by what `work/auto_envs.json` learns of their wall per
env, or by `code` declining battles (`Unsupported`), which loses Squirrel 3.0 on the battle paths.

## The page beside `code`

`code` is the cheapest env (`RESOURCES.md`), but it has no page: `t.js`, `t.untilJs`, `t.shot` skip there. Run the
page's JS beside codetest's interpreter, with the same bridge `ui` has to the Squirrel side. Not only Node: QuickJS or
another embeddable engine could live in the interpreter's process (no child process, no JSON pipe). Without layout,
as jsdom was (`UI_VARIANTS.md`, "Variant 1"), so for page logic only, not for positions.

## Chromium without paint

`ui`'s page needs layout (positions, sizes, `:visible`), not pixels, except for `t.shot`. Layout runs when JS asks for
geometry whatever is drawn; paint, raster and compositing run per page frame (`BBTALES_UI_FPS`, 30 a real second).
Could the page skip frames entirely until a `t.shot` (CEF's `was_hidden`, a frame rate near 0, begin frames only on
demand) and keep the timers on the game's clock (`virtual_time.js`)?

Measured 2026-11-16 (`bench/b_battle.nut`, CPUs 2-3, `perf record -F 999` over the whole tree, one run): of 8.0 s CPU
in 7.5 s wall, the game's thread ~50% (Squirrel, as in `engine`), the page's JS ~18% (v8 ~13%, its GC ~5%), DOM and
bindings ~5%, style ~2%, layout ~1%, raster and compositing ~3%, image decoding ~1%, the rest Chromium's tasks and IPC.
Paint is a few percent: not worth it. The battle itself took 3.6 s wall but 1.6 s of the game process's CPU (engine:
0.6 s, both), so the game thread mostly waits on the page: the per-frame round trips (the clock's `eval`, the
bridge's calls) are the lever, not paint.

## Coverage

- **JS**: which functions and lines of the mods' `ui/` JS the tests ran. The jsdom env had it from V8
  (`NODE_V8_COVERAGE`, `ui_js_coverage.py`, removed with it after `60993e5`). In Chromium: DevTools'
  `Profiler.takePreciseCoverage` through CEF.
- **Squirrel**: which functions and lines of the mods' `.nut` the tests ran. In `code`: Squirrel 3.0's debug hook
  (`sq_setnativedebughook`) in `code/sqbb/sqbb.cpp`. In the engine: the script profiler (`bb-engine/src/script_profile/`,
  `BB_SCRIPT_PROFILE`) already attributes time to functions by mod, a list of the functions run is near.
