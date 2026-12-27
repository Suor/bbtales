#!/bin/sh
# build.sh <out dir>  ->  <out dir>/bbtales.dll (bbtales.c), 32-bit as the game
set -e
SRC=$(cd "$(dirname "$0")" && pwd)/bbtales.c
cd "$1"
[ -f bbtales.dll ] && [ -z "$(find "$SRC" -newer bbtales.dll)" ] && exit 0
gcc -shared -O2 -s -w -o bbtales.tmp "$SRC" -Wl,--kill-at -lgdi32 -lopengl32 -lgdiplus
mv bbtales.tmp bbtales.dll
