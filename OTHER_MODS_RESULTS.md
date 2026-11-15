# Scenario tests of the other mods — results (2026-11-12)

Headless game-scenario suites for hackflow's mods besides nicknames, fun_facts and autopilot, on
modern-bb-engine through this runner (vanilla 1.5.2 + Modern Hooks 0.6.0 + MSU 1.8.0 + stdlib,
hackflow's mod_hooks shim; Reforged 0.8.18 where the mod claims compatibility). Each mod's suite
is `~/projects/bbm/mods/<mod>/tales/` with its `README.md` and, where something was found,
`FOUND_BUGS.md`. Known-bug ids follow the mod's `KNOWN_BUGS.md` (`CA-KB1` = camps_and_artifacts'
#1); new bugs are `CA1`, `IW1`, …. A bug test fails while the bug is open.

```bash
cd ~/projects/bbm/mods
bbtales -j 12 {AC,background_perks,bro_studio,camps_and_artifacts,challenges,cheap_meat,druid,elite_few,events_delayed_fix,fixes,fix_reforged,hackflows_perks,heal_repair_fix,immortal_warriors,mod_beast_loot,more_blood,necro,perma,random_perk,renamer,retinue_ups,standout_enemies,stupid_game,translations,useful}/tales/tale_*.nut
```

All 26 mods: 247 tests in 83 launches on suor-p1 (`-j 12`, packed; 236 in 78, 51 s wall, before the Discord deep search tests `*/tales/tale_discord_bugs*.nut`). Every
failure is a bug test (plus one control by design and the fix_reforged launch that can't boot).
Packed and `--isolate` give the same statuses for every bug test. `nicknames` (47/11) and
`fun_facts` (51/16) suites unchanged after the runner README edits.

## Per mod

Which known bugs reproduce: each mod's `KNOWN_BUGS.md`, "Repro status".

| Mod | Tests | Pass | Fail | Bugs (fail now) |
| --- | --- | --- | --- | --- |
| camps_and_artifacts | 24 | 18 | 6 | CA-KB1, CA-KB3, CA-KB6, CA-KB8 |
| retinue_ups | 14 | 11 | 3 | RU-KB1, RU1, RU2 |
| elite_few | 18 | 13 | 5 | EF-KB1 (stub), EF-KB2, EF-KB3 (partly), EF1, + 1 control |
| bro_studio | 17 | 16 | 1 | BS1 (stdlib) |
| necro | 14 | 10 | 4 | NE-KB1, NE-KB2, NE1, NE2 |
| hackflows_perks | 12 | 10 | 2 | HP-KB2, HP1 |
| AC | 11 | 9 | 2 | AC-KB1 (2 tests) |
| druid | 10 | 10 | 0 | — |
| perma | 9 | 9 | 0 | — |
| fix_reforged | 0 | – | boot | FR1 |
| immortal_warriors | 20 | 18 | 2 | IW1, IW2 |
| standout_enemies | 6 | 4 | 2 | SE-KB1, SE-KB2 |
| useful | 7 | 7 | 0 | — |
| background_perks | 21 | 21 | 0 | — |
| fixes | 6 | 5 | 1 | FX1 |
| more_blood | 4 | 3 | 1 | MB1 |
| translations | 4 | 3 | 1 | TR1 |
| challenges | 10 | 10 | 0 | — |
| mod_beast_loot | 4 | 4 | 0 | — |
| cheap_meat | 4 | 4 | 0 | — |
| heal_repair_fix | 10 | 10 | 0 | — (README outdated, repair half a no-op on 1.5.2) |
| events_delayed_fix | 4 | 4 | 0 | — |
| renamer | 3 | 3 | 0 | — |
| stupid_game | 6 | 6 | 0 | — |
| random_perk | 2 | 2 | 0 | — (JS-only, smoke) |

Every mod has a `smoke.nut` (boot, mod registered, an AI battle won, 2 days, save/load); the 12
claiming Reforged compatibility also `smoke_reforged.nut`, each a `::BBTales.smokeTests` call (runner README).
All pass except fix_reforged's.

## Bugs found (new) and reproduced (known), by severity

High
1. **FR1** fix_reforged doesn't boot with Reforged 0.8.x: `the index 'PerkTreeMultipliers' does
   not exist` (`fix_reforged/scripts/!mods_preload/mod_fix_reforged.nut:15`; the field is gone since
   Reforged 0.6.2→0.8). Unreleased mod.

Medium
2. **IW1** Immortal Warriors counts kills/battles of earlier lives again on every rebirth (5+3 kills → 13).
3. **SE-KB1** Standout Enemies: hair/beard stay at a tenth of their color after the curse, head/body
   lose their tint (`setBrightness` is destructive; the look isn't saved).
4. **SE-KB2** Standout Enemies: a resisted curse throws `the index 'actor' does not exist`.
5. **CA-KB1** C&A: the Reforged artifact fencing sword (−25% head) breaks MSU's serialization emulator, users' error verbatim.
6. **CA-KB6** C&A: artifact shields under Reforged 50–72 durability vs 300 for named ones.
   **CA-KB3** C&A: after an arena fight four C&A locations build the arena floor (vanilla's shallow clone of
   `LocationTemplate` in `arena_contract`; those four never set `Template[0]`).
7. **RU-KB1** Retinue Promotions: loading an older save keeps the promoted follower object (cost 10500, effects).
8. **RU2** a demoted follower promoted again gets the flag but no cost/effects (`ru_base` left behind; root of RU-KB1).
9. **EF-KB1** Elite Few's `setScreen` wrapper hides `processInput` from Hardened's caller check (reproduced with a stub of Hardened's hook).
10. **EF-KB2** an exception in an event screen leaves `inEventOrContract` on: later recruits become masters.
11. **NE-KB1** Possess accepts enemy zombies; **NE-KB2** Mind Meld skips stackable perks (vanilla
    `getAllSkillsOfType` skips hidden skills, and they hide at 0 stacks).
12. **AC-KB1** every tamed companion has Reach 0 under Reforged (and misses the Nachzehrer's Reach growth).
13. **BS1** Bro Studio "Add good traits" off still adds them: `std.Player.addTraits` (stdlib) ignores `_opts.good`.
14. **FX1** Hackflow's Fixes under Reforged without Adam's mod_hooks: `mods_hookDescendants` missing, shield fix not applied.

Low
15. **IW2** Immortal Warriors' talent boost keeps old level-up rows for a bro who already levelled (`immortal_extraALUV` goes negative).
16. **EF1** Elite Few's master bonus to party strength doubles after a load (mod_hooks fires the `hookNewObject` twice for a loaded party).
17. **EF-KB3** MSU's dummy player gets `trait.master` under Reforged (no endless loading seen).
18. **RU1** ctrl-click on an empty retinue slot throws (`getID` before the null check).
19. **NE1** Necromastery and `pg.necro` share an icon: MSU error at every Reforged boot; **NE2** Possess shows its disabled icon.
20. **HP-KB2** Sato's Lone Wolf text lost (Sato patches `Perks[4][2]`, this mod shifts row 4); **HP1** Full Force targets `pg.rf_large`, absent in Reforged 0.8.18.
21. **CA-KB8** freezing ammo tooltips promise freezing, the hit chills.
22. **MB1** More Blood overwrites `::EventsFix` (copy-paste of the global name).
23. **TR1** price lines with nothing after "%" stay English (Rosetta's trailing `line` can't match empty at the end; unconfirmed that the mod prints such a line).

## Engine divergences and runner notes

In the runner README: "Writing scenarios: pitfalls" and "Engine issues".

## Not tested, and why

- UI/JS: random_perk entirely, perk trees and level-up screens, C&A camp tooltips on the map (#5),
  Challenges' loot choice and No Tryout/No Firing, Immortal Warriors' level-up changes.
- Legends-only reports (C&A #4 #7, Elite Few #4 #5, Background Perks #3, Challenges, Immortal
  Warriors #1 on Legends' Lone Wolf, Bro Studio Legends): no Legends build here.
- Hardened (C&A #2, Elite Few #1 for real, AC #2, Bro Studio #2): Hardened 1.18.3 needs Reforged
  ≥ 0.9.0 + Dynamic Spawns, only 0.8.18 is installed.
- mod_vap: no longer supported (superseded by Bro Studio); its suite (7 tests, all passing, counted in the totals
  above) was removed on 2026-11-13.
- Game restart between save and load (Retinue #2), long-play statistics (events_delayed_fix timing),
  the other six mods the translations cover.

## Reforged 0.9.3 re-run (2026-11-12)

The 27 scenario files whose header names Reforged 0.8.18 (12 mods' `smoke_reforged.nut` and `reforged*.nut`, plus
autopilot's, fun_facts', nicknames' `reforged_bp.nut`, C&A's `discord_bugs_crock_pot.nut`), run unchanged on
the newest stack (`mods/VERSIONS.md`): Modern Hooks 0.7.0 + MSU 1.9.0, Reforged 0.9.3 with its frameworks, Crock Pot
0.10.6 for 0.8.0, Black Pyramid 1.4.4 for 0.4. With today's CLI (README, "Mods"):

```bash
./bbtales.py -r mod_reforged==0.9.3 -r mod_modular_vanilla -r mod_crock_pot==0.10.6 -r mod_black_pyramid==1.4.4 <those files>
```

61 tests either way; non-passing 12 on 0.8.18 → 11 on 0.9.3, plus fix_reforged's boot failure (FR1) on both.

| Test | 0.8.18 | 0.9.3 |
| --- | --- | --- |
| `nicknames reforged_bp::N5: starting brothers' titles are distinct` | FAIL (`the Conscript` twice) | PASS (also Black Pyramid 0.4 → 1.4.4: another roster; not evidence of a fix) |
| every `smoke_reforged` (12 mods) | PASS (fix_reforged: boot) | same |
| CA-KB1 ×2, CA-KB6 (50/60/72 vs 300), NE1, NE2, AC-KB1, AC-KB2, EF-KB3, FX1, autopilot KB3, HP1 (`pg.rf_large` still absent) | FAIL | FAIL, same asserts |

So every bug reproduced on Reforged 0.8.18 is still there on 0.9.3 and nothing new broke.

## Known bugs with the real third-party mods (2026-11-12)

The reports skipped before as needing Legends / Hardened / SSU / newer Reforged, now on the real mods
(`mods/VERSIONS.md`): new files `<mod>/tales/tale_{legends,hardened,cr218,legacy}*.nut` (details in each mod's
`FOUND_BUGS.md`, repro lines in its `KNOWN_BUGS.md`, "Repro status (Discord section)"). Added tests only;
the counts above are unchanged.

| Mod | New tests | Pass | Fail | Bugs (fail now) |
| --- | --- | --- | --- | --- |
| camps_and_artifacts | 6 | 4 | 2 | CA-KB16 ×2 |
| elite_few | 12 (2 controls) | 8 | 4 | EF-KB1 ×2 (real Hardened), EF-KB10, EF2 |
| AC | 1 | 0 | 1 | AC-KB2 |
| bro_studio | 4 | 4 | 0 | — |
| retinue_ups | 3 | 1 | 2 | RU-KB2 (Legends), RU-L1 |
| immortal_warriors | 4 | 2 | 2 | IW-KB1 ×2 (Legends) |
| background_perks | 7 | 3 | 4 | BP-KB4 ×2, BP-L1 ×2 |
| challenges | 3 | 2 | 1 | CH-L1 |
| useful | 1 | 1 | 0 | — |
| perma | 4 | 4 | 0 | — |
| necro | 1 | 1 | 0 | — |

New bugs: **EF2** (medium) Clever Recruiter 2.1.8 runs `buildAttributes` twice per recruit (first with rolls pinned to
max), so Elite Few rolls and adds the master trait twice (vanilla; on Legends the hooks wrap in another order);
**BP-L1** (medium, Legends) ~4 in 100 recruits throw `the index 'Const' does not exist`: without Dynamic Perks the mod
rolls perks Legends doesn't define; **RU-L1**, **CH-L1** (low, Legends) Legends' own `setFollower` /
`getFollowersForUI` hide the mods' hooks.

A third-party error seen once in 5 runs of `hardened_cp_bugs_ca.nut` (Reforged 0.9.3 + Hardened + Crock Pot 0.10.6):
`the index 'spawnUnit' does not exist` at `mod_dynamic_spawns/classes/spawnable.nut:140` (`chooseSpawn()` returned
null) ← Hardened's `Party.spawn` ← Crock Pot's `despawn_order` hook refilling a location, in the world AI's think.
It stops the launch here (`FRAME FAILURE`, runner README); the original would log it and go on. Not C&A's; it depends
on the engine's unseeded randomness, so the test passes on a re-run.

## Black Pyramid 0.4: its saves don't load from the main menu (2026-11-12)

Nicknames' `reforged_bp.nut` launch (Reforged 0.8.18 + Black Pyramid 0.4) fails under `--snapshot`:
`item_container.onDeserialize` → `parameter 1 has an invalid type 'null'` (`::new(IO.scriptFilenameByHash(...))` of a
hash no script has: the stream is shifted). A real bug of Black Pyramid 0.4, not of nicknames, the engine or the runner.

- Cause: `mod_elemental/hooks/item_serialize.nut` (Elemental Reforged, bundled in BP 0.4) writes a presence bool after
  every item, but reads it only when `World.Flags` holds its marker `Elem_ItemSerVer2`, assuming the flags load before
  the items. The rosters' units (and their items) load before `world_state.onDeserialize` restores `World.Flags` (the
  original's order, which the engine follows: `squirrel-bb/src/native/save/mod.rs`, probed against the original). A
  load in the running campaign still has the marker in memory and works; a load from the main menu (after starting the
  game or quitting to the menu) has a new, empty `World.Flags`: the first item's bool stays unread, and the next
  item's slot and class hash are read one byte off.
- A player hits it: Discord, BB Reforged #technical-help, message 1545767305911210085 (2026-09-05, "Game crashes
  immediately when loading any save; saves can be created but not loaded"), BP 0.4 in the original game: the same
  stack (`item_container.nut:1055`, `slotType = 0, i = 1`, `Failed to create new instance from "(null : 0x00000000)"`),
  after a return to the main menu (`service/data/logs/Reforged/1545767305911210085/log.html`).
- Without nicknames: the same (`thirdparty/bp_load.nut`, removed 2026-11-13: BP's bug, fixed in 1.x). Black Pyramid 1.4.4 + Reforged 0.9.3 (`bp_load_144.nut`): both
  loads pass, its `item_serialize.nut` reads the bool always ("symmetric with the writer").
- Repro: `./bbtales.py thirdparty/tale_bp_load_144.nut`: "load as from the main menu" swaps in new empty flags
  before `t.load` (as a new `world_state` has); 1.4.4 PASS, BP 0.4 (the removed `bp_load.nut`) gave ERROR.
  The real main-menu path: `--snapshot` (after a `--snapshot -k running` run made the snapshot) fails the BP 0.4 launch
  at its start with the same error, and runs the 1.4.4 one.
- The code approach (`code/`) can't tell: Reforged 0.8.18 boots there with 21 errors and its in-campaign
  load already fails (`RF_LastVisitSituations` in Reforged's `contract_manager` hook), and saves don't outlive a test.

## NgGH with Legends 19.4 (2026-11-15)

`thirdparty/tale_smoke_nggh.nut` on NgGH 3.0.0-beta.90 (the newest release, 2026-02-25) + Legends 19.4.23 was a
launch error in both envs. Not the harness: beta.90's release notes target Legends 19.2.47, which needs vanilla
< 1.5.2; on 19.4 `mod_nggh/config/config.nut:961` throws on `::Legends.Perk.LegendFavouredEnemyGhoul` and skips the
rest of the file, so `::Const.Items.NotForHumanArmorList` (line 1205) never exists and NgGH's `human.nut` hook throws
inside `startNewCampaign`. Upstream has no release for 19.3+; mnshdw (a Legends contributor) keeps a fork, branch
`fork` (https://github.com/mnshdw/NgGH-Magic-Origins-Mod/tree/fork, PRs
https://github.com/NgGH707/NgGH-Magic-Origins-Mod/pull/22 and https://github.com/NgGH707/NgGH-Magic-Origins-Mod/pull/24),
with exactly these fixes (BanditVeteran → BanditMarauder, nine lives, serpent hook). The tale now runs it
(`mod_nggh_magic_concept[mnshdw]==3.0.0-beta.90`, `mods/VERSIONS.md`): 2 of 2 pass in `engine` and `game`, no
script errors in the log.

## Known bugs of mods without a file

Collected 2026-11-11, Discord deep search 2026-11-12; sources and link formats as in any `mods/<mod>/tales/KNOWN_BUGS.md`.

### mod_vap

Nexus 648, dead. Game freezes at "run them down / it's over" when enemies flee: Nexus bug https://www.nexusmods.com/battlebrothers/mods/648?tab=bugs&issue_id=710967 (1.8, no log); 2.1 vanished from MSU settings: Nexus https://www.nexusmods.com/battlebrothers/mods/648?tab=posts&jump_to_comment=133098317. Unclear, superseded by Bro Studio.

- Repro status (headless, 2026-11-12): reports untestable (Legends / UI).
- Discord deep search: nothing new. Skipped: hackflow's own 2023 report that `!mod_vap` in a `mods_queue` string
  fails under Modern Hooks — a Modern Hooks issue.

### No known bugs

cheap_meat, heal_repair_fix (item-loss reports were vanilla), more_blood (only a duplicate install), renamer, events_delayed_fix
(the `mod_events_delayed_fix.nut : 22/64` frames in Legends logs come from Legends' own bundled copy `events_delayed_fix_legends`),
fixes, fix_reforged, random_perk, stupid_game, translations.

- Repro status (headless, 2026-11-12): smoke + core tests; new: FX1 (fixes, Reforged without mod_hooks),
  MB1 (more_blood clobbers `::EventsFix`), TR1 (translations), FR1 (fix_reforged doesn't boot on Reforged 0.8.x).
- Discord deep search: nothing new for events_delayed_fix, fixes, fix_reforged, heal_repair_fix, more_blood,
  random_perk, renamer, translations, cheap_meat. Skipped:
  - heal_repair_fix: Legends 16.4.3 save crash after 50 days (2023-11-20) — 6-month-old Legends + 2-year-old PTR, log has no script errors (`discord_logs/legends_1176098222758965248_log.html`).
  - events_delayed_fix: Reforged devs say it is redundant since vanilla 1.5.1.4 (Darxo https://discord.com/channels/1006908336991645757/1283857645492502549/1353632468250656778, Lord Midas …/1300271663744680026/1381215793768960043) — consider marking it obsolete on Nexus; not a bug.

### XBE / Rosetta (not in `mods/`, one line each)

- XBE `gardener_provides_mysterious_herbs_event` broke (Reforged, 2025-05-08); fixed in battle-brothers-xbe `943ed66`:
  https://discord.com/channels/1006908336991645757/1369635691516137514/1370231422480027660.
- XBE falconer bug, test build `mod_backgrounds_and_events_0.7_FIX1.zip`:
  https://discord.com/channels/1006908336991645757/1299045289574928396/1373917190939476028 (2025-05-19).
- XBE event `candidates_town_watchman` error, likely an old version (Darxo, 2025-05-12):
  https://discord.com/channels/1006908336991645757/1371424395486040124/1371430987841671240.
- Rosetta: Russian translation changing `m.Categories` broke MSU `isWeaponType()` (Weapon Master, Sanguinary); fix
  shipped in Rosetta: https://discord.com/channels/1006908336991645757/1323598180885073973/1326000474238746726 (2025-01-07).
