#!/bin/bash
# A synthetic bundle for looking at the UI without real games: invented names, no game content. The one cover image is our own app icon.
#   scripts/make_fixture.sh DIR [BIN]    BIN = a built NPS5Launcher binary (for the icon image); then: BIN --snapshot out.png --bundle DIR
set -euo pipefail
D="${1:?usage: make_fixture.sh DIR [NPS5Launcher binary]}"; BIN="${2:-}"
rm -rf "$D"; mkdir -p "$D/games/DLC" "$D/nativeps5/games" "$D/scratch/apps"
printf '#!/bin/bash\n# play (fixture): ./play GAME [--build-only] [--prepare-only]  ./play --export-save GAME  --dlc FOLDER | --no-dlc  ./play --pack GAME|ALL  ./play --unpack FILE.zip\nsed -n 2p "$0"\n' > "$D/play"; chmod +x "$D/play"
n=0
while IFS='|' read -r id name state; do
  mkdir -p "$D/nativeps5/games/$id"; printf 'name\t%s\n' "$name" > "$D/nativeps5/games/$id/game.tsv"
  case "$state" in
    missing) ;;
    fresh) head -c 4096 /dev/zero > "$D/games/$id.pkg";;
    ready|played)
      mkdir -p "$D/games/$id/sce_sys"; printf '{"titleId":"%s"}' "$id" > "$D/games/$id/sce_sys/param.json"
      a="$D/scratch/apps/$name.app/Contents"; mkdir -p "$a/MacOS"
      plutil -create xml1 "$a/Info.plist"; plutil -insert CFBundleIdentifier -string "com.nativeps5.$id" "$a/Info.plist"
      printf '#!/bin/sh\n' > "$a/MacOS/nps5-title"; chmod +x "$a/MacOS/nps5-title"; date '+%F %T' > "$D/scratch/apps/.$id.built"
      if [ "$state" = played ]; then
        mkdir -p "$D/scratch/userdata/$id/user/savedata0" "$D/scratch/runs/$id/release_play_m5_1216_120000"; echo x > "$D/scratch/userdata/$id/user/savedata0/s"
        if [ -n "$BIN" ]; then t="$(mktemp -d)"; "$BIN" --render-icon "$t" >/dev/null; cp "$t/icon_512x512@2x.png" "$D/games/$id/sce_sys/icon0.png"; rm -rf "$t"; fi
      fi;;
  esac
done <<'L'
PPSA90001|Lumen Drift|played
PPSA90002|Harbor of Glass|ready
PPSA90003|Copper Tide|fresh
PPSA90004|Night Orchard|fresh
PPSA90005|Sable & Spire|ready
PPSA90006|Paper Comets|missing
PPSA90007|Kite Runner Zero|missing
PPSA90008|Velvet Engine|fresh
L
echo "fixture bundle: $D"
