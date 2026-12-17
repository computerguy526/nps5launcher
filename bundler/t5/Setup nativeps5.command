#!/bin/bash
# Setup nativeps5.command - double-click on the T5 (or: bash "/Volumes/<drive>/nps5-transport/nps5-v20-final/Setup nativeps5.command" ASTRO PLAYROOM)
#
# Sets up nativeps5 v2.0 on this Mac so each game then starts with one double-click:
#   1. copies the bundle to ~/nativeps5-v2.0 (internal disk; the T5 is exFAT and cannot run it)
#   2. copies the chosen games (and their add-ons) from the T5 into ~/nativeps5-v2.0/games
#   2b. if a packed game (built on another Mac: ./play --pack) is on the T5 in nps5-transport/packs/<ID>/, installs it too, so this Mac
#       skips the 15-40 minute translation (only the shader cache is made here, about 10-20 minutes, once per game)
#   3. makes "Play <GAME>.command" in ~/nativeps5-v2.0 and opens that folder.
# With no names it asks which games to copy (default ASTRO). Safe to run again: finished copies are skipped,
# an interrupted copy continues, a newer bundle zip replaces the bundle (games, saves and caches are kept).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
T5="$(cd "$HERE/../.." && pwd)"
PS5="$T5/ps5"
ZIP="$HERE/nps5-v20.zip"
B="$HOME/nativeps5-v2.0"

say() { echo "setup: $*"; }
die() { echo; echo "setup: $*" >&2; echo "Press Enter to close."; read -r _; exit 1; }
free_gb() { df -g "$HOME" | awk 'NR==2{print $4}'; }

[ "$(uname -m)" = arm64 ] || die "this Mac is not Apple silicon (or Terminal runs under Rosetta)."
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's Command Line Tools are needed once. A window opens: click Install, wait until it finishes,"
  echo "then double-click this file again."
  xcode-select --install
  echo "Press Enter to close."; read -r _; exit 2
fi

# --- which games
GAMES=("$@")
if [ ${#GAMES[@]} = 0 ]; then
  echo "Which games should be copied to this Mac? (space separated; Enter = ASTRO)"
  echo "  ASTRO  PLAYROOM  SPARTA  SHINOBI  RAYMAN   (or ALL)"
  read -r line; [ -n "$line" ] || line=ASTRO
  read -r -a GAMES <<< "$line"
fi
up=(); for g in "${GAMES[@]}"; do up+=("$(echo "$g" | tr '[:lower:]' '[:upper:]')"); done; GAMES=("${up[@]}")
[ "${GAMES[0]}" = ALL ] && GAMES=(ASTRO PLAYROOM SPARTA SHINOBI RAYMAN)

src_dir() { case "$1" in
  ASTRO) echo "$PS5/PPSA21567";; PLAYROOM) echo "$PS5/PPSA01325";; SPARTA) echo "$PS5/PPSA28997";;
  SHINOBI) echo "$PS5/PSA19461";; RAYMAN) echo "$PS5/PPSA34056-pkg";; *) return 1;; esac; }
title_id() { case "$1" in ASTRO) echo PPSA21567;; PLAYROOM) echo PPSA01325;; SPARTA) echo PPSA28997;; SHINOBI) echo PPSA19461;; RAYMAN) echo PPSA34056;; esac; }
dlc_dir() { case "$1" in RAYMAN) echo "$PS5/PPSA34056-DLC";; SHINOBI) echo "$PS5/PSA19461/DLC";; *) echo "";; esac; }
for g in "${GAMES[@]}"; do src_dir "$g" >/dev/null || die "unknown game '$g' (ASTRO PLAYROOM SPARTA SHINOBI RAYMAN ALL)"; done

# --- 1. bundle
STAMP="$(stat -f "%z %m" "$ZIP" 2>/dev/null)"
if [ ! -x "$B/play" ] || [ "$(cat "$B/.from-zip" 2>/dev/null)" != "$STAMP" ]; then
  [ -f "$ZIP" ] || die "bundle zip not found: $ZIP"
  say "unpacking the bundle to $B ..."
  TMP="$HOME/.nativeps5-unpack.$$"; rm -rf "$TMP"; mkdir -p "$TMP"
  ditto -x -k "$ZIP" "$TMP" || die "unpacking failed"
  NEW="$(ls -d "$TMP"/*/ | head -1)"; NEW="${NEW%/}"
  if [ -d "$B" ]; then   # newer bundle: keep the player's games, scratch (built games, caches, saves) and out
    for keep in games scratch out; do [ -d "$B/$keep" ] && { rm -rf "$NEW/$keep"; mv "$B/$keep" "$NEW/$keep"; }; done
    mv "$B" "$B.old-$(date +%m%d-%H%M)"
  fi
  mv "$NEW" "$B" && rm -rf "$TMP"
  xattr -dr com.apple.quarantine "$B" 2>/dev/null
  echo "$STAMP" > "$B/.from-zip"
  say "bundle ready."
