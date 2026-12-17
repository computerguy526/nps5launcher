#!/bin/bash
# t5pack.sh: packs the portable nativeps5 bundle + the player's game dumps + saves onto an external drive (called "the T5" below)
# so everything can be carried to another Mac. Settings (NPS5_SRC NPS5_REV RECOMP_SRC RECOMP_REV LIBS ...): config file via BUNDLER_CONF=FILE or the environment, see bundler.conf.example.
#   t5pack.sh [TITLE...|--all] [--no-dumps] [--dry-run] [--prune] [--keep N] [--reuse] [--no-verify]
#   t5pack.sh --install-autorun | --uninstall-autorun      (optional LaunchAgent: only shows a notification when the T5 is mounted; copies nothing)
# TITLE = ASTRO PLAYROOM SPARTA RAYMAN SHINOBI or a title id (PPSA21567 ...). Default: ASTRO. --all = every game profile of the nps5 RC tree that has a dump (titles/<ID>.env, or a .pkg under <T5>/ps5/).
# The drive: T5=/Volumes/<name>, else /Volumes/${T5PACK_DRIVE_NAME:-T5}, else the one mounted volume that already has nps5-transport/ (any name).
# What it does, in order:
#   1 checks: T5 mounted, battery (not below 30 % on battery), free space on the T5 (refuses when less than 20 GB would stay free)
#   2 builds the bundle with tools/assemble.sh (about 1 min; --reuse keeps the last assembly of the same RC)
#   3 writes <log dir>/build/<rc>/{nps5-v20rc.zip (ditto, keeps symlinks/perms/signatures), nps5-v20rc.tar.zst}
#   4 copies (resumable; a file gets its final name only when complete, then its sha256 is checked) to <T5>/nps5-transport/<rc>/ : the zip,
#     the tar.zst, and the folder itself when the T5 is APFS/HFS (exFAT: no symlinks or exec bits, the zip is the faithful copy there)
#   5 dumps (NPS5_PKG / GAME= of titles/<ID>.env; DLC beside it) -> nps5-transport/games/ and games/DLC/ (a dump already on the T5 is
#     referenced in place); saves -> nps5-transport/saves/<ID>/ (newest MASTER + ASTRO BESTOF)
#   6 verifies the copied zip (unpacks it to a temp dir: codesign of every Mach-O, no non-system library path), writes README-M5.md and,
#     last, MANIFEST.txt. A folder without MANIFEST.txt (or with .incomplete) is an interrupted copy: run again, it continues.
# Exit: 0 done | 3 done with warnings (a dump/save copy failed: see the log) | 4 refused / failed. Log: <log dir>/log/<date>.log (T5PACK_LOGD, default ~/.local/state/nps5-bundler/t5pack)
# Never deletes anything outside <T5>/nps5-transport/. Inside it only --prune removes bundle folders other than the newest N (--keep, default 2; never this one).
set -uo pipefail
export COPYFILE_DISABLE=1
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin
BUNDLER="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
[ -z "${BUNDLER_CONF:-}" ] || { e_NPS5_REV=${NPS5_REV:-}; e_RECOMP_REV=${RECOMP_REV:-}; e_NPS5_SRC=${NPS5_SRC:-}; e_RECOMP_SRC=${RECOMP_SRC:-}; e_LIBS=${LIBS:-}; e_PRIVACY_RE=${PRIVACY_RE:-}
  . "$BUNDLER_CONF"; for k in NPS5_REV RECOMP_REV NPS5_SRC RECOMP_SRC LIBS PRIVACY_RE; do eval "[ -z \"\$e_$k\" ] || $k=\$e_$k"; done; }
LOGD=${T5PACK_LOGD:-${XDG_STATE_HOME:-$HOME/.local/state}/nps5-bundler/t5pack}; FLOOR_GB=${T5PACK_FLOOR_GB:-20}; VOLS=${T5PACK_VOLUMES:-/Volumes}
export NPS5_SRC RECOMP_SRC RECOMP_REV LIBS 2>/dev/null; PRIV=${PRIVACY_RE:-"$(id -un)|$HOME"}; export PRIVACY_RE=$PRIV; DRIVE_NAME=${T5PACK_DRIVE_NAME:-T5}
WARN=0; LOG=/dev/null
log(){ echo "$(date +%T) $*" | tee -a "$LOG"; }
die(){ log "REFUSED: $*"; exit 4; }
warn(){ WARN=1; log "WARN: $*"; }

