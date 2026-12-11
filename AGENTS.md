# AGENTS.md

## Terms

- In Russian, a tale (`tale_*.nut`, a file of scenario tests) is «сказ» (сказы, в сказе), not the calque «тейл».

## Writing tales

- A tale runs the real mods it checks against, named in `// mods:`, never a stub imitating one: the stub has only what
  its author knew of the mod, so bucket, load order and conditions go untested. A mod missing from the store goes into
  `mods/` with a line in `mods/VERSIONS.md`; our patched copy of one is named by its dir (`id@<path>`).
- A test-only mod next to a tale (`tales/mod_*`) may probe or drive the game, not stand in for another mod.
