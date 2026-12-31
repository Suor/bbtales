# Determinism across envs (2026-11-13)

A battle plays out draw for draw the same in the engine and the original game (`--env game`). So a divergence
between them is a real difference, not AI or RNG noise. This doc is what it took, what is still left and how
to trace a run. `bbtales.nut` pins what a battle draws on frame timing or the wall clock, and gives every env the same
gameplay settings; `--no-stable-rng` and `rng=free` drop the pins.

## Where two runs part

- Each wait's end logs the test's 2-arg `Math.rand` draws as an `RNG` line of the report: a count and Enduriel's
  running hash, a mark every 2000. E.g. `RNG battle: draws 0..8788 hash 485187 marks 2000:52951 ...`. The count
  restarts with each test.
- `--draws` also logs every draw and reseed with its call site (4 frames). An AI pick comes with whose it is and every
  behaviour's score.
- `rngdiff.py <launch dir A> <launch dir B> [-k NAME]` prints the first draw where two runs part, with the draws
  before it and both stacks.

## Pinned

Pinned in every env by `bbtales.nut`, with the stable RNG, so `--no-stable-rng` drops them. Each is undone after the
battle.

- The combat seed: drawn from the test's stream (`World.State.m.CombatSeed`) as the battle is set up. `Math.rand()`
  is a stream of its own (MINSTD from the test's seed): the UI's `setDirty` calls draw from it, at their own times.
- The map: reseeded from the test's seed at the battle's template (`MapGen.get`), since the world's frames before it
  differ.
- The wall-clock reseeds (`seedRandom(Time.getRealTime())`, as the units spawn and the battle ends): from the test's
  seed.
- stdlib's stream (`::std.rng`), seeded from the clock as it loads: starts the same in every test, or a campaign made
  in the launch and one from a snapshot would get different men. This one stays with `--no-stable-rng` too.
- A new campaign's faction updates while paused (`IsRunningUpdatesWhilePaused`): off for the battle, whose start
  takes the UI's frames.
- Idle sounds (a unit picked on gaps of virtual time): never.
- The camera's place and zoom as a battle starts: the map's corner, at 1. The AI waits for the camera to come, and it
  starts from where the battle before left it.
- A frame's length: 16 ms. An event's delay counts from whole milliseconds, so with a 60th of a second it came a frame
  sooner or later by how many frames the launch had run before.
- The real time of a frame the world is made or loaded in: 13 s, as the original's. Any other frame's is 16 ms, however
  long the machine takes over it.
- The AI's evaluation budget (5 ms of `Time.getExactTime`, then it yields to the next frame): unlimited.
- While one rises from the dead, or waits for the camera to, the next turn begins as long after the last one's end as
  the page's turn bar holds it at normal speed: 0.28 s, or 0.12 s between two hidden from the player, and 0.54 s into a
  round, just before those who rise in it. A rise takes a second of virtual time, till then he isn't attackable and foes
  don't take him into their known opponents, and he may first push a man off his tile. The page slides the bar by the
  wall clock, and the engine without the page has no slide. Sped up, the original alone has 0.1 to 1.6 s of virtual time
  there, so it plays a battle with the risen another way than at normal speed, and not always the same one. With nobody
  rising turns begin as they come.
- So it is too after the one in turn is pushed to the queue's end, by a stagger: the next man thinks at once, but his turn
  begins or resumes as the bar has moved. One who had waited decides before that, with what he did in his turn still counted.
- A rise ends on time off the screen too. The original ends it for one well off the screen only as the camera shows him.
- The turn bar learns of the battle's end at once, not on a 50 ms real-time event (another round, a draw, or not).
- Draws that answer without drawing (`a` of `rand(a, b)`):
  - from `onRender`: ghosts redraw their jitter as a sprite animation ends;
  - from `loading_screen_onQueryData`: its tip, when the page asks;
  - a player's agent's pick while the player's input is awaited. Vanilla's `player_agent` thinks in the background,
    its pick unused; the pick lands when the UI's popups let the player act;
  - Reforged's Soul Link (necromancers) looking for whom to link with, from `isHidden`: the page asks it at each redraw
    of a man. As damage comes or the perk updates it draws as usual.
- MSU's random picks from tables keyed by objects (`WeightedContainer.roll`: injuries, troops; `MSU.Table.randKey`,
  `randValue`, `rand`), `foreach` over a `WeightedContainer`, `MSU.Table.keys` and `values` go by the keys' content
  (`::__Tales.keys`). The table's own order is by address in the original and by creation serial in the engine, so
  the same draw picked another injury after any unrelated allocation. The class can't be changed once instantiated, so
  `randf` called from `roll` answers the value that lands on the item the draw picks in that order.
- A test's start in the world: the next faction to update is the first. A new campaign's start takes the env's own
  frames.

In the original the runner also sets the virtual clock every frame of the tests to what the engine's reads: 16 ms
times the speed since the scripts last set it. The native speed factor comes from the frame under way.

## The same gameplay settings

Whatever the RNG, every env gets the same gameplay settings (`bbtales.nut` at load). Unpinned, they differ: the
engine's harness starts with a probed install's, the original's isolated prefix with a fresh install's (no
`config.cfg`), code's stub with none (null). `probes/parity/settings.nut` asserts every env reads the same.

