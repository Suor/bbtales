# Speed of the engine and of the scripts

What made battles, worlds and launches faster, what didn't and why, so that nobody tries it twice. Each was checked
to draw the same: a battle or a world before and after makes the same rolls, call for call. Older measurements and
mass runs are in `../RESOURCES.md`.

## Where the time goes

A headless battle with Reforged is some 72 % the Squirrel VM, the rest are natives, each a few per cent: calls into
them, memory, tiles and sight, paths.

- Finding fields takes some 40 % of a battle, running instructions 30 %. What a field costs is memory: its table's
  node, the count of references in the object found. Comparing keys and the interpreter's jumps cost little.
- The scripts' profile is flat: the ten hottest functions are 19 % of their time, the hundred hottest 50 %. A few
  functions rewritten in C++ or Rust give little.
- Full, the machine gives less per thread: two threads of a core share it and its caches, the clock falls. By 18
  threads of 20 a battle takes 1.7 times longer than by 6, yet more battles a minute are played. Worth filling.

## What helped

| What | Gain |
| --- | --- |
| `bench/mod_fast_battle`: hot functions of vanilla and Reforged rewritten, weak references read and skills searched by the VM itself | a battle with Reforged -42 % CPU |
| No scripts in frames a battle only waits in (`--speed instant`) | -17 % of a battle |
| The VM by clang with a profile and link time optimization | -7 % of a battle |
| A table of few slots in one block with its nodes | -2.3 to -3.2 % of instructions, +4 MB a process |
| A field found by its name's hash in the instruction, the string isn't read | -0.6 to -1.7 % of instructions |
| Lookups through parents and into the root table remembered | without it a vanilla battle is 4.7 ± 0.7 % longer |
| Reading mods: text templates in one buffer, loose files told by the zip's sum, `compilestring` and the constants' hash kept | to the menu: Legends -51 % of instructions, 96 mods -23 % |
| Random numbers not traced outside tests | a new world -9 % |
| `bbtales.py` itself: the store's list kept, walls trimmed, fewer small processes | ~1.0 s -> ~0.35 s a call |

In scripts, by our mods, for the original game too:

| What | Where | Gain |
| --- | --- | --- |
| A man's skills are searched and sorted without going through all of them for each question | Fixes | a battle -25 % in the original, about -21 % of cycles in the engine, a load about -10 % |
| Who the player's allies are is remembered for a frame | Fixes | -5.2 % of a battle's instructions with bandits, -5.4 % with vampires, in the engine |
| Effects with no icon to show aren't asked whether they are hidden | Fixes | -3.3 % of a battle's instructions with bandits, -7.0 % with vampires, -7.3 % with undead, in the engine |
| Foes aren't all counted every frame to know there is one | Fixes | not measured |
| A new campaign: its map is built faster, maps thrown away aren't painted, spots for ambushes are looked for from the roads | Fixes | in the original 116.9 -> 55.7 s without other mods, -43 to -65 % by seed; about -48 % with many mods |
| While a campaign loads each man is updated once, 3086 -> 185 updates | Fixes | a load with many mods 4.8 ± 0.4 -> 3.6 ± 0.2 s in the original |
| Events of the world aren't all asked several times a frame | Fixes | a day on the map -28 % with many mods |
| Foes' shooters: a way to a tile is searched once till somebody moves | Autopilot New | their turn 435 -> 354 ms, 255 -> 204 in the original |
| Foes' shooters tell one too far to be a danger without a search for a way | Autopilot New | -2 % of a battle's instructions with bandits, in the engine |
| Resting is weighed with a man put back once, not after each fatigue tried | Autopilot New | -1.8 % with undead, -1.2 % with vampires, same measure |
| Who the hostiles are is remembered for a frame | Fixes | -1.7 % with undead, -1.4 % with vampires, same measure |
| A man's strike at one leaving is looked for by the cheap questions first | Fixes | -1.5 % with undead and with vampires, same measure |
| Parties seeing nobody don't weigh an attack and a flight each frame | Fixes | -4 % of a day's instructions with many mods, its load left out, in the engine |

