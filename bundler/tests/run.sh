#!/bin/bash
# Offline shell tests of the nativeps5 bundle (bundler/): play (entry point), the pkg-config shim, machofix.py, t5pack.sh functions.
#   tests/run.sh [name-filter]      NPS5_TEST_BUNDLE=<an assembled bundle> adds the m1build check (else that one is skipped).      exit 0 = all passed. No game, no GPU, no network; everything under a temp dir whose path has a space and unicode.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; M="$(dirname "$HERE")"; BUNDLER="$M"; TOOLS="$M/tools"; T5PACK="${T5PACK:-$TOOLS/t5pack.sh}"
TMPR="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/m5tests.XXXXXX")" && pwd -P)"; ROOT="$TMPR/dir with space ü"; mkdir -p "$ROOT"
trap 'pkill -f "$TMPR" 2>/dev/null; rm -rf "$TMPR"' EXIT
PASS=0; FAILN=0; FILTER="${1:-}"
ok(){ echo ok >> "$TMPR/results"; echo "  ok   $*"; }            # counted in a file: the t5pack block runs in a subshell
bad(){ echo FAIL >> "$TMPR/results"; echo "  FAIL $*"; }
check(){ local name="$1"; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }
want(){ [ -z "$FILTER" ] || case "$1" in *"$FILTER"*) return 0;; *) return 1;; esac; }
LP=(env -i HOME="$TMPR/home" PATH=/usr/bin:/bin:/usr/sbin:/sbin LANG=en_US.UTF-8 TMPDIR="$TMPR/" PLAY_MIN_BUILD_GB=0 PLAY_ROOT_LINK=off)
mkdir -p "$TMPR/home"

# ---- a fake bundle: the real play + stand-ins for the toolkit (fake nps5 records its calls in scratch/calls.log) ------------------
mkbundle(){ local b="$1"; rm -rf "$b"; mkdir -p "$b"/{bin,ps5recomp/bin,deps/ffmpeg/lib,deps/ffmpeg/include/libavcodec,nativeps5/scripts,nativeps5/titles,games/DLC,nativeps5/games/PPSA21567,nativeps5/games/PPSA34056,nativeps5/games/PPSA01325,nativeps5/games/PPSA19461}
  printf 'name\tASTRO BOT\ngpu\tkyty\n' > "$b/nativeps5/games/PPSA21567/game.tsv"; printf 'name\tAstro Playroom\n' > "$b/nativeps5/games/PPSA01325/game.tsv"; printf 'name\tSHINOBI\n' > "$b/nativeps5/games/PPSA19461/game.tsv"; printf 'name\tRayman Legends Retold\ngpu\tkyty\n' > "$b/nativeps5/games/PPSA34056/game.tsv"
  cp "$TOOLS/files/play" "$b/play"; cp "$TOOLS/files/pkg-config" "$b/bin/pkg-config"; chmod +x "$b/play" "$b/bin/pkg-config"
  : > "$b/deps/ffmpeg/lib/libavcodec.63.dylib"; ln -s libavcodec.63.dylib "$b/deps/ffmpeg/lib/libavcodec.dylib"; : > "$b/deps/ffmpeg/include/libavcodec/avcodec.h"
  printf '#!/bin/bash\nexit 0\n' > "$b/ps5recomp/bin/nps5"; printf '#!/bin/bash\nexit 0\n' > "$b/bin/ninja"; chmod +x "$b/ps5recomp/bin/nps5" "$b/bin/ninja"
  printf 'export NPS5_SCRATCH="${NPS5_SCRATCH:-$NPS5_ROOT/scratch}" NPS5_HOME="${NPS5_HOME:-$NPS5_ROOT/scratch/buildhome}"\n' > "$b/nativeps5/scripts/nps5-env.sh"
  cat > "$b/nativeps5/scripts/nps5" <<'F'
#!/bin/bash
S="$NPS5_ROOT/scratch"; echo "$*" >> "$S/calls.log"; env | grep -E '^(NPS5_|KYTY_)' | sort > "$S/env.seen"
case "$1 $2" in
  "build "*) o=""; while [ $# -gt 0 ]; do [ "$1" = -o ] && o="$2"; shift; done
     a="$o/${FAKE_APP:-ASTRO BOT}.app"; mkdir -p "$a/Contents/MacOS"; printf '#!/bin/bash\n' > "$a/Contents/MacOS/nps5-title"; chmod +x "$a/Contents/MacOS/nps5-title"
     [ -n "${FAKE_ID:-}" ] && plutil -create xml1 "$a/Contents/Info.plist" && plutil -insert CFBundleIdentifier -string "com.nativeps5.$FAKE_ID" "$a/Contents/Info.plist"
     echo "[ps4-recomp] [1/4] working"; echo $$ > "$S/build.pid"; sleep "${FAKE_BUILD_SLEEP:-0}"; exit "${FAKE_BUILD_RC:-0}";;
  "gamesrc "*) case " $* " in *" --sh "*) a0="$NPS5_ROOT/scratch/fakeapp0"; mkdir -p "$a0"; [ -f "$a0/eboot.bin" ] || printf 'EBOOT-%s' "$2" > "$a0/eboot.bin"
       printf 'GS_TITLE=%s\nGS_APP0=%s\nGS_EBOOT_SHA=%s\n' "$2" "$(printf '%q' "$a0")" "${FAKE_EBSHA:-sha1}"; exit 0;; esac
     grep -q "$2" "$3" 2>/dev/null;;                              # (the fake packages hold their title id as text)                     # the fake packages hold their title id as text
  "cache status") [ -f "$S/prepared" ];;
  "cache prepare") echo "prepare: working"; echo $$ > "$S/prep.pid"; sleep "${FAKE_PREP_SLEEP:-0}"; [ "${FAKE_PREP_RC:-0}" = 0 ] && : > "$S/prepared"; exit "${FAKE_PREP_RC:-0}";;
  "run "*) echo $$ > "$S/run.pid"; sleep "${FAKE_RUN_SLEEP:-0}"; exit "${FAKE_RUN_RC:-0}";;
esac
F
  chmod +x "$b/nativeps5/scripts/nps5"; echo PPSA21567 > "$b/games/ASTRO.pkg"
  mkdir -p "$b/nativeps5/games/PPSA07631" "$b/nativeps5/games/PPSA24096"
  printf 'name\tSAROS\ngpu\tkyty\nenv_required\tNPS5_UECVAR_LIST\tthe list\n' > "$b/nativeps5/games/PPSA07631/game.tsv"
  printf 'name\tCRONOS\ngpu\tkyty\nenv_advised\tNPS5_UECVAR_LIST\tthe list\n' > "$b/nativeps5/games/PPSA24096/game.tsv"
  cat > "$b/ps5recomp/bin/uecvar" <<'F'
#!/bin/bash
# fake uecvar: xref -o OUT EBOOT | dumplist JSON; FAKE_UEC_RC / FAKE_UEC_EMPTY steer failures
echo "uecvar $*" >> "$NPS5_ROOT/scratch/uec.log"
case "$1" in xref) [ "${FAKE_UEC_RC:-0}" = 0 ] || exit "$FAKE_UEC_RC"; [ "$2" = -o ] && cat "$4" > "$3";; dumplist) [ -n "${FAKE_UEC_EMPTY:-}" ] && exit 0; printf 'r.X ref int 1000\nr.Y ref float 1004\n';; esac
F
  chmod +x "$b/ps5recomp/bin/uecvar"; echo PPSA07631 > "$b/games/SAROS.pkg"; echo PPSA24096 > "$b/games/CRON.pkg"; }
B="$ROOT/b"; G="$ROOT/b/games/ASTRO.pkg"
play(){ (cd "$TMPR" && "${LP[@]}" "$@" "$B/play" ASTRO $PLAYARGS); }
PLAYARGS=""
fakebin(){ printf '#!/bin/bash\n%s\n' "$2" > "$B/bin/$1"; chmod +x "$B/bin/$1"; }
calls(){ local n; n=$(grep -c -- "$1" "$B/scratch/calls.log" 2>/dev/null); echo "${n:-0}"; }

