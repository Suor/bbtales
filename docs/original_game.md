# The original game under bbtales

How `--env game` runs a launch in the original Battle Brothers, how it's kept away from the user's game, and what it
measured.

## In short

The Steam install's game, on Linux under Proton, to check what the engine may get wrong: `--env engine,game` shows where
they diverge.

- Up to 4 launches at a time on the machine, one on Windows.
- No Steam client needed.
- Your saves and config aren't touched.

## Setup

Steamless unpacks the game's exe. Set it up once, under Wine with Wine Mono:

```sh
mkdir -p work/tools/steamless && cd work/tools/steamless
curl -LO https://github.com/atom0s/Steamless/releases/download/v3.1.0.5/Steamless.v3.1.0.5.-.by.atom0s.zip
unzip -d v3.1.0.5 Steamless.v3.1.0.5.-.by.atom0s.zip
cp v3.1.0.5/Plugins/{Steamless.API,SharpDisasm}.dll v3.1.0.5/  # Wine Mono looks for them beside the exe
WINEPREFIX=$PWD/pfx wineboot -u  # installs Wine Mono into the prefix
```

On Windows unpacking that zip into `work/tools/steamless/v3.1.0.5` is all.

## How bbtales runs the game

- The scenario files, `bbtales.nut`, the scripted player and the harness's autoplay are packed with `game/runner.nut`
  into the launch's `zzz_bbtales_runner.zip` (its `scripts/!mods_preload/` file).
- The runner does what the engine's `bbtales.rs` does, from inside the game. A real-time event every 1 ms runs one
  step a frame in every state. It is scheduled again when the game clears its events (a load, a battle's end).
- It loads the scripts at the main menu, starts the campaign through the menu, calls `::__Tales.tick()` every frame,
  and quits when the tests finish: a battle left running, the world state finished, then the main menu's own Quit. A
  game that doesn't quit within 20 s of the runner's `EXIT` row is killed (its log has every row by then).
- Frames run uncapped (`vblank_mode=0`, a few hundred a second). The runner keeps the game's virtual clock at 16 ms
  a frame (times the speed the scripts set), as the engine's. For that, the speeds `World.setSpeedMult` and
  `Time.setVirtualSpeed` get are multiplied by the frame rate over 62.5 (1–16), and the getters return the scripts' own.
  During the tests the virtual clock is also set every frame to what the engine's reads (`determinism.md`).
- So world days and battles take about the frames they take at 60 Hz, in a fraction of the time. Real-time things
  take fewer frames: `TimeUnit.Real` events, UI fades, the 4 s guard on loads (which the runner resets). A wait's frame
  budget therefore also lasts its frames' worth of real time at 60 Hz before it times out, up to 300 s (`MaxHold`): the
  turn bar's slides take a minute or two in a battle of many turns, and at a few hundred frames a second its 36000
  frames are over by then. The campaign's intro wait is in real time.
- Campaign launches use `--snapshot` by default. The first campaign launch with a key saves the campaign at its start,
  in the game's own format, keyed by the game's exe. Later ones load it from the main menu instead of generating the
  world, and run the first test on it without the `fresh` reload.
- The runner moves the page's request count past 57 at the main menu: the game sends that request empty replies,
  and a battle right after a snapshot's load hung on it (the engine's `docs/vanilla_weirdness.md`, W5).
- A launch takes a free place, `work/game/` or `work/game/2` to `4`, each with an install, a prefix and a lock file of
  its own (`GAME_PLACES`). When all are taken, by any bbtales on the machine, it waits. `-j N` runs up to 4 at once. On
  Windows there is one place.
- A new place takes the first one's `config.cfg` and `version.cfg`. The latter tells the version the game ran with mods
  before: at the first such start it stops on a message with an OK button.
- `game/launch.sh` starts a KWin of its own on a virtual output. `game/session.sh` starts an
  Xwayland in it and the game through Proton (`proton waitforexitandrun`). The game renders on the Intel GPU.
  `BBGAME_SHOTS=SECONDS` in the environment writes screenshots, `<run dir>/game_out.txt.shot<n>.png`.
- Results come from the game's `log.html`, turned into `events.log` as the engine writes it. The game writes the log
  in blocks and completes it when it quits: a launch killed on its timeout loses the rows since the last block.

## Isolation

- The install is `install/` of the place, `work/game/install/` say. `cursors/` is a symlink to the Steam install,
  `win32/` a dir of symlinks to its files but `BattleBrothers.exe`, unpacked by Steamless, and `steam_api.dll`, an
  emulator (below); `data/` holds symlinks to the shadow data dir's `.dat` files (no `data_014.dat`) and the launch's
  zips. The Steam install's `data/` and the zips there are never used.
- The Proton prefix is `pfx/` beside it (`STEAM_COMPAT_DATA_PATH`), so `log.html`, saves and `config.cfg` are in its
  own `Documents/Battle Brothers/`. Its `log.html` and `savegames/` are deleted before each launch and copied to the
  run dir's `logs/` and `saves/` after. The user's prefix, saves, config and log aren't touched.
- The display: the KWin and Xwayland are the launch's own, inside `bwrap` with a private `/tmp/.X11-unix`. The
  Xwayland has no abstract socket (`-nolisten local`), so nothing outside the launch can reach it.
