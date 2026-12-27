#!/bin/bash
# The KWin session (launch.sh): an Xwayland of its own, the original game in it under Proton.
# Env: BBGAME_PFX (compat data dir), BBGAME_INSTALL (the install mirror), BBGAME_OUT (output file),
# BBGAME_DISPLAY (an X display number free on this machine), BBGAME_SIZE (its WIDTHxHEIGHT); BBGAME_SHOW=1: on the user's own display instead.
# BBGAME_REALTIME=1: frames at the display's pace; BBGAME_SOUND=1: Wine's audio drivers on.
# BBGAME_APP: a script running the engine's windowed game (`--env app`) in place of the original.
P="$HOME/.local/share/Steam/steamapps/common/${BBGAME_PROTON:-Proton - Experimental}"
if [ -z "$BBGAME_SHOW" ]; then
    # No abstract socket: the host (the Steam client among others) must not reach this display.
    # The game draws into buffers it shares with Xwayland, unseen by Mesa's cache of read pixels:
    # with it a screenshot may be the one last taken of the same buffer.
    ST_DEBUG=noreadpixcache Xwayland ":$BBGAME_DISPLAY" -nolisten local \
        -geometry "$BBGAME_SIZE" -noreset > "$BBGAME_OUT.xwayland" 2>&1 &
    for _ in $(seq 100); do [ -e "/tmp/.X11-unix/X$BBGAME_DISPLAY" ] && break; sleep 0.05; done
    export DISPLAY=":$BBGAME_DISPLAY"
    unset XAUTHORITY
    [ -z "$BBTALES_NVIDIA" ] && export __GLX_VENDOR_LIBRARY_NAME=mesa __EGL_VENDOR_LIBRARY_FILENAMES=/usr/share/glvnd/egl_vendor.d/50_mesa.json
fi
# An X11 client, as the original: on Wayland the compositor paces its frames at the output's 60 Hz.
[ -n "$BBGAME_APP" ] && exec env -u WAYLAND_DISPLAY "$BBGAME_APP" > "$BBGAME_OUT" 2>&1
# BBTALES_NVIDIA=1: the game's OpenGL on the NVIDIA GPU (PRIME offload), KWin and Xwayland stay on Intel.
[ -n "$BBTALES_NVIDIA" ] && export __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia
export STEAM_COMPAT_DATA_PATH="$BBGAME_PFX"
export STEAM_COMPAT_CLIENT_INSTALL_PATH="$HOME/.local/share/Steam"
export SteamAppId=365360 SteamGameId=365360
# Frames uncapped: runner.nut keeps the virtual clock at 16 ms a frame. BBGAME_REALTIME=1: at the display's pace.
[ -z "$BBGAME_REALTIME" ] && export vblank_mode=0
[ -z "$BBGAME_SOUND" ] && export WINEDLLOVERRIDES="winepulse.drv=d;winealsa.drv=d;wineoss.drv=d"
# No gamepad accessibility helper: nothing reads this display.
export PROTON_USE_XALIA=0
export WINEDEBUG="${WINEDEBUG:--all}"
cd "$BBGAME_INSTALL/win32"
trap 'kill $(jobs -p) 2>/dev/null' EXIT
# A killed session runs no trap: the loop checks it's alive, and holds no lock the caller's fds carry.
[ -n "$BBGAME_SHOTS" ] && (i=0; while sleep "$BBGAME_SHOTS" && kill -0 $$ 2>/dev/null; do
    import -window root "$BBGAME_OUT.shot$((i++)).png"; done) 9>&- &
# t.shot: the runner logs `BBTALES_RUNNER SHOT <name>`, the display goes to <name>.png. log.html has no newlines.
[ -n "$BBGAME_LOG" ] && (tail -F -s 0.2 -n +1 --pid=$$ "$BBGAME_LOG" 2>/dev/null | python3 -c '
import os, re
buf = b""
while b := os.read(0, 65536):
    *rows, buf = (buf + b).split(b"<")
    for r in rows:
        if m := re.search(rb"BBTALES_RUNNER SHOT (\S+)", r):
            print(m[1].decode(), flush=True)' |
    while read -r name; do f="$BBGAME_SHOTS_DIR/$name.png"; import -window root "png:$f.part" && mv "$f.part" "$f"; done) 9>&- &
"$P/proton" waitforexitandrun "$BBGAME_INSTALL/win32/BattleBrothers.exe" > "$BBGAME_OUT" 2>&1
exit 0