if want play; then echo "play"
  mkbundle "$B"; out=$(play FAKE_RUN_RC=0 2>&1); rc=$?
  check "first start: build, prepare, run, rc 0" [ $rc = 0 ] && check "build called once" [ "$(calls '^build ')" = 1 ] && check "prepare called once" [ "$(calls '^cache prepare')" = 1 ]
  check "titles env names the game, quoted" grep -q '^GAME=".*/games/ASTRO.pkg"$' "$B/nativeps5/titles/PPSA21567.env"
  check "build marker written" [ -f "$B/scratch/apps/.PPSA21567.built" ]
  check "lock released" [ ! -d "$B/scratch/.play.lock" ]
  out=$(play FAKE_RUN_RC=0 2>&1); check "second start: no build, no prepare" [ "$(calls '^build ')" = 1 -a "$(calls '^cache prepare')" = 1 ]
  out=$(play FAKE_RUN_RC=86 2>&1); check "the game's exit code passes through (86)" [ $? = 86 ]
  out=$(play NPS5_SCRATCH=/nonexistent KYTY_FOO=1 FAKE_RUN_RC=0 2>&1); check "a stranger's NPS5_/KYTY_ variables are dropped" [ $? = 0 ] && check "  ... not seen by the toolkit" bash -c "! grep -q -E 'KYTY_FOO|/nonexistent' '$B/scratch/env.seen'"
  # Mac checks
  mkbundle "$B"; fakebin xcode-select 'exit 2'; out=$(play 2>&1); rc=$?
  check "no Command Line Tools: exit 3 + xcode-select --install" [ $rc = 3 ] && check "  ... message" grep -q "xcode-select --install" <<<"$out"
  mkbundle "$B"; fakebin uname 'echo x86_64'; fakebin sysctl '[ "$2" = hw.optional.arm64 ] && { echo 0; exit 0; }; exec /usr/sbin/sysctl "$@"'; out=$(play 2>&1); rc=$?
  check "Intel Mac: exit 3, says Intel" [ $rc = 3 ] && check "  ... message" grep -q "Intel" <<<"$out"
  fakebin sysctl '[ "$2" = hw.optional.arm64 ] && { echo 1; exit 0; }; exec /usr/sbin/sysctl "$@"'; out=$(play 2>&1); rc=$?
  check "Rosetta Terminal: exit 3, says Rosetta" [ $rc = 3 ] && check "  ... message" grep -q "Rosetta" <<<"$out"
  mkbundle "$B"; xattr -w com.apple.quarantine "0081;00000000;Safari;" "$B/play"; out=$(play 2>&1); rc=$?
  check "quarantined folder: exit 3 + xattr -dr command" [ $rc = 3 ] && check "  ... message" grep -q "xattr -dr com.apple.quarantine" <<<"$out"
  mkbundle "$B"; rm "$B/deps/ffmpeg/lib/libavcodec.dylib"; : > "$B/deps/ffmpeg/lib/libavcodec.dylib"; out=$(play 2>&1); rc=$?
  check "lost symlinks (other unzip tool / exFAT): exit 3" [ $rc = 3 ] && check "  ... says unpack again" grep -q "ditto -x -k" <<<"$out"
  mkbundle "$B"; chmod -x "$B/ps5recomp/bin/nps5"; out=$(play 2>&1); check "lost exec bits: exit 3" [ $? = 3 ]
  # the game
  mkbundle "$B"; rm "$G"; out=$(play 2>&1); rc=$?; check "no game: exit 4, names games/" [ $rc = 4 ] && check "  ... message" grep -q "games/" <<<"$out"
  mkdir -p "$TMPR/vols/My T5 ü/ps5"; : > "$TMPR/vols/My T5 ü/ps5/x.pkg"; printf 'PPSA99999 ps5/other.pkg\nPPSA21567 ps5/x.pkg\r\n' > "$B/games/dump-location.txt"; : > "$TMPR/vols/My T5 ü/ps5/other.pkg"
  out=$(play PLAY_VOLUMES="$TMPR/vols" FAKE_RUN_RC=0 2>&1); rc=$?
  check "dump on a drive with another name (CRLF line, other title's line skipped): found" [ $rc = 0 ] && check "  ... GAME is that path" grep -q "^GAME=\"$TMPR/vols/My T5 ü/ps5/x.pkg\"" "$B/nativeps5/titles/PPSA21567.env"
  mkbundle "$B"; rm "$G"; printf 'ps5/x.pkg\n' > "$B/games/dump-location.txt"; out=$(play PLAY_VOLUMES="$TMPR/novols" 2>&1); rc=$?
  check "dump drive not plugged in: exit 4, says plug the drive in" [ $rc = 4 ] && check "  ... message" grep -q "Plug the drive in" <<<"$out"
  mkbundle "$B"; out=$(PLAYARGS="--game" play 2>&1); check "--game without a value: exit 2" [ $? = 2 ]
  mkbundle "$B"; mkdir -p "$TMPR/elsewhere"; : > "$TMPR/elsewhere/rel game.pkg"; rm "$G"
  out=$(cd "$TMPR/elsewhere" && "${LP[@]}" FAKE_RUN_RC=0 "$B/play" ASTRO --game "rel game.pkg" 2>&1); rc=$?
  check "--game relative to where ./play was started" [ $rc = 0 ] && check "  ... resolved" grep -q "^GAME=\"$TMPR/elsewhere/rel game.pkg\"" "$B/nativeps5/titles/PPSA21567.env"
  # disk, failures
  mkbundle "$B"; out=$(play PLAY_MIN_BUILD_GB=999999 2>&1); rc=$?; check "not enough disk for the first start: exit 5" [ $rc = 5 ] && check "  ... no build started" [ "$(calls '^build ')" = 0 ]
  mkbundle "$B"; out=$(play FAKE_BUILD_RC=1 2>&1); rc=$?; check "translation fails: exit 7, no marker" [ $rc = 7 -a ! -f "$B/scratch/apps/.PPSA21567.built" ]
  out=$(play FAKE_RUN_RC=0 2>&1); check "  ... next start builds again (half app not trusted)" [ $? = 0 -a "$(calls '^build ')" = 2 ]
  mkbundle "$B"; out=$(play FAKE_PREP_RC=1 2>&1); rc=$?; check "prepare fails: exit 8" [ $rc = 8 ]
  out=$(play FAKE_RUN_RC=0 2>&1); check "  ... next start prepares again" [ $? = 0 -a "$(calls '^cache prepare')" = 2 ]
  # interruption: TERM to play while the build runs -> the whole build stops, no marker, lock gone; the next start builds again
  mkbundle "$B"; (cd "$TMPR" && exec "${LP[@]}" FAKE_BUILD_SLEEP=60 "$B/play" ASTRO > "$TMPR/int.out" 2>&1) & pp=$!
  for i in $(seq 1 50); do [ -f "$B/scratch/build.pid" ] && break; sleep 0.2; done; bp=$(cat "$B/scratch/build.pid" 2>/dev/null)
  kill -TERM $pp; wait $pp; rc=$?; sleep 2.5
  check "interrupted build: play exits 130" [ $rc = 130 ] && check "  ... the build process is gone" bash -c "! kill -0 ${bp:-999999} 2>/dev/null"
  check "  ... no build marker, lock released" [ ! -f "$B/scratch/apps/.PPSA21567.built" -a ! -d "$B/scratch/.play.lock" ]
  check "  ... says the next start continues" grep -q "continues" "$TMPR/int.out"
  out=$(play FAKE_RUN_RC=0 2>&1); check "  ... next start builds and plays" [ $? = 0 -a "$(calls '^build ')" = 2 ]
  # interruption of the prepare
  mkbundle "$B"; mkdir -p "$B/scratch/apps/ASTRO BOT.app/Contents/MacOS"; printf '#!/bin/bash\n' > "$B/scratch/apps/ASTRO BOT.app/Contents/MacOS/nps5-title"; chmod +x "$B/scratch/apps/ASTRO BOT.app/Contents/MacOS/nps5-title"; : > "$B/scratch/apps/.PPSA21567.built"
  (cd "$TMPR" && exec "${LP[@]}" FAKE_PREP_SLEEP=60 "$B/play" ASTRO > /dev/null 2>&1) & pp=$!
  for i in $(seq 1 50); do [ -f "$B/scratch/prep.pid" ] && break; sleep 0.2; done; xp=$(cat "$B/scratch/prep.pid" 2>/dev/null)
  kill -TERM $pp; wait $pp; rc=$?; sleep 2.5
  check "interrupted prepare: exit 130, prepare process gone, not marked prepared" [ $rc = 130 -a ! -f "$B/scratch/prepared" ] && check "  ... process gone" bash -c "! kill -0 ${xp:-999999} 2>/dev/null"
  # second launch while the first runs; a stale lock
  mkbundle "$B"; (cd "$TMPR" && exec "${LP[@]}" FAKE_RUN_SLEEP=30 "$B/play" ASTRO > /dev/null 2>&1) & pp=$!
  for i in $(seq 1 50); do [ -f "$B/scratch/run.pid" ] && break; sleep 0.2; done
  out=$(play FAKE_RUN_RC=0 2>&1); rc=$?; check "second ./play while the first runs: exit 6" [ $rc = 6 ] && check "  ... message" grep -q "another ./play is running" <<<"$out"
  kill -TERM $pp; wait $pp
  mkbundle "$B"; mkdir -p "$B/scratch/.play.lock"; echo "999999 Mon Dec 14 10:00:00 2026" > "$B/scratch/.play.lock/owner"; out=$(play FAKE_RUN_RC=0 2>&1); check "stale lock (dead pid) is taken over" [ $? = 0 ]
  mkbundle "$B"; mkdir -p "$B/scratch/.play.lock"; echo "$$ Mon Dec 14 10:00:00 2026" > "$B/scratch/.play.lock/owner"; out=$(play FAKE_RUN_RC=0 2>&1); check "a live pid with another start time (recycled pid) is not an owner" [ $? = 0 ]
  mkbundle "$B"; mkdir -p "$B/scratch/.play.lock"; out=$(play FAKE_RUN_RC=0 2>&1); rc=$?; check "a lock just made (no owner yet, < 1 min): exit 6, not taken" [ $rc = 6 -a -d "$B/scratch/.play.lock" ]
  mkbundle "$B"; ( cd "$TMPR" && "${LP[@]}" FAKE_RUN_SLEEP=3 "$B/play" ASTRO > "$TMPR/r1" 2>&1; echo $? > "$TMPR/r1.rc" ) & ( cd "$TMPR" && "${LP[@]}" FAKE_RUN_SLEEP=3 "$B/play" ASTRO > "$TMPR/r2" 2>&1; echo $? > "$TMPR/r2.rc" ) & wait
  check "two starts at the same moment: exactly one plays, the other exits 6" [ "$(sort "$TMPR/r1.rc" "$TMPR/r2.rc" | tr '\n' ' ')" = "0 6 " ]
  # odd folder names
  Q="$ROOT/we\"ird"; mkdir -p "$Q"; mkbundle "$Q/b"; out=$(cd "$TMPR" && "${LP[@]}" "$Q/b/play" ASTRO 2>&1); check "folder path with a quote: exit 3, says move it" [ $? = 3 ]
  Q2="$TMPR/nb\$x"; mkdir -p "$Q2"; mkbundle "$Q2/b"; out=$(cd "$TMPR" && "${LP[@]}" "$Q2/b/play" ASTRO 2>&1); check "folder path with a \$ and no blank: exit 3, says move it" [ $? = 3 ]
  # the .command wrapper keeps the window readable on failure
  mkbundle "$B"; awk '/^cat > "\$B\/Play ASTRO.command"/{f=1;next} f&&/^X$/{exit} f' "$TOOLS/assemble.sh" > "$B/Play ASTRO.command"; chmod +x "$B/Play ASTRO.command"; rm "$G"
  out=$(echo | "${LP[@]}" "$B/Play ASTRO.command" 2>&1); rc=$?; check "Play ASTRO.command: passes the exit code (4) and waits for Enter" [ $rc = 4 ] && check "  ... prompt" grep -q "Press Enter" <<<"$out"
