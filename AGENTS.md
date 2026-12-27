# AGENTS.md

## Writing tales

- A tale runs the real mods it checks against, named in `// mods:`, never a stub imitating one: the stub has only what
  its author knew of the mod, so bucket, load order and conditions go untested. A mod missing from the store goes into
  `mods/` with a line in `mods/VERSIONS.md`; our patched copy of one is named by its dir (`id@<path>`).
- A test-only mod next to a tale (`tales/mod_*`) may probe or drive the game, not stand in for another mod.

## Running tales

- A tale refused for a mod version missing from the store ("no such version in the store") is not
  rerun on the newest versions: get that exact version (GitHub, Nexus, Discord, local zips) and
  rerun. Only once it's nowhere to be found say so; never pass `*@latest` off as the pinned run.

## Differences between the engine and the original

Any suspected difference between the engine and the original, in bbtales too, is investigated to
the end, not worked around or left as a guess: probe the original until its behaviour is known,
vary the conditions to tell a rule from an accident of memory. A rule the engine follows, with a
probe and its golden. Only undefined behaviour may differ. What surprises goes into the engine's
`docs/vanilla_weirdness.md`, a deliberate difference also into its `docs/differences.md`.

## Terms

- In Russian, a tale (`tale_*.nut`, a file of scenario tests) is «сказ» (сказы, в сказе), not the calque «тейл».
