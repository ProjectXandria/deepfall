# DEEPFALL v2.3 release APK — build report (2026-11-30)

Release build from merged live for the Game Off 2026 deadline (Tue Dec 1, 13:37 PST).
Live tree: `~/workspace/goals/game-off-2026-entry/deepfall-game/` (NOT a git repo).
The grey-blocks fix is in live (merged 2026-11-30 ~17:59 PST); nothing else has
shipped since the grey merge. SAVE_VERSION stays 10.

## The APK

- **File:** `exports/deepfall-v2.3-debug.apk`
- **Size:** 99,400,109 B
- **sha256:** `428f492fc72cb94854ce9969ebe23f884f2024ccd0d9aa5d711a12b22bd23e8b`
- **md5:** `aa848b2ddfe3e46b7fe6498abbed63ba`
- **Package:** `com.dogbyte.deepfall` (live package — NOT .relic / .crafting)
- **versionCode:** 14, **versionName:** 2.3, **label:** DEEPFALL
- **.idsig:** present, 792,032 B (`exports/deepfall-v2.3-debug.apk.idsig`)
- **Signing cert SHA-256:** `38ad004617a53f282a6898b8d2515d15540c7548e992ed008a2c6535b228744d`
  — identical to v2.1/v2.2, so it installs over v2.2. v2.1/v2.2 saves carry
  (SAVE_VERSION stays 10).
- **Built with:** Godot 4.8.beta1, `--headless --export-debug "Android"`, exit 0,
  `[ DONE ] export`, 0 error lines in the export log.

## Version bump (the only live-tree edit)

`export_presets.cfg` preset.0 ONLY — no script touched, preset.1 (Web) untouched:

- `version/code` 13 → 14
- `version/name` "2.2" → "2.3"
- `export_path` `exports/deepfall-v2.2-debug.apk` → `exports/deepfall-v2.3-debug.apk`

## Source verified before the build

Live md5s matched the post-grey-merge values exactly (all except `main.gd`
identical to the v2.2 table):

| file | md5 |
|---|---|
| scripts/main.gd (11,576 lines) | `a95e1b3483fa6016579daab6f1650d40` |
| scripts/wazhack.gd (1,130) | `1320d30a8d16ca4d82a9eae8adb3539c` |
| scripts/enemy.gd (487) | `e9289d4f6c7d6b3d3126fd8c3ba6ab08` |
| scripts/map_gen.gd (947) | `6114ee73f8293d7a1dffeca68d059fe2` |
| scripts/player.gd (720) | `afdce75147e66c3595feafd14f666ef7` |
| scripts/touch_ui.gd | `348aa0c52346203b7ab5512c760f73a1` |
| scripts/fps_overlay.gd | `a3001adb4b6610cc925b0180c4c75e1e` |
| data/rumours.txt (53 lines) | `362bc2debffd685dd319167ce67fc8f7` |

Correction to the v2.2 report: it listed `player.gd` as 727 lines. The file is
720 lines by both `wc -l` and `grep -c ''`, and its md5 is identical to the
v2.2 table — the 727 was a counting error in that report, not a file change.

## Verification

All logs in `verify-logs/v23/`. The `user://` save
(`~/.local/share/godot/app_userdata/DEEPFALL/deepfall_save.json`) was deleted
before every run. No Godot processes left running.

### Editor import — PASS

`import2.log`, exit file `import2.exit`: **exit 0, 0 SCRIPT ERRORs**.
First attempt (`import.log`) ended with the known "Scan thread aborted"
shutdown warning and no captured exit code, after importing the new P11
screenshot assets; re-ran with exit capture → exit 0. The 5 SCRIPT ERROR
lines from the merge import (editor parsing extracted `.gdc` bytecode under
`verify-logs/v22/apk-verify/`) did not recur — already cached. Log shape
matches the known-good merge import log (same Vulkan/ALSA noise, same
shutdown warning).

### Full selftest — green except the known Phase 4 flake

Canonical invocation: `godot --headless -- --selftest --seed=20261101 --class=tech`.
`selftest.log`, exit 0, 0 SCRIPT ERRORs:

| check | result |
|---|---|
| World | seed 20261101, rooms 195/195, ore 653, spawn (98,6), exit (194,309) |
| Wazhack (incl. 9 relic checks 19–27) | **27/27** |
| Inventory | **9/9** |
| Boss | **PASS** (quaternius-dragon, hp 300, arena [86,438,24,10]) |
| Phase 6 / 7 / 8 / 9 / 10 | PASS |
| Chunk2 / Chunk8 / Shift | PASS |
| Phase 4 | **FAIL, identical signature** — see below |

