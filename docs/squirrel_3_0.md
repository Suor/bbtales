# Squirrel 3.0: what the game runs otherwise

The original game runs Squirrel 3.0 (its exe says 3.0.4; 32-bit ints and floats). A system `squirrel` runs 3.2
and accepts more. modern-bb-engine runs 3.2 with 3.0's builtins and syntax, checked by its parity probes `menu/builtins`
and `menu/compiler`; still its own are closures in generators, a sum and its copy in one `local`, and 64-bit ints, so
code that passes in `--env engine` or `ui` can fail in the game. `--env code` and `--env game` run 3.0. Mod code and tales (their harness and helpers too) must stick to 3.0.

## Closures in tests

A closure made in a test (a generator) reads the test's locals, `t` among them, as null once the test has yielded:
3.0's closure points into the generator's stack, which a `yield` moves. The engine reads them fine. So a `player`, a
`t.until` condition, a `::Tales.scripted` step or an `::APT.pilot` step takes the test's context as its argument and
keeps its state in `t.state`:

```squirrel
t.state.seen <- {};
yield t.battle({player = function (t) { t.state.seen.x <- 1; }});
// t.state.seen here
```

A closure made after the last yield, or called before the next (`map`, `filter`, `::Tales.with`, `t.battle`'s
`setup`), is safe.

## Coroutines crash the original game

A native that returns an object (`getTile()`, `::createVec(1, 2)`) called inside a coroutine (`::newthread`,
`co.call()`) brings the original down: "A critical exception occured", the script stack ends at the `call`. Natives
returning a number, a string or nothing work there. It's the game's own binding, so `--env engine` and `--env code` run
the same code fine. To go on with a long job over frames use a generator, as vanilla does, and make its closures in a
plain function around it.

## What 3.0 lacks or does otherwise

From the two versions' `sqbaselib.cpp`, and met in the full `--env game` run (2026-11-12, -13):

- `push`, `append`, `extend`, `insert`, `resize`, `reverse`, `sort` and `clear` return null (3.2: the container): call
  them as statements, never use their value. `fn.acall([x].extend(vargv))` passes null.
- Tables have no `keys()`, `values()`, `filter()`, `map()`.
- An array's `map` and `apply` pass the function the value alone (3.2: the index and the array too, if it takes
  them): one requiring two parameters, `.map(@(b, i) ...)`, throws "wrong number of parameters". `filter` passes
  the index and the value in both.
- `reduce` takes no initial value, `tointeger` no base, `tolower`/`toupper` no range, `assert` no message; closures have no
  `getroot`/`setroot`.
- No `in` on a class, nor other 3.1+ syntax. A statement after an if-block on the same line
  (`if (c) { ... } return;`) doesn't compile.
- `local a = 3 * f(), b = a` leaves 3 in `a`, the product goes to `b` alone. So it is with any arithmetic or bitwise
  operator right before a plain copy in the same `local`; a copy declared on its own, `b = a + 1` or a variable
  between the two are fine.
- Ints are 32-bit: `0x7fffffff + 1` is negative, `0x100000000` doesn't compile, and code relying on wider ints (a
  hash, an RNG) gives other numbers than on 3.2.

A lambda reading the enclosing function's `vargv` works in both. `World.getRoster(id)` of a missing id raises in the
game (`engine_issues.md`).

## The lint

`lint.py` finds the above in the bytecode of the game's own compiler (`code/sq30`'s `sqdump`):

- what doesn't compile in 3.0;
- a sum and its copy in one `local`, this one in the source: the bytecode doesn't tell it from right code;
- the calls above that reach a builtin of a table or an array. It follows what each value is over the whole
  program, to a fixed point: literals (a table's own keys too, so an object's own `filter` isn't the builtin), `vargv`,
  globals and the fields of global tables, Squirrel classes (`extends`, members, the fields their own methods set; a
  `Field = null` declaration doesn't count, as a value a method is called on isn't null), game script templates
  (`inherit("scripts/...", {...})`, `::new("scripts/...")`, their `m` fields), what each function or method returns,
  engine objects (`natives.json`), locals set once, outer variables. A receiver of unknown kind (a parameter, a
  table with a delegate) goes unchecked;
- a closure reading a yielding test's locals where it may run after the yield.

Every run lints the tales and their includes first and prints `Linting tales ... OK`, or the findings and stops.
`--linter ignore` runs the tales anyway, `--linter skip` doesn't lint. `// lint: ok` on a line silences its findings.
`./lint.py FILE|DIR...` runs it alone (a mod's code too); `test_lint.py` checks it on `lint_cases.nut`.
