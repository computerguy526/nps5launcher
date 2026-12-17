#!/bin/bash
# m1build.sh SCRIPT: the translator's native build script (patched, tools/patches/recomp-m1-native-build-blanks.patch) compiles and links
# a tiny program whose repo, build dir and include dir all have blanks (and a $ in a define); with the 867dba68 original it fails.
set -u
S=${1:?m1_native_build.sh}; T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/m1b.XXXXXX")" && pwd -P)"; trap 'rm -rf "$T"' EXIT
R="$T/repo with space ü"; mkdir -p "$R/tools" "$R/3rdparty/minimp3" "$R/3rdparty/libatrac9/C/src" "$T/build dir" "$T/inc dir"
cp "$S" "$R/tools/m1_native_build.sh"; chmod +x "$R/tools/m1_native_build.sh"
: > "$R/3rdparty/minimp3/minimp3.h"; : > "$R/3rdparty/libatrac9/C/src/libatrac9.h"; echo 'int at9_dummy(void){return 9;}' > "$R/3rdparty/libatrac9/C/src/a9.c"
echo '#define ANSWER 42' > "$T/inc dir/answer.h"
printf '#include "answer.h"\n#include "minimp3.h"\n#include <string.h>\nint main(void){return (ANSWER==42 && strcmp(PRICE,"$5")==0) ? 0 : 1;}\n' > "$T/build dir/main.c"
{ printf "cflags = -O1 '-I%s' '-DPRICE=\"\$\$5\"'\n" "$T/inc dir"; printf "ldflags = '-L%s'\n" "$T/inc dir"; } > "$T/build dir/build.ninja"
OBJ_CACHE="$T/obj cache" "$R/tools/m1_native_build.sh" "$T/build dir" "$T/out dir/prog" > "$T/log" 2>&1 || mkdir -p "$T/out dir"
[ -x "$T/out dir/prog" ] || OBJ_CACHE="$T/obj cache" "$R/tools/m1_native_build.sh" "$T/build dir" "$T/out dir/prog" > "$T/log" 2>&1
if [ -x "$T/out dir/prog" ] && "$T/out dir/prog"; then echo "m1build: ok"; exit 0; fi
echo "m1build: FAIL"; tail -5 "$T/log"; cat "$T/build dir"/*.err 2>/dev/null | head -5; exit 1
