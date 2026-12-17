#!/bin/bash
# b3_e2e.sh: rundisp job script, runs ON box 3 with the LOCK held. Fresh-install e2e of the release bundle for one title:
#   ./play <T> --prepare-only (first start: translate + build + shader prepare), then PLAY_TEST window run (small window, muted, no rumble).
# env: E2E_TITLE=<title id>  (RUNDISP_DATA = its game path, from machines.json). Output to $RUNDISP_OUT (the job out dir).
set -uo pipefail
B=${E2E_BUNDLE:-$HOME/nps5val/bundle}; T=${E2E_TITLE:?}; OUT=${RUNDISP_OUT:-$PWD/out}; mkdir -p "$OUT"
G=${RUNDISP_DATA:?}; case "$G" in */eboot.bin) G=$(dirname "$G");; esac; case "$G" in /*) ;; *) G=$HOME/$G;; esac
free(){ df -g "$HOME" | awk 'NR==2{print $4}'; }
export HOME_ORIG=$HOME PLAY_KEEP_ENV=1 PLAY_MIN_BUILD_GB=${PLAY_MIN_BUILD_GB:-10} NPS5_GAME="$G" NPS5_HAPTICS=0 NPS5_RUMBLE_SCALE=0 NPS5_SHOW_FPS=1 KYTY_FLIGHTREC=1 PATH=/usr/bin:/bin:/usr/sbin:/sbin
cd "$B" || exit 6; echo "free GB at start: $(free); game $G" | tee "$OUT/info.txt"
( while :; do sleep 10; [ "$(free)" -lt "${E2E_STOP_GB:-12}" ] && { echo "DISK GUARD: free $(free) GB < ${E2E_STOP_GB:-12}: killing play" >> "$OUT/guard.txt"; pkill -f "$B/(scripts/nps5|play)" 2>/dev/null; pkill -f "$B/ps5recomp/bin" 2>/dev/null; pkill -x ninja; pkill -x clang; break; }; done ) & GW=$!
[ -n "${E2E_UECVAR:-}" ] && export NPS5_UECVAR_LIST="$E2E_UECVAR"
[ -n "${E2E_REBUILD:-}" ] && { rm -f "scratch/apps/.$T.built"; echo "removed built marker for $T" >> "$OUT/info.txt"; }
t0=$(date +%s); NPS5_RUN_REASON="m5rel e2e prepare" ./play "$T" --prepare-only > "$OUT/prepare.out" 2>&1; rc=$?
echo "prepare rc=$rc wall $(( $(date +%s) - t0 )) s free $(free) GB" | tee "$OUT/prep.txt"; cp scratch/build-PPSA*.log scratch/prepare-PPSA*.log "$OUT/" 2>/dev/null
if [ $rc = 0 ]; then
  t1=$(date +%s); NPS5_RUN_REASON="m5rel e2e run" PLAY_TEST=1 PLAY_TEST_SECS=${S:-150} ./play "$T" > "$OUT/play.out" 2>&1; rr=$?
  RD=$(ls -dt scratch/runs/$T/m5test_* 2>/dev/null | head -1)
  [ -n "$RD" ] && { cp "$RD"/run.out "$RD"/run.err "$RD"/run.summary.txt "$RD"/run.json "$OUT/" 2>/dev/null; mkdir -p "$OUT/frames"; ls "$RD"/frames/* 2>/dev/null | tail -2 | while IFS= read -r f; do cp "$f" "$OUT/frames/"; done; ls "$RD" > "$OUT/rundir.ls"; }
  for d in scratch/buildhome/PPSA*/build; do i=$(basename "$(dirname "$d")"); [ "$i" = "$T" ] && [ -d "$d" ] && [ -f "scratch/apps/.$i.built" ] && rm -rf "$d"; done   # disk: AFTER the run (the tier1 lifter manifest is a runtime dep)
  echo "run rc=$rr wall $(( $(date +%s) - t1 )) s dir $RD" | tee "$OUT/runrc.txt"
fi
kill $GW 2>/dev/null; pkill -f "$B/(scripts/nps5|play)" 2>/dev/null; echo "free GB end: $(free)" | tee -a "$OUT/info.txt"; exit $rc