fi

if want multititle; then echo "play: other titles"
  mkbundle "$B"; out=$(cd "$TMPR" && "${LP[@]}" "$B/play" --list 2>&1); check "--list names the profiled games" grep -q "PPSA34056  Rayman Legends Retold" <<<"$out"
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" bogus 2>&1); check "unknown game word: exit 2" [ $? = 2 ]
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" PPSA99999 2>&1); check "id without a profile: exit 2" [ $? = 2 ]
  # games/ holds ASTRO.pkg only: RAYMAN must not take it
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" RAYMAN 2>&1); check "RAYMAN with only another game's pkg named in games/: no game (exit 4)" [ $? = 4 ]
  mkbundle "$B"; : > "$B/games/EP0001-PPSA34056_00-GAME.pkg"
  out=$(cd "$TMPR" && "${LP[@]}" FAKE_APP="Rayman Legends Retold" FAKE_ID=PPSA34056 FAKE_RUN_RC=0 "$B/play" rayman 2>&1); rc=$?
  check "rayman (any case) picks the PPSA34056 pkg and plays (rc 0)" [ $rc = 0 ] && check "  ... its env names that pkg" grep -q 'games/EP0001-PPSA34056_00-GAME.pkg"$' "$B/nativeps5/titles/PPSA34056.env"
  check "  ... the app is found by bundle id" grep -q '^BIN=".*/Rayman Legends Retold.app/Contents/MacOS/nps5-title"$' "$B/nativeps5/titles/PPSA34056.env"
  check "  ... run is for PPSA34056" grep -q "^run PPSA34056" "$B/scratch/calls.log"
  mkbundle "$B"; rm "$G"; mkdir -p "$TMPR/v2/T5 x/ps5"; : > "$TMPR/v2/T5 x/ps5/r.pkg"; printf 'PPSA21567 ps5/a.pkg\nPPSA34056 ps5/r.pkg\n' > "$B/games/dump-location.txt"
  out=$(cd "$TMPR" && "${LP[@]}" PLAY_VOLUMES="$TMPR/v2" FAKE_ID=PPSA34056 FAKE_APP=R FAKE_RUN_RC=0 "$B/play" RAYMAN 2>&1); check "dump-location: RAYMAN takes its own line" [ $? = 0 ]
  out=$(cd "$TMPR" && "${LP[@]}" PLAY_VOLUMES="$TMPR/v2" "$B/play" ASTRO 2>&1); rc=$?; check "dump-location: ASTRO's drive file missing: exit 4, plug the drive in" [ $rc = 4 ] && check "  ... message" grep -q "Plug the drive in" <<<"$out"
fi

