#!/bin/bash
# One launch of the original game, headless: a KWin of its own on a virtual output (nothing on any screen)
# runs session.sh. Env as session.sh's.
# Exits when the game does; bwrap --die-with-parent kills only its child, so the runner kills the process group.
W="$(dirname "$BBGAME_OUT")"
# Watching a launch (--show): the game in a window on the user's display.
[ -n "$BBGAME_SHOW" ] && exec "$(dirname "$(readlink -f "$0")")/session.sh"
mkdir -p "$W/kwin"
# Silent unless BBGAME_SOUND: no sound devices or sound servers inside.
R="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
MUTE=(--tmpfs /dev/snd --tmpfs "$R/pulse" --ro-bind /dev/null "$R/pipewire-0" --ro-bind /dev/null "$R/pipewire-0-manager")
UNSET=(-u PULSE_SERVER -u PIPEWIRE_REMOTE)
[ -n "$BBGAME_SOUND" ] && MUTE=() UNSET=()
# Own bus, config and ksycoca, so it leaves the desktop's alone. The GPU: the runner's intel_gpu.sh around this.
# Own network namespace: X clients try a display's abstract socket first, which the private /tmp/.X11-unix doesn't hide,
# so `:0` inside would be the user's display.
exec bwrap --dev-bind / / --die-with-parent --unshare-net --tmpfs /tmp/.X11-unix \
    "${MUTE[@]}" \
    env -u DISPLAY -u WAYLAND_DISPLAY "${UNSET[@]}" KWIN_COMPOSE=O2 XDG_CONFIG_HOME="$W/kwin" KDESYCOCA="$W/kwin/ksycoca" \
    dbus-run-session kwin_wayland --virtual --no-lockscreen --socket "bbgame-$BBGAME_DISPLAY" \
    --width "${BBGAME_SIZE%x*}" --height "${BBGAME_SIZE#*x}" --exit-with-session "$(dirname "$(readlink -f "$0")")/session.sh" > "$BBGAME_OUT.kwin" 2>&1
