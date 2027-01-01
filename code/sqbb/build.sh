#!/bin/sh
# sqbb: Squirrel's `sq` shell serving scripts from the game's .dat and the mods (vfs.layers), on either VM:
#   build.sh <out dir> 30 <sq30 dir>                                 sq30's 3.0.4, as the game's exe
#   build.sh <out dir> 32 <the engine's squirrel> <libsqbb_transcode.a>  the engine's 3.2 fork, built as the engine's
#  ->  <out dir>/sqbb
set -e
[ -d "$1" ] && [ -d "$3" ] || mkdir -p "$1" "$3"
OUT=$(cd "$1" && pwd)
VM=$2
SRC=$(cd "$3" && pwd)
HERE=$(cd "${0%/*}" && pwd)
URL=https://github.com/richgel999/miniz/releases/download/3.0.2/miniz-3.0.2.zip
SHA=ada38db0b703a56d3dd6d57bf84a9c5d664921d870d8fea4db153979fb5332c5

[ "$VM" = 30 ] && "$HERE/../sq30/build.sh" "$SRC"
[ "$OS" = Windows_NT ] && EXE=.exe
cd "$OUT"
fresh() {
    [ -x sqbb$EXE ] || return 1
    for f in "$HERE/sqbb.cpp" lib lib/* "$DEPS"; do [ "$f" -nt sqbb$EXE ] && return 1; done
    return 0
}
if [ "$VM" = 30 ]; then
    FLAGS="-m32 -O3"
    SQ=$SRC/SQUIRREL3
    LIB=$SQ/lib
    LIBS="-lsquirrel -lsqstdlib -lm"
    DEPS=$SQ/lib/libsquirrel.a
    [ "$EXE" ] && UTF8=$SQ/utf8.o
    fresh && exit 0
fi
exec 9>.lock
flock 9
if [ "$VM" != 30 ]; then
    # squirrel-sys's build.rs: CMake's release build (-O3) with SQUSEDOUBLE, so 64-bit ints and floats.
    FLAGS="-O3 -DSQUSEDOUBLE"
    SQ=$SRC
    LIB=lib
    LIBS="-lsqstdlib -lsquirrel $(realpath "$4") -lpthread -ldl -lm"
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
fresh && exit 0
echo building
[ -f miniz.zip ] || curl -sSfL -o miniz.zip "$URL"
echo "$SHA  miniz.zip" | sha256sum -c > /dev/null
"${PYTHON:-python3}" -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2], ["miniz.c", "miniz.h"])' miniz.zip miniz
FLAGS="$FLAGS -D_FILE_OFFSET_BITS=64 -D_TIME_BITS=64 -w"
# Entry times as the DOS fields read as UTC, as codetest.zip_time: miniz otherwise reads them as local time.
if [ "$EXE" ]; then TIMEGM=_mkgmtime; else TIMEGM=timegm; fi
gcc $FLAGS -Dmktime=$TIMEGM -c miniz/miniz.c -o miniz.o
g++ $FLAGS -std=gnu++11 -fno-exceptions -fno-rtti -fno-strict-aliasing -ffp-contract=off \
    -I"$SQ/include" -I"$SQ/sq" -Iminiz -o sqbb.tmp "$HERE/sqbb.cpp" miniz.o ${UTF8:+"$UTF8"} -L"$LIB" $LIBS $LDFLAGS
mv sqbb.tmp sqbb$EXE