if want shim; then echo "pkg-config shim"
  mkbundle "$B"; c=$("${LP[@]}" "$B/bin/pkg-config" --cflags libavformat libavcodec); l=$("${LP[@]}" "$B/bin/pkg-config" --libs libavformat libavcodec)
  inc=${c#-I}; check "cflags: one word (no blank) in a folder with a space" [ "$(wc -w <<<"$c" | tr -d ' ')" = 1 ] && check "  ... resolves to the bundled headers" [ -f "$inc/libavcodec/avcodec.h" ]
  check "libs: -L dir resolves to the bundled libs" [ -e "$(awk '{print substr($1,3)}' <<<"$l")/libavcodec.dylib" ]
  cl=$("${LP[@]}" "$B/bin/pkg-config" --cflags --libs libavformat libavcodec); check "--cflags --libs together: both" [ "$(wc -w <<<"$cl" | tr -d ' ')" = 4 ]
  "${LP[@]}" "$B/bin/pkg-config" --exists freetype2 libavcodec; check "--exists with a module it does not carry: exit 1" [ $? = 1 ]
  "${LP[@]}" "$B/bin/pkg-config" --cflags freetype2 >/dev/null 2>&1; check "freetype2: not answered (the translator uses its static copy)" [ $? = 1 ]
  NB="$TMPR/nospace"; mkbundle "$NB"; c=$("${LP[@]}" "$NB/bin/pkg-config" --cflags libavcodec); check "no space: the bundle path itself" [ "$c" = "-I$NB/deps/ffmpeg/include" ]
fi

if want machofix; then echo "machofix"
  MB="$ROOT/mb"; U="$MB/anyps5/build-arm64/core/libs/libs/unpatched"; mkdir -p "$U" "$MB/kyty/build-arm64"
  echo 'int foo(void){return 7;}' > "$TMPR/foo.c"; echo 'int foo(void); int bar(void){return foo();}' > "$TMPR/bar.c"
  clang -dynamiclib -o "$U/libfoo.dylib" -install_name /opt/homebrew/opt/foo/lib/libfoo.0.dylib "$TMPR/foo.c" 2>/dev/null
  clang -dynamiclib -o "$MB/kyty/build-arm64/libbar.dylib" "$TMPR/bar.c" "$U/libfoo.dylib" -Wl,-rpath,/Users/someone/build 2>/dev/null
  python3 -I "$TOOLS/machofix.py" check "$MB" > "$TMPR/mf1.txt"; check "check: finds the Homebrew name and the absolute rpath" [ $? = 1 ] && check "  ... both" [ "$(grep -c names "$TMPR/mf1.txt")" -ge 3 ]
  cp "$U/libfoo.dylib" "$U/libfoo.0.dylib"; python3 -I "$TOOLS/machofix.py" fix "$MB" > /dev/null; for f in "$U/libfoo.dylib" "$U/libfoo.0.dylib" "$MB/kyty/build-arm64/libbar.dylib"; do codesign -f -s - "$f" 2>/dev/null; done
  python3 -I "$TOOLS/machofix.py" check "$MB" > /dev/null; check "fix: check passes afterwards" [ $? = 0 ]
  printf '#include <dlfcn.h>\n#include <stdio.h>\nint main(int c,char**v){void*h=dlopen(v[1],RTLD_NOW);if(!h){puts(dlerror());return 1;}int(*b)(void)=dlsym(h,"bar");return b()==7?0:2;}\n' > "$TMPR/dl.c"; clang -o "$TMPR/dl" "$TMPR/dl.c" 2>/dev/null
  sandbox-exec -p '(version 1)(allow default)(deny file-read* (subpath "/opt/homebrew") (subpath "/usr/local"))' "$TMPR/dl" "$MB/kyty/build-arm64/libbar.dylib" >/dev/null; check "fixed lib loads with Homebrew hidden (sandbox-exec)" [ $? = 0 ]
  mkdir -p "$TMPR/mb2/kyty" "$TMPR/outside"; clang -dynamiclib -o "$TMPR/outside/libmissing.dylib" -install_name /opt/homebrew/lib/libmissing.dylib "$TMPR/foo.c" 2>/dev/null
  clang -dynamiclib -o "$TMPR/mb2/kyty/libz2.dylib" "$TMPR/bar.c" "$TMPR/outside/libmissing.dylib" 2>/dev/null
  python3 -I "$TOOLS/machofix.py" fix "$TMPR/mb2" > /dev/null 2>&1; check "fix refuses a dependency the bundle does not carry" [ $? != 0 ]
fi

if want m1build; then echo "native build script (recomp, patched) with blanks in every path"
  NB="${NPS5_TEST_BUNDLE:-}/ps5recomp/tools/m1_native_build.sh"   # an assembled bundle (bundler/tools/assemble.sh), named by NPS5_TEST_BUNDLE
  if [ -f "$NB" ]; then "$HERE/m1build.sh" "$NB" > "$TMPR/m1.out" 2>&1; check "assembled bundle's m1_native_build.sh compiles+links under blank paths" [ $? = 0 ]; else echo "  skip: no assembled bundle (set NPS5_TEST_BUNDLE=<bundle dir>)"; fi
fi

if want t5pack; then echo "t5pack"
  [ -f "$T5PACK" ] || { bad "t5pack.sh not found at $T5PACK"; }
  (
  set +u; T5PACK_LIB=1; export T5PACK_LIB; VOLS="$TMPR/Volumes"; T5PACK_VOLUMES="$VOLS"; . "$T5PACK"; set +e; LOG="$TMPR/t5.log"
  mkdir -p "$VOLS/My Drive ü/nps5-transport" "$VOLS/Other"
  unset T5; check "find_t5: the one volume with nps5-transport/, any name" [ "$(find_t5)" = "$VOLS/My Drive ü" ]
  mkdir -p "$VOLS/Second/nps5-transport"; find_t5 >/dev/null 2>&1; check "find_t5: two candidates -> refuses" [ $? != 0 ]
  T5=/x/y; check "find_t5: T5= wins" [ "$(find_t5)" = /x/y ]; unset T5
  mkdir -p "$VOLS/ExampleT5"; T5PACK_DRIVE_NAME=ExampleT5; DRIVE_NAME=ExampleT5; check "find_t5: the named drive first" [ "$(find_t5)" = "$VOLS/ExampleT5" ]
  # interrupted copy: the destination never shows a partial file under the final name; the next run completes it
  S="$TMPR/src dir"; DD="$VOLS/My Drive ü/nps5-transport/rc 1"; mkdir -p "$S" "$DD"; dd if=/dev/urandom of="$S/big.zip" bs=1m count=400 2>/dev/null
  ( copy_in "$S/big.zip" "$DD" ) & cp_pid=$!; for i in $(seq 1 100); do [ -n "$(find "$DD" -type f 2>/dev/null | head -1)" ] && break; sleep 0.05; done
  pkill -TERM -f "rsync.*big.zip"; wait $cp_pid 2>/dev/null
  if [ -f "$DD/big.zip" ] && [ "$(sha "$DD/big.zip")" = "$(sha "$S/big.zip")" ]; then ok "interrupted copy: (copy finished before the kill; nothing to check)"; else
    check "interrupted copy: no partial file under the final name" [ ! -f "$DD/big.zip" ]; fi
  copy_file_verified "$S/big.zip" "$DD"; check "  ... the next run completes it, same sha256" [ $? = 0 -a "$(sha "$DD/big.zip")" = "$(sha "$S/big.zip")" ]
  copy_file_verified "$S/big.zip" "$DD"; check "  ... idempotent (second run ok, same file)" [ $? = 0 ]
  printf 'x' | dd of="$DD/big.zip" bs=1 seek=1000 conv=notrunc 2>/dev/null; touch -r "$S/big.zip" "$DD/big.zip"
  copy_file_verified "$S/big.zip" "$DD"; check "  ... a damaged copy (same size+mtime) is detected by sha and recopied" [ $? = 0 -a "$(sha "$DD/big.zip")" = "$(sha "$S/big.zip")" ]
  check "  ... no ._ files written" [ -z "$(find "$DD" -name '._*')" ]
  # prune: only nps5-v20rc-* inside DEST, newest 2 kept, the current one never removed
  P="$VOLS/My Drive ü/nps5-transport"; i=0; for n in a b c d; do i=$((i+1)); mkdir -p "$P/nps5-v20rc-$n"; touch -t 20261201000$i "$P/nps5-v20rc-$n/MANIFEST.txt"; done
  mkdir -p "$P/nps5-v20rc-f" "$P/nps5-v20rc-g"; : > "$P/nps5-v20rc-g/MANIFEST.txt"; : > "$P/nps5-v20rc-g/.incomplete"
  mkdir -p "$P/games" "$VOLS/My Drive ü/nps5-v20rc-outside"; prune "$P" nps5-v20rc-a
  check "prune: keeps the current + the newest complete one, removes older complete ones" [ -d "$P/nps5-v20rc-d" -a -d "$P/nps5-v20rc-a" -a ! -d "$P/nps5-v20rc-c" -a ! -d "$P/nps5-v20rc-b" ]
  check "  ... interrupted copies (no MANIFEST / .incomplete) do not take a slot and go" [ ! -d "$P/nps5-v20rc-f" -a ! -d "$P/nps5-v20rc-g" ]
  check "  ... never touches games/ or anything outside nps5-transport" [ -d "$P/games" -a -d "$VOLS/My Drive ü/nps5-v20rc-outside" ]
  mkdir -p "$P/nps5-v20rc-e"; : > "$P/nps5-v20rc-e/.incomplete"; prune "$P" nps5-v20rc-e 1
  check "prune --keep 1: only the current bundle stays (even while it is incomplete)" [ -d "$P/nps5-v20rc-e" -a ! -d "$P/nps5-v20rc-d" -a ! -d "$P/nps5-v20rc-a" -a -d "$P/games" ]
  echo "build by $(id -un)" > "$TMPR/leak.txt"; check "privacy gate: finds a private name" [ -n "$(privacy_hits "$TMPR/leak.txt")" ]
  mkdir -p "$TMPR/z/nps5-v20rc/sub"; ln -s sub "$TMPR/z/nps5-v20rc/link"; zip_atomic "$TMPR/z/nps5-v20rc" "$P/t.zip"; check "zip_atomic: zip only under its final name" [ -f "$P/t.zip" -a ! -e "$P/t.zip.part" ]
  )
  # dry run of the whole tool against a fake drive: writes nothing there
  F="$TMPR/Vol2/Fake T5"; mkdir -p "$F"; before=$(find "$F" | wc -l)
  GR="$TMPR/gitsrc"; mkdir -p "$GR/nps5" "$GR/recomp" "$GR/libs"; for r in nps5 recomp; do git -C "$GR/$r" init -q && echo x > "$GR/$r/f" && git -C "$GR/$r" add f && git -C "$GR/$r" -c user.name=t -c user.email=t@example.invalid commit -q -m t; done; echo k > "$GR/libs/keel_gpu.dylib"
  SRCENV=(NPS5_SRC="$GR/nps5" NPS5_REV=HEAD RECOMP_SRC="$GR/recomp" RECOMP_REV=HEAD LIBS="$GR/libs")
  out=$(env "${SRCENV[@]}" T5="$F" T5PACK_ASSUME_MOUNTED=1 T5PACK_FS=exfat T5PACK_LOGD="$TMPR/t5logs" T5PACK_FLOOR_GB=0 bash "$T5PACK" ASTRO --no-dumps --dry-run 2>&1); rc=$?
  check "dry run on a fake drive with a space: rc 0" [ $rc = 0 ] && check "  ... nothing written to the drive" [ "$(find "$F" | wc -l)" = "$before" ] && check "  ... says DRY RUN" grep -q "DRY RUN" <<<"$out"
  out=$(env "${SRCENV[@]}" T5="$TMPR/nothere" T5PACK_LOGD="$TMPR/t5logs" bash "$T5PACK" --dry-run 2>&1); check "drive not mounted: refused, exit 4" [ $? = 4 ]
  out=$(env "${SRCENV[@]}" T5="$F" T5PACK_ASSUME_MOUNTED=1 T5PACK_FS=exfat T5PACK_LOGD="$TMPR/t5logs" T5PACK_FLOOR_GB=999999 bash "$T5PACK" --no-dumps --dry-run 2>&1); check "space floor: refused, exit 4" [ $? = 4 ]
fi

if want saves; then echo "saves (USER save in the bundle)"
  # synthetic sources only: an ASTRO-shaped MASTER dir (savedata/ download0/), a BESTOF one, a Rayman savedata-shaped one; names with blanks and non-ASCII
  SRC="$TMPR/m5 review ü src"; AD="$SRC/astro"; mkdir -p "$AD/usermig.bak-MASTER-1215-2043-BESTOF/savedata/user_10000000" "$AD/usermig.bak-MASTER-1216-0851-newer/savedata/user_10000000" "$AD/usermig.bak-MASTER-1215-2043-BESTOF/download0" "$SRC/ray/savedata.bak-MASTER-20261215-x/user_10000000/SAVEDATA00"
  echo best > "$AD/usermig.bak-MASTER-1215-2043-BESTOF/savedata/user_10000000/s.dat"; echo "level ü" > "$AD/usermig.bak-MASTER-1215-2043-BESTOF/download0/ü file.ini"; echo newer > "$AD/usermig.bak-MASTER-1216-0851-newer/savedata/user_10000000/s.dat"; mkdir -p "$AD/usermig.bak-MASTER-1216-0851-newer/download0"; echo "level ü" > "$AD/usermig.bak-MASTER-1216-0851-newer/download0/ü file.ini"
  echo ray > "$SRC/ray/savedata.bak-MASTER-20261215-x/user_10000000/SAVEDATA00/r.dat";   AS="$TOOLS/addsaves.sh"; mkdir -p "$SRC/rr/savedata.bak-MASTER-20261215-x/user_10000000"
  # playroom (savedata-shaped) and shinobi (newest savedata.bak-MASTER + download0 beside it) stand-ins
  mkdir -p "$SRC/pr/ASTRO_s PLAYROOM [x]/user_10000000/sce_sdmemory" "$SRC/shi/savedata.bak-MASTER-20261210-0001/user_10000000" "$SRC/shi/savedata.bak-MASTER-20261214-2142/user_10000000" "$SRC/shi/download0"
  echo pr > "$SRC/pr/ASTRO_s PLAYROOM [x]/user_10000000/sce_sdmemory/memory.dat"; echo old > "$SRC/shi/savedata.bak-MASTER-20261210-0001/user_10000000/a.dat"; echo shinew > "$SRC/shi/savedata.bak-MASTER-20261214-2142/user_10000000/a.dat"; echo cfg > "$SRC/shi/download0/c.ini"
  touch -t 202612150043 "$AD/usermig.bak-MASTER-1215-2043-BESTOF/savedata/user_10000000/s.dat"; touch -t 202612160851 "$AD/usermig.bak-MASTER-1216-0851-newer/savedata/user_10000000/s.dat"
  chmod -R a-w "$SRC"
  ASENV=(env SAVE_ASTRO_DIR="$AD" SAVE_PLAYROOM_SRC="$SRC/pr/ASTRO_s PLAYROOM [x]" SAVE_SHINOBI_DIR="$SRC/shi" SAVE_RAYMAN_EXTRA="$SRC/none")
  # assemble: default OFF (the real assemble*.sh cannot run here; the gate is the option parse + the call site)
  check "assemble_rel.sh: saves only behind --with-saves / SAVES=1, call site guarded" grep -q 'if \[ "\$WITH_SAVES" = 1 \]; then bash "\$BUNDLER/tools/addsaves.sh"' "$TOOLS/assemble_rel.sh"
  check "assemble.sh: same" grep -q 'if \[ "\$WITH_SAVES" = 1 \]; then bash "\$BUNDLER/tools/addsaves.sh"' "$TOOLS/assemble.sh"
  check "assemble*.sh: default WITH_SAVES is 0 and the name gets +saves" bash -c "grep -q 'WITH_SAVES=\${SAVES:-0}' '$TOOLS/assemble_rel.sh' && grep -q 'echo +saves' '$TOOLS/assemble_rel.sh'"
  mkbundle "$B"; echo "nps5 abc | recomp def" > "$B/VERSION.txt"; out=$("${ASENV[@]}" bash "$AS" "$B" 2>&1); rc=$?
  check "addsaves: rc 0" [ $rc = 0 ] && check "  ... ASTRO took the MASTER written last (the launcher's rule), not the BESTOF name" grep -q "newer" "$B/saves/PPSA21567/save/savedata/user_10000000/s.dat"
  check "  ... non-ASCII file copied" [ -f "$B/saves/PPSA21567/save/download0/ü file.ini" ]
  check "  ... Rayman is NOT carried by default" [ ! -d "$B/saves/PPSA34056" ]
  check "  ... Playroom and SHINOBI carried; SHINOBI = newest MASTER wrapped + download0" bash -c "grep -q pr '$B/saves/PPSA01325/save/savedata/user_10000000/sce_sdmemory/memory.dat' && grep -q shinew '$B/saves/PPSA19461/save/savedata/user_10000000/a.dat' && [ -f '$B/saves/PPSA19461/save/download0/c.ini' ]"
  check "  ... copied files are writable (source was read-only)" [ -w "$B/saves/PPSA21567/save/savedata/user_10000000/s.dat" ]
  check "  ... SAVES.txt has title, source, mtime, sha" bash -c "grep -q '^PPSA21567	.*newer	[0-9-]* [0-9:]*	[0-9a-f]\{16\}$' '$B/saves/SAVES.txt'"
  check "  ... prints the chosen source per title" grep -q "PPSA21567 <- .*newer (auto" <<<"$out"
  check "  ... VERSION.txt first line +saves, marker file" bash -c "head -1 '$B/VERSION.txt' | grep -q '^+saves' && [ -f '$B/.PRIVATE-SAVES' ]"
  check "  ... the source is untouched" [ "$(cat "$AD/usermig.bak-MASTER-1215-2043-BESTOF/savedata/user_10000000/s.dat")" = best ]
  mkbundle "$B"; out=$(SAVE_PPSA21567="$AD/usermig.bak-MASTER-1215-2043-BESTOF" "${ASENV[@]}" bash "$AS" "$B" 2>&1); check "SAVE_<ID> override wins over auto" grep -q best "$B/saves/PPSA21567/save/savedata/user_10000000/s.dat"
  mkbundle "$B"; out=$(SAVE_PPSA34056="$SRC/rr/savedata.bak-MASTER-20261215-x" "${ASENV[@]}" bash "$AS" "$B" 2>&1); check "Rayman via SAVE_PPSA34056 override still works" [ -d "$B/saves/PPSA34056/save/savedata/user_10000000" ]
  mkbundle "$B"; out=$(env SAVE_ASTRO_DIR="$SRC/nope" SAVE_PLAYROOM_SRC="$SRC/nope" SAVE_SHINOBI_DIR="$SRC/nope" bash "$AS" "$B" 2>&1); rc=$?; check "no save found for any title: error, no saves/ left" [ $rc = 1 -a ! -d "$B/saves" ]
  # play: the bundle with saves
  mkbundle "$B"; "${ASENV[@]}" bash "$AS" "$B" >/dev/null 2>&1; UDIR="$B/scratch/userdata/PPSA21567"
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" --saves 2>&1); check "--saves lists the titles with a save (no path shown)" bash -c "grep -q 'PPSA21567  ASTRO BOT  save of' <<<'$out' && grep -q 'PPSA19461' <<<'$out' && ! grep -q 'm5 review' <<<'$out'"
  out=$(play FAKE_RUN_RC=0 2>&1); rc=$?
  check "first start installs the bundle save as 'user'" [ $rc = 0 ] && [ "$(cat "$UDIR/user/savedata/user_10000000/s.dat")" = newer ] && check "  ... says so" grep -q "bundle save installed" <<<"$out"
  check "  ... the run got --save user" grep -q -- "^run PPSA21567 .*--save user" "$B/scratch/calls.log"
  check "  ... the copy in the bundle is untouched" [ "$(cat "$B/saves/PPSA21567/save/savedata/user_10000000/s.dat")" = newer ]
  out=$(play FAKE_RUN_RC=0 2>&1); check "second start: already in place, nothing copied again" grep -q "already in place" <<<"$out"
  echo "m5 progress" > "$UDIR/user/savedata/user_10000000/s.dat"
  out=$(play FAKE_RUN_RC=0 2>&1); check "differing M5 save is kept (no flag)" [ "$(cat "$UDIR/user/savedata/user_10000000/s.dat")" = "m5 progress" ] && check "  ... one line says a bundle save is available" grep -q "bundle save available" <<<"$out"
  check "  ... no backup made when nothing is replaced" bash -c "! ls '$UDIR' | grep -q bak-MASTER-m5"
  out=$(PLAYARGS="--use-bundle-save" play FAKE_RUN_RC=0 2>&1); check "--use-bundle-save replaces it" [ "$(cat "$UDIR/user/savedata/user_10000000/s.dat")" = newer ]
  check "  ... the M5 progress was backed up first as user.bak-MASTER-m5-*" bash -c "cat '$UDIR'/user.bak-MASTER-m5-*/savedata/user_10000000/s.dat | grep -q 'm5 progress'"
  echo "more" > "$UDIR/user/savedata/user_10000000/more.dat"; out=$(PLAYARGS="--dry-run" play 2>&1); check "--dry-run installs nothing" [ -f "$UDIR/user/savedata/user_10000000/more.dat" ]
  rm -rf "$UDIR"; out=$(PLAYARGS="--dry-run" play 2>&1); check "--dry-run on a fresh Mac: shows the install line, copies nothing" bash -c "grep -q 'DRY RUN: would install the bundle save' <<<'$out' && [ ! -e '$UDIR/user' ]"
  out=$(PLAYARGS="--save mine" play FAKE_RUN_RC=0 2>&1); check "--save NAME: the bundle save goes to that name" [ -f "$UDIR/mine/savedata/user_10000000/s.dat" ]
  # a bundle without saves: nothing changes
  mkbundle "$B"; out=$(play FAKE_RUN_RC=0 2>&1); check "no saves/ in the bundle: no --save passed, no userdata made" bash -c "! grep -q -- '--save' '$B/scratch/calls.log' && [ ! -d '$B/scratch/userdata' ]"
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" --saves 2>&1); check "--saves on a bundle without saves says so" grep -q "carries no saves" <<<"$out"
  # export round trip
  mkbundle "$B"; "${ASENV[@]}" bash "$AS" "$B" >/dev/null 2>&1; out=$(play FAKE_RUN_RC=0 2>&1); echo "new ü" > "$B/scratch/userdata/PPSA21567/user/savedata/user_10000000/new.dat"
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" --export-save ASTRO 2>&1); rc=$?; z=$(ls "$B"/out/PPSA21567-save-*.zip 2>/dev/null | head -1)
  check "--export-save: zip in out/" [ $rc = 0 -a -f "$z" ]
  mkdir -p "$TMPR/exp ü"; ditto -x -k "$z" "$TMPR/exp ü"; check "  ... round trip: unpacked save has the new progress and the old file" bash -c "[ -f '$TMPR/exp ü/user/savedata/user_10000000/new.dat' ] && [ -f '$TMPR/exp ü/user/savedata/user_10000000/s.dat' ]"
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" --export-save RAYMAN 2>&1); check "--export-save of a title with no save yet: exit 2" [ $? = 2 ]
  # t5pack refuses a +saves bundle
  check "t5pack refuses SAVES=1 and a +saves bundle" bash -c "grep -q 'SAVES=1 is set' '$T5PACK' && grep -q 'PRIVATE-SAVES' '$T5PACK'"
  chmod -R u+w "$SRC"
fi

if want dlc; then echo "add-ons (DLC) through ./play"
  mkbundle "$B"; mkdir -p "$B/games/DLC"; echo x > "$B/games/DLC/ü add-on 1.pkg"; echo y > "$B/games/DLC/._ü add-on 1.pkg"
  out=$(play FAKE_RUN_RC=0 2>&1); rc=$?
  check "default: games/DLC is left to nps5 build (no --dlc / --no-dlc passed), game found despite games/DLC" [ $rc = 0 ] && check "  ... build call has no add-on option" bash -c "grep '^build ' '$B/scratch/calls.log' | grep -q -v -e '--dlc' -e '--no-dlc'"
  check "  ... signature of the add-on set stored" [ -s "$B/scratch/apps/.PPSA21567.dlc" ]
  out=$(play FAKE_RUN_RC=0 2>&1); check "same add-ons: no rebuild" [ "$(calls '^build ')" = 1 ]
  echo z > "$B/games/DLC/second ü.pkg"; out=$(play FAKE_RUN_RC=0 2>&1); check "a new add-on file: says so, builds again" [ "$(calls '^build ')" = 2 ] && check "  ... message" grep -q "add-ons changed" <<<"$out"
  touch "$B/games/DLC/second ü.pkg"; out=$(play FAKE_RUN_RC=0 2>&1); check "only a time stamp changed (copy): no rebuild" [ "$(calls '^build ')" = 2 ]
  out=$(PLAYARGS="--no-dlc" play FAKE_RUN_RC=0 2>&1); check "--no-dlc: build is called again with --no-dlc" [ "$(calls '^build .*--no-dlc')" = 1 ]
  mkdir -p "$TMPR/my addons ü"; echo q > "$TMPR/my addons ü/a.pkg"
  out=$(PLAYARGS="--dlc '$TMPR/my addons ü'" play FAKE_RUN_RC=0 2>&1); rc=$?
  : # PLAYARGS is word-split: use a direct call for paths with blanks
  out=$(cd "$TMPR" && "${LP[@]}" FAKE_RUN_RC=0 "$B/play" ASTRO --dlc "$TMPR/my addons ü" 2>&1); check "--dlc FOLDER (blank + non-ASCII): handed to nps5 build in one piece" grep -q -- "--dlc $TMPR/my addons ü" "$B/scratch/calls.log"
  out=$(cd "$TMPR" && "${LP[@]}" FAKE_RUN_RC=0 "$B/play" ASTRO --dlc "my addons ü" 2>&1); check "--dlc relative: made absolute from where ./play was started" [ $? = 0 ] && check "  ... no build needed after the same add-on folder twice" [ "$(grep -c -- '--dlc .*my addons' "$B/scratch/calls.log")" = 1 ]
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" ASTRO --dlc "$TMPR/nothere" 2>&1); check "--dlc of a missing folder: exit 2" [ $? = 2 ]
  # dry run: the add-ons found are listed (the real header reader is the bundle's addcont.py; here the fake bundle has none -> only the no-folder / --no-dlc lines)
  mkbundle "$B"; rmdir "$B/games/DLC"; out=$(cd "$TMPR" && "${LP[@]}" "$B/play" ASTRO --dry-run 2>&1); check "dry run without a DLC folder says so" grep -q "DRY RUN: add-ons: none (no DLC folder" <<<"$out"
  out=$(cd "$TMPR" && "${LP[@]}" "$B/play" ASTRO --dry-run --no-dlc 2>&1); check "dry run --no-dlc says so" grep -q "add-ons: none (--no-dlc)" <<<"$out"
fi

if want uecvar; then echo "uecvar (SAROS / Cronos console-variable list)"
  uplay(){ local w="$1" e=() a=(); shift; for x in "$@"; do case "$x" in [A-Z]*=*) e+=("$x");; *) a+=("$x");; esac; done
    (cd "$TMPR" && "${LP[@]}" FAKE_APP="$(sed -n 's/^name\t//p' "$B/nativeps5/games/$(printf %s "$w" | sed 's/^SAROS$/PPSA07631/;s/^CRONOS$/PPSA24096/')/game.tsv" 2>/dev/null | head -1)" "${e[@]+"${e[@]}"}" "$B/play" "$w" "${a[@]+"${a[@]}"}"); }
  mkbundle "$B"; out=$(uplay PPSA07631 FAKE_RUN_RC=0 2>&1); rc=$?; [ $rc = 0 ] || echo "$out" | tail -5; E="$B/nativeps5/titles/PPSA07631.env"
  check "SAROS first start: rc 0" [ $rc = 0 ]
  check "  ... list made from the game's eboot (xref + dumplist)" grep -q "^uecvar xref -o .*/scratch/uecvar/PPSA07631.list.json.tmp .*/fakeapp0/eboot.bin" "$B/scratch/uec.log"
  check "  ... list stored in scratch/uecvar, not empty" [ -s "$B/scratch/uecvar/PPSA07631.list" ]
  check "  ... env file carries ENV with NPS5_UECVAR_LIST (the only way nps5 reads it)" grep -q "^ENV='NPS5_UECVAR_LIST=\".*/scratch/uecvar/PPSA07631.list\" NPS5_TIER1_TRANSLATOR=\".*/ps5recomp/bin/nps5\"'$" "$E"
  check "  ... the path (with space and unicode) survives nps5's own env-file parsing" python3 -I - "$E" "$B/scratch/uecvar/PPSA07631.list" <<'PYE'