# ---- functions (the tests source this file with T5PACK_LIB=1) ----------------------------------------------------------------------
find_t5(){   # -> the drive's mount point, or nothing
  if [ -n "${T5:-}" ]; then printf '%s\n' "$T5"; return; fi
  [ -d "$VOLS/$DRIVE_NAME" ] && { printf '%s\n' "$VOLS/$DRIVE_NAME"; return; }
  local c=() v; for v in "$VOLS"/*/; do v="${v%/}"; [ -d "$v/nps5-transport" ] && c+=("$v"); done
  [ ${#c[@]} = 1 ] && printf '%s\n' "${c[0]}"
  [ ${#c[@]} -gt 1 ] && { echo "t5pack: several drives have nps5-transport/: ${c[*]}; say which with T5=/Volumes/<name>" >&2; return 1; }
  return 0
}
is_mounted(){ [ "${T5PACK_ASSUME_MOUNTED:-0}" = 1 ] && [ -d "$1" ] && return 0; mount | grep -F -q " on $1 ("; }
fs_of(){ [ -n "${T5PACK_FS:-}" ] && { echo "$T5PACK_FS"; return; }; mount | grep -F " on $1 (" | head -1 | sed 's/.* (\([a-z0-9]*\)[,)].*/\1/'; }
free_kb(){ df -Pk "$1" | awk 'NR==2{print $4}'; }
size_kb(){ du -sk "$1" 2>/dev/null | awk '{s+=$1} END{print s+0}'; }
sha(){ shasum -a 256 "$1" | awk '{print $1}'; }
# copy_in SRC DESTDIR: resumable copy; the destination file only gets its name when complete (partial data waits in .t5pack-partial/)
copy_in(){ local src="$1" dd="$2"; mkdir -p "$dd" || return 1
  rsync -rt --exclude '._*' --partial-dir=.t5pack-partial ${3:+"$3"} "$src" "$dd/" >> "$LOG" 2>&1; }
# copy_file_verified SRC DESTDIR: copy_in + the same sha256 on both sides (a mismatch is copied again once)
copy_file_verified(){ local src="$1" dd="$2" b; b=$(basename "$src")
  copy_in "$src" "$dd" || return 1
  [ "$(sha "$src")" = "$(sha "$dd/$b")" ] && return 0
  rm -f "$dd/$b"; copy_in "$src" "$dd" && [ "$(sha "$src")" = "$(sha "$dd/$b")" ]; }
# zip_atomic SRCDIR OUTZIP: ditto to OUTZIP.part, then rename
zip_atomic(){ local s="$1" z="$2"; rm -f "$z.part"
  (cd "$(dirname "$s")" && ditto -c -k --sequesterRsrc --keepParent "$(basename "$s")" "$z.part") >> "$LOG" 2>&1 && mv -f "$z.part" "$z"; }
# prune DEST KEEP: remove nps5-v20rc-* bundle folders of DEST other than the newest 2 and other than KEEP; only real dirs inside DEST
# A slot counts only for a COMPLETE bundle (MANIFEST.txt, no .incomplete), ranked by its MANIFEST time (exFAT dir mtimes move); KEEP counts as one.
# Incomplete folders other than KEEP are interrupted copies: removed.
prune(){ local dest="$1" keep="$2" nkeep="${3:-2}" real old n=1; real=$(cd "$dest" && pwd -P) || return 1
  local all=(); while IFS= read -r old; do all+=("${old%/MANIFEST.txt}"); done < <(cd "$real" && ls -1t nps5-v20rc-*/MANIFEST.txt 2>/dev/null)
  local d; for d in "$real"/nps5-v20rc-*/; do d=$(basename "$d"); [ -f "$real/$d/MANIFEST.txt" ] && [ ! -e "$real/$d/.incomplete" ] && continue
    [ "$d" = "$keep" ] && continue; [ -d "$real/$d" ] && [ ! -L "$real/$d" ] || continue; log "prune (incomplete) $real/$d"; rm -rf "${real:?}/$d"; done
  for old in "${all[@]+"${all[@]}"}"; do
    [ "$old" = "$keep" ] && continue; [ -f "$real/$old/MANIFEST.txt" ] && [ ! -e "$real/$old/.incomplete" ] || continue   # (gone already: no slot)
    n=$((n + 1)); [ $n -le "$nkeep" ] && continue
    case "$old" in nps5-v20rc-*) ;; *) continue;; esac; [ -d "$real/$old" ] && [ ! -L "$real/$old" ] || continue
    log "prune $real/$old"; rm -rf "${real:?}/$old"; done; }
