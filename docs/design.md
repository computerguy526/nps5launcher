# NPS5 Launcher: design

A native macOS front end for an nativeps5 bundle (the folder the setup script installs, default `~/nativeps5-v2.0`). It shows the bundle's games as a
big-box library and starts them through the bundle's own `./play`. It is a separate project: it never edits the bundle, never ships game content,
and treats `play` as a black box (arguments in, exit code and log text out).

## What we took from nxnative's front ends

nxnative (`docs/frontends.md`, `dm/mac/Launcher.swift`, `dm/mac/launcher.c`, `dm/ios/Sources/Launcher*.swift`) taught these, and the launcher follows them:

- **A front end is its own project on top of a stable contract.** nxnative's front ends rely only on the build script's options, exit codes and
  files it documents. Here the contract is `play`'s documented options, its exit-code table (README-M5.md section 7) and the files it leaves
  (`scratch/apps/.<ID>.built`, `com.nativeps5.<ID>` apps, `scratch/userdata/<ID>/`, `scratch/runs/<ID>/`). New options are discovered, not assumed:
  `./play --help` is read once per bundle and a **Pack** action appears only when it lists `--pack`.
- **Logs are for people, not an interface.** frontends.md warns that a front end parsing human log lines breaks when wording changes. So the
  progress parser only *recognises* a few stable banners (`=== First start`, `=== Preparing the shader cache`, `=== Starting`) and `[x/y]`
  counters; everything else falls back to "show the last line as it is". A wording change degrades to a plain line, never to a wrong state.
  The authoritative result is the exit code.
