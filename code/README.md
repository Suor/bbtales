# codetest — mod tests on the vanilla scripts

Runs a mod's tests against the real game scripts (the game's compiled `.cnut` from the archives
`../work/gamedata-en/data_*.dat`, or with bbtales' `--nut DIR` the decompiled scripts in DIR)
in a plain Squirrel interpreter, with real Modern Hooks, MSU, stdlib and
other mods loaded the way the game loads them (their `.nut` and `.cnut`).
Only what the exe provides natively is stubbed: the module system (`include`/`inherit`/`new`/`isKindOf`/`IO`),
the state machine (root state, `add`/`show`/`finish`), `::Math`, `::Time`, `::World`'s and `::Tactical`'s
natives, rosters, entity natives (sprites, tiles, ids), JS handles and the JS side's answers, settings.
A third way between hand-written mocks (`make test`) and the engine (bbtales's other envs); see
the mods' `_scripts/TEST_APPROACHES.md` for when to use which.

The mods' scenario files (`<mod>/tales/`) run here as bbtales's `code` env: the same files, header and `t`
API as on the engine, reported by bbtales.py (bbtales README, "Envs"):

```bash
cd ~/projects/bbm/mods
bbtales --env code nicknames/tales/tale_*.nut         # seconds
bbtales --env code,engine nicknames/tales/tale_*.nut  # both, and where they diverge
```

`scenario.nut` is that env's driver: after the boot (below) it loads bbtales's own `bbtales.nut`, the launch's head
and the scenario files, starts the campaign (`::CT.startCampaign`) or a new world, and runs frames as the engine's
runner does, calling `::__Tales.tick()` after each; its log rows and script errors (with their stacks) come out in
the engine's `events.log` format, line by line (a killed launch keeps what it wrote). bbtales's world-map waits are redone on the stubs: `t.battle` on the flat map
(`::CT.startBattle`, the engine's scripted player ported, the battle left as the results screen's Leave does:
`exitTactical`, the world's `onReturnedFromTactical`, `onFinish`), `t.load` at once, the fresh reload from memory;
`t.days`, battles off `tactical.plains`, main-menu scenario battles, multi-tile entities (a lindwurm) and the
settlements' unmodelled parts raise `::__Tales.Unsupported` (SKIP). Legends 19.4.23, Hardened 1.26.3, Reforged 0.8.18
and 0.9.3 boot without errors.

## Status (2026-11-17)

`bbtales.py --env code -j6 ../mods thirdparty`: 400 PASS, 59 FAIL, 7 ERROR, 95 SKIP of 561. The VM is 3.0.4 now
(infosia/squirrel3 at 38047dc5; its `in` precedence and compile error message as the game's, so their patches are
gone) and sqbb compiles with debug info as the game: `work/probe_lines/` matches the game's stacks in all 11 cases
(2 differed). Its `const` of a bool, a statement after an `if`/`else` block on its line and a `case` on a local are
as the game's (engine probe `menu/compiler`). No status changed by it (autopilot KB10 passes and two tests are new,
from the tales' own edits: the same on 3.0.5).

### 2026-11-15


`bbtales.py --env code -j6 ../mods thirdparty`: 399 PASS, 60 FAIL, 7 ERROR, 93 SKIP of 559. Against the
earlier run of `../mods` alone that day (383 / 64 failing / 82, a launch error): fix_reforged's smoke no longer stops at
the campaign start (Reforged's backgrounds' `create()` throwing under `new`, now logged and gone on past as in the
game): "is loaded" PASS, the launch ERROR with the same 8 errors as the engine's, the battle SKIP (`t.days`; the
engine's FAILs on the days' backgrounds); stress_c `vs VampiresAndSkeletons` passes as on the engine (the
navigator's `NumPathWaypoints`, `clipPathToDistance`, `popLastWaypoint`, `clearPath` on its path, and
`storeSpriteColors`/`restoreSpriteColors`/`isStoringColor` as a flag, which darkflight's AI waits on); the 25 tests
of `thirdparty/` (new to the count; 14 PASS, 10 SKIP, smoke_ssu's battle ERROR and launch ERROR as in the game)
have no divergences from the engine. Squirrel 3.0.5's compiler loses a
compile error's message (`sq30/compiler_error.patch` keeps it, as the game's 3.0.4), and binds `in` and
`instanceof` tighter: `sq30/in_precedence.patch` puts them back at `&&`'s level, as 3.0.4's (an import of 3.0.4's
release, infosia/squirrel3 at 38047dc5, its `sqcompiler.cpp` equal to three other projects' copies) and the game
(`"b" in t == false` is false there, `work/probe_compiler/`). Left: 3.0.5's other compiler changes (`||`/`&&`
operands' expression state, a temporary for a `switch` on a local, `+=` on a local) change the line table, so a
caller frame of a test's or a mod's `.nut` can show another line than the game's (`work/probe_lines/`; `.cnut`
lines match); building on 3.0.4's import would end it, pending the user's approval.
Script errors under `acall`/`call` and in natives' callbacks are logged as in the game since (EF-KB2's two
`a broken event` rows, as the engine's): every test's status unchanged; smoke_ssu's launch ERROR gains Modern
Hooks' `AttacksLeft` error and loses a false `File not found` (`legend_beer_buzz_effect .nut`), both as the game's.

### 2026-11-12

All suites (`bbtales.py --env code -j 8 ~/projects/bbm/mods/*/tales/tale_*.nut`, ~90 s on 8 E-cores): 330 PASS, 54 FAIL, 4 ERROR,
155 SKIP of 543 (before these changes: 292 / 43 / 6 / 204 of 545). 48 tests that skipped now run, each with the
engine's status (an engine run on their files, 2026-11-12), the new FAILs with the engine's assertion text:

1. Mods shipped as `.cnut` load (transcoded per zip): Sato's Balance (hackflows_perks `sato`, `sato_control`: 3),
   Settlement Prices Tooltip (translations' check of it).
2. The real root state, main menu and `world_state.onInit` run (campaigns start from the menu): Clever Recruiter's
   `BaseAttributes` are set at the campaign start (its probes now equal the engine's); the main menu exists for
   menu launches.
3. Reforged 0.9.3 (`reforged9`) boots without errors and its 40 files run in code: 33 PASS, 10 FAIL (all as on the
   engine), 39 SKIP (`t.days` and the like); Reforged 0.8.18's 21 boot errors are gone too. What it took: `IO.enumerateFiles`
   matching at a path segment (`"mod_reforged"` listed `mod_reforged_AfterHooks/`: 19 of the 21 errors),
   `::TacticalTile` as the tiles' delegate with `__getTable`/`__setTable`, `::TacticalNavigator` as a class with
   `__sqrat_ol_ teleport_5/6`, settlement stand-ins' `m` from the class (Reforged's contract manager reads it on load).
4. Two former ERRORs: stress_b `vs Schrats` passes (tactical weather settings), stress_c `vs Lindwurm` skips
   (multi-tile entities). stress_c `vs VampiresAndSkeletons` passes since 2026-11-15.
5. Three tests depending on the seed's world now declare `needs = ["worldgen"]` (C&A's city-state camp actions
   ×2, nicknames N5 under Reforged): code ran them on stand-in settlements and diverged.

## `::CT`, codetest's own helpers (internal: tales use `t.*`)

- `::CT.startCampaign(origin = "scenario.early_access", seed = "codetest")` — a new campaign as the
  main menu starts it (the new-campaign module's Start, as bbtales does on the engine; a running world
  quits to the menu first): the real, hooked `world_state.onInit` (managers, UI, `init`,
  `startNewCampaign`, `show`) without the map: no worldgen, no settlements (three named stand-ins,
  `m` the settlement class's defaults), the factions that need none (noble houses, bandits, ...),
  the origin's `onSpawnAssets` and `onInit` run, `onSpawnPlayer` doesn't (the real `player_party`
  is spawned on a stub plains tile instead).
- `::CT.setDay(n)` — set the world clock (`World.getTime().Days == n`).
- `::CT.save(name)`, `::CT.load(name)`, `::CT.saveLoad(name = "codetest")` — the in-game save and
  load: `world_state.saveCampaign`/`loadCampaign` (with the hooks on them, mod_hooks'
  `onCampaignLoaded` too) over `World.save`/`load` (`saves.nut`), in memory.
- `::CT.startBattle(props = {}, w = 32, h = 32)` — a battle on a flat map (`tactical.nut`): a
  real `tactical_state` (`onInit`, `init`: `Tactical.Entities.spawn` places the company and
  `props.Entities`, the first round); entities without `Faction` are the bandits'.
  `::CT.battleFrame(n = 1)` runs frames: the turn bar, the AI (vanilla's and mods'), the end of the
  battle (`onBattleEnded`, `gatherBrothers`). The test presses for the player
  (`Tactical.TurnSequenceBar.onNextTurnButtonPressed()`, or bbtales's player functions, e.g.
  autopilot's `::APT.pilot().fn` once a frame).
- `::__CT.jsCalls` — every Squirrel→JS call (`asyncCall`/`call` on a screen's handle):
  `{handle, fn, args}`. `::__CT.log` — log rows; `::__CT.stubCalls` — calls of unmodelled natives.

## How it works

Vanilla comes from the game's bytecode, read from the archives as the interpreter loads it (below), as do mods'
`.cnut` (Sato's Balance, Settlement Prices Tooltip, mod_hooks_hackflow's `root_state`). Of a script's `.nut` and
`.cnut` (each the last layer's) the newer one by its time in the archive is loaded, a tie going to the `.cnut`, as
the game (the engine's `docs/modding.md`, "Which copy of a file is used"): vanilla's are dated 2026-06, so a mod's
older `.nut` override of a vanilla script is ignored, as there. Zip entries with `\` separators are read with `/`.
A script path is taken as written, spaces included (Sellswords Updated's `legend_beer_buzz_effect .nut` loads,
as in the game).
`--nut` (`build_vfs(..., cnut=False)`) takes scripts-base instead: readable text to step through, but its line
numbers are the decompiler's (`player.nut:1952` where the bytecode says the original's `1641`) and it carries the
decompiler's damage (below). Both modes gave the same statuses on every suite (2026-11-12).

`codetest.py` writes per mod set `work/sqbb/vfs/<hash>/vfs.layers`: vanilla, then each mod in the given order (a
later file wins), then `data/<zip>` names for mods that look for other mods' files. Then per test file one
interpreter, cwd there, serving those layers merged (`IO.enumerateFiles` lists a directory's files at a path segment
boundary, as the engine's):

- `loader.nut` — the module system as the engine's `squirrel-bb` (`class.rs`, `module.rs`)
  builds it: a script runs with a fresh table as `this`; `inherit` gives a class its own copy
  of its ancestors' levels (super slots, `SuperName`, `m` tables delegate-chained);
  `new` makes per-instance levels with ancestor methods bound to the leaf; `ClassNameHash` is
  the original's hash. Modern Hooks' debug hook on a script's `main` returning is called by
  `include` itself (a real debug hook would fire on every line), also when the file failed.
  The error handler logs every error it is called with, as the exe's (probed 2026-11-15 in the game,
  `work/probe_calls/`): Squirrel calls it where an error leaves a native's call (`acall`, `call`) uncaught
  within it, so such an error is logged even when the caller catches it, once per native call it leaves
  (twice through two nested `acall`s, as Elite Few's EF-KB2), and not under `pcall`, a direct call or `map`.
  Its stack is written as the engine's runner writes the exe's: `?` for an anonymous function, a frame's
  locals in `sq_getlocal`'s order (outers first, `this` last; sqbb's `__ctFrames`), up to the test's tick.
  This env's stubs show as the exe's natives: one `unknown (NATIVE:-1)` frame per stub a script calls (or a
  stub calls through `call`/`acall`, as `teleport` its Sqrat overload), the driver and frame loop below
  the scripts not at all; a tail call into a stub keeps its caller's frame, as into a native
  (`sq30/stub_tailcall.patch`; not with `--sq32`).
  Script errors under these natives go as the game's (probed 2026-11-15, `work/probe_new/`,
  `work/probe_top/`): an error in a class's `create()` is logged once and `new` gives the
  half-built instance, the caller's `try` unaware; a file failing at its top level is logged
  (`Failed to execute script file`, a syntax error `Failed to load script file … Reason:
  "<message>" line:… column:…`), stays loaded with what it defined, unadopted: `new` of it
  gives null, `inherit` from it an empty parent named `""`; a missing file is logged (`File not
  found`) and `include`/`new`/`inherit` give null. A class is named (`ClassName`,
  `ClassNameHash`) once its file has run, not by `inherit`. Then the vanilla boot,
  `scripts/preload` (config, DLC, every script under `scripts/` in path order: mods'
  `!mods_preload` first, Modern Hooks' queue last), going on past a failed file as the game.
- `natives.nut` — the stubs. Every native `::World`/`::Tactical` has in the original (the
  engine's parity goldens) is a real slot, so mods can wrap them; unmodelled ones return null.
  `::Math` follows the exe: `abs/min/max` truncate to ints, `floor/ceil` return floats,
  `rand(a, b)` is inclusive (a xorshift here, so rolls differ from the game's).
  `Time.getVirtualTime()` is in ms, as the exe's. Natives that call script callbacks (scheduled
  events, `queryTilesInRange`/`queryActorsInRange`, the save and load callbacks, the navigator's
  `onDone` and the unit's `onMovementStart`/`Step`/`Finish`, the states' hooks and messages,
  `onAfterInit`/`onPlacedOnMap`) call them through `acall` (`::__ctCall`):
  an error is logged once and the native goes on, the receiver (`Time`, `Tactical`, `World`) as
  `this`, as the engine's `callback_errors.rs` and `work/probe_calls/` found in the original: a
  teleport whose `onMovementFinish` throws still lands and answers true, a switch still swaps, a
  step whose `onMovementStep` throws is taken unpaid and the move goes on (`tale_travelprobe.nut`). Natives that call a script method the object
  may lack (`onAfterInit`, `onPlacedOnMap`) look it up through the levels: Squirrel's `in`
  sees only the leaf's own slots.
- `saves.nut` — the exe's save stream and metadata classes, `World.save`/`load` and their four
  callbacks, `PersistenceManager`'s storages, world entities (`World.spawnEntity`,
  `getPlayerEntity`). As the engine's `squirrel-bb/src/native/save/` models the original: little
  endian fixed widths, a string as a u16 length and its bytes (a longer one corrupts the rest, as
  there), values truncated to the width (`writeU8(-25)` reads back 231; MSU's emulator throws on
  it instead), arguments converted without raising, U32 reads back as signed 32-bit, reading past
  the end throws. A save is the original's order: `onBeforeSerialize` (metadata), the rosters'
  units (player, guests, made rosters; each `onSerialize`), the world entities' `onSerialize`,
  `onSerialize` (flags, managers, stash, statistics with the fallen). A load clears rosters and
  world entities, runs `onBeforeDeserialize`, remakes units with their ids (create, `onInit`,
  `onDeserialize`) and world entities (a new `player_party` object), then `onDeserialize`.
  Not the original's bytes: no scene, camera, fog or entity records.
- `tactical.nut` — the battle map (`Tactical`'s tile natives, placement, rosters, effects that
  return objects), a breadth-first navigator, and the JS the scripts' battle flow waits on: the
  turn bar's first-slot callbacks (as the engine's `ui_client/turn_sequence_bar.rs`) and screens'
  `onScreenShown`/`onScreenHidden` answers.
- `harness.nut` — the registry, asserts, the test world, `::CT`, and the exe's state machine as the
  engine's `squirrel-bb/src/state_stack.rs`: `add` makes a state, tells its siblings (`onSiblingAdded`)
  and queues its `onInit` for the next update; `finish` flags it and the update runs its `onFinish`;
  `sendMessageToSiblings`, `get`, `show`/`hide`. The boot ends as the exe's: the real `root_state`
  (`::RootState`), its hooked `onInit` (Modern Hooks', the mods' `root_state.onInit` callbacks, MSU's
  persistent settings), then the main menu's `onInit` once Modern Hooks' JS answers. Campaigns start
  from that menu; a battle's `tactical_state` is added and finished through it, the world hiding
  meanwhile and showing again from the loading screen, as there.
- The UI pump (`CT.uiPump`, `tactical.nut`) answers as the engine's `ui_client`: a new connection's
  `onScreenConnected`, Modern Hooks' handshake (`queryData`, `resumeOnInit`), MSU's late JS
  (`connectBackend` of the main menu module, which connects MSU's screens), a screen's show/hide a pump
  later; its `onScreenAnimating` comes within the call, as in the original.

The interpreter is the original's own VM: the exe says `Squirrel 3.0.4 stable`, 32-bit ints and floats; 3.0.4's
source is off SourceForge, so `sq30/build.sh` builds infosia/squirrel3's import of its release (38047dc5) with `-m32`
into `work/sq30/`, and `sqbb/build.sh` links its libs and miniz (pinned zip) into `work/sqbb/sqbb`: `sq` with the
game's file system, compiling a `.nut` with debug info as the game does (an `_OP_LINE` a line, as in its `.cnut`),
which decides the line a caller frame shows. It mounts `vfs.layers` of its cwd — the `.dat`, mod zips and dirs in mount order (with `--nut`
scripts-base standing in for the `.dat`'s scripts at their times, the decompiler's `$[stack offset 0]` read as
`this`); its `loadfile` serves a merged path as the game picks it (bytecode XXTEA-decrypted per read as the exe
does, `.nut` compiled, errors naming the path as given), other paths from disk; it sets `::__CT_FILES`. The game's
and mods' `.cnut` load as they are, no transcoding. What 3.0 lacks or does otherwise
fails here as in `--env game`: `extend`/`push` return null, tables have no `keys`/`values`/`filter`, `reduce` takes
no initial value, `if (c) { ... } return;` doesn't compile, a closure made in a test reads the test's locals as null
after a `yield`, ints overflow at 2^31; `typeof x = y` compiles. Statuses on all suites equal the 3.2 fork's
(2026-11-13); a launch takes ~1.3–1.4× its CPU, while preparing all suites' 87 mod sets takes 0.05s instead of ~34s
cold, 6–9s warm.

`bbtales.py --env code --sq32` runs the same `sqbb.cpp` on the engine's Squirrel fork instead
(`modern-bb-engine/squirrel-sys/squirrel`, 3.2 with the original 3.0's string hashing, so table iteration order,
`split`, `format` and compiler fixes restored), built as the engine's `squirrel-sys` builds it (`-O3`, `SQUSEDOUBLE`:
64-bit ints and floats; its libs rebuilt when the fork's sources change) into `work/sqbb32/sqbb`. A `.cnut` is
transcoded as it loads, by the engine's own `transcode_cnut` (`bb-engine/src/transcode.rs`, `crypt.rs`) linked in as
a static lib (`../engine/sqbb_transcode/`), as the engine does without its script cache (all of vanilla's 3109
took 0.17 s in `transcode_scripts`, files written included, 2026-11-13). `CODETEST_SQ` replaces the interpreter
(a wrapper around an sqbb: a plain `squirrel` can't read the layers).

## Fidelity limits

- Vanilla is the installed game's (`CODETEST_GAMEDATA=dir` for other archives), all DLCs but
  Fangshire, as bbtales's install.
- `--nut` only: **scripts-base matches the game as of 1.5.2.3** (decompiled 2026-11-12); after a
  game update `base/reextract_data_001.sh` refreshes it.
  Decompiler damage: 6 vanilla files have `$[stack offset 0]` (read as `this`, patched on the
  fly into `work/patched/`). 18 files (25 places,
  most AI behaviors: crush armor, swing, engage melee/ranged, knock out, distract) have
  `if (c) continue;` decompiled as an endless `for( ; c;  ) {}`: an AI turn hangs as soon as one
  is reached (a target with ≤ 40 body armor for crush armor). `base/fix_decompiled.py` rewrites
  them in place; `base/reextract_data_001.sh` runs it after each decompile.
- Saves are in memory and within one run: no restart, no files, not the original's format (a
  save from the game can't be loaded). No world map: the player party sits on one stub tile,
  settlements are three stand-ins (no `m`, no rosters of their own, re-registered on load).
- Battles: a flat map, everything visible, no line of sight, heights, terrain or tile effects;
  the navigator takes the shortest path over empty tiles (not the original's A* with its costs)
  and moves at once, without free attacks or ZOC stops (`switchEntities` swaps at once, `onDone(unit, tag)` per unit); scheduled events run the next frame,
  delays ignored; no animations; RNG rolls differ. No world map battle start (`::CT.startBattle`
  builds the properties), no return to the world map after it (`onBattleEnded` and
  `gatherBrothers` run; leaving the results screen isn't modelled), no retreat.
- No world map, settlements' buildings, world simulation or UI (town screens unreachable).
- Native (Sqrat) classes: `::TacticalTile` is the tiles' live delegate (a hook on a method changes every
  tile), its `IsEmpty` and `IsOccupiedByActor` are read and written through `__getTable`/`__setTable`, the
  rest of a tile's properties are plain fields (a getter a mod replaces for them has no effect); `typeof` a tile
  is `"instance"`. The tactical camera is made the same way over `::TacticalCameraBridge` (`Zoom`, `Level`,
  `IsFlipped`). `World.getTime()` is one live instance whose class's `__getTable` lists its fields (Hardened copies
  them). `::TacticalNavigator` is a class (`instanceof` works), `teleport` dispatches to `__sqrat_ol_ teleport_5`/`_6`.
  Other native classes are tables of noting stubs; other overloads aren't split.
- Tail calls free a frame before the callee runs, as in the game: `return b.onEvaluate(x)`
  drops locals that only a `WeakTableRef` holds (autopilot's agent in a test).

## Layout

`codetest.py`, `loader.nut`, `natives.nut`, `saves.nut`, `tactical.nut`, `harness.nut`, `scenario.nut`;
`sq30/`, `sqbb/`; `work/` (not in git): `sq30/`, `sqbb/` (the interpreter, `vfs/` its layer lists),
`sqbb32/`. Test suites: the mods' `tales/` through bbtales (`<mod>/codetests/` were merged into them
on 2026-11-12).

## Saves and battles: verdict (2026-11-12)

Save/load is worth keeping. ~300 lines (`saves.nut`) and a few harness changes made all 7 save/load
bugs of the engine suites reproducible here with the engine's own assertion output: nicknames
KB1, fun_facts F4, F8, KB4, retinue_ups RU-KB1, elite_few EF1 (and its control without Elite Few),
camps_and_artifacts CA-KB1 (with Reforged booting at 21 errors; it is MSU's emulator, not a real
save, while the real-save round trip passes, as in the engine). A save+load of a fresh campaign
with 3 bros takes ~38 ms (10 in a row, one measurement; 130 KB). What it doesn't reach: a
restart between save and load (RU-KB2's users' case), saves made by the game.

Battles are feasible and worth it for logic tests, not for balance. `tactical.nut` (~350 lines)
plus the harness's frame loop runs vanilla's tactical_state, entity manager placement, turn bar,
actor.kill/onDeath, skills' use, injuries, battle end with gatherBrothers, and full AI turns
(vanilla's and Autopilot's agents) — a 3-thug fight on AI ends in 3 rounds in ~0.5 s. Caught:
fun_facts F1, F2 (via a real kill), F7; autopilot KB1 (the throw error out of the update, the
turn never ends) and A3, with the engine's assertion output; their controls pass. ~70 natives
modelled (tile ~30, `Tactical` ~25, navigator 6, entity-on-map 6, root state 6), 49 more called
as no-ops in an AI battle (effects, overlays, camera, visibility). It needed the turn bar's JS emulated (turns
start from JS callbacks) and the AI's background task called. Fidelity is lower than the
engine's: see the limits above; anything about positions, paths, visibility, morale spreading
by distance or the AI's choices of tiles stays the engine's.
