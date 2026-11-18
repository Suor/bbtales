#!/bin/sh
# Squirrel 3.0.4 as the original game's VM (its exe says so; SourceForge has only 3.0.5 now, infosia's import has it):
# a 32-bit build (32-bit ints and floats), loadfile decrypting the game's .cnut as the exe does.
#   build.sh <out dir>  ->  <out dir>/bin/sq, and bin/sqdump (dump.cpp) for lint.py
set -e
OUT=$(realpath -m "$1")
HERE=$(dirname "$(realpath "$0")")
URL=https://github.com/infosia/squirrel3/archive/38047dc55808e1862dfc4656f1330f9ab3ca47c7.tar.gz
SHA=ee6cd1b329a9670c0d366462627d9517943894ade877f89e946fc56633957080

mkdir -p "$OUT"
cd "$OUT"
# Parallel launches build it once.
exec 9>.lock
flock 9
[ -x bin/sq ] && [ -x bin/sqdump ] && [ -z "$(find "$HERE" \( -name '*.patch' -o -name '*.cpp' -o -name build.sh \) -newer bin/sq)" ] && exit 0
echo building
[ -f sq304.tar.gz ] || curl -sSfL -o sq304.tar.gz "$URL"
echo "$SHA  sq304.tar.gz" | sha256sum -c --quiet
rm -rf SQUIRREL3 bin
mkdir SQUIRREL3
tar xzf sq304.tar.gz -C SQUIRREL3 --strip-components=1
cd SQUIRREL3
mkdir -p lib
patch -s -p1 < "$HERE/bb_cnut.patch"
# A tail call into codetest's stubs keeps the caller's frame, as a call of the exe's native.
patch -s -p1 < "$HERE/stub_tailcall.patch"
# gnu++98: the 3.0 sources' `type` macro breaks newer standard headers.
CXX="g++ -std=gnu++98 -m32 -O3 -fno-exceptions -fno-rtti -fno-strict-aliasing -ffp-contract=off -w"
for d in squirrel sqstdlib; do
    (cd $d && $CXX -c *.cpp -I../include -I. && ar rc ../lib/lib$d.a *.o)
done
mkdir -p "$OUT/bin"
$CXX -o "$OUT/bin/sq.tmp" sq/sq.c -Iinclude -Llib -lsquirrel -lsqstdlib -lm
$CXX -o "$OUT/bin/sqdump" "$HERE/dump.cpp" -Iinclude -Isquirrel -Llib -lsquirrel -lsqstdlib -lm
mv "$OUT/bin/sq.tmp" "$OUT/bin/sq"
