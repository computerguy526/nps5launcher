#!/bin/bash
# b3_packe2e.sh: rundisp job script, runs ON box 3 with the LOCK held. Pack/relocate e2e for ONE title (small one: SPARTA):
#   A (lean bundle copy): ./play --build-only (translate) -> ./play --pack
#   B (lean bundle copy, other folder name): ./play --unpack, the .pkg put in B/games/ at a NEW place, ./play --prepare-only, short PLAY_TEST run
# Proves: B never translates; the app has the stable root in it (not A, not B); the moved .pkg keeps the game folder; 0 live compiles.
# env: E2E_TITLE=<id> (RUNDISP_DATA = its game path). Output to $RUNDISP_OUT.
set -uo pipefail
PK=${E2E_PK:-$HOME/nps5val/pk}; A=$PK/A; B="$PK/B dir u"; T=${E2E_TITLE:?}; OUT=${RUNDISP_OUT:-$PWD/out}; mkdir -p "$OUT"
G=${RUNDISP_DATA:?}; case "$G" in /*) ;; *) G=$HOME/$G;; esac
free(){ df -g "$HOME" | awk 'NR==2{print $4}'; }
export PLAY_KEEP_ENV=1 PLAY_MIN_BUILD_GB=10 NPS5_HAPTICS=0 NPS5_RUMBLE_SCALE=0 NPS5_SHOW_FPS=1 KYTY_FLIGHTREC=1 PATH=/usr/bin:/bin:/usr/sbin:/sbin
echo "free GB at start: $(free); game $G" | tee "$OUT/info.txt"
( while :; do sleep 10; [ "$(free)" -lt "${E2E_STOP_GB:-15}" ] && { echo "DISK GUARD: free $(free) GB < ${E2E_STOP_GB:-15}: killing play" >> "$OUT/guard.txt"; pkill -f "$PK/.*/(scripts/nps5|play)"; pkill -f "$PK/.*/ps5recomp/bin"; pkill -x ninja; pkill -x clang; break; }; done ) & GW=$!
t0=$(date +%s)
cd "$A" || exit 6; NPS5_GAME="$G" NPS5_RUN_REASON="m5pack build" ./play "$T" --build-only > "$OUT/A-build.out" 2>&1; rc=$?
echo "A build rc=$rc wall $(( $(date +%s) - t0 )) s free $(free) GB" | tee "$OUT/steps.txt"
if [ $rc = 0 ]; then
  strings -a scratch/apps/*.app/Contents/MacOS/nps5-title | grep -a -o "/Users/[^\"]*nps5[^ ]*" | sed 's/[^/]*$//' | sort | uniq -c | sort -rn | head -8 > "$OUT/A-app-paths.txt"
  t1=$(date +%s); ./play --pack "$T" --to "$PK/packs" > "$OUT/A-pack.out" 2>&1; rc=$?
  z=$(ls -t "$PK"/packs/nps5-pack-$T-*.zip 2>/dev/null | head -1)
  echo "A pack rc=$rc wall $(( $(date +%s) - t1 )) s size $(stat -f %z "$z" 2>/dev/null) free $(free) GB" | tee -a "$OUT/steps.txt"
  cp scratch/buildhome/$T/build/lifter_manifest.json "$OUT/A-manifest.json" 2>/dev/null
  unzip -l "$z" | tail -1 | tee -a "$OUT/steps.txt"; unzip -Z1 "$z" | awk -F/ '{print $1"/"$2"/"$3}' | sort | uniq -c | sort -rn | head -12 > "$OUT/pack-top.txt"
fi
if [ $rc = 0 ]; then
  rm -rf "$A/scratch/buildhome" "$A/scratch/apps" "$A/scratch/game" "$A/scratch/cache"      # A is done (my own test output): keeps the disk above the floor
  cd "$B" || exit 6
  t2=$(date +%s); ./play --unpack "$z" > "$OUT/B-unpack.out" 2>&1; rc=$?
  echo "B unpack rc=$rc wall $(( $(date +%s) - t2 )) s free $(free) GB link=$(readlink /Users/Shared/nps5-bundle)" | tee -a "$OUT/steps.txt"
  cp scratch/buildhome/$T/build/lifter_manifest.json "$OUT/B-manifest.json" 2>/dev/null; grep -a ENV nativeps5/titles/$T.env > "$OUT/B-env-line.txt" 2>/dev/null
  ls -la scratch/game/*/ > "$OUT/B-gamefolder.ls" 2>&1; cat scratch/game/*/game.json >> "$OUT/B-gamefolder.ls" 2>/dev/null
fi
if [ $rc = 0 ]; then
  rm -f scratch/build-$T.log; mkdir -p games; ln -sf "$G" "games/$(basename "$G")"      # the package at a NEW place (inside this bundle's games/), no --game
  t3=$(date +%s); NPS5_RUN_REASON="m5pack prepare" ./play "$T" --prepare-only > "$OUT/B-prepare.out" 2>&1; rc=$?
  echo "B prepare rc=$rc wall $(( $(date +%s) - t3 )) s free $(free) GB; build log present: $([ -f scratch/build-$T.log ] && echo YES || echo no); 'translating' lines: $(grep -c -i 'First start: translating' "$OUT/B-prepare.out")" | tee -a "$OUT/steps.txt"
  cp scratch/prepare-PPSA*.log "$OUT/" 2>/dev/null
  strings -a scratch/apps/*.app/Contents/MacOS/nps5-title | grep -a -c "$PK/A" > "$OUT/B-app-has-A-path.txt"; strings -a scratch/apps/*.app/Contents/MacOS/nps5-title | grep -a -c "$PK/B" >> "$OUT/B-app-has-A-path.txt"
fi
if [ $rc = 0 ]; then
  t4=$(date +%s); NPS5_RUN_REASON="m5pack run" PLAY_TEST=1 PLAY_TEST_SECS=${S:-150} ./play "$T" > "$OUT/B-play.out" 2>&1; rr=$?
  RD=$(ls -dt scratch/runs/$T/m5test_* 2>/dev/null | head -1)
  [ -n "$RD" ] && { cp "$RD"/run.out "$RD"/run.err "$RD"/run.summary.txt "$RD"/run.json "$OUT/" 2>/dev/null; mkdir -p "$OUT/frames"; ls "$RD"/frames/* 2>/dev/null | tail -2 | while IFS= read -r f; do cp "$f" "$OUT/frames/"; done; }
  echo "B run rc=$rr wall $(( $(date +%s) - t4 )) s dir $RD" | tee -a "$OUT/steps.txt"
fi
kill $GW 2>/dev/null; pkill -f "$PK/.*/(scripts/nps5|play)" 2>/dev/null; echo "free GB end: $(free)" | tee -a "$OUT/info.txt"; exit $rc