privacy_hits(){ grep -r -a -l -E "$PRIV" "$@" 2>/dev/null; }
verify_zip(){   # verify_zip ZIP: unpack, every Mach-O passes codesign --verify, no non-system library path
  local z="$1" t rc=0 f; t=$(mktemp -d "${TMPDIR:-/tmp}/t5verify.XXXXXX") || return 1
  ditto -x -k "$z" "$t" >> "$LOG" 2>&1 || { rm -rf "$t"; log "verify: the zip does not unpack"; return 1; }
  while IFS= read -r -d '' f; do file -b "$f" | grep -q Mach-O || continue
    codesign --verify "$f" >> "$LOG" 2>&1 || { log "verify: codesign fails: ${f#$t/}"; rc=1; }; done < <(find "$t" -type f -print0)
  [ -L "$t/nps5-v20rc/deps/ffmpeg/lib/libavcodec.dylib" ] || { log "verify: symlinks lost"; rc=1; }
  [ -x "$t/nps5-v20rc/play" ] || { log "verify: play is not executable"; rc=1; }
  if [ -f "$BUNDLER/tools/machofix.py" ]; then python3 -I "$BUNDLER/tools/machofix.py" check "$t/nps5-v20rc" >> "$LOG" 2>&1 || { log "verify: a library names a path outside the bundle/system"; rc=1; }; fi
  rm -rf "$t"; return $rc; }

dump_of(){ local id=$1 e g=""; e=$NPS5_SRC/titles/$id.env   # NPS5_PKG in ENV= wins (GAME= is then only its stub folder); else GAME=
  if [ -f "$e" ]; then g=$(sed -n 's/^ENV=//p' "$e" | head -1 | tr -d '"' | tr ' ' '\n' | sed -n 's/^NPS5_PKG=//p' | head -1)
    [ -n "$g" ] && [ -e "$g" ] || g=$(sed -n 's/^GAME=//p' "$e" | head -1 | sed -e 's/^"//' -e 's/"$//'); fi
  [ -n "$g" ] && [ -e "$g" ] || g=$(t5_dump "$id"); [ -n "$g" ] && [ -e "$g" ] && printf '%s\n' "$g"; }
# a .pkg already on the T5 under ps5/ whose folder or file name has the id (or the id without its first P: "PSA19461"); DLC folders skipped
t5_dump(){ [ -n "${T5:-}" ] && [ -d "$T5/ps5" ] || return 1; local short=${1#P}
  find "$T5/ps5" -maxdepth 2 -type f -name '*.pkg' ! -name '._*' ! -path '*DLC*' 2>/dev/null | LC_ALL=C sort | while IFS= read -r f; do
    case "${f#$T5/ps5/}" in *"$short"*) printf '%s\n' "$f"; break;; esac; done; }
title_word(){ case "$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')" in ASTRO|ASTROBOT) echo PPSA21567;; PLAYROOM) echo PPSA01325;; SPARTA) echo PPSA28997;;
  RAYMAN) echo PPSA34056;; SHINOBI) echo PPSA19461;; PPSA[0-9][0-9][0-9][0-9][0-9]) printf '%s\n' "$1" | tr '[:lower:]' '[:upper:]';; *) return 1;; esac; }