On a rare map Fixes' `legendary_places` also takes away 51 s of a new campaign, seen once: a legendary place with no
free tile was looked for 2000 times over.

Allies, hostiles, hidden effects, strikes at one leaving, resting and the shooters' dangers together, in the original:
a launch with a battle takes -5.5 % of the game's own instructions with vampires, -5 % with undead, some -6.5 % of
the battle itself. Seconds weren't told apart from the machine's noise.

The gains were measured one by one and don't add up. Scripts win more than the VM does: an algorithm can be a few
times faster, the VM gives a few per cent a change.

## What didn't help

Cycles, by `quiet.py`, less is better.

| What | Gain | Why |
| --- | --- | --- |
| Machine code for hot functions (JIT), by Cranelift, then as calls of shared stubs | battle with many mods +0.2 ± 0.5 %, vanilla +2.9 ± 2.4 %, a new world -4.3 ± 3.0 % | the processor foretells the interpreter's jumps well, and machine code misses the instructions' cache |
| An instruction remembers where it found its key, a bound for structs in place of tables (hidden classes) | +0.6 to +4.6 % | a key lies by its value, one read finds both; any memory beside it is a miss of its own |
| An object's levels flattened in one table | not built | only 7 % of reads go past the first parent, and the cache makes them as cheap as the first |
| An inherited field found without a search of the object's class | a read 17 -> 8.5 ns, battles -0.1 ± 0.9 and -0.1 ± 1.4 % | seemingly done beside the waits for memory |
| Another hash table, Swiss for one | not built: 0.7 % at most | the only thing it cures is walking a chain of nodes |
| No counts of references for what lives for ever | not built: 3 % at most | types are compared for equality all over the VM, a mark there breaks it |
| Threaded dispatch, jemalloc, mimalloc | within the noise | - |
| A skill's chance to hit remembered till somebody moves | not built | it changes with nobody moving: Dodge gave 38, then 48 after the skills' update |
| A copy of the VM or a journal of writes in place of `fork()` | not built | a fork is 2.5 % of a branch two rounds long; for a branch of one deed it's 71 %, a journal would be 3.5 times faster at most, but it has to undo the natives too |

Two traps of estimates:

- Nanoseconds of a read in a tight loop times the number of reads promised 8 %, the battle gave 0. Measure the battle.
- A share of a launch isn't a share of the game: a launch may do a thing twice, once for the test's own world.

## How to measure

Our machine is never idle. The least of 5-10 turns lied by up to 15 %: a neighbour on the core's other thread shares
its caches. So `quiet.py TALE PAIRS A B`: one tale on one thread of a fast core, the core's other thread kept by an
empty loop, A and B by turns in pairs, the ratio of cycles with its error. An engine against itself gives
-0.4 ± 0.9 % in 6 pairs of a second each.

1. A and B are dirs with an engine built, or one engine with two sets of mods or values of a variable.
2. After a change of the VM's main loop make its profile anew, `engine/pgo/pgo.py`: clang builds it blindly otherwise,
   and it seems 5-7 % slower.
3. Leave out the first run of a new binary, it does more: caches and snapshots are made.
4. Take the scene that is the thing itself. In a tale that loads a campaign and fights once a third is loading.
5. Take 4-6 pairs, 3 understate the error. Compare an engine with itself when in doubt.
6. Instructions are steady to 0.1 % but aren't time: a change may take 5 % fewer and as many cycles.
7. For mass runs look also with both threads of the core busy, as they are there.
8. Write down what gain is enough before measuring.
9. Then the draws: `--draws` before and after. A tale's rows hold paths and lines of mods, compare with the same mods
   and from the second run on. Battles in a window differ from run to run by themselves, compare headless ones.
10. In the original seconds of one battle went 53 to 70 on the same code. Count instructions instead: `perf record -e
   cpu_core/instructions/u` around `taskset -c 0-11 bbtales.py --env game --speed combat=4`, then the game's main
   thread by `perf report --sort comm,dso`. Repeats came within 0.4 %. Leave out a launch that made a campaign, and one
   whose battle went another way: at such speed it may, on the same code too.