**Phase 4 — pre-existing flake, NOT a grey-fix regression, NOT a blocker.**
Fails on the same single element: `framing visible_at_rest=[true, true, false]`
(expect `[true, true, true]`); everything else in Phase 4 passes. The framing
lines are byte-identical to the untouched v2.1 control log (`diff` on the
framing lines: empty), and Phase 4 is the only `done PASS=false` line in the
run. This is the documented camera-smoothing vs clearance-update timing race.
A separate Phase 4 fix is still owed; it is not part of this release.

### Selftest P11 (xvfb) — PASS

`selftest-p11.log`, exit 0: **`DEEPFALL_P11 done hp=100 props=180`**,
0 SCRIPT ERRORs, P12 sub-checks passing. Run under
`xvfb-run -a -s "-screen 0 2560x1440x24"` with NO `--headless` flag,
`--seed=20261101`. The P11 run refreshed the existing `screenshot_p11_*.png`
files in the live root (same filenames the merge P11 created); they are
verify artifacts, not game files.

### APK checks — all PASS

| check | result |
|---|---|
| apksigner verify --verbose | Verifies; v2 true, v3 true, 1 signer (v1 false — normal for a Godot debug build, same as v2.1/v2.2) |
| zipalign -c -v 4 | Verification successful |
| aapt2 dump badging | `package: name='com.dogbyte.deepfall' versionCode='14' versionName='2.3'`, label `DEEPFALL`, minSdk 24 |
| sha256 / size | `428f492f…` / 99,400,109 B |
| md5 | `aa848b2ddfe3e46b7fe6498abbed63ba` |
| .idsig | present, 792,032 B |

### Content proof — the APK contains the relic code AND the grey fix

Godot 4.8 zstd-compresses compiled `.gdc` bytecode, so plain `strings`
finds nothing. Extracted `assets/scripts/main.gdc` and `wazhack.gdc` from
the v2.3 and v2.2 APKs, decompressed the zstd frame at offset 12 (libzstd
via the ml-stack venv), and counted markers. Extraction kept in
`verify-logs/v23/apk-verify/` — authoritative files are
`v23-scripts-main.gdc(.raw)` / `v22-scripts-main.gdc(.raw)` /
`v23-scripts-wazhack.gdc(.raw)` / `v22-scripts-wazhack.gdc(.raw)`.
(Note: the first extraction pass wrote same-basename files for every `.gdc`
in the APK, so the unprefixed `v23-main.gdc` etc. were ambiguous copies of
the embedded verify-logs files; they were deleted and the comparison below
was re-run on the `scripts/`-prefixed files only.)

Marker counts in decompressed `main.gdc`, v2.3 vs v2.2:

| marker | v2.3 main.gdc | v2.2 main.gdc |
|---|---|---|
| `RELIC RECOVERED` | 1 | 1 |
| `relic_state` | 1 | 1 |
| `pedestal` | 3 | 3 |
| `relic_pedestal` | 2 | 2 |
| `DEEPFALL_GREY_REPRO` | 19 | 0 |
| `air_no_wall` | 6 | 0 |
| `DEEPFALL_SELFTEST_CRAFTING` | 0 | 0 (correct — live has no crafting code) |

**Strongest check — the compiled code differs exactly where it should:**
v2.3 `main.gdc` md5 `c2de7255e926fa62251ea07fa888740c` (289,348 B compressed,
926,480 B decompressed) vs v2.2 `5baff5d9b849e9c3a35f52b538491f36` (283,012 B /
903,380 B) — different, as required: the grey fix is in. `wazhack.gdc` is
byte-identical in both (`fd70b55c57ec5e4c44ff80cb4a3b628d`, 31,744 B) —
wazhack was untouched, as expected. (v2.2 `main.gdc` md5 reproduced here
matches the known v2.2 value.)

Pre-existing export behaviour, same as v2.2: `export_filter="all_resources"`
pulls `verify-logs/` into the APK, so the v2.3 APK also contains the
extracted `.gdc` copies under `assets/verify-logs/v22/apk-verify/` — that
is how the v2.2 control copies were available for this comparison.

### v2.2 APK untouched

`exports/deepfall-v2.2-debug.apk` sha256 still
`4ce02a18f6b67c7096b90fefaa0906fad5add10887e1c6f8b66a224f33d8ad13`
(97,842,648 B) — the v2.3 build wrote a new file, nothing was overwritten.

## NOT done (his calls)

- No upload to remote storage, no itch re-upload, no Game Off entry update,
  no GitHub push. This report covers the build + verify only.
- On-device install/run not verified from here (no phone in the sandbox);
  his S25 verdict is still the last word on feel.
