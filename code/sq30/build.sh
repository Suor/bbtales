#!/bin/sh
# Squirrel 3.0.5 as the original game's VM (its exe says 3.0.4, whose source is no longer published):
# a 32-bit build (32-bit ints and floats), loadfile decrypting the game's .cnut as the exe does.
#   build.sh <out dir>  ->  <out dir>/bin/sq, and bin/sqdump (dump.cpp) for lint.py
set -e
OUT=$(realpath -m "$1")
HERE=$(dirname "$(realpath "$0")")
URL=https://downloads.sourceforge.net/project/squirrel/squirrel3/squirrel%203.0.5%20stable/squirrel_3_0_5_stable.tar.gz
SHA=8f35ec36dfa567b9ff403d49fbb36e03237a517a36af61d37d539b253c70d79c

mkdir -p "$OUT"
cd "$OUT"
# Parallel launches build it once.
exec 9>.lock
flock 9
[ -x bin/sq ] && [ -x bin/sqdump ] && [ -z "$(find "$HERE" \( -name '*.patch' -o -name '*.cpp' -o -name build.sh \) -newer bin/sq)" ] && exit 0
echo building
[ -f src.tar.gz ] || curl -sSfL -o src.tar.gz "$URL"
echo "$SHA  src.tar.gz" | sha256sum -c --quiet
rm -rf SQUIRREL3 bin
tar xzf src.tar.gz
cd SQUIRREL3
patch -s -p1 < "$HERE/bb_cnut.patch"
# The message of a compile error outlives the compiler's frame, as in the game's 3.0.4.
patch -s -p1 < "$HERE/compiler_error.patch"
# `in` and `instanceof` bind as in the game's 3.0.4 compiler.
patch -s -p1 < "$HERE/in_precedence.patch"
# A tail call into codetest's stubs keeps the caller's frame, as a call of the exe's native.
patch -s -p1 < "$HERE/stub_tailcall.patch"
# gnu++98: the 2014 sources' `type` macro breaks newer standard headers.
CXX="g++ -std=gnu++98 -m32 -O3 -fno-exceptions -fno-rtti -fno-strict-aliasing -ffp-contract=off -w"
for d in squirrel sqstdlib; do
    (cd $d && $CXX -c *.cpp -I../include -I. && ar rc ../lib/lib$d.a *.o)
done
mkdir -p "$OUT/bin"
$CXX -o "$OUT/bin/sq.tmp" sq/sq.c -Iinclude -Llib -lsquirrel -lsqstdlib -lm
$CXX -o "$OUT/bin/sqdump" "$HERE/dump.cpp" -Iinclude -Isquirrel -Llib -lsquirrel -lsqstdlib -lm
mv "$OUT/bin/sq.tmp" "$OUT/bin/sq"
