# nps5launcher (NPS5 Launcher.app)

Version in `VERSION`, made for the nativeps5 base declared in `Sources/LauncherCore/Compat.swift` (shown in About, checked at start). Package for players: `scripts/package.sh` (see docs/release.md).
"Check my Mac" (toolbar stethoscope, Help menu, first start; headless `nps5launcher --doctor [--json]`) lists what is missing in plain words with a Fix button each. Homebrew / test titles (PPSA99xxx, testbed) are hidden unless Settings > Show homebrew / test titles. Any game can be hidden (right-click or the detail panel > Hide from library; Settings > Hidden games lists them with Unhide, and Show hidden games brings them back): `hiddenTitles` / `hiddenPaths` in settings.json, honoured by the library, "Found elsewhere" and `--scan` (`--show-hidden` includes them). Working builds found elsewhere appear as playable entries that run with their own bundle.

The bundle builder lives here too: `bundler/` (assemble a bundle from a nativeps5 release, pack/unpack, T5 setup), see [docs/bundler.md](docs/bundler.md); `scripts/test-bundler.sh` runs its tests.

A native macOS (SwiftUI, macOS 14+) game library for a nativeps5 bundle: big-box covers, double-click to play. It is the front end of the
bundle's `./play` and runs it as a black box (options in, exit code and log out). Design and what it takes from nxnative: [docs/design.md](docs/design.md).

- Library of every game the bundle has a profile for (`nativeps5/games/<ID>/game.tsv`), with state (Not installed / Needs first start /
  Needs shaders / Ready), last played and save.
- Double-click or Return or A/Cross plays: `./play <ID>` in its own process group, output in `~/Library/Logs/NPS5 Launcher/<ID>.log`
  (the previous one kept as `<ID>.prev.log`), live progress ("Translating… 12 min", "Compiling shaders… 41 %"), Stop. One game at a time.
- Detail panel: Play, Build only, Prepare shaders, Pack (when `./play --help` lists `--pack`), Export save, log, cover, game location
  (`--game`), add-ons on/off (`--no-dlc`).
- Make Mac app (1.1.0, needs a nativeps5 v2.0.1 or newer bundle): turns a built, prepared game into a normal Mac app in
  `~/Applications/nativeps5/` (made by the bundle's `tools/pack_standalone_app.py`; it points at your game files, nothing of the game is
  copied in). The first start of the app prepares its shaders behind the loading card; "Rebuild app" shows when the bundle changed.
- Cover art comes from your own game files at run time: `icon0.png` / `pic1.png` read straight from the `.pkg` (no first start
  needed) or from a dump's `sce_sys/`, a frame of your last run as backdrop or (on request) cover. Cached in
  `~/Library/Application Support/NPS5 Launcher/art/` (`NPS5_LAUNCHER_CACHE` moves it). None is in this repository or the app.
  A title without art gets a generated box. No online lookup.
- Settings: `~/Library/Application Support/NPS5 Launcher/settings.json` ([schema](docs/settings.schema.json)): several bundles, filters,
  per-game overrides.

- Finds older builds: Spotlight first, then a bounded read-only scan (4 levels, time budget per root) of every mounted drive, `~/nativeps5*`,
  Applications, Downloads, Desktop, `/Users/Shared` and folders added in Settings > Search locations. Bundles, built apps (v2.0 or older
  stack), packs, `.pkg` / dump sources and older release folders are cached in `scan-cache.json`, rescanned incrementally and again when a
  drive mounts. Each game's "Builds & sources" lists them (Show in Finder, Use source, Copy to bundle with a free-space check, Install pack,
  Play with the app's own bundle). Games found only elsewhere show as "Found on <drive>"; filter All / Installed / Found elsewhere.
  Nothing found is ever changed or deleted; an old app without its bundle shows "needs its bundle" and has no Play.

## Build

Needs Xcode (or its Command Line Tools with Swift 5.10+).

    swift test                    # unit tests (synthetic fixtures only)
    scripts/make_app.sh           # -> build/NPS5 Launcher.app (release, arm64, icon rendered from our own artwork)
    scripts/make_app.sh --clean   # the same, then removes .build (~250 MB)

## Sign

The app is built unsigned; sign it yourself:

    scripts/sign.sh                                   # ad hoc: fine on this Mac
    scripts/sign.sh "Developer ID Application: NAME (TEAMID)" --hardened
    security find-identity -v -p codesigning          # your identities

`sign.sh` prints `codesign --verify` and the Gatekeeper (`spctl`) verdict; an ad-hoc or not-notarised app is rejected by spctl, as
expected. The notarisation commands are in the script's header. The app needs no entitlements (not sandboxed: it runs the bundle's `play`).

## Install and run

    cp -R "build/NPS5 Launcher.app" /Applications/

Start it; if your bundle is not at `~/nativeps5-v2.0`, choose its folder (or add more under Settings). Keys: arrows move, Return plays,
Space shows or hides the details, ⌘R refreshes, ⌘. stops. A controller works the same (d-pad/stick, A/Cross, B/Circle, Y/Triangle).

On every start of a game: **the warm-up window opens and closes by itself — that is not a crash.**

## Without a window

    NPS5Launcher --scan [--json] [--root DIR ...] [--no-spotlight] [--budget S] [--cache FILE] [--show-hidden]   # read-only search, summary per kind and game
    NPS5Launcher --list --bundle DIR                                  # discovery as text
    NPS5Launcher --snapshot out.png --bundle DIR [--select ID] [--size 1440x900]   # the library view, rendered offscreen
    NPS5Launcher --run ID [--action build|prepare|play|pack|export] [--bundle DIR] [--stop-after S]   # one job through the buttons' own code, headless; exit code = play's
    NPS5Launcher --render-icon DIR                                    # the iconset PNGs
    scripts/make_fixture.sh DIR [NPS5Launcher]                        # a synthetic bundle (invented names) to look at

## License

GPL-2.0, the same licence as nativeps5 (see LICENSE). The bundler copies scripts from nativeps5. No game content is included.