| Setting | engine / game unpinned | Pinned | Why |
| --- | --- | --- | --- |
| `RestoreEquipment` | on / off | on | the gear a bro swapped mid-battle comes back after it |
| `FasterAIMovement` | on / off | on | a visible AI unit starts acting 200 ms of virtual time into its turn, not 800; its moves in the original take a fifth of the time |
| `FasterPlayerMovement` | on / off | on | the company's moves in the original take a fifth of the time (the engine steps moves a phase a call either way) |
| `ShowOverlayStats` | on / off | off | no bars over the units in battles: less for the original to draw |
| `AlwaysHideTrees` | on / off | on | trees hidden in battles: less for the original to draw |
| `DontAutoEndTurns` | on / off | on | a bro's turn lasts until a test or the scripted player ends it, also below 2 AP, so `::Tales.scripted` steps stay on one bro |
| `AutoPauseAfterCity` | on / off | off | the world doesn't pause on leaving a town (`t.days` unpauses anyway) |
| `AlwaysFocusCamera` | off / off | off | on, the AI waits each action for the camera to centre on the unit |
| `AutoLoot` | off / off | off | on, a won battle's loot goes to the stash |
| `AdjustCameraLevel`, `ShowOrientationOverlays` | on / on | on | the camera and overlays only |

The temporary ones (`getTempGameplaySettings()`, the battle's toggles) and the control settings start the same in
every env, code's stub included. The pins moved no status of any suite in engine or code, nor a draw of the matched
battles below. The original's `vanilla_battle.nut` launch went from 230–238 s to 89–96 s (2 runs each, 2026-11-13).

## Matched battles

`probes/parity/`, seed `bbtest-parity`; engine and 2 game runs each, the same count and hash:

| | draws, hash |
| --- | --- |
| `vanilla_battle::bandits` (MSU, stdlib; the AI plays both sides) | 8788, 485187 |
| `autopilot_battle::bandits` (Autopilot New 2.9.0 plays the company) | 8977, 147094 |
| `reforged_battle::bandits` (Reforged 0.9.3) | 8603, 577896 |
| `vanilla_battle::direwolves in a forest`, after the bandits in the same launch (one game run, 2026-11-13) | 34575, 401018 |

The direwolves once parted at the first AI turn: draw 33628, the first Direwolf's `ai_engage_melee` scoring 598.9
against 705.8. It was taken then for a forest pathing native. The cause was the previous battle. A bro swapped his
crossbow for his knife in the bandits' fight; the original kept the knife after it, while the engine gave the
crossbow back (`RestoreEquipment`, above). So the Direwolves faced another company.

The pins changed one status of the engine's run of every suite (552 tests, against the same tree without them):
`autopilot/behaviors::throwing bro: melee agent in throwing mode, throws javelins` went PASS → FAIL. On the battle's
new map Torkel never threw a javelin (`did("Torkel", "actives.throw_javelin")`): the test hangs on how the battle
goes.

## Not pinned

- **Native differences of the engine.** Real divergences: what the trace is for.
- **World days** (`vanilla_days.nut`). Faction actions and party orders run on virtual time and on the native
  movement of world parties. We tried with the clock set per frame, a test start with the same next faction and the
  same campaign (the original loads the engine's snapshot: copy `work/snapshots/<engine key>.sav` and `.nut` over the
  game key's). Then 2 days matched ~600 draws (the paused faction updates). After that a party's `roam_order`
  re-targeted on arriving in the original first. Its position comes from the frame's native movement, by the frame's
  real time times the speed, which the runner can only aim at. Without the shared snapshot each env's campaign start
  differs (the timers a save doesn't keep, the intro's real-time second): they part at draw 4 to 12. `--parity`
  shares it and asserts the 22 draws of the factions before the first party's order
  ([Enduriel/modern-bb-engine#6](https://github.com/Enduriel/modern-bb-engine/issues/6)).
- **Code an env calls on its own timing** still draws there: a mod's real-time events, UI callbacks. `--draws` shows
  them.
- **Tables keyed by objects that mods iterate themselves**, not through MSU's picks: their order is the env's own.

## A launch repeats

`probes/parity/start_state.nut` dumps RNG draws, contracts, parties and the roster at the start and 5 days on. As 10
launches it gave 10 identical dumps on vanilla, our mods, Reforged 0.9.3 and Legends (2026-11-12); `--parity` runs 4.
Before, with mods it didn't repeat, for two reasons, both the original game's too:

- Tables keyed by tables iterated in heap-address order: MSU's `WeightedContainer` over troop types, in Legends' and
  Reforged's spawns. The same roll picked another troop, and every draw after shifted, contracts included. The engine
  now hashes an object by its creation serial, and `toHash` and `tostring()` of an object give it
  too. The strings scripts make of them, e.g. `getInstanceID()`, were address-dependent as well.
- `buildTextFromTemplate` picks from the engine's own stream, seeded from the clock. The runner sets
  `BB_ENGINE_SEED=1` unless given.

AI battles under Reforged were seen to differ too (kills per brother), likely the same cause; not rechecked.

Making `Math.rand()` and the reseeds follow the test's seed by default (the stable RNG) changed the status of 6 tests
of all suites, each passing on one launch's luck before (2026-11-12, see the mods' BUGS.md).
