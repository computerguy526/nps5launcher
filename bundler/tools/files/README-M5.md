# nativeps5 v2.0 release candidate: portable test bundle

This folder is everything the game needs except two things you bring: **your own game** (ASTRO BOT, ASTRO's PLAYROOM, God of War Sons of Sparta, Rayman Legends Retold or SHINOBI: Art of Vengeance) and Apple's **Command Line Tools**.
It carries the translator, the Metal renderer, the system libraries and every helper tool, all for Apple silicon (M1 or later; an Intel Mac, or a Terminal set to
"Open using Rosetta", is refused with a message). No game content and no
translated shader or game code is inside; they are built on your Mac from your own copy of the game.

## 1. Copy it over (AirDrop or a drive)

- **AirDrop:** send `nps5-v20rc.zip` (and the small save zip). They land in `~/Downloads`; double-click the zip (or `ditto -x -k ~/Downloads/nps5-v20rc.zip ~/`) to unpack, then remove the quarantine mark (below). Use `ditto`/double-click, not other unzip tools: they drop symlinks and signatures.
- **External drive (the T5):** the bundle is `nps5-transport/<rc>/nps5-v20rc.zip`. Copy the zip to the Mac and unpack it there: the drive is exFAT, which cannot
  hold the folder's symlinks and permissions, so `./play` refuses to run from it. A folder without `MANIFEST.txt` (or with `.incomplete`) is an interrupted copy. The game itself is large (about 7 GB for the package, more for a folder dump): it is much faster over an external drive than over AirDrop.
- Put the unpacked `nps5-v20rc` folder anywhere on the internal disk (for example `~/nps5-v20rc`; spaces in the path are fine). The first start needs about
  25 GB free on that disk (`./play` checks and says so); later starts about 5 GB.
- Remove the download quarantine mark, once (`./play` tells you if it is still there):

      xattr -dr com.apple.quarantine ~/nps5-v20rc

## 2. Install Apple's Command Line Tools (one line)

    xcode-select --install

That is the only thing outside this folder (Apple's compiler; its licence does not allow bundling it). Everything else, including `ninja`, FFmpeg, FreeType, the Vulkan loader, SDL, `zstd` and the timeout tool, is inside. Nothing from Homebrew is needed.

## 3. Put your game in `games/`

Copy the game's **.pkg** (or the dump folder that holds `eboot.bin`) into `nps5-v20rc/games/`. Keep the title id in the file or folder name (`PPSA21567`, as the PlayStation names it) when you add more than one game. Add-on packages go into `games/DLC/`. That is the whole setup: `./play` finds it by itself.
If the game stays on the transfer drive (a `games/dump-location.txt` in this folder names it), just keep that drive plugged in: `./play` finds it there, nothing is copied.
Another place also works: `./play ASTRO --game /Volumes/Drive/ASTRO.pkg`, or edit `NPS5_DUMPS_DIR` in `nativeps5/nps5.conf`. The game files are only read, never changed.
Use the versions this bundle is rehearsed with: ASTRO BOT EU 01.019 (`PPSA21567`); the other games: the packages on the T5 under `ps5/`.

The game words for `./play`: `ASTRO`, `PLAYROOM`, `SPARTA`, `RAYMAN`, `SHINOBI` (or the title id). `./play --list` shows every game the bundle has a profile for. Each game has its own first start (translation + shaders); only one game runs at a time.

## 4. Start

    cd ~/nps5-v20rc
    ./play ASTRO            (or double-click "Play ASTRO.command"; other games: ./play RAYMAN, ./play SPARTA ...)

**First start:** the game is translated on your Mac (15-40 minutes depending on the Mac; the Mac gets busy and warm; a line shows what it is doing), then the shader cache is prepared once, then the game opens. **The warm-up window that opens first closes by itself: that is not a crash**, the game comes after it. Later starts go straight to the game.
Ctrl+C (or closing the window) during the first start stops it cleanly; the next `./play ASTRO` continues where it stopped, it does not start from zero.
Only one `./play` runs at a time; a second one says so and exits.
`./play ASTRO --dry-run` prints what would run and starts nothing.

**Unreal titles (SAROS `./play SAROS`, Cronos `./play CRONOS`; the title ids PPSA07631 / PPSA24096 work too).** These two need a list of the engine's console variables made from *your own* game executable, or their graphics fixes do nothing (flicker, stalls, 100+ ms frames; Cronos may hit a render-fence timeout on a cold start). `./play` makes it by itself on the first start (about a minute, with the bundled `uecvar` tool), keeps it in `scratch/uecvar/` (it is never part of the bundle) and passes it to the game through the title's env file. Nothing to do. To use a list of your own: `./play SAROS --uecvar /path/to/list`. If the list cannot be made, SAROS stops with exit code 7 (send `scratch/uecvar/PPSA07631.log`); Cronos starts anyway with a note. `NPS5_OVERLAY_DIR` is only a developer's way to add an engine command line and is not needed.

## 4a. A normal Mac app of a built game (app)

- `./play --app ASTRO` (or `--app ALL`; `--to DIR` chooses the folder, default `~/Applications/nativeps5/`): a game app for this Mac. The game must be built and prepared first. The app is never put inside this folder.
- `./play --pack ASTRO`: carry a built game to your other Mac (next section).

## 4b. Carry a built game to another Mac (pack)

Once a game is built on one Mac (`./play SPARTA --build-only`), you can carry the finished build to your other Macs, so they skip the 15-40 minute translation:

    ./play --pack SPARTA            (or ./play --pack ALL; the zip lands in out/packs/, or choose a folder with --to DIR)

On the other Mac (same bundle version, unpacked as usual), put the game's `.pkg` into `games/` and run:

    ./play --unpack nps5-pack-PPSA28997-....zip
    ./play SPARTA                   (first start: only the shader cache, about 10-20 minutes)

- What is in the zip: the translated app, the unpacked game folder, and the Unreal list if there is one. **Not** in it: the `.pkg` (the game still reads its data from it, so it must be in `games/` on each Mac), shader caches (they belong to one Mac's graphics chip and are made again), logs, runs and saves.
- The zip holds your game's content. It is **private**: never share it or put it in a repository. The bundle builders refuse to pack a bundle that holds packs or built games.
- The pack only fits the same bundle version, and `./play` keeps this bundle reachable at one fixed path (`/Users/Shared/nps5-bundle`, a link it makes itself) so that built apps work from any folder. If another bundle on that Mac holds the link, close it first. Moving the `.pkg` anywhere (T5, `games/`, another drive) is fine: the game is recognised by its size and content, nothing is unpacked again.
- The setup double-click on the T5 installs a pack automatically when the T5 has one in `nps5-transport/packs/<game id>/`.

## 5. Your save (ASTRO BOT)

A copy of the best-of save is a separate small zip, outside the bundle: on the T5 `nps5-transport/saves/PPSA21567/usermig.bak-MASTER-1215-2043-BESTOF.zip`
(over AirDrop: `ASTRO-save/usermig.bak-MASTER-1215-2043-BESTOF.zip`). With `Z` = that zip:

    mkdir -p ~/nps5-v20rc/scratch/userdata/PPSA21567
    ditto -x -k "$Z" ~/nps5-v20rc/scratch/userdata/PPSA21567/
    cd ~/nps5-v20rc && ./play ASTRO --save usermig.bak-MASTER-1215-2043-BESTOF

The game works on a copy of that save for the run; your progress is kept in the save folder beside it (back it up before a long session).

### Your save inside the bundle (only a private "+saves" bundle, e.g. `nps5-v20rc+saves`)

- `./play --saves` lists the titles that carry a save. On the first start of such a title the save is installed as this Mac's save (named `user`); nothing else is needed, `./play ASTRO` just plays it.
- **Your progress on this Mac is never overwritten.** If a different save is already there, `./play` keeps it and says that a bundle save is available. To go back to the bundle's save on purpose: `./play ASTRO --use-bundle-save` (your current one is first moved to `user.bak-MASTER-m5-<date>`, never deleted).
- Picking levels: start the game from this save and use the game's own level select / the world map, as on the console. A save is a copy: play as much as you like, the copy in `saves/` stays as it was.
- Bring progress back: `./play --export-save ASTRO` writes `out/PPSA21567-save-<date>.zip`; hand that zip to the laptop (it is unpacked there as a `bak-MASTER-<date>-m5` backup).
- This bundle holds private data: never upload it, never share it.

## Add-ons (DLC)

DLC is game content: it is never inside the bundle, you bring your own add-on packages. Put them in a folder named **`DLC`** in the folder that holds the game: with the game in `games/` that is `games/DLC/` (the package file of each add-on, or its decrypted folder dump for add-ons that carry extra stages). Or name any folder: `./play ASTRO --dlc /path/to/addons`. `./play ASTRO --no-dlc` plays without them.
Add-ons are read when the game is translated. The first start picks them up; if you change what is in the folder later, the next `./play` says so and translates the game again to match. `./play GAME --dry-run` (before the first start) lists the add-ons it found. Packages of other games in the same folder are ignored.

## 6. Frame rate, caps, controller

- ASTRO is capped at **60 fps** by the profile (it breaks above 60). The fps and frame time show in the window title.
- The guard stops the game when it needs more memory than this Mac allows (about 37/48 of RAM): that ends it with exit code 86. A 24 GB Mac is the target; 16 GB is not supported yet.
- DualSense, DualShock 4, Xbox and Switch Pro pads work through SDL; keyboard keys are in `nativeps5/docs/keyboard.md`. The capture key `=` is for you to send a picture of a problem.
- Close the window to quit. One game at a time.

## 7. Exit codes of ./play

| code | meaning |
|---|---|
| 0 | ended normally |
| 2 | wrong option (`./play --help`) |
| 3 | this Mac or this folder cannot run it: Intel/Rosetta, Command Line Tools missing, quarantine mark, folder damaged or on an exFAT drive (the message says which) |
| 4 | no game found (or the drive that holds it is not plugged in) |
| 5 | not enough free disk |
| 6 | another `./play` is running |
| 7 | the translation failed (send `scratch/build-PPSA21567.log`); for SAROS/Cronos also: the console-variable list could not be made (send `scratch/uecvar/<id>.log`) |
| 8 | the shader preparation failed (send `scratch/prepare-PPSA21567.log`) |
| 86 | the memory guard stopped the game |
| 130 | stopped with Ctrl+C / window closed: the next start continues |

Any other code is the game run's own; send the logs.

## 8. Sending logs back

Everything a run writes is under `scratch/runs/PPSA21567/<tag>/` (`run.out`, `run.err`, `run.json`, `flightrec/`). The first-start translation log is `scratch/build-PPSA21567.log`, the shader preparation `scratch/prepare-PPSA21567.log`.

    cd ~/nps5-v20rc/nativeps5 && PATH="$PWD/../bin:$PWD/../ps5recomp/bin:/usr/bin:/bin" scripts/nps5 bug-report --last --out ~/Desktop/nps5-logs.zip

It writes one zip of redacted text logs and versions (no game data). Send that zip, and say what you saw (the time, the level, what looked wrong).

## 9. What is in the folder

`play` (entry), `nativeps5/` (toolkit and per-title profiles, shader lists and keys: lists only), `ps5recomp/` (translator and runtime sources, FreeType), `anyps5/` (system libraries and the dylibs the game links), `kyty/build-arm64/keel_gpu.dylib` (Metal renderer), `build/kosmickrisp/` (shader compiler), `bin/` (ninja, timeout, zstd, pkg-config shim), `deps/ffmpeg/` (headers and libraries), `licenses/` (third-party licences and source offers), `VERSION.txt` (component commits and file checksums), `scratch/` (everything your run creates). Code-signed ad hoc; there are no absolute paths of any build machine inside.