save_of(){ local v="SAVE_$1" p; p="${!v:-}"; [ -n "$p" ] && [ -d "$p" ] && printf '%s\n' "$p"; return 0; }   # saves to carry: SAVE_<TITLEID>=/path/to/a/save/folder (one per title)

main(){
  mkdir -p "$LOGD/log" "$LOGD/build" || exit 4; LOG=$LOGD/log/$(date +%Y%m%d-%H%M%S).log
  local DUMPFAIL=0 TITLES=() ALL=0 DUMPS=1 DRY=0 PRUNE=0 REUSE=0 VERIFY=1 MODE="" KEEP=2 a nextkeep=0
  for a in "$@"; do if [ $nextkeep = 1 ]; then case $a in [1-9]|[1-9][0-9]) KEEP=$a; nextkeep=0; continue;; *) die "--keep needs a number >= 1";; esac; fi; case $a in
    --keep) nextkeep=1;;
    --all) ALL=1;; --no-dumps) DUMPS=0;; --dry-run) DRY=1;; --prune) PRUNE=1;; --reuse) REUSE=1;; --rebuild) REUSE=0;; --no-verify) VERIFY=0;;
    --install-autorun|--uninstall-autorun) MODE=$a;;
    -h|--help) sed -n 2,22p "$0"; exit 0;;
    -*) die "unknown option $a";;
    *) local tw; tw=$(title_word "$a") || die "unknown argument $a (ASTRO PLAYROOM SPARTA RAYMAN SHINOBI or a title id)"; TITLES+=("$tw");; esac; done
  T5=$(find_t5) || die "cannot tell which drive is the T5"; [ -n "$T5" ] || T5=$VOLS/$DRIVE_NAME
  local DEST=$T5/nps5-transport P=$HOME/Library/LaunchAgents/local.t5pack.notify.plist
  if [ "$MODE" = --install-autorun ]; then
    mkdir -p "$HOME/Library/LaunchAgents"
    cat > "$P" <<X
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>local.t5pack.notify</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string>-c</string><string>ls -d /Volumes/*/nps5-transport >/dev/null 2>&amp;1 &amp;&amp; /usr/bin/osascript -e 'display notification "T5 connected: run t5pack.sh?" with title "nps5 transport"'</string></array>
<key>WatchPaths</key><array><string>/Volumes</string></array><key>ThrottleInterval</key><integer>300</integer></dict></plist>
X
    plutil -lint "$P" >> "$LOG" 2>&1 || die "the LaunchAgent plist is not valid ($P)"
    launchctl bootout "gui/$(id -u)" "$P" >> "$LOG" 2>&1 || true
    launchctl bootstrap "gui/$(id -u)" "$P" >> "$LOG" 2>&1 || die "launchctl bootstrap failed (see $LOG)"
    log "autorun installed (notification only): $P. Remove: t5pack.sh --uninstall-autorun"; exit 0
  elif [ "$MODE" = --uninstall-autorun ]; then
    launchctl bootout "gui/$(id -u)" "$P" >> "$LOG" 2>&1 || log "note: it was not loaded"; rm -f "$P"; log "autorun removed"; exit 0
  fi
  [ ${#TITLES[@]} = 0 ] && [ $ALL = 0 ] && TITLES=(PPSA21567)
  if [ $ALL = 1 ]; then TITLES=(); local f; for f in "$NPS5_SRC"/games/PPSA*/game.tsv; do TITLES+=("$(basename "$(dirname "$f")")"); done; fi   # titles without a dump are skipped below
  # 1 checks
  is_mounted "$T5" || die "the T5 is not mounted ($T5; another name: T5=/Volumes/<name> t5pack.sh ...)"
  [ -w "$T5" ] || die "the T5 is read-only ($T5)"
  if pmset -g batt | grep -q "Battery Power"; then local pct; pct=$(pmset -g batt | grep -o '[0-9]*%' | head -1 | tr -d %); [ "${pct:-100}" -ge 30 ] || die "on battery at $pct %: plug in the charger"; fi
  local FS; FS=$(fs_of "$T5")
  # 2 names
  export NPS5_REV=${NPS5_REV:?NPS5_REV (the nativeps5 commit to pack)}; : "${RECOMP_REV:?RECOMP_REV}" "${NPS5_SRC:?NPS5_SRC}" "${RECOMP_SRC:?RECOMP_SRC}" "${LIBS:?LIBS}"; local NP RC KS NAME BD
  NP=$(git -C "$NPS5_SRC" rev-parse --short "$NPS5_REV") && RC=$(git -C "$RECOMP_SRC" rev-parse --short "$RECOMP_REV") && KS=$(sha "$LIBS/keel_gpu.dylib" | cut -c1-8) || die "cannot name the RC (git / keel lib)"
  NAME=nps5-v20rc-$NP-$RC-$KS; BD=$LOGD/build/$NAME
  local need_kb=0 PLAN=() id g s b dlc sv
  for id in "${TITLES[@]}"; do
    if [ $DUMPS = 1 ]; then g=$(dump_of "$id") || { log "note: $id: no dump found (titles/$id.env NPS5_PKG / GAME=); skipped"; continue; }
      case "$g" in "$T5"/*) PLAN+=("dump $id $g is already on the T5: referenced in place, not copied");;
      *) s=$(size_kb "$g"); b=$(basename "$g"); [ -e "$DEST/games/$b" ] && s=$(( s > $(size_kb "$DEST/games/$b") ? s - $(size_kb "$DEST/games/$b") : 0 ))
         need_kb=$(( need_kb + s )); PLAN+=("dump $id $g ($(( s / 1024 )) MB to copy at most)")
         for dlc in "$(dirname "$g")/DLC" "$(dirname "$g")/$id-DLC"; do [ -d "$dlc" ] && { need_kb=$(( need_kb + $(size_kb "$dlc") )); PLAN+=("dlc  $id $dlc"); }; done;; esac; fi
    while IFS= read -r sv; do [ -n "$sv" ] && { need_kb=$(( need_kb + $(size_kb "$sv") )); PLAN+=("save $id $sv"); }; done < <(save_of "$id")
  done
  local bkb=1572864; [ -f "$BD/nps5-v20rc.zip" ] && bkb=$(( $(size_kb "$BD/nps5-v20rc.zip") + $(size_kb "$BD/nps5-v20rc.tar.zst") ))
  case $FS in apfs|hfs) [ -d "$BD/nps5-v20rc" ] && bkb=$(( bkb + $(size_kb "$BD/nps5-v20rc") ));; esac
  need_kb=$(( need_kb + bkb ))
  local fk left; fk=$(free_kb "$T5"); left=$(( (fk - need_kb) / 1048576 ))
  log "RC $NAME | T5 $T5 ($FS), $(( fk / 1048576 )) GB free, up to $(( need_kb / 1048576 )) GB to write, $left GB would remain (floor $FLOOR_GB)"
  for s in "${PLAN[@]+"${PLAN[@]}"}"; do log "  plan: $s"; done
  [ $left -ge "$FLOOR_GB" ] || die "it would leave $left GB free on the T5 (floor $FLOOR_GB GB)"
  if [ $DRY = 1 ]; then log "DRY RUN: nothing built, nothing copied ($([ -d "$BD/nps5-v20rc" ] && [ $REUSE = 1 ] && echo "would reuse $BD" || echo "would assemble $BD"))"; exit 0; fi
  # 3 bundle
  # a "+saves" bundle (assemble --with-saves) carries the USER's private saves: never packed for the T5/public path (saves go as the separate zips below)
  [ "${SAVES:-0}" = 1 ] && die "SAVES=1 is set: a bundle with saves is private and never packed here (unset SAVES)"
  { [ $REUSE = 1 ] && { [ -e "$BD/nps5-v20rc/.PRIVATE-SAVES" ] || [ -d "$BD/nps5-v20rc/saves" ]; }; } && die "$BD/nps5-v20rc is a +saves bundle (private): remove it and run without --reuse"
  if [ ! -d "$BD/nps5-v20rc" ] || [ $REUSE = 0 ]; then
    log "building the bundle ($NAME)"; rm -rf "$BD"; mkdir -p "$BD"
    BUNDLE=$BD/nps5-v20rc bash "$BUNDLER/tools/assemble.sh" >> "$LOG" 2>&1 || die "assemble failed (see $LOG)"
  fi
  { [ -e "$BD/nps5-v20rc/.PRIVATE-SAVES" ] || [ -d "$BD/nps5-v20rc/saves" ] || grep -q '^+saves' "$BD/nps5-v20rc/VERSION.txt"; } && die "the assembled bundle is a +saves bundle (private): never packed"
  # a bundle that was played from, or carries packs (nps5-pack-*.zip from ./play --pack), holds game content: never packed (public/T5 bundles come from a fresh assembly)
  { ls "$BD"/nps5-v20rc/out/packs/nps5-pack-*.zip >/dev/null 2>&1 || ls -d "$BD"/nps5-v20rc/out/*.app "$BD"/nps5-v20rc/*.app >/dev/null 2>&1 || ls -d "$BD"/nps5-v20rc/scratch/apps/*.app >/dev/null 2>&1 || ls -d "$BD"/nps5-v20rc/scratch/game/*/app0 >/dev/null 2>&1; } && die "the bundle holds built games, game apps or nps5-pack zips (scratch/apps, scratch/game, out/packs): private game content, never packed"
  grep -q "^nps5 $NP " "$BD/nps5-v20rc/VERSION.txt" || die "the assembled bundle is not nps5 $NP (VERSION.txt: $(grep '^nps5 ' "$BD/nps5-v20rc/VERSION.txt")); run without --reuse"
  # dumps that already live on the T5: a pointer (path relative to the volume root) goes into games/; ./play finds it on whichever volume is mounted
  rm -f "$BD/nps5-v20rc/games/dump-location.txt"
  for id in "${TITLES[@]}"; do g=$(dump_of "$id") || continue; case "$g" in "$T5"/*) printf '%s %s\n' "$id" "${g#$T5/}" >> "$BD/nps5-v20rc/games/dump-location.txt";; esac; done
  local hits; hits=$(privacy_hits "$BD/nps5-v20rc" "$BUNDLER/tools/files/README-M5.md")
  [ -z "$hits" ] || die "privacy gate: $(printf '%s\n' "$hits" | wc -l | tr -d ' ') files with a private name: $(printf '%s\n' "$hits" | head -3 | tr '\n' ' ')"
  rm -f "$BD/nps5-v20rc.zip" "$BD/nps5-v20rc.tar.zst" "$BD/nps5-v20rc.tar.zst.part"
  zip_atomic "$BD/nps5-v20rc" "$BD/nps5-v20rc.zip" || die "zip failed"
  (cd "$BD" && tar -cf - nps5-v20rc | zstd -3 -T4 -q -o nps5-v20rc.tar.zst.part) >> "$LOG" 2>&1 && mv -f "$BD/nps5-v20rc.tar.zst.part" "$BD/nps5-v20rc.tar.zst" || die "tar.zst failed"
  # space again, now with the real sizes
  fk=$(free_kb "$T5"); [ $(( (fk - (need_kb - bkb) - $(size_kb "$BD/nps5-v20rc.zip") - $(size_kb "$BD/nps5-v20rc.tar.zst")) / 1048576 )) -ge "$FLOOR_GB" ] || die "the T5 would go below $FLOOR_GB GB free"
  # 4 copy
  mkdir -p "$DEST/$NAME" "$DEST/games/DLC" "$DEST/saves" || die "cannot write the T5"
  : > "$DEST/$NAME/.incomplete"; rm -f "$DEST/$NAME/MANIFEST.txt"
  copy_file_verified "$BD/nps5-v20rc.zip" "$DEST/$NAME" || die "copy of the zip failed or its sha256 differs (run again: it continues)"
  copy_file_verified "$BD/nps5-v20rc.tar.zst" "$DEST/$NAME" || die "copy of the tar.zst failed or its sha256 differs (run again: it continues)"
  case $FS in apfs|hfs) rsync -a --delete "$BD/nps5-v20rc/" "$DEST/$NAME/nps5-v20rc/" >> "$LOG" 2>&1 || warn "folder copy failed";;
    *) log "T5 is $FS: no symlinks/exec bits, so the folder is not copied; unpack the zip on the Mac";; esac
  for id in "${TITLES[@]}"; do
    if [ $DUMPS = 1 ] && g=$(dump_of "$id"); then case "$g" in "$T5"/*) log "dump $id: on the T5 already ($g): not copied";;
      *) log "dump $id: $g"
         if [ -d "$g" ]; then copy_in "$g" "$DEST/games/.incoming" --size-only && { rm -rf "$DEST/games/$(basename "$g").old"; [ -e "$DEST/games/$(basename "$g")" ] && mv "$DEST/games/$(basename "$g")" "$DEST/games/$(basename "$g").old"; mv "$DEST/games/.incoming/$(basename "$g")" "$DEST/games/" && rm -rf "$DEST/games/$(basename "$g").old"; } || { warn "dump copy of $id failed (the partial copy waits in games/.incoming; run again)"; DUMPFAIL=1; }
         else copy_file_verified "$g" "$DEST/games" || { warn "dump copy of $id failed"; DUMPFAIL=1; }; fi
         for dlc in "$(dirname "$g")/DLC" "$(dirname "$g")/$id-DLC"; do [ -d "$dlc" ] && { copy_in "$dlc/" "$DEST/games/DLC" --size-only || { warn "DLC copy of $id failed"; DUMPFAIL=1; }; }; done;; esac; fi
    while IFS= read -r sv; do [ -n "$sv" ] || continue; mkdir -p "$DEST/saves/$id"
      zip_atomic "$sv" "$DEST/saves/$id/$(basename "$sv").zip" && log "save $id: $(basename "$sv")" || warn "save $id: $(basename "$sv") not written"; done < <(save_of "$id")
  done
  # 6 verify, readme, manifest (last: its presence means the copy is complete)
  if [ $VERIFY = 1 ]; then verify_zip "$DEST/$NAME/nps5-v20rc.zip" && log "verify: the zip on the T5 unpacks, codesign ok, no outside library paths" || die "verify of the copied zip failed (see $LOG)"; fi
  cp -X "$BUNDLER/tools/files/README-M5.md" "$DEST/$NAME/README-M5.md" || warn "README not copied"
  if [ $DUMPFAIL = 1 ]; then log "a dump copy failed: the transport stays marked .incomplete (no MANIFEST); run again"; [ $PRUNE = 1 ] && prune "$DEST" "$NAME" "$KEEP"; exit 3; fi
  { echo "nps5 transport $(date '+%F %T')"; echo "RC: $NAME"; cat "$BD/nps5-v20rc/VERSION.txt"; echo "sizes:"; (cd "$DEST" && du -sh "$NAME"/* games/* saves/* 2>/dev/null); echo "sha256:"; (cd "$DEST/$NAME" && shasum -a 256 nps5-v20rc.zip nps5-v20rc.tar.zst); } > "$DEST/$NAME/MANIFEST.txt.part" && mv -f "$DEST/$NAME/MANIFEST.txt.part" "$DEST/$NAME/MANIFEST.txt" || warn "MANIFEST not written"
  rm -f "$DEST/$NAME/.incomplete"
  [ $PRUNE = 1 ] && prune "$DEST" "$NAME" "$KEEP"
  find "$DEST" \( -name '._*' -o -name '.t5pack-partial' \) -prune -exec rm -rf {} + 2>/dev/null
  log "done$([ $WARN = 1 ] && echo " WITH WARNINGS (see above)"). T5 free now $(( $(free_kb "$T5") / 1048576 )) GB. Manifest: $DEST/$NAME/MANIFEST.txt"
  [ $WARN = 1 ] && exit 3; exit 0
}
[ "${T5PACK_LIB:-0}" = 1 ] || main "$@"
