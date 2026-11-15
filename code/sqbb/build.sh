#!/bin/sh
# sqbb: Squirrel's `sq` shell serving scripts from the game's .dat and the mods (vfs.layers), on either VM:
#   build.sh <out dir> 30 <sq30 dir>                                 sq30's 3.0.5, as the game's exe
#   build.sh <out dir> 32 <the engine's squirrel> <libsqbb_transcode.a>  the engine's 3.2 fork, built as the engine's
#  ->  <out dir>/sqbb
set -e
OUT=$(realpath -m "$1")
VM=$2
SRC=$(realpath -m "$3")
HERE=$(dirname "$(realpath "$0")")
URL=https://github.com/richgel999/miniz/releases/download/3.0.2/miniz-3.0.2.zip
SHA=ada38db0b703a56d3dd6d57bf84a9c5d664921d870d8fea4db153979fb5332c5

[ "$VM" = 30 ] && "$HERE/../sq30/build.sh" "$SRC"
mkdir -p "$OUT"
cd "$OUT"
exec 9>.lock
flock 9
if [ "$VM" = 30 ]; then
    FLAGS="-m32 -O2"
    SQ=$SRC/SQUIRREL3
    INC="-I$SQ/include -I$SQ/sq"
    LIBS="-L$SQ/lib -lsquirrel -lsqstdlib -lm"
    DEPS=$SQ/lib/libsquirrel.a
else
    # squirrel-sys's build.rs: CMake's release build (-O3) with SQUSEDOUBLE, so 64-bit ints and floats.
    FLAGS="-O3 -DSQUSEDOUBLE"
    INC="-I$SRC/include -I$SRC/sq"
    LIBS="-Llib -lsqstdlib -lsquirrel $(realpath "$4") -lpthread -ldl -lm"
    DEPS=$4
    if [ ! -f lib/libsqstdlib.a ] || [ -n "$(find "$SRC/include" "$SRC/squirrel" "$SRC/sqstdlib" -newer lib/libsqstdlib.a | head -1)" ]; then
        echo building
        rm -rf lib obj && mkdir -p lib obj/squirrel obj/sqstdlib
        for d in squirrel sqstdlib; do
            for f in "$SRC/$d"/*.cpp; do
                g++ -std=c++11 $FLAGS -fno-rtti -fno-exceptions -fno-strict-aliasing -ffp-contract=off -w \
                    -I"$SRC/include" -c "$f" -o "obj/$d/$(basename "$f" .cpp).o" &
            done
            wait
            ar rc lib/lib$d.a obj/$d/*.o
        done
    fi
fi
[ -x sqbb ] && [ -z "$(find "$HERE/sqbb.cpp" lib $DEPS -newer sqbb 2>/dev/null | head -1)" ] && exit 0
echo building
[ -f miniz.zip ] || curl -sSfL -o miniz.zip "$URL"
echo "$SHA  miniz.zip" | sha256sum -c --quiet
python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2], ["miniz.c", "miniz.h"])' miniz.zip miniz
FLAGS="$FLAGS -D_FILE_OFFSET_BITS=64 -D_TIME_BITS=64 -w"
# Entry times as the DOS fields read as UTC, as codetest.zip_time: miniz otherwise reads them as local time.
gcc $FLAGS -Dmktime=timegm -c miniz/miniz.c -o miniz.o
g++ $FLAGS -std=gnu++11 -fno-exceptions -fno-rtti -fno-strict-aliasing -ffp-contract=off \
    $INC -Iminiz -o sqbb.tmp "$HERE/sqbb.cpp" miniz.o $LIBS
mv sqbb.tmp sqbb
