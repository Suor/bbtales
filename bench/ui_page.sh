#!/bin/bash
# The headless-Chromium variant (--env ui) against plain headless, A/B alternating run by run, each side pinned
# to the same CPUs (suor-p1: 0-11 = 6 P-cores with HT, 12-19 = E-cores): one-launch scenarios on one P-core
# (CPUs 2-3), suites on the P-cores (0-11). JSON lines (measure.py) to $OUT (default work/cef/bench.jsonl).
cd "$(dirname "$0")/.."
OUT=${OUT:-work/cef/bench.jsonl}
MODS=${BBTALES_MODS:-$HOME/projects/bbm/mods}
m() { local label=$1 cpus=$2; shift 2; bench/measure.py -n 1 --label "$label cpus=$cpus" -- taskset -c "$cpus" "$@" >> "$OUT"; }
for b in menu campaign battle; do
    for i in 1 2 3; do
        m "plain $b" 2-3 ./bbtales.py --no-cache bench/b_$b.nut
        m "page $b" 2-3 ./bbtales.py --no-cache --env ui bench/b_$b.nut
    done
done
for i in 1 2; do
    m "plain ff -j8" 0-11 ./bbtales.py --no-cache -j 8 $MODS/fun_facts/tales/tale_*.nut
    m "page ff -j8" 0-11 ./bbtales.py --no-cache --env ui -j 8 $MODS/fun_facts/tales/tale_*.nut
    m "page ff -j4" 0-11 ./bbtales.py --no-cache --env ui -j 4 $MODS/fun_facts/tales/tale_*.nut
    m "plain ap -j8" 0-11 ./bbtales.py --no-cache -j 8 $MODS/autopilot/tales/tale_*.nut
    m "page ap -j8" 0-11 ./bbtales.py --no-cache --env ui -j 8 $MODS/autopilot/tales/tale_*.nut
done
m "page ff -j16" 0-19 ./bbtales.py --no-cache --env ui -j 16 $MODS/fun_facts/tales/tale_*.nut
