# codetest — mod tests on the vanilla scripts

Runs a mod's tests against the real game scripts (the game's compiled `.cnut` from the archives
`../work/gamedata/data_*.dat`, or with `--nut` the decompiled `~/projects/bbm/base/scripts-base/`)
in a plain Squirrel interpreter, with real Modern Hooks, MSU, stdlib and
other mods loaded the way the game loads them (their `.nut`, and their `.cnut` transcoded as vanilla's).
Only what the exe provides natively is stubbed: the module system (`include`/`inherit`/`new`/`isKindOf`/`IO`),
the state machine (root state, `add`/`show`/`finish`), `::Math`, `::Time`, `::World`'s and `::Tactical`'s
natives, rosters, entity natives (sprites, tiles, ids), JS handles and the JS side's answers, settings.
A third way between hand-written mocks (`make test`) and the engine (bbtest's other envs); see
the mods' `_scripts/TEST_APPROACHES.md` for when to use which.

The mods' scenario files (`<mod>/scenarios/`) run here as bbtest's `code` env: the same files, header and `t`
API as on the engine, reported by bbtest.py (bbtest README, "Envs"):

```bash
cd ~/projects/bbm/mods
bbtest --env code nicknames/scenarios/*.nut         # seconds
bbtest --env code,engine nicknames/scenarios/*.nut  # both, and where they diverge
```

`scenario.nut` is that env's driver: after the boot (below) it loads bbtest's own `bbtest.nut`, the launch's head
and the scenario files, starts the campaign (`::CT.startCampaign`) or a new world, and runs frames as the engine's
runner does, calling `::BBTest.tick()` after each; its log rows and script errors (with their stacks) come out in
the engine's `events.log` format. bbtest's world-map waits are redone on the stubs: `t.battle` on the flat map
(`::CT.startBattle`, the engine's scripted player ported, the battle left as the results screen's Leave does:
`exitTactical`, the world's `onReturnedFromTactical`, `onFinish`), `t.load` at once, a `fresh=1` reload from memory;
`t.days`, battles off `tactical.plains`, main-menu scenario battles, multi-tile entities (a lindwurm) and the
settlements' unmodelled parts raise `::BBTest.Unsupported` (SKIP). Legends and Hardened don't boot here
(`isCamping` at the campaign start): bbtest skips their files. Reforged 0.8.18 and 0.9.3 boot without errors.

## Status (2026-11-12)

All suites (`bbtest.py --env code -j 8 ~/projects/bbm/mods/*/scenarios/*.nut`, ~90 s on 8 E-cores): 330 PASS, 54 FAIL, 4 ERROR,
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
   (multi-tile entities). Divergence left: stress_c `vs VampiresAndSkeletons` (code ERROR, engine PASS: the
   navigator's `NumPathWaypoints`).
5. Three tests depending on the seed's world now declare `needs = ["worldgen"]` (C&A's city-state camp actions
   ×2, nicknames N5 under Reforged): code ran them on stand-in settlements and diverged.

## `::CT`, codetest's own helpers (the `ct` need)

- `::CT.startCampaign(origin = "scenario.early_access", seed = "codetest")` — a new campaign as the
  main menu starts it (the new-campaign module's Start, as bbtest does on the engine; a running world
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
  (`Tactical.TurnSequenceBar.onNextTurnButtonPressed()`, or bbtest's player functions, e.g.
  autopilot's `::APT.pilot().fn` once a frame).
- `::__CT.jsCalls` — every Squirrel→JS call (`asyncCall`/`call` on a screen's handle):
  `{handle, fn, args}`. `::__CT.log` — log rows; `::__CT.stubCalls` — calls of unmodelled natives.

## How it works

Vanilla comes from the game's bytecode: the engine's `transcode_scripts` example (built on demand
in the engine checkout) decrypts every `*.cnut` of the archives (a later archive wins)
and rewrites it for this interpreter (64-bit ints, 4-byte floats) into
`work/cnut/<hash of the transcoder and archives>/`, ~0.3 s, 38 MB. A mod zip's `.cnut` (Sato's Balance,
Settlement Prices Tooltip, mod_hooks_hackflow's `root_state`) go the same way, cached per zip hash. Of a
script's `.nut` and `.cnut` (each the last layer's) the newer one by its time in the archive is loaded, a tie
going to the `.cnut`, as the game (the engine's `docs/modding.md`, "Which copy of a file is used"): vanilla's
are dated 2026-06, so a mod's older `.nut` override of a vanilla script is ignored, as there. Zips with `\`
separators are unpacked with `/`.
`--nut` takes scripts-base instead: readable text to step through, but its line numbers are the
decompiler's (`player.nut:1952` where the bytecode says the original's `1641`) and it carries the
decompiler's damage (below). Both modes gave the same statuses on every suite (2026-11-12).

`codetest.py` builds a symlink tree per mod set and mode (`work/vfs/<hash>/`): vanilla under
`scripts/` (a `.cnut` linked as `.nut`: `loadfile` tells bytecode by its tag), then each mod in the given order (a later file wins), and an index of all
paths (`IO.enumerateFiles`, a directory's files at a path segment boundary, as the engine's; plus
`data/<zip>` names for mods that look for other mods' files).
Then per test file one interpreter, cwd at that tree:

- `loader.nut` — the module system as the engine's `squirrel-bb` (`class.rs`, `module.rs`)
  builds it: a script runs with a fresh table as `this`; `inherit` gives a class its own copy
  of its ancestors' levels (super slots, `SuperName`, `m` tables delegate-chained);
  `new` makes per-instance levels with ancestor methods bound to the leaf; `ClassNameHash` is
  the original's hash. Modern Hooks' debug hook on a script's `main` returning is called by
  `include` itself (a real debug hook would fire on every line). Then the vanilla boot,
  `scripts/preload` (config, DLC, every script under `scripts/` in path order: mods'
  `!mods_preload` first, Modern Hooks' queue last), where a file's error is recorded and the
  boot goes on.
- `natives.nut` — the stubs. Every native `::World`/`::Tactical` has in the original (the
  engine's parity goldens) is a real slot, so mods can wrap them; unmodelled ones return null.
  `::Math` follows the exe: `abs/min/max` truncate to ints, `floor/ceil` return floats,
  `rand(a, b)` is inclusive (a xorshift here, so rolls differ from the game's).
  `Time.getVirtualTime()` is in ms, as the exe's. Natives that call a script method the object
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
  later.

The interpreter is the engine's Squirrel fork (`modern-bb-engine/squirrel-sys/squirrel`, 3.2
with the original 3.0's string hashing, so table iteration order, `split`, `format` and compiler
fixes restored), built once into `work/sq/` with 32-bit floats as the original's.
`CODETEST_SQ=squirrel --nut` runs with the system's plain 3.2 instead, which differs: it can't compile
`if (c) a = {};\nelse ...` (the mod_hooks shim, so every `::mods_*` mod, fails to load) and
iterates tables in another order (N6 lists different pairs; KB4 on 0.7.0 throws
`the index '1'` where users saw `'0'`). Ints are 64-bit in both (the original's are 32-bit).

## Fidelity limits

- Vanilla is the installed game's (`CODETEST_GAMEDATA=dir` for other archives), all DLCs but
  Fangshire, as bbtest's install.
- `--nut` only: **scripts-base matches the game as of 1.5.2.3** (decompiled 2026-11-12); after a
  game update `base/reextract_data_001.sh` refreshes it; `CODETEST_VANILLA=dir` points elsewhere.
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
  and moves at once, without free attacks or ZOC stops; scheduled events run the next frame,
  delays ignored; no animations; RNG rolls differ. No world map battle start (`::CT.startBattle`
  builds the properties), no return to the world map after it (`onBattleEnded` and
  `gatherBrothers` run; leaving the results screen isn't modelled), no retreat.
- No world map, settlements' buildings, world simulation or UI (town screens unreachable).
- Native (Sqrat) classes: `::TacticalTile` is the tiles' live delegate (a hook on a method changes every
  tile), its `IsEmpty` and `IsOccupiedByActor` are read and written through `__getTable`/`__setTable`, the
  rest of a tile's properties are plain fields (a getter a mod replaces for them has no effect).
  `::TacticalNavigator` is a class (`instanceof` works), `teleport` dispatches to `__sqrat_ol_ teleport_5`/`_6`.
  Other native classes are tables of noting stubs; other overloads aren't split.
- Tail calls free a frame before the callee runs, as in the game: `return b.onEvaluate(x)`
  drops locals that only a `WeakTableRef` holds (autopilot's agent in a test).

## Layout

`codetest.py`, `loader.nut`, `natives.nut`, `saves.nut`, `tactical.nut`, `harness.nut`, `scenario.nut`;
`work/` (not in git): `sq/` (the interpreter), `cnut/` (transcoded vanilla), `vfs/`,
`unzip/`, `patched/`. Test suites: the mods' `scenarios/` through bbtest (`<mod>/codetests/` were merged into them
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
