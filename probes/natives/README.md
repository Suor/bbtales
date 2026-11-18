# natives

What the game's natives return, recorded by calling them in a campaign: `../../natives.json`, for the linter.

Regenerate (from anywhere; ~5–10 min, the game queues on its lock):

```sh
probes/natives/regen.sh
```

It runs the probes in `--env game` and `--env engine`, then `natives_json.py <game run> --engine <engine run>`. Run
by hand: `./bbtales.py --env game probes/natives/natives.nut probes/natives/natives_writes.nut
probes/natives/natives_sound.nut`, the same with `--env engine`, then `natives_json.py` over the two run dirs (each
may be several). `coverage.py` prints how many native calls of vanilla, Legends, Reforged and our mods it types.

The probes, all over `lib.nut` (the walker):

- `natives.nut` walks the natives from the root table on the world map, in a battle, and in a last test of calls that
  may crash: zero-argument `get*`/`is*`/`has*`/`count*` getters, every property, and the readers with arguments
  (`argCalls`/`riskyCalls`), their arguments shaped as vanilla's calls.
- `natives_writes.nut`, a launch of its own: the writers, spawners, effects, renderers, schedulers, a save and a
  storage written and read back, each called once as vanilla calls it; what tears the world down goes last.
- `natives_sound.nut`: Music and Sound.
- `natives_crashes.nut`, `--env engine` only and not in `regen.sh`: what modern-bb-engine does with the calls that
  crash the game. It ends in an engine panic too (a battle's tile after the battle).

`natives.json`:

- `globals`: dotted global path → kind of its result;
- `classes`: native class → method → kind. A class is named by its root global (`WorldTile`), by the last step of the
  path reaching it (`Roster`, `Sprite`, `Brush`, `Label`; `lib.nut`), else by the first path that reached it;
- `arrays`: path → kind of the elements, when all one kind;
- `props`: native class → property → kind of its value, read from a real object (Sqrat's `__getTable`/`__setTable`);
  `writable`: the properties with a setter;
- `arity`: path → `[paramscheck, typecheck]` as `getinfos()` gives them (`paramscheck` counts `this`, negative is a
  minimum, 0 unchecked);
- `natives_engine_diff`: what modern-bb-engine has or returns otherwise, its class names mapped to the game's, and
  the natives the harness wraps in each env (`harness_wrapped`: whether the original was recovered).

Kinds are `typeof` names; `instance:<Class>` is a native instance, `table:<Class>` a script table whose delegate chain
holds natives (entities: `entity`, `world_entity`). `"?"` is a result not recorded, `"null"` a recorded null. What
crashes the game is listed in `lib.nut` (`Crash*`, `OffBattle`, `OnlyProps`, `Stale`) and noted where it's called
last. The harness' wrappers (bbtales.nut, the game's runner) are told by their source file; the game's runner keeps
the originals (`::__Tales.GameNatives`, `game/runner.nut`), the engine's harness doesn't.

`natives_json.py` also prints, per object one env returns as an instance and the other as a table, their members
compared.
