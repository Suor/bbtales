#!/bin/sh
# Squirrel 3.0.4 as the original game's VM (its exe says so; SourceForge has only 3.0.5 now, infosia's import has it):
# a 32-bit build (32-bit ints and floats), loadfile decrypting the game's .cnut as the exe does.
#   build.sh <out dir>  ->  <out dir>/bin/sq, and bin/sqdump (dump.cpp) for lint.py
set -e
[ -d "$1" ] || mkdir -p "$1"
OUT=$(cd "$1" && pwd)
HERE=$(cd "${0%/*}" && pwd)
URL=https://github.com/infosia/squirrel3/archive/38047dc55808e1862dfc4656f1330f9ab3ca47c7.tar.gz
SHA=ee6cd1b329a9670c0d366462627d9517943894ade877f89e946fc56633957080

[ "$OS" = Windows_NT ] && EXE=.exe
cd "$OUT"
# In the shell alone: each run asks it.
fresh() {
    [ -x bin/sq$EXE ] && [ -x bin/sqdump$EXE ] || return 1
    for f in "$HERE"/*.patch "$HERE"/*.cpp "$HERE/build.sh"; do [ "$f" -nt bin/sq$EXE ] && return 1; done
    return 0
}
fresh && exit 0
# Parallel launches build it once.
exec 9>.lock
flock 9
fresh && exit 0
echo building
[ -f sq304.tar.gz ] || curl -sSfL -o sq304.tar.gz "$URL"
echo "$SHA  sq304.tar.gz" | sha256sum -c > /dev/null
rm -rf SQUIRREL3 bin
mkdir SQUIRREL3
tar xzf sq304.tar.gz -C SQUIRREL3 --strip-components=1
cd SQUIRREL3
mkdir -p lib
patch -p1 < "$HERE/bb_cnut.patch" > /dev/null
# A tail call into codetest's stubs keeps the caller's frame, as a call of the exe's native.
patch -p1 < "$HERE/stub_tailcall.patch" > /dev/null
# gnu++98: the 3.0 sources' `type` macro breaks newer standard headers.
CXX="g++ -std=gnu++98 -m32 -O3 -fno-exceptions -fno-rtti -fno-strict-aliasing -ffp-contract=off -w"
for d in squirrel sqstdlib; do
    (cd $d && $CXX -c *.cpp -I../include -I. && ar rc ../lib/lib$d.a *.o)
done
mkdir -p ../bin
if [ "$EXE" ]; then
    # Paths given to it and to sqbb are UTF-8, not of the system's code page.
    cat > utf8.manifest <<'END'
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1"><application><windowsSettings>
<activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
</windowsSettings></application></assembly>
END
    echo '1 24 "utf8.manifest"' | windres -o utf8.o
    UTF8=utf8.o
fi
$CXX -o ../bin/sq.tmp sq/sq.c $UTF8 -Iinclude -Llib -lsquirrel -lsqstdlib -lm $LDFLAGS
$CXX -o ../bin/sqdump "$HERE/dump.cpp" $UTF8 -Iinclude -Isquirrel -Llib -lsquirrel -lsqstdlib -lm $LDFLAGS
mv ../bin/sq.tmp ../bin/sq$EXE