- Steam: the Steam exe carries Steam's DRM wrapper (SteamStub, the `.bind` section). bbtales runs a copy with it removed
  by Steamless (`work/tools/steamless/`, Setup above), remade when the Steam exe's sha256 differs from
  `win32/BattleBrothers.exe.sha256`. The game itself quits right at start (`exit(0)`, 0x49c5f7 in the unpacked exe)
  when `SteamAPI_Init` fails or `SteamApps()->BIsSubscribedApp(365360)` is false. So its `steam_api.dll` is gbe_fork's
  emulator (`STEAM_EMU` in `bbtales.py`: the release's URL and sha256), with `steam_settings/`: the app id, the
  interface versions of the game's own `steam_api.dll` (it predates lookup by name), no networking, offline, and as
  owned the `dlcappid`s of `appmanifest_365360.acf`. Steam installs only the DLCs the account owns, and they are what
  the game asks about: `hasDLC(id)` in the scripts, and app 1361280 in the exe. The game imports only `SteamAPI_Init`,
  `SteamAPI_Shutdown`, `SteamApps` and `SteamUserStats`; the emulator keeps achievements and stats in the prefix's
  `AppData/Roaming/GSE Saves`. The exe also checks `steam_api.dll`'s size (`cmp eax,0x35050`, 0x499f1a; another size
  is `exit(0)`), so that `je` is made a `jmp` in the copy. The copy is remade when the emulator release changes
  (`win32/steam_api.dll.sha256`). Launches don't reach the user's Steam client, running or not: no "in game", no
  playtime. Before each launch bbtales still sets the prefix's `SteamExe` (`user.reg`) to a missing path: anything
  finding no Steam must not start one in the sandbox, as its GPU probe wakes the dGPU. After a launch `wineserver -k`
  ends what's left in the prefix.
- Silent unless `--sound`: `launch.sh` hides the sound devices and the user's PulseAudio/PipeWire sockets,
  `session.sh` disables Wine's audio drivers, the runner sets every volume to 0.
- `--show` runs the game in a window on your own display: no KWin or Xwayland. The runner moves your pointer to
  the window's centre once.
- Proton Experimental (`BBTALES_PROTON` to change). Proton 9.0's fullscreen hack deadlocks in its init on this
  Xwayland, which has no RandR providers.
- The cursor is put at the window's centre at the main menu: no mouse moves over the headless window, and the world's
  hover tooltip divides by its position.

## On Windows

The same copy of the install, run as it is, without Proton. What the prefix, KWin and `session.sh` do on Linux is done
from inside the game by `game/win32/bbtales.dll` (`bbtales.c`, built by the `code` env's gcc). The copy of the exe
imports it in place of `SHELL32.dll`, from which it takes two functions, `SHGetFolderPathA` and `ShellExecuteA`:

- My Documents is `work/game/docs/`: saves, `config.cfg` and `log.html` are there. The user's own can't be reached: the
  game exits if it isn't told the dir. The emulator keeps achievements in `win32/gse_saves/`.
- The game's windows are on a desktop of its own, not shown, unless `--show`. A process gets its desktop when it's
  created, so the first one runs the game again and waits for it.
- The first `config.cfg` is `game/win32/config.cfg`, always a window, as fullscreen changes the user's display mode, and
  without vsync, as frames are uncapped.
- Message boxes go to the run dir's `game_out.txt`, answered OK.
- `t.shot`: every frame is kept in a texture before it's swapped, the runner asks for it by the page's `openURL`.
- Silent by the runner's volumes alone.

## Timing

Frames are uncapped and the virtual clock is held to 16 ms a frame (above). So `t.frames(n)` is n frames
of game time, and battles run a few times faster than real time.
A turn still waits for the turn bar's slides on the page's real-time clock: `--speed` divides their durations
(through Modern Hooks' late JS), and a battle keeps ~4 s on real time (its end's `TimeUnit.Real` event, screens).

The bench battle (3 brothers vs bandit raiders, AI both sides) took 85–95 s of a launch, against 182–244 s at the old
real-time 60 Hz (CPU 2 and the E-cores, load 4–17). Menu and campaign launches didn't measurably change: ~10–20 s and
~30–45 s, the same noise both ways. A campaign from `--snapshot` loads in ~6 s against ~19 s of world generation
(E-cores, one pair). `RESOURCES.md`, "The original game", has the runs.

Set `sudo sysctl kernel.split_lock_mitigate=0` (SteamOS's default; persistent via a line in `/etc/sysctl.d/`). 32-bit
Mesa iris does `lock cmpxchg8b` that sometimes crosses a cache line, and with 1 the kernel sleeps the thread 10 ms per
such trap: the launch then runs at ~50 fps throughout. Such launches log `took a split_lock trap` in `journalctl -k`.

## All suites (2026-11-13)

`work/game/full/`: `run.sh` is one bbtales run per mod, `rerun.sh` the files fixed meanwhile, `merge.py` →
`statuses.json`/`skips.json`, `divergences.txt` against `--env engine` of the same tree.

561 tests: 458 pass, 98 fail, 5 skip, against the engine's 467/84/5 of 556. 20 tests differ, causes in the run's
report.

The `legends_bugs::KB4`/`N7` divergence of 2026-11-12 no longer shows. Legends' `event.legend_legendary_locations_check`
was queued after the `fresh=1` reload in the original, so `World.Events.fire()` refused.