- **Run the tool as a child, own its process group, forward stop.** launcher.c runs the host as a child (TCC attributes file access on external
  drives to the app that launched it) and forwards SIGTERM/SIGINT/SIGHUP. The launcher spawns `play` with `posix_spawn` in a new process group,
  stdin `/dev/null`, stdout+stderr to a log file; Stop sends SIGTERM to the group (play's own trap then stops its jobs and releases its lock),
  SIGKILL only after a grace period.
- **Per-title log with the previous one kept**: `~/Library/Logs/NPS5 Launcher/<ID>.log`, the last one as `<ID>.prev.log` (nxnative's
  `<title ID>.log` / `.prev.log`).
- **Small JSON settings with a schema that only grows by optional fields** (`docs/launcher.schema.json` in nxnative). Ours is
  `docs/settings.schema.json`: `schema` is 1, a reader ignores unknown fields, a field never changes meaning, and a unit test fails when the schema
  and the Swift model disagree (nxnative's `test_launcher_settings.py` does the same for its three copies).
- **Store only what differs from the default** (nxnative's saved choices): a game's override (location, DLC) is written only when set, and
  removed when reset, so a later bundle's defaults reach the player.
- **Headless layout checks** (`launcher_layout_check.swift` measures the real SwiftUI view without a window): the launcher renders its own main view
  to a PNG (`--snapshot`) from fixture data, so the look is checked without screen capture.
- **Controller mapping by position** (front_mac.m: south button confirms, east goes back) with GameController, only while the window is key.
- Native look: SwiftUI, system fonts, `Form`/grouped settings, keyboard first.

## Layout

```
+---------------------------------------------------------------------------------------------+
| NPS5  Library            [Bundle: ~/nativeps5-v2.0 v]  [All | Installed]   [search]   (gear) |  top bar, 56 pt
+------------------------------------------------------------------+--------------------------+
|                                                                  |  hero (key art / icon)   |
|  +------+  +------+  +------+  +------+  +------+                |  NAME                    |
|  | box  |  | box  |  | box  |  | box  |  | box  |                |  PPSA00000 . state chip  |
|  | art  |  |      |  |      |  |      |  |      |                |  last played . save      |
|  |------|  |------|  |      |  |      |  |      |                |  [   PLAY   ]            |
|  | name |  | name |  | ...  |  |      |  |      |                |  Build only  Prepare     |
|  | chip |  |      |  |      |  |      |  |      |                |  Pack  Export save  Logs |
|  +------+  +------+  +------+  +------+  +------+                |  Game location [Choose]  |
|                                                                  |  Add-ons (DLC) [on/off]  |
+------------------------------------------------------------------+--------------------------+
| (spinner) ASTRO-like name . Translating... 12 min  [=====-----] 41%   [Open log] [Stop]       |  job bar (only while a job runs)
| The warm-up window opens and closes by itself - that is not a crash.                          |
+---------------------------------------------------------------------------------------------+
```

- Window: min 980 x 620, default 1320 x 840, full-size content, hidden title bar text (the top bar is the title).
- Grid: fixed tile width 200 pt (box 200 x 300: art 200 x 200 on top, caption 100 below), 28 pt spacing, 32 pt margins. Column count follows the
  width so arrow keys and the d-pad move by a real row.
- Backdrop: the selected game's landscape key art (pic1/pic0), blurred (radius 60) at 35 % over the background, cross-faded on selection.
- Detail panel: 360 pt, always visible when a game is selected; scrolls on small windows.

## Title states

| State | Detected by | Chip |
|---|---|---|
| Not installed | no game found: no override, nothing in `games/` (name with the ID, `games/<ID>/`, a dump whose `sce_sys/param.json` names it, a `.pkg` whose header names it), no `dump-location.txt` hit | grey |
| Needs first start | game found, no `scratch/apps/.<ID>.built` or no `com.nativeps5.<ID>` app with `Contents/MacOS/nps5-title` | amber, "translate, 15-40 min" |
| Needs shaders | built, and `nps5 cache status <ID> --renderer metal` (read only, run in the background) says not prepared | violet |
| Ready | built, and prepared (or the probe could not tell: play prepares on its own anyway) | green |
| Translating / Preparing shaders / Playing / Packing | the launcher's own running job, from the log banners | accent, animated |
| Busy | another `./play` holds `scratch/.play.lock` (owner pid alive) | grey; Play disabled |

Last played = newest `scratch/runs/<ID>/release_play_*` folder; save = `scratch/userdata/<ID>/user` (or the bundle's `saves/<ID>/save`).

## Cover art

Read at run time from the player's own files, never bundled, in this order:

1. a cover the player chose ("Choose cover…", or "Cover from last play": a mid-run frame cropped square);
2. `sce_sys/icon0.png` (square box front) and `pic1.png` / `pic0.png` (landscape key art) of a dump folder or of the folder play unpacked
   into `scratch/game/*/app0/`;
3. the package's own plain entries: a PS5 package (`\x7FFIH`, CNT header at the LE u64 at 0x58; PS4 `\x7FCNT` at 0) keeps `icon0.png`,
   `pic0/pic1/pic2.png` and `param.json` in its outer entry table, unencrypted in every package checked (flag bit 31 and the PNG
   signature are checked per entry; anything else is skipped). So covers appear before the first start, with a few small reads;
4. for the backdrop only: a frame of the newest run (`scratch/runs/<ID>/<tag>/frames/`, player runs first), picked mid-run by contrast
   and exposure so loading screens lose.

Everything is cached in `~/Library/Application Support/NPS5 Launcher/art/<ID>/`, keyed by the source's size and mtime, so the library
draws without the game drive. Without any art the box is generated from the title ID's hash: two hues, a glow, one of three patterns
(rings, bands, dots), a monogram badge (circle, diamond or hexagon) and the name. No online lookup (privacy).

## Colours

| Token | Value | Use |
|---|---|---|
| bg | #0A0C11 | window |
| surface | #141821 | panels, tile caption |
| surface-hi | #1D2330 | hover, buttons |
| line | #FFFFFF @ 8 % | separators |
| text | #F2F4F8 | primary |
| text-2 | #9AA3B2 | secondary |
| accent | #4C8DFF | selection ring, primary button, progress |
| ready | #3DDC97 | Ready |
| first | #FFB547 | Needs first start |
| shaders | #A98BFF | Needs shaders / Preparing |
| missing | #6B7280 | Not installed |
| danger | #FF5D5D | Stop, failures |

Dark only (a game library); respects Reduce Motion and Increase Contrast via system modifiers.

## Typography

SF Pro (system). Top bar title: 22 pt bold rounded. Tile name: 14 pt semibold, 2 lines max. Chips: 11 pt semibold, uppercase, tracking +0.6.
Detail name: 26 pt bold. Body: 13 pt. Monospaced digits for times and counters.

## Motion

- Hover: tile scales to 1.04, shadow grows (radius 10 -> 24), spring(response 0.28, damping 0.8).
- Selection: 3 pt accent ring with a 12 pt glow, spring move; keyboard/pad selection scrolls the tile into view (anchor centre).
- Backdrop: 0.35 s ease cross-fade. Job bar slides up from the bottom (0.25 s). Active-state chips pulse (opacity 0.6-1, 1.2 s).
- With Reduce Motion: no scale, no pulse, fades only.

## Input

- Mouse: click selects, double-click plays.
- Keyboard: arrows move, Return plays, Space toggles the detail panel, Cmd-R refreshes, Cmd-. stops the job, Cmd-, settings.
- Controller (GameController, only while the launcher is the active app): d-pad / left stick move (repeat 0.35 s then 0.12 s), A/Cross plays,
  B/Circle closes the detail panel, Y/Triangle opens it, Menu refreshes.

## Jobs

One job at a time (play's own lock agrees). A job = one `play` invocation: Play, Build only, Prepare shaders, Pack, Export save, Unpack.
Every launch shows: "The warm-up window opens and closes by itself - that is not a crash." The job bar shows the phase, elapsed minutes and,
when the line has an `[x/y]` counter, a bar. On exit the code is turned into the README's sentence (3 Mac cannot run it, 4 no game found, ...)
with "Open log". Quitting the launcher during a job asks first, then stops the job.

## Settings

`~/Library/Application Support/NPS5 Launcher/settings.json`, schema `docs/settings.schema.json`:
bundles (path + label; several, e.g. one per disk or a mounted share), the selected bundle, "show games that are not installed", and per-game
overrides (`game` path passed as `--game`, `dlc` = off passes `--no-dlc`).
