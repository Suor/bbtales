# History

Runner bugs found and fixed, and old measurements. Kept for the record; the README describes the runner as it is.

## Runner issues (found and fixed, 2026-11-11)

- Concurrent invocations deleted each other's run dirs (only the last 20 are kept). Now a run dir touched in the last
  hour is kept too (2026-11-12).
- `fresh=1` skipped the reload before the second test of a launch (`Reloaded` started at 1), so tests 1 and 2 shared
  the world. Now every test starts from the save, the first too (2026-11-13).
- An `// include:` file with the same basename as a tale of its launch overwrote it in the run dir: both are copied to
  `<run dir>/<basename>`. So that file's tests never registered. The `tale_` prefix of tale files keeps them apart from
  includes now.
- `t.days()` ran the world clock at normal speed after the first event. Showing one resets `LastWorldSpeedMult` to 1,
  and `world_state.onUpdate` holds the speed to it, while the virtual clock kept the wait's speed. So the wait ended
  with fewer days passed: 3 "days" at speed 4 advanced `World.getTime().Days` by 1. It now holds `LastWorldSpeedMult`
  too, and its frame budget is twice a day's frames at the speed (was below one day's).
- With the real page, the `fresh=1` reload and `t.load` ended before the load had run. The world loads only after the
  loading screen's fade-in (`onScreenShown`), so `!LoadingScreen.isVisible()` held at once. The test started on the
  old world, which the load then replaced (battles never began). Both now also wait for
  `World.State.m.CampaignToLoadFileName` to clear (2026-11-12).
- `t.shot` in `game` was taken after the test went on: session.sh grabs the display (`import`, ~0.9 s) once it reads
  the marker in log.html, while the game kept running. A shot in a launch's last test caught the quit's cleared scene,
  the HUD over a black map; one followed by `World.setVisible(false)` the same. The game now waits in `t.shot`
  till the PNG is in place (2026-11-22).

## Timings

Measured on suor-p1 (20 cores), serial runs, warm script cache (`~/.cache/bb-modern-engine`, ~230 MB):

| | |
| --- | --- |
| boot to main menu, frameworks + test files loaded | 0.2 s |
| new campaign (worldgen and the faction simulation) | 1.9 s (seed `bbtest-battle`), 3.9–4.2 s (seed `bbtest-nick`): depends on the seed |
| one world day | ~1600 frames, ~0.5 s |
| a battle (3 brothers vs bandit raiders) | 0.1–0.8 s |
| `examples/tale_battle.nut` (3 battles), whole launch | 3.3 s |
| `examples/` (3 launches in parallel, mod zips rebuilt) | 4.4 s |

More measurements, CPU and RAM: `RESOURCES.md`.
