#!/bin/bash
# The comparable resource matrix (RESOURCES.md, "Comparable matrix"): the same workloads in every way that runs them,
# ways alternating run by run. suor-p1: CPUs 0-11 = 6 P-cores with HT, 12-19 = E-cores (kept free for others).
# One launch and -j 1 suites on one P-core (CPUs 2-3: the UI ways are several processes), -j 8 suites on 0-11.
# NO_MOCKS, NO_SINGLE, NO_SUITES leave parts out; BBTALES_WAYS picks the bbtales ways, ROUNDS the rounds.
# JSON lines (measure.py) to $OUT, each run's bbtales output to $LOGS/<label>.<round>.log.
cd "$(dirname "$0")/.."
OUT=${OUT:-work/matrix/bench.jsonl}
LOGS=${LOGS:-work/matrix/logs}
mkdir -p "$LOGS"
MODS=${BBTALES_MODS:-$HOME/projects/bbm/mods}
NICK=$(ls $MODS/nicknames/tales/tale_*.nut)
FF=$(ls $MODS/fun_facts/tales/tale_*.nut)
declare -A WAY=([code]="--env code" [engine]="--env engine" [ui]="--env ui" [jsdom]="--env jsdom")
m() {  # label cpus cmd...: one measured run, its output kept
    local label=$1 cpus=$2; shift 2
    local log="$LOGS/${label// /_}.$ROUND.log"
    bench/measure.py -n 1 --label "$label" -- \
        taskset -c "$cpus" sh -c '"$@" > "$0" 2>&1' "$log" "$@" >> "$OUT"
    # bbtales prunes old run dirs: keep the statuses
    local dir=$(sed -n 's/.*; runs in //p' "$log")
    [ -n "$dir" ] && cp "$dir/statuses.json" "${log%.log}.statuses.json"
}
for ROUND in ${ROUNDS:-1 2 3}; do
    if [ -z "$NO_SINGLE" ]; then
        for b in menu campaign saveload battle; do
            for w in ${BBTALES_WAYS:-code engine ui jsdom}; do m "$w $b" 2-3 ./bbtales.py ${WAY[$w]} bench/b_$b.nut; done
        done
        if [ -z "$NO_MOCKS" ]; then
            m "mocks nick" 2-3 make -C $MODS/nicknames test
        fi
    fi
    [ -n "$NO_SUITES" ] && continue
    for j in 1 8; do
        cpus=$([ $j = 1 ] && echo 2-3 || echo 0-11)
        for s in nick ff; do
            files=$([ $s = nick ] && echo "$NICK" || echo "$FF")
            for w in ${BBTALES_WAYS:-code engine ui jsdom}; do m "$w $s -j$j" $cpus ./bbtales.py ${WAY[$w]} -j $j --timeout 900 $files; done
        done
    done
done
