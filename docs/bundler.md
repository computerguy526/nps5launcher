# The bundler ("builder")

`bundler/` builds the self-contained nativeps5 bundle that the launcher runs. It is not part of the nativeps5 runtime: the runtime repos only
carry core code; this folder turns a nativeps5 release into a folder (or zip) a player can unpack and `./play`.

## What it builds

A folder `nps5-bundle/` (self-contained, ad-hoc signed, no build-machine paths, no game content, no saves):

- `play` (the entry point the launcher drives: build, prepare, play, `--pack` / `--unpack`, `--export-save`, stable root link
  `/Users/Shared/nps5-bundle`, 80 % centred window by default), `Play ASTRO.command`, `README-M5.md`, `VERSION.txt` (pins and library hashes; its first
  16 hex of `shasum` are the bundle id the launcher's compat record uses).
- `nativeps5/` (toolkit archived from the release commit), `ps5recomp/` (translator source at its pin + the patches in `bundler/tools/patches`
  + Go binaries), `anyps5/` and `kyty/` (the release libraries), `build/kosmickrisp` (Vulkan ICD), `deps/ffmpeg`, `bin/` (ninja, zstd, timeout),
  `licenses/`.

Layout of `bundler/`:

    tools/assemble.sh        builds the bundle from pins (assemble_rel.sh is the same file, old name)
    tools/files/             play, pkg-config shim, nps5.conf, README-M5.md  (copied byte for byte into the bundle)
    tools/patches/           recomp-*.patch (applied in name order to the translator source; one that does not apply is an error)
    tools/addsaves.sh        PRIVATE: saves into a bundle (only behind --with-saves; t5pack refuses such a bundle)
    tools/machofix.py        points every library path inside the bundle / the system, and checks it
    tools/scrub.py           same-length blanking of build-machine names inside binaries
    tools/t5pack.sh          packs bundle + games + saves onto an external drive
    tools/b3_*e2e.sh         fresh-install / pack e2e scripts for a test box (E2E_BUNDLE, E2E_PK, E2E_TITLE)
    tests/run.sh, m1build.sh offline tests (202), no game / GPU / network
    t5/                      "Setup nativeps5.command" + START-HERE.txt: the install flow on the drive
    bundler.conf.example     the inputs (paths, pins); copy it outside the repository

Not here: libraries and built apps (fetched from the release artifacts and named in your config, never committed), games, saves.

## Assemble a bundle from a nativeps5 release

Needs Xcode command line tools, Go, Homebrew `ninja coreutils zstd xz lz4 ffmpeg freetype libpng`, and the release artifacts. Copy
`bundler/bundler.conf.example` somewhere outside the repo and fill it in (checkouts, the two pins, `LIBS`, `FW_DIR`, `KK_DIR`, `RECOMP_3RDPARTY`,
`PKGFSD_BIN`, optional `PRIVACY_RE` / `SCRUB_PAIRS`). Then:

    BUNDLE=$HOME/nps5-bundle bundler/tools/assemble.sh --config /path/to/bundler.conf

It builds in `<BUNDLE>.assembling` and renames only when every gate passed: every Mach-O loads only from the bundle or the system, every
Mach-O verifies with `codesign`, 0 private names (`PRIVACY_RE`, default your user name and `$HOME`), entry files present. Small-disk check without
binaries: add `--sources-only` (nativeps5 archive, patched translator source, entry files). `--with-saves` makes the private `+saves` bundle.

## Pack and unpack (carry a built game to another Mac)

On the built bundle: `./play --pack SPARTA` (or `ALL`; zip in `out/packs/`, `--to DIR`). On the other Mac, with the same bundle version unpacked and
the game's `.pkg` in `games/`: `./play --unpack nps5-pack-<ID>-*.zip`; only the shader cache is made there (10-20 min, once). A pack holds game
content: private, never shared or committed; the builders refuse a bundle that holds packs or built games. The launcher offers Pack / Install pack
in the game's detail panel and shows the bundle's version and pack status.

## T5 setup (external drive)

`bundler/tools/t5pack.sh [TITLE...|--all] [--dry-run] [--prune]` (same config file via `BUNDLER_CONF=`; drive: `T5=/Volumes/<name>` or
`T5PACK_DRIVE_NAME`) assembles the bundle, writes `.zip` + `.tar.zst`, copies them resumably with sha256 checks to `<drive>/nps5-transport/<rc>/`,
adds games and saves (`SAVE_<TITLEID>=/path`), verifies the copy and writes `MANIFEST.txt` last. On the target Mac, double-click
`Setup nativeps5.command` (from `bundler/t5/`, placed in the transport folder): it copies the bundle and chosen games to `~/nativeps5-v2.0` and
makes one `Play <GAME>.command` per game (see `t5/START-HERE.txt`).

## New nativeps5 release -> new bundle

1. Update the config: `NPS5_REV` (release commit), `RECOMP_REV` (translator pin), `LIBS` (release libraries and their `PROVENANCE.txt`).
2. Drop patches from `tools/patches` that the new translator pin already contains; add new ones as `recomp-*.patch`.
3. `scripts/test-bundler.sh` (must be green), then `assemble.sh`; check `VERSION.txt`.
4. In the launcher: put the new bundle id (first 16 hex of `shasum VERSION.txt`) and version range into `Compat.swift`, `swift test`, bump `VERSION`,
   `scripts/package.sh` (`--with-bundler` adds `bundler/` to the zip). See [release.md](release.md).

## Tests

    scripts/test-bundler.sh [name-filter]       # NPS5_TEST_BUNDLE=<assembled bundle> also runs the native-build check

`swift test` is unaffected. The t5pack dry runs use throw-away git repos, nothing of yours.
