#!/bin/bash
# addsaves.sh BUNDLE: put the user's saves into an assembled bundle (PRIVATE; never for publishing). Called by assemble*.sh --with-saves; also usable alone.
#   Per bundled title (nativeps5/games/PPSA*): saves/<ID>/save/ (a userdata-shaped copy: savedata/ download0/ data/ ...) + saves/<ID>/SOURCE.txt;
#   saves/SAVES.txt lists title, source, mtime, sha of every one; VERSION.txt gets a "+saves" first line; .PRIVATE-SAVES marks the bundle (t5pack refuses it).
#   Default titles (default set): ASTRO PPSA21567, Playroom PPSA01325, SHINOBI PPSA19461; any other title only with SAVE_<ID>=/path (Rayman: SAVE_PPSA34056).
#   Source per title = what the user's playtest launcher starts from: SAVE_<ID>=/path wins; ASTRO: the MASTER whose savedata files were written last;
#   Playroom: the newest "<live>.bak-MASTER-2*" archive of the live "ASTRO_s PLAYROOM [PPSA01325]" save (newest progress), else the live one; SHINOBI: the newest savedata.bak-MASTER-*.
#   Sources are only read (copied), never changed.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COPYFILE_DISABLE=1
B="${1:?addsaves.sh BUNDLE}"; [ -d "$B/nativeps5/games" ] || { echo "addsaves: $B is not a bundle" >&2; exit 2; }
# where the player's saves live is machine-specific: no defaults, name the sources (SAVE_<ID> per title, or the four below)
AD="${SAVE_ASTRO_DIR:-}"; RX="${SAVE_RAYMAN_EXTRA:-}"; PRS="${SAVE_PLAYROOM_SRC:-}"; SHU="${SAVE_SHINOBI_DIR:-}"
DEFAULTS="PPSA21567 PPSA01325 PPSA19461"
newest(){ find "$1" -type f -exec stat -f '%m' {} + 2>/dev/null | sort -n | tail -1; }
saved(){ find "$1/savedata" -type f -exec stat -f '%m' {} + 2>/dev/null | sort -n | tail -1; }
treesha(){ (cd "$1" && find . -type f ! -name .DS_Store -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -c1-16); }
auto_src(){ case "$1" in
  PPSA21567) [ -n "$AD" ] || return 0;; PPSA01325) [ -n "$PRS" ] || return 0;; PPSA19461) [ -n "$SHU" ] || return 0;; esac; case "$1" in
  PPSA21567) for d in "$AD"/usermig.bak-MASTER-*; do t=$(saved "$d"); [ -n "$t" ] && echo "$t $d"; done | sort -n | tail -1 | cut -d' ' -f2-;;
  PPSA01325) ls -d "$PRS".bak-MASTER-2* 2>/dev/null | while read -r d; do [ -d "$d/user_10000000" ] && echo "$d"; done | sort | tail -1 | grep . || { [ -d "$PRS/user_10000000" ] && echo "$PRS"; };;
  PPSA19461) ls -d "$SHU"/savedata.bak-MASTER-20* 2>/dev/null | while read -r d; do [ -d "$d/user_10000000" ] && echo "$d"; done | sort | tail -1;; esac; }
mkdir -p "$B/saves"; : > "$B/saves/SAVES.txt.new"; n=0
printf 'title\tsource\tmtime\tsha256(tree,16)\n' >> "$B/saves/SAVES.txt.new"
for g in "$B"/nativeps5/games/PPSA*/game.tsv; do id=$(basename "$(dirname "$g")"); var="SAVE_$id"; src="${!var:-}"; how=override
  if [ -z "$src" ]; then src=$(auto_src "$id" || true); how=auto; fi
  if [ -z "$src" ]; then case " $DEFAULTS " in *" $id "*) echo "addsaves: $id: no save found (set SAVE_$id=/path)";; esac; continue; fi
  [ -d "$src" ] || { echo "addsaves: $id: source $src is not a folder" >&2; exit 1; }
  dst="$B/saves/$id"; rm -rf "$dst"; mkdir -p "$dst/save"
  if [ -d "$src/savedata" ]; then cp -R "$src/." "$dst/save/"
  elif [ -d "$src/user_10000000" ]; then mkdir -p "$dst/save/savedata"; cp -R "$src/." "$dst/save/savedata/"
    ex=""; [ "$id" = PPSA34056 ] && ex="$RX"; [ "$id" = PPSA19461 ] && ex="$SHU"
    [ -n "$ex" ] && for x in download0 data; do [ -d "$ex/$x" ] && cp -R "$ex/$x" "$dst/save/$x"; done
  else echo "addsaves: $id: $src has neither savedata/ nor user_10000000/" >&2; exit 1; fi
  find "$dst" -name .DS_Store -delete; chmod -R u+w "$dst"
  mt=$(date -r "$(newest "$src")" '+%F %T'); sh=$(treesha "$dst/save")
  printf 'source: %s\nsource-kind: %s\nlast written: %s\ntree sha256: %s\n' "$src" "$how" "$mt" "$sh" > "$dst/SOURCE.txt"
  printf '%s\t%s\t%s\t%s\n' "$id" "$src" "$mt" "$sh" >> "$B/saves/SAVES.txt.new"
  echo "addsaves: $id <- $src ($how, last written $mt)"; n=$((n+1)); done
[ $n -gt 0 ] || { echo "addsaves: no save found for any bundled title" >&2; rm -rf "$B/saves"; exit 1; }
mv "$B/saves/SAVES.txt.new" "$B/saves/SAVES.txt"
printf 'This bundle carries PRIVATE saves (saves/). Never publish it, never commit it.\n' > "$B/.PRIVATE-SAVES"
{ echo "+saves: PRIVATE bundle with the user's saves (saves/SAVES.txt); not for publishing"; cat "$B/VERSION.txt"; } > "$B/VERSION.txt.new" && mv "$B/VERSION.txt.new" "$B/VERSION.txt"