import shlex, sys
line = [l for l in open(sys.argv[1]).read().splitlines() if l.startswith("ENV=")][0]
k, _, v = shlex.split(line)[0].partition("=")
w = shlex.split(v)
sys.exit(0 if w[0] == "NPS5_UECVAR_LIST=" + sys.argv[2] and len(w) == 2 and w[1].startswith("NPS5_TIER1_TRANSLATOR=") else 1)
PYE
  out=$(uplay PPSA07631 FAKE_RUN_RC=0 2>&1); check "second start: list kept, uecvar not run again" [ "$(grep -c '^uecvar xref' "$B/scratch/uec.log")" = 1 ]
  out=$(uplay PPSA07631 FAKE_RUN_RC=0 FAKE_EBSHA=sha2 2>&1); check "another build of the game (eboot sha changed): list made again" [ "$(grep -c '^uecvar xref' "$B/scratch/uec.log")" = 2 ]
  mkbundle "$B"; out=$(uplay PPSA07631 FAKE_UEC_RC=3 2>&1); rc=$?
  check "SAROS: list cannot be made: exit 7, names --uecvar" [ $rc = 7 ] && check "  ... message" grep -q -- "--uecvar" <<<"$out"
  check "  ... the game was not started" [ "$(calls '^run ')" = 0 ]
  mkbundle "$B"; out=$(uplay PPSA07631 FAKE_UEC_EMPTY=1 2>&1); check "SAROS: empty list counts as failed (exit 7)" [ $? = 7 ]
  mkbundle "$B"; out=$(uplay PPSA24096 FAKE_UEC_RC=3 FAKE_RUN_RC=0 2>&1); rc=$?
  check "Cronos (advised): list cannot be made -> warns, still runs" [ $rc = 0 ] && check "  ... warning" grep -q "could not be made" <<<"$out"
  check "  ... no ENV in its env file" bash -c "! grep -q UECVAR '$B/nativeps5/titles/PPSA24096.env'"
  mkbundle "$B"; out=$(uplay PPSA24096 FAKE_RUN_RC=0 2>&1); check "Cronos: list made and used" [ $? = 0 ] && check "  ... ENV present" grep -q "^ENV='NPS5_UECVAR_LIST=" "$B/nativeps5/titles/PPSA24096.env"
  mkbundle "$B"; printf 'r.Own ref int 10\n' > "$TMPR/own.list"; out=$(uplay PPSA07631 --uecvar "$TMPR/own.list" FAKE_RUN_RC=0 2>&1); rc=$?
  check "--uecvar FILE: used as given, uecvar tool not run" [ $rc = 0 ] && [ ! -f "$B/scratch/uec.log" ] && check "  ... env file names that file" grep -q "own.list" "$B/nativeps5/titles/PPSA07631.env"
  mkbundle "$B"; out=$(uplay PPSA07631 --uecvar "$TMPR/none.list" 2>&1); check "--uecvar with a missing file: exit 2" [ $? = 2 ]
  mkbundle "$B"; out=$(uplay ASTRO FAKE_RUN_RC=0 2>&1); check "a title without the row (ASTRO): no list work, no list in ENV" [ $? = 0 ] && [ ! -f "$B/scratch/uec.log" ] && check "  ... env file untouched" bash -c "! grep -q UECVAR '$B/nativeps5/titles/PPSA21567.env' && grep -q '^ENV=.NPS5_TIER1_TRANSLATOR=.*ps5recomp/bin/nps5' '$B/nativeps5/titles/PPSA21567.env'"
