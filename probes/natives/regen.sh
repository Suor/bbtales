#!/bin/bash
# Regenerates ../../natives.json: the probes in the original game and in modern-bb-engine, then natives_json.py over
# both runs. Extra args go to natives_json.py. A test erroring ("writes last" tears the world down) doesn't stop it.
set -u
cd "$(dirname "$0")/../.."
P=probes/natives
run() {
    # bbtales.py's last line: "runs in <dir>"
    nice -n 10 ./bbtales.py "$@" | tee >(cat >&2) | tail -1 | sed -n 's/^runs in //p'
}
game=$(run --env game $P/natives.nut $P/natives_writes.nut $P/natives_sound.nut)
engine=$(run --env engine $P/natives.nut $P/natives_writes.nut $P/natives_sound.nut)
[ -n "$game" ] && [ -n "$engine" ] || { echo "regen.sh: a run dir is missing" >&2; exit 1; }
$P/natives_json.py "$game" --engine "$engine" "$@"
