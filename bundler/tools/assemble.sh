#!/bin/bash
# assemble.sh: build the portable nativeps5 bundle directory from release pins (laptop side only; the bundle itself has no build-machine paths).
#   assemble.sh --config FILE [--with-saves] [--sources-only]      (or BUNDLER_CONF=FILE; every setting can also come from the environment)
# Inputs (config file = a shell fragment, see bundler.conf.example; environment wins over the file):
#   NPS5_SRC / NPS5_REV         git checkout of the nativeps5 toolkit + the commit to archive (never the working tree)
#   RECOMP_SRC / RECOMP_REV     git checkout of the translator (ps5recomp) + its pin; it must sit exactly on the pin with no local change
#   LIBS                        dir with keel_gpu.dylib, kyty_gpu_psm.dylib, PROVENANCE.txt and anyps5/ (libSceAgc.prx libSceAgcDriver.prx libkernel.prx libc.prx libnps5_gpu.dylib, PROVENANCE.txt)
#   FW_DIR                      dir with the shared dylibs the app needs (ffmpeg set etc.; from a built app's Contents/Frameworks)
#   KK_DIR                      KosmicKrisp install dir (lib/libvulkan_kosmickrisp.dylib, share/vulkan/icd.d/*.json)
#   RECOMP_3RDPARTY             dir holding libatrac9/ minimp3/ spirv-cross/ sources
#   PKGFSD_BIN                  the nps5-pkgfsd binary
#   BUNDLE                      output dir (default ./nps5-bundle[+saves] in the current dir)
#   PRIVACY_RE                  egrep pattern of names that must not appear anywhere in the bundle (default: this user name and $HOME)
#   SCRUB_PAIRS                 file for scrub.py (see there), applied to the three built binaries
# Gates at the end (any failure = exit != 0, no half bundle left under the final name): every Mach-O loads only from the bundle or the
# system (machofix.py check), every Mach-O passes codesign --verify, 0 private names (binaries included), the entry files are there.
#   --with-saves (or SAVES=1): PRIVATE bundle that also carries the user's saves (addsaves.sh); default OFF, so a public bundle never has saves.
#   Name <bundle>+saves, VERSION.txt line "+saves", marker .PRIVATE-SAVES; t5pack refuses it. Source per title: SAVE_<TITLEID>=/path.
#   --sources-only: only the text parts (nativeps5 archive, recomp source + patches, entry files, README), no binaries/libs/gates; for checks on a small disk.
set -euo pipefail
WITH_SAVES=${SAVES:-0}; SRC_ONLY=0; CONF=${BUNDLER_CONF:-}
while [ $# -gt 0 ]; do case "$1" in --with-saves) WITH_SAVES=1;; --sources-only) SRC_ONLY=1;; --config) CONF="${2:?--config FILE}"; shift;; *) echo "assemble: unknown option $1" >&2; exit 2;; esac; shift; done
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin COPYFILE_DISABLE=1
BUNDLER="$(cd "$(dirname "$0")/.." && pwd)"          # the bundler/ folder: tools/files, tools/patches
CONF_KEYS="NPS5_SRC NPS5_REV RECOMP_SRC RECOMP_REV LIBS FW_DIR KK_DIR RECOMP_3RDPARTY PKGFSD_BIN BUNDLE PRIVACY_RE SCRUB_PAIRS"
for k in $CONF_KEYS; do eval "e_$k=\${$k:-}"; done   # remember the environment: it wins over the file
if [ -n "$CONF" ]; then [ -f "$CONF" ] || { echo "assemble: config $CONF not found" >&2; exit 2; }; . "$CONF"; fi
for k in $CONF_KEYS; do eval "[ -z \"\$e_$k\" ] || $k=\$e_$k"; done
need(){ for k in "$@"; do eval "[ -n \"\${$k:-}\" ]" || { echo "assemble: $k is not set (config file or environment)" >&2; exit 2; }; done; }
need NPS5_SRC NPS5_REV RECOMP_SRC RECOMP_REV
[ "$SRC_ONLY" = 1 ] || need LIBS FW_DIR KK_DIR RECOMP_3RDPARTY PKGFSD_BIN
FINAL=${BUNDLE:-$PWD/nps5-bundle$([ "$WITH_SAVES" = 1 ] && echo +saves)}
WT_NPS5=$NPS5_SRC; WT_RECOMP=$RECOMP_SRC
# the Go binaries are built from the recomp checkout: it must sit exactly on the pin, with no local change
[ "$(git -C "$WT_RECOMP" rev-parse HEAD)" = "$(git -C "$WT_RECOMP" rev-parse "$RECOMP_REV^{commit}")" ] || { echo "assemble: recomp checkout is not on $RECOMP_REV" >&2; exit 1; }
[ -z "$(git -C "$WT_RECOMP" status --porcelain --untracked-files=no)" ] || { echo "assemble: recomp checkout has local changes" >&2; exit 1; }
PRIV=${PRIVACY_RE:-"$(id -un)|$HOME"}
export SCRUB_PAIRS
B="$FINAL.assembling"; rm -rf "$B"; trap 'echo "assemble: FAILED at line $LINENO" >&2' ERR
mkdir -p "$B"/{bin,ps5recomp/bin,anyps5/build-arm64/core/libs/libs/unpatched,kyty/build-arm64,build/kosmickrisp/install-arm64/lib,build/kosmickrisp/install-arm64/share/vulkan/icd.d,games/DLC,scratch,deps/ffmpeg,licenses}
U="$B/anyps5/build-arm64/core/libs/libs/unpatched"
# 1 nps5 toolkit (a commit, never the working tree)
git -C "$WT_NPS5" archive --prefix=nativeps5/ "$NPS5_REV" | tar -C "$B" -x
# 2 translator: source (runtime sources compiled on the Mac) + trimpath binaries
git -C "$WT_RECOMP" archive "$RECOMP_REV" | tar -C "$B/ps5recomp" -x
# recomp fixes found by the M5 review, not yet in a recomp commit (tools/patches/*.patch, applied in name order; a patch that does not apply = error)
# A patch the recomp source already contains (a newer recomp release merged it) is skipped, so one bundler builds v2.0 and v2.0.1.
for p in "$BUNDLER"/tools/patches/recomp-*.patch; do [ -f "$p" ] || continue
  if patch -s -p1 -R --dry-run -f -d "$B/ps5recomp" < "$p" >/dev/null 2>&1; then echo "recomp patch $(basename "$p"): already in the recomp source, skipped"; continue; fi
  patch -s -p1 -d "$B/ps5recomp" < "$p"; echo "recomp patch $(basename "$p")" >> "$B/.patches"; done
rm -rf "$B"/ps5recomp/{vendor,tests,docs,scripts}
if [ "$SRC_ONLY" = 0 ]; then
for d in libatrac9 minimp3 spirv-cross; do mkdir -p "$B/ps5recomp/3rdparty/$d"; rsync -a --exclude .git "$RECOMP_3RDPARTY/$d/" "$B/ps5recomp/3rdparty/$d/"; done
(cd "$WT_RECOMP" && GOFLAGS=-mod=vendor go build -trimpath -buildvcs=false -o "$B/ps5recomp/bin/ps4-recomp" ./cmd/ps4-recomp && GOFLAGS=-mod=vendor go build -trimpath -buildvcs=false -o "$B/ps5recomp/bin/nps5" ./cmd/nps5 && GOFLAGS=-mod=vendor go build -trimpath -buildvcs=false -o "$B/ps5recomp/bin/uecvar" ./cmd/uecvar)   # uecvar: ./play makes the Unreal cvar list of SAROS/Cronos from the player's own eboot
# 3 AnyPS5 RC libs (libs/anyps5: anyps5-rc-pad, built by b1_build_anyps5.sh; its PROVENANCE.txt names the commit) + the dylibs the app needs (closed set; machofix below points every one of them inside the bundle)
A=$LIBS/anyps5; for f in libSceAgc.prx libSceAgcDriver.prx libkernel.prx libc.prx libnps5_gpu.dylib; do cp "$A/$f" "$U/"; done
FW="$FW_DIR"
for f in "$FW"/*.dylib; do b=$(basename "$f"); case $b in libnps5_gpu.dylib|libvulkan_kosmickrisp.dylib) ;; *) cp "$f" "$U/";; esac; done
# 4 Keel library + the Metal renderer library (cache prepare checks it even for --runtime keel): libs/PROVENANCE.txt names the commit
cp "$LIBS/keel_gpu.dylib" "$B/kyty/build-arm64/keel_gpu.dylib"; cp "$LIBS/kyty_gpu_psm.dylib" "$B/kyty/build-arm64/kyty_gpu_psm.dylib"
# 5 KosmicKrisp
K=$KK_DIR; cp "$K/lib/libvulkan_kosmickrisp.dylib" "$B/build/kosmickrisp/install-arm64/lib/"; cp "$K"/share/vulkan/icd.d/*.json "$B/build/kosmickrisp/install-arm64/share/vulkan/icd.d/"
python3 -I - "$B/build/kosmickrisp/install-arm64/share/vulkan/icd.d/kosmickrisp_mesa_icd.aarch64.json" <<'PY'
import json,sys
f=sys.argv[1]; j=json.load(open(f)); j["ICD"]["library_path"]="../../../lib/libvulkan_kosmickrisp.dylib"; json.dump(j,open(f,"w"),indent=2)
PY
# 6 headers/libs for compiling the translated game: ffmpeg (shared) and FreeType (static)
F=/opt/homebrew/opt/ffmpeg; mkdir -p "$B/deps/ffmpeg/include" "$B/deps/ffmpeg/lib"
for m in libavcodec libavformat libavutil libswscale libswresample; do cp -R "$F/include/$m" "$B/deps/ffmpeg/include/"; done
for m in avcodec avformat avutil swscale swresample; do cp "$U/lib$m."[0-9]*.dylib "$B/deps/ffmpeg/lib/"; (cd "$B/deps/ffmpeg/lib" && v=$(ls lib$m.[0-9]*.dylib | head -1) && ln -sf "$v" "lib$m.dylib"); done
FT="$B/ps5recomp/3rdparty/freetype"; mkdir -p "$FT/lib" "$FT/include"; cp -R /opt/homebrew/opt/freetype/include/freetype2 "$FT/include/"; cp /opt/homebrew/opt/freetype/lib/libfreetype.a /opt/homebrew/opt/libpng/lib/libpng16.a "$FT/lib/"
# 7 helper tools (each must be there: a missing one is an error, not a silent skip)
cp /opt/homebrew/bin/ninja "$B/bin/ninja"
if [ -x /opt/homebrew/opt/coreutils/libexec/gnubin/timeout ]; then cp /opt/homebrew/opt/coreutils/libexec/gnubin/timeout "$B/bin/gtimeout"; else cp /opt/homebrew/opt/coreutils/bin/gtimeout "$B/bin/gtimeout"; fi
cp "$B/bin/ninja" "$B/ps5recomp/bin/ninja"
cp "$PKGFSD_BIN" "$B/ps5recomp/bin/nps5-pkgfsd"
mkdir -p "$B/bin/lib"; cp /opt/homebrew/bin/zstd "$B/bin/zstd"; cp /opt/homebrew/opt/zstd/lib/libzstd.1.dylib /opt/homebrew/opt/xz/lib/liblzma.5.dylib /opt/homebrew/opt/lz4/lib/liblz4.1.dylib "$B/bin/lib/"
# 7b licences of every third-party piece (Homebrew formula prefixes of the copied binaries)
for f in ninja coreutils zstd xz lz4 ffmpeg freetype libpng sdl3 sdl2-compat vulkan-loader glslang spirv-tools libvpx x264 dav1d opus lame mpg123 svt-av1 openssl@3 brotli; do
  for l in LICENSE LICENSE.txt LICENSE.md COPYING COPYING.txt COPYING.GPLv2 LICENSE.GPLv2; do [ -f "/opt/homebrew/opt/$f/$l" ] && { cp "/opt/homebrew/opt/$f/$l" "$B/licenses/$f.$l"; break; }; done
  v=$(brew info --json=v1 "$f" 2>/dev/null | python3 -I -c "import json,sys;d=json.load(sys.stdin)[0];print(d['name'],d['versions']['stable'],'|',d.get('license'),'|',d['homepage'])" 2>/dev/null) && echo "$v" >> "$B/licenses/THIRD-PARTY.txt" || true
done
echo "Source code of every GPL/LGPL piece above is at the homepage named on its line; nativeps5 (GPL-2.0) sources are the commits in VERSION.txt." >> "$B/licenses/THIRD-PARTY.txt"
cp "$B/nativeps5/LICENSE" "$B/licenses/nativeps5.LICENSE" 2>/dev/null || true
fi
cp "$BUNDLER/tools/files/README-M5.md" "$B/README-M5.md"
chmod -R u+w "$B"
# 8 entry point, conf, shim
cp "$BUNDLER/tools/files/play" "$B/play"; cp "$BUNDLER/tools/files/pkg-config" "$B/bin/pkg-config"; cp "$BUNDLER/tools/files/nps5.conf" "$B/nativeps5/nps5.conf"; chmod +x "$B/play" "$B/bin/pkg-config"
cat > "$B/Play ASTRO.command" <<'X'
#!/bin/bash
# double-click: starts ./play ASTRO in this folder; the window stays open at the end so the last lines can be read
cd "$(dirname "$0")" || exit 3
./play ASTRO "$@"; rc=$?
[ $rc = 0 ] || { echo; echo "play ended with exit code $rc (README-M5.md, section 7, says what to send). Press Enter to close."; read -r _; }
exit $rc
X
chmod +x "$B/Play ASTRO.command"
cat > "$B/games/PUT-YOUR-GAME-HERE.txt" <<'X'
Drop your ASTRO BOT game here: the .pkg file, or the dump folder (the one with eboot.bin). Add-on packages go into the DLC folder.
Nothing in this folder is written to. You can also name another folder: ./play ASTRO --game /path/to/it
X
if [ "$SRC_ONLY" = 0 ]; then
# 9 build-path scrub (same-length), library paths into the bundle, ad hoc signature of every Mach-O
python3 -I "$BUNDLER/tools/scrub.py" "$B/kyty/build-arm64/keel_gpu.dylib" "$B/kyty/build-arm64/kyty_gpu_psm.dylib" "$B/ps5recomp/bin/nps5-pkgfsd"
python3 -I "$BUNDLER/tools/machofix.py" fix "$B"
n=0; while IFS= read -r -d '' f; do file -b "$f" | grep -q "Mach-O" || continue; codesign --force --sign - "$f" >/dev/null 2>&1 || { echo "SIGN FAIL $f" >&2; n=$((n+1)); }; done < <(find "$B" -type f -print0)
[ $n = 0 ] || { echo "assemble: $n files could not be signed" >&2; exit 1; }
{ head -1 "$LIBS/PROVENANCE.txt"; head -1 "$LIBS/anyps5/PROVENANCE.txt"; cat "$B/.patches" 2>/dev/null || true; } > "$B/VERSION.txt"; rm -f "$B/.patches"
{ echo "nps5 $(git -C "$WT_NPS5" rev-parse --short "$NPS5_REV") | recomp $(git -C "$WT_RECOMP" rev-parse --short "$RECOMP_REV") | Keel/psm and AnyPS5: the lines above"
  (cd "$B" && shasum -a 256 kyty/build-arm64/keel_gpu.dylib kyty/build-arm64/kyty_gpu_psm.dylib anyps5/build-arm64/core/libs/libs/unpatched/lib{nps5_gpu.dylib,kernel.prx,c.prx,SceAgc.prx,SceAgcDriver.prx} | cut -c1-12,65-); } >> "$B/VERSION.txt"
# 10 gates
python3 -I "$BUNDLER/tools/machofix.py" check "$B"
bad=0; while IFS= read -r -d '' f; do file -b "$f" | grep -q "Mach-O" || continue; codesign --verify "$f" 2>/dev/null || { echo "assemble: codesign --verify fails: $f" >&2; bad=1; }; done < <(find "$B" -type f -print0)
[ $bad = 0 ]
hits=$(grep -r -a -l -E "$PRIV" "$B" || true); [ -z "$hits" ] || { echo "assemble: privacy gate: $hits" >&2; exit 1; }
for f in play "Play ASTRO.command" bin/pkg-config bin/ninja bin/gtimeout bin/zstd ps5recomp/bin/nps5 ps5recomp/bin/uecvar ps5recomp/bin/ps4-recomp ps5recomp/bin/nps5-pkgfsd; do [ -x "$B/$f" ] || { echo "assemble: $f missing or not executable" >&2; exit 1; }; done
[ -L "$B/deps/ffmpeg/lib/libavcodec.dylib" ]
fi
# 11 (opt-in) the USER's saves: after the gates, which describe the code and are not run over private save data
if [ "$WITH_SAVES" = 1 ]; then bash "$BUNDLER/tools/addsaves.sh" "$B"; fi
rm -rf "$FINAL"; mv "$B" "$FINAL"
echo "assembled $FINAL"