fi

if want pack; then echo "pack / unpack (carry a built game to another Mac), stable root path, moved package"
  LINK="$TMPR/rootlink"; B2="$ROOT/second bundle ü"; PZ="$TMPR/packs ü"
  pp(){ local b="$1"; shift; (cd "$TMPR" && "${LP[@]}" PLAY_ROOT_LINK="$LINK" FAKE_ID=PPSA21567 FAKE_RUN_RC=0 "$@" "$b/play" "${PA[@]}"); }
  mkgame(){ local b="$1" st=EP9000-PPSA21567_00-X; mkdir -p "$b/scratch/game/$st/app0" "$b/scratch/game/$st/pkgidx"; echo EB > "$b/scratch/game/$st/app0/eboot.bin"
    printf '{"format":"nps5game/1","pkg":"/old/T5/%s.pkg","size":4,"sha":"abc"}' "$st" > "$b/scratch/game/$st/game.json"; echo ix > "$b/scratch/game/$st/pkgidx/i"
    printf 'PS4_APP_DIR=%s/scratch/game/%s/app0\nNPS5_TITLE_ID=PPSA21567\n' "$b" "$st" > "$b/scratch/apps/ASTRO BOT.app/Contents/Resources/launch.env" 2>/dev/null
    mkdir -p "$b/scratch/buildhome/PPSA21567/build/runtime"; echo o > "$b/scratch/buildhome/PPSA21567/build/code_000.o"; echo n > "$b/scratch/buildhome/PPSA21567/build/native"; echo g > "$b/scratch/buildhome/PPSA21567/build/guest_image.bin"
    printf '{"tier1":{"elf":"/old/A/scratch/game/%s/app0/eboot.bin","elf_sha256":"%s","elf_size":1,"elf_mtime_ns":1,"translator":"/old/A/ps5recomp/bin/nps5","cache_root":"/old/A/scratch/buildhome/PPSA21567/build/tier1_cache","sha":"/keep/this"}}' "$st" "$(shasum -a 256 "$b/scratch/game/$st/app0/eboot.bin" | cut -d' ' -f1)" > "$b/scratch/buildhome/PPSA21567/build/lifter_manifest.json"
    mkdir -p "$b/scratch/cache/x" "$b/scratch/runs/r" "$b/scratch/uecvar"; echo c > "$b/scratch/cache/x/shader.bin"; echo r > "$b/scratch/runs/r/run.out"; echo l > "$b/scratch/build-PPSA21567.log"; }
  mkbundle "$B"; echo "v1" > "$B/VERSION.txt"
  PA=(ASTRO); out=$(pp "$B" 2>&1); check "stable root: first start runs" [ $? = 0 ]
  check "  ... the link points at this bundle" [ "$(readlink "$LINK")" = "$B" ]
  check "  ... the toolkit sees the stable path as NPS5_ROOT" grep -q "^NPS5_ROOT=$LINK$" "$B/scratch/env.seen"
  check "  ... the title env names paths under the stable root" grep -q "^KEEL_LIB=\"$LINK/" "$B/nativeps5/titles/PPSA21567.env"
  mkdir -p "$B/scratch/apps/ASTRO BOT.app/Contents/Resources"; mkgame "$B"
  PA=(--pack ASTRO --to "$PZ"); out=$(pp "$B" 2>&1); rc=$?; z=$(ls "$PZ"/nps5-pack-PPSA21567-*.zip 2>/dev/null | head -1)
  check "--pack ASTRO: rc 0, one zip" [ $rc = 0 -a -f "$z" ]
  [ -f "$z" ] || echo "$out" | tail -6
  lst=$(unzip -Z1 "$z" 2>/dev/null)
  check "  ... holds the app, marker, game folder + game.json, pack.json" bash -c "grep -q '^scratch/apps/ASTRO BOT.app/Contents/MacOS/nps5-title' <<<'$lst' && grep -q '^scratch/apps/.PPSA21567.built' <<<'$lst' && grep -q '^scratch/game/EP9000-PPSA21567_00-X/app0/eboot.bin' <<<'$lst' && grep -q 'game.json' <<<'$lst' && grep -q '^pack.json' <<<'$lst'"
  check "  ... no shader caches, runs, logs, no .pkg" bash -c "! grep -q -E 'scratch/(cache|runs)/|build-PPSA|\.pkg$' <<<'$lst'"
  check "  ... pack.json: title, root, size/sha of the package" bash -c "unzip -p '$z' pack.json | python3 -I -c 'import json,sys; d=json.load(sys.stdin); assert d[\"title\"]==\"PPSA21567\" and d[\"root\"]==\"$LINK\" and d[\"pkg_size\"]==4 and d[\"pkg_sha\"]==\"abc\"'"
  check "  ... build folder: manifest + image kept, objects and the native copy left out" bash -c "grep -q 'build/lifter_manifest.json' <<<'$lst' && grep -q 'build/guest_image.bin' <<<'$lst' && ! grep -q -E 'build/(code_000.o|native)\$' <<<'$lst'"
  PA=(--pack RAYMAN --to "$PZ"); out=$(pp "$B" 2>&1); check "--pack of a game that is not built: exit 1, says build first" [ $? = 1 ] && check "  ... message" grep -q "not built" <<<"$out"
  PA=(--pack ALL --to "$PZ/all"); out=$(pp "$B" 2>&1); check "--pack ALL: one zip per built game" [ $? = 0 -a "$(ls "$PZ/all" | grep -c zip)" = 1 ]
  PA=(--pack ASTRO --to "$PZ"); out=$(cd "$TMPR" && "${LP[@]}" FAKE_ID=PPSA21567 "$B/play" --pack ASTRO --to "$PZ" 2>&1); check "no stable root (PLAY_ROOT_LINK=off): --pack refuses, exit 3" [ $? = 3 ]
  # another Mac / another folder: the same bundle version, another path
  mkbundle "$B2"; echo "v1" > "$B2/VERSION.txt"; PA=(--unpack "$z"); out=$(pp "$B2" 2>&1); rc=$?
  check "--unpack into a bundle in another folder: rc 0" [ $rc = 0 ] || echo "$out" | tail -3
  check "  ... app, marker, game folder are there" bash -c "[ -x '$B2/scratch/apps/ASTRO BOT.app/Contents/MacOS/nps5-title' ] && [ -f '$B2/scratch/apps/.PPSA21567.built' ] && [ -f '$B2/scratch/game/EP9000-PPSA21567_00-X/game.json' ]"
  check "  ... tier-1 manifest paths now name this bundle (elf, translator, cache), other strings untouched" bash -c "python3 -I -c 'import json; t=json.load(open(\"$B2/scratch/buildhome/PPSA21567/build/lifter_manifest.json\"))[\"tier1\"]; assert t[\"elf\"]==\"$LINK/scratch/game/EP9000-PPSA21567_00-X/app0/eboot.bin\" and t[\"translator\"]==\"$LINK/ps5recomp/bin/nps5\" and t[\"cache_root\"].startswith(\"$LINK/scratch/buildhome/\") and t[\"sha\"]==\"/keep/this\" and t[\"elf_size\"]==3 and t[\"elf_mtime_ns\"]==__import__(\"os\").stat(t[\"elf\"]).st_mtime_ns'"
  rm -rf "$TMPR/zz" "$TMPR/tampered.zip"; mkdir "$TMPR/zz"; (cd "$TMPR/zz" && unzip -q "$z" && echo TAMPER > scratch/game/EP9000-PPSA21567_00-X/app0/eboot.bin && zip -q -r ../tampered.zip .); rm -rf "$TMPR/zz"
  PA=(--unpack "$TMPR/tampered.zip" --force); out=$(pp "$B2" 2>&1); printf '%s\n' "$out" > "$TMPR/tamper.out"
  check "  ... a different eboot than the manifest records: manifest sizes left as they were, a note" bash -c "grep -q 'does not match the pack' '$TMPR/tamper.out' && grep -q '\"elf_size\": 1' '$B2/scratch/buildhome/PPSA21567/build/lifter_manifest.json'"
  check "  ... pack.json / PACK-PRIVATE.txt not dropped into the bundle" bash -c "[ ! -e '$B2/pack.json' ] && [ ! -e '$B2/PACK-PRIVATE.txt' ]"
  check "  ... the link moved to the new folder" [ "$(readlink "$LINK")" = "$B2" ]
  PA=(ASTRO); out=$(pp "$B2" 2>&1); rc=$?
  check "play after unpack: no translation, shader prepare only, game started" [ $rc = 0 -a "$(calls2() { grep -c "$1" "$B2/scratch/calls.log" 2>/dev/null; }; calls2 '^build ')" = 0 ] && check "  ... prepare called" grep -q '^cache prepare' "$B2/scratch/calls.log"
  check "  ... game run called" grep -q '^run ' "$B2/scratch/calls.log"
  mkbundle "$B2"; echo "v2" > "$B2/VERSION.txt"; PA=(--unpack "$z"); out=$(pp "$B2" 2>&1); rc=$?
  check "--unpack into another bundle version: exit 3, nothing unpacked" [ $rc = 3 -a ! -d "$B2/scratch/apps/ASTRO BOT.app" ] && check "  ... says so" grep -q "another bundle version" <<<"$out"
  PA=(--unpack "$z" --force); out=$(pp "$B2" 2>&1); check "  ... --force unpacks anyway" [ $? = 0 -a -f "$B2/scratch/apps/.PPSA21567.built" ]
  printf 'x' > "$TMPR/not a pack.zip"; PA=(--unpack "$TMPR/not a pack.zip"); out=$(pp "$B2" 2>&1); check "--unpack of something else: exit 2" [ $? = 2 ]
  PA=(--unpack "$TMPR/none.zip"); out=$(pp "$B2" 2>&1); check "--unpack of a missing file: exit 2" [ $? = 2 ]
  PA=(--pack); out=$(pp "$B" 2>&1); check "--pack without a game: exit 2" [ $? = 2 ]
  # the stable path is not taken from a bundle that is running
  mkbundle "$B"; mkbundle "$B2"; rm -f "$LINK"; PA=(ASTRO); out=$(pp "$B" 2>&1); out=$(pp "$B2" 2>&1)
  check "second bundle takes the link when the first is not running" [ "$(readlink "$LINK")" = "$B2" ]
  mkdir -p "$B2/scratch/.play.lock"; me="$$ $(env -i LANG=en_US.UTF-8 PATH=/usr/bin:/bin ps -o lstart= -p $$)"; echo "$me" > "$B2/scratch/.play.lock/owner"
  out=$(pp "$B" 2>&1); check "a bundle that is running keeps the link; the other runs from its own folder" [ "$(readlink "$LINK")" = "$B2" ] && check "  ... and says it cannot be packed" grep -q "cannot be packed now" <<<"$out"
  rm -rf "$B2/scratch/.play.lock"; rm -f "$LINK"; mkdir "$LINK"; out=$(pp "$B" 2>&1); check "a real folder on the link path: runs from its own folder, no error" [ $? = 0 ]; rmdir "$LINK"
  # a moved package: the add-on signature of an empty DLC folder equals "none" (the move must not rebuild the app)
  mkbundle "$B"; rmdir "$B/games/DLC"; PA=(ASTRO); out=$(pp "$B" 2>&1); mkdir -p "$B/games/DLC"; out=$(pp "$B" 2>&1)
  check "an empty games/DLC folder is the same as none: no rebuild after the .pkg moves next to it" [ "$(calls '^build ')" = 1 ]
  # private: t5pack refuses a bundle that holds packs / built apps
  check "t5pack refuses a bundle with packs or built games" bash -c "grep -q 'nps5-pack' '$T5PACK' && grep -q 'scratch/apps' '$T5PACK'"