fi
mkdir -p "$B/games/DLC"

# --- 2. games
copy_one() {   # $1 source file, $2 destination file: resumable, verified by size
  local s="$1" d="$2" ss ds
  ss=$(stat -f %z "$s"); ds=$(stat -f %z "$d" 2>/dev/null || echo 0)
  [ "$ss" = "$ds" ] && { say "already here: $(basename "$d")"; return 0; }
  say "copying $(basename "$s") ($((ss/1073741824)) GB) ..."
  # plain cp into <name>.copying, progress from its size every 5 s, renamed when complete
  # (macOS's own rsync, openrsync, could hang at the end of a big copy from the exFAT T5)
  local t="$d.copying" pid n
  rm -f "$t"; cp "$s" "$t" & pid=$!
  while kill -0 "$pid" 2>/dev/null; do n=$(stat -f %z "$t" 2>/dev/null || echo 0)
    printf '\r  %3d %%  %d of %d GB   ' $(( n * 100 / ss )) $(( n / 1073741824 )) $(( ss / 1073741824 )); sleep 5; done
  wait "$pid" || { echo; echo "copy failed for $d"; rm -f "$t"; return 1; }
  printf '\r  100 %%  done%30s\n' ""
  [ "$(stat -f %z "$t")" = "$ss" ] || { echo "size check failed for $d"; rm -f "$t"; return 1; }
  mv -f "$t" "$d"
}
for g in "${GAMES[@]}"; do
  dir="$(src_dir "$g")"; id="$(title_id "$g")"
  [ -d "$dir" ] || die "$g: not found on the T5 ($dir)"
  pkg=""; for f in "$dir"/*.pkg; do case "$(basename "$f")" in ._*) continue;; esac; [ -f "$f" ] && { pkg="$f"; break; }; done
  [ -n "$pkg" ] || die "$g: no .pkg in $dir"
  name="$(basename "$pkg")"; case "$name" in *"$id"*) ;; *) name="$id-$name";; esac
  need=$(( $(stat -f %z "$pkg")/1073741824 + ${SETUP_EXTRA_GB:-25} ))
  have=$(free_gb)
  [ -f "$B/games/$name" ] || [ "$have" -ge "$need" ] || die "$g needs about $need GB free (package + first start), this Mac has $have GB."
  copy_one "$pkg" "$B/games/$name" || die "$g: copy failed"
  dd="$(dlc_dir "$g")"
  if [ -n "$dd" ] && [ -d "$dd" ]; then
    for f in "$dd"/*; do case "$(basename "$f")" in ._*) continue;; esac
      if [ -f "$f" ]; then copy_one "$f" "$B/games/DLC/$(basename "$f")" || die "$g add-on copy failed"
      elif [ -d "$f" ]; then say "copying add-on folder $(basename "$f") ..."; ditto "$f" "$B/games/DLC/$(basename "$f")" || die "$g add-on copy failed"; fi
    done
  fi
  # --- 2b. a packed game (translated app + unpacked game folder) from the T5: no translation on this Mac
  packed=""; pz=""; for f in "$T5/nps5-transport/packs/$id"/nps5-pack-*.zip "$HERE/../packs/$id"/nps5-pack-*.zip; do case "$(basename "$f")" in ._*) continue;; esac; [ -f "$f" ] && pz="$f"; done
  if [ -n "$pz" ]; then
    if [ -f "$B/scratch/apps/.$id.built" ]; then say "$g is already built on this Mac (the pack is not needed)"; packed=1
    else say "installing the packed $g from the T5 (no translation) ..."
      if "$B/play" --unpack "$pz"; then packed=1; else say "the pack of $g did not fit this bundle: $g is translated on its first start instead (15-40 minutes more)."; fi; fi
  fi
  # --- 3. double-click starter
  c="$B/Play $g.command"
  cat > "$c" <<EOF
#!/bin/bash
# double-click: starts $g. The window stays open at the end so the last lines can be read.
cd "\$(dirname "\$0")" || exit 3
echo "*** A WARM-UP WINDOW OPENS AND CLOSES BY ITSELF. IT IS NOT A CRASH. The game reopens a minute or two later. ***"
echo "(the first start of a game takes about 7-10 minutes: unpack, translate, shaders; a packed game only makes its shaders, 10-20 minutes)"
./play $g "\$@"; rc=\$?
[ \$rc = 0 ] || { echo; echo "play ended with exit code \$rc (README-M5.md, section 7). Press Enter to close."; read -r _; }
exit \$rc
EOF
  chmod +x "$c"; xattr -d com.apple.quarantine "$c" 2>/dev/null
done
xattr -dr com.apple.quarantine "$B" 2>/dev/null

echo
say "done. In the folder that opens now, double-click \"Play ${GAMES[0]}.command\" (one per game)."
say "Your saves: ASTRO, Playroom and SHINOBI start from yours. The T5 is no longer needed to play."
open "$B"
echo "Press Enter to close."; read -r _
