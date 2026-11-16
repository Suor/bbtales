# natives

`natives.nut` walks the game's natives from the root table, on the world map and in a battle, and logs what each
native function or method returns; `natives_json.py` turns that into `../../natives.json`:

- `globals`: dotted global path → kind of its result (`null` when not called);
- `classes`: native class → method → kind. A class is named by its root global (`WorldTile`), by an override in
  `natives.nut` (`Roster`, `Sprite`, `Brush`, `Label`), else by the first path that reached it;
- `arrays`: path → kind of the elements, when all one kind;
- `arity`: path → `[paramscheck, typecheck]` as `getinfos()` gives them (`paramscheck` counts `this`, negative is a
  minimum, 0 unchecked);
- `natives_engine_diff`: what modern-bb-engine has or returns otherwise, its class names mapped to the game's.

Kinds are `typeof` names; `instance:<Class>` is a native instance, `table:<Class>` a script table whose delegate chain
holds natives (entities: `entity`, `world_entity`). Only zero-argument `get*`/`is*`/`has*`/`count*` getters are
called, plus the calls with arguments listed in `argCalls`; Music, Sound and off-map tactical entities crash the game
there and aren't called.

Regenerate (from `bbtales/`):

```sh
./bbtales.py --env game probes/natives/natives.nut     # runs in work/runs/<game run>
./bbtales.py --env engine probes/natives/natives.nut   # runs in work/runs/<engine run>
probes/natives/natives_json.py work/runs/<game run> --engine work/runs/<engine run>
```