fi

if want app; then echo "app (./play --app: a Mac app through the engine; stub engine)"
  AL="$TMPR/applink"; AOUT="$TMPR/apps out ü"
  ap(){ local b="$1"; shift; (cd "$TMPR" && "${LP[@]}" PLAY_ROOT_LINK="$AL" FAKE_ID=PPSA21567 FAKE_RUN_RC=0 "$@" "$b/play" "${PA[@]}"); }
  mkstub(){ mkdir -p "$B/nativeps5/tools"; cat > "$B/nativeps5/tools/pack_standalone_app.py" <<'PYS'
import json, os, sys
open(os.environ["NPS5_ROOT"] + "/scratch/engine.args", "a").write(" ".join(sys.argv[1:]) + "\n")
m = os.environ.get("FAKE_ENGINE", "ok")
t = sys.argv[sys.argv.index("--title") + 1]
if m == "ok":
    print("progress line"); print(json.dumps({"ok": True, "app": "/Apps/ASTRO BOT.app", "title": t, "name": "ASTRO BOT", "runtime": "keel", "libs": {"keel_gpu": "a" * 12, "libnps5_gpu": "b" * 12}, "profile_sha": "c" * 12, "warnings": ["w1"]}))
elif m == "junk":
    print("not json")
else:
    print(json.dumps({"ok": False, "title": t, "error": m, "message": "plain words for " + m})); sys.exit(1)
PYS
  }
  mkbundle "$B"; echo v1 > "$B/VERSION.txt"; mkstub; PA=(--app ASTRO --to "$AOUT")
  out=$(ap "$B" 2>&1); check "--app of a game that is not built: exit 1, says build first" [ $? = 1 ] && check "  ... message" grep -q "not built" <<<"$out"
  check "  ... the engine was not called" [ ! -f "$B/scratch/engine.args" ]
  PA=(ASTRO); out=$(ap "$B" 2>&1); mkdir -p "$B/scratch/apps"
  PA=(--app ASTRO --to "$AOUT"); out=$(ap "$B" 2>&1); rc=$?
  check "--app built game: rc 0, prints the app path" [ $rc = 0 ] && check "  ... path line" grep -q "app: ASTRO BOT -> /Apps/ASTRO BOT.app" <<<"$out"
  check "  ... warnings are shown" grep -q "note: w1" <<<"$out"
  check "  ... engine args: game, --title, --json, --to" grep -q -- "ASTRO.pkg --title PPSA21567 --json --to $AOUT\$" "$B/scratch/engine.args"
  check "  ... nothing was written inside the bundle (no .app under it)" bash -c "[ -z \"\$(find '$B' -name '*.app' -newer '$B/VERSION.txt' ! -path '*/scratch/apps/*' | head -1)\" ]"
  PA=(--app ASTRO --to "$B/out"); out=$(ap "$B" 2>&1); check "--to inside the bundle: refused, exit 2" [ $? = 2 ] && check "  ... says apps stay out" grep -q "inside this bundle" <<<"$out"
  rm -f "$B/scratch/engine.args"; PA=(--app ASTRO --dry-run); out=$(ap "$B" 2>&1); check "--dry-run: rc 0, shows the call, engine not run" [ $? = 0 -a ! -f "$B/scratch/engine.args" ] && check "  ... DRY RUN line" grep -q "DRY RUN: would run: python3 .*--json" <<<"$out"
  for e in not_built not_prepared no_overlay game_missing env_cap sign_failed; do PA=(--app ASTRO --to "$AOUT"); out=$(ap "$B" FAKE_ENGINE=$e 2>&1); check "refusal $e: exit 1, plain message shown" [ $? = 1 ] && check "  ... $e text" grep -q "plain words for $e" <<<"$out"; done
  out=$(ap "$B" FAKE_ENGINE=junk 2>&1); check "engine gives no JSON: exit 1, says so" [ $? = 1 ] && check "  ... message" grep -q "no answer I can read" <<<"$out"
  PA=(--app ALL --to "$AOUT"); out=$(ap "$B" 2>&1); check "--app ALL: one app per built game" [ $? = 0 ] && check "  ... one path line" [ "$(grep -c '^app: ASTRO BOT ->' <<<"$out")" = 1 ]
  PA=(--app); out=$(ap "$B" 2>&1); check "--app without a game: exit 2" [ $? = 2 ]
  PA=(--app ASTRO --to "$AOUT"); out=$(cd "$TMPR" && "${LP[@]}" FAKE_ID=PPSA21567 "$B/play" --app ASTRO --to "$AOUT" 2>&1); check "no stable root: --app refuses, exit 3" [ $? = 3 ]
  check "t5pack refuses a bundle holding game apps" bash -c "grep -q 'out/\*.app' '$T5PACK'"
fi

PASS=$(grep -c '^ok' "$TMPR/results" 2>/dev/null); FAILN=$(grep -c '^FAIL' "$TMPR/results" 2>/dev/null); echo "passed ${PASS:-0}, failed ${FAILN:-0}"; [ "${FAILN:-0}" = 0 ] && [ "${PASS:-0}" -gt 0 ]
