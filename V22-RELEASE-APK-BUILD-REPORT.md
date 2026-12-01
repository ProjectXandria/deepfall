# DEEPFALL v2.2 release APK — build report (2026-11-29)

Release build from merged live for the Game Off 2026 deadline (Tue Dec 1, 13:37 PST).
Live tree: `~/workspace/goals/game-off-2026-entry/deepfall-game/` (NOT a git repo).
The relic spine is in live; nothing else has shipped since the relic merge.

## The APK

- **File:** `exports/deepfall-v2.2-debug.apk`
- **Size:** 97,842,648 B
- **sha256:** `4ce02a18f6b67c7096b90fefaa0906fad5add10887e1c6f8b66a224f33d8ad13`
- **md5:** `131e93cc1f78c8aa9421f332789b71c2`
- **Package:** `com.dogbyte.deepfall` (live package — NOT .relic / .crafting)
- **versionCode:** 13, **versionName:** 2.2, **label:** DEEPFALL
- **.idsig:** present, 779,744 B (`exports/deepfall-v2.2-debug.apk.idsig`)
- **Signing cert SHA-256:** `38ad004617a53f282a6898b8d2515d15540c7548e992ed008a2c6535b228744d`
  — identical to v2.1, so it installs over v2.1.
- **Built with:** Godot 4.8.beta1, `--headless --export-debug "Android"`, exit 0,
  `[ DONE ] export`, 0 errors in the export log.

## Version bump (the only live-tree edit)

`export_presets.cfg` preset.0 ONLY — no script touched, preset.1 (Web) untouched:

- `version/code` 12 → 13
- `version/name` "2.1" → "2.2"
- `export_path` `exports/deepfall-v2.1-debug.apk` → `exports/deepfall-v2.2-debug.apk`

## Source verified before the build

Live md5s matched the post-relic-merge values exactly:

| file | md5 |
|---|---|
| scripts/main.gd (11,351 lines) | `9efce33fec06304cb341363bbec922ff` |
| scripts/wazhack.gd (1,130) | `1320d30a8d16ca4d82a9eae8adb3539c` |
| scripts/enemy.gd (487) | `e9289d4f6c7d6b3d3126fd8c3ba6ab08` |
| scripts/map_gen.gd (947) | `6114ee73f8293d7a1dffeca68d059fe2` |
| scripts/player.gd (727) | `afdce75147e66c3595feafd14f666ef7` |
| scripts/touch_ui.gd | `348aa0c52346203b7ab5512c760f73a1` |
| scripts/fps_overlay.gd | `a3001adb4b6610cc925b0180c4c75e1e` |
| data/rumours.txt (53 lines) | `362bc2debffd685dd319167ce67fc8f7` |

## Verification

All logs in `verify-logs/v22/`. The `user://` save
(`~/.local/share/godot/app_userdata/DEEPFALL/deepfall_save.json`) was deleted
before every run and after the export. No Godot processes left running.

### Editor import — PASS

`import-v22.log`, exit file `import-v22.exit`: **exit 0, 0 SCRIPT ERRORs**.
Log tail matches the known-good merge import log (ends at `[ DONE ]
loading_editor_layout`); the only extra line is the benign adb probe
("cannot connect to daemon at tcp:5037").

### Full selftest — green except the known Phase 4 flake

Canonical invocation: `godot --headless -- --selftest --seed=20261101 --class=tech`.

**Run 0 (my error, kept for the record):** I first ran `--selftest` with no
`--seed=`. With the save deleted, `_ready()` rolls a random seed
(`main.gd:576`); the run used seed 29926076 (207 rooms, 642 veins) and
failed wazhack 25/27, chunk2, and Phase 4 — all seed-dependent expectations.
That run proves nothing about the code; it was discarded and re-run with the
canonical seed. Lesson: the selftest is only meaningful with
`--seed=20261101`.

**Run 1** (`selftest-v22-run1.log`, exit 0, 0 SCRIPT ERRORs) and
**run 2, the re-run on identical code** (`selftest-v22-run2.log`, exit 0,
0 SCRIPT ERRORs) — identical verdicts:

| check | result |
|---|---|
| World | seed 20261101, rooms 195/195, ore 653, spawn (98,6), exit (194,309) |
| Wazhack (incl. 9 relic checks 19–27) | **27/27** |
| Inventory | **9/9** |
| Boss | **PASS** (quaternius-dragon, hp 300, arena [86,438,24,10]) |
| Phase 6 / 7 / 8 / 9 / 10 | PASS |
| Chunk2 / Chunk8 / Shift | PASS |
| Phase 4 | **FAIL (both runs, identical signature)** — see below |

**Phase 4 — pre-existing flake, NOT a relic regression, NOT a blocker.**
Both v22 runs fail on the same single element:
`framing visible_at_rest=[true, true, false]` (expect `[true, true, true]`);
everything else in Phase 4 passes (fx 15/15, crystals 97/97, clearance,
torch pool). This is the documented camera-smoothing vs clearance-update
timing race: it failed identically on the untouched v2.1 control tree, and it
**PASSED on this byte-identical live code in the Nov 28 merge verify**
(`merges/relic-spine/selftest-merged.log`, `PHASE4 done PASS=true`). Same
code, same seed, different runs → PASS once, FAIL twice: nondeterministic
across runs, i.e. the flake, not a regression. A separate Phase 4 fix is
still owed; it is not part of this release.

The only other FAIL-looking line is the designed-negative
`DEEPFALL_CRAFT_FAIL id=lantern reason=needs_workbench`.

### Selftest P11 (xvfb) — PASS

`selftest-p11-v22.log`, exit 0: **`DEEPFALL_P11 done hp=100 props=180`**,
0 SCRIPT ERRORs, 0 FAIL lines. Run under
`xvfb-run -a -s "-screen 0 2560x1440x24"` with NO `--headless` flag.

### APK checks — all PASS

| check | result |
|---|---|
| apksigner verify --verbose | Verifies; v2 true, v3 true, 1 signer (v1 false — normal for a Godot debug build, same as v2.1) |
| zipalign -c -v 4 | Verification successful |
| aapt2 dump badging | `package: name='com.dogbyte.deepfall' versionCode='13' versionName='2.2'`, label `DEEPFALL`, minSdk 24 |
| sha256 / size | `4ce02a18…` / 97,842,648 B |
| .idsig | present |

### Relic content proof — the APK contains the relic code

Godot 4.8 zstd-compresses compiled `.gdc` bytecode, so plain `strings`
finds nothing. Extracted `assets/scripts/main.gdc` and `wazhack.gdc` from
the APK, decompressed the zstd frame at offset 12 (libzstd via the ml-stack
venv), and counted markers. Extraction kept in
`verify-logs/v22/apk-verify/v22/` (+ `v21/` control), script
`verify-logs/v22/gdc_check.py`.

Marker counts, v2.2 vs v2.1 control:

| marker | v2.2 main.gdc | v2.1 main.gdc | v2.2 wazhack.gdc | v2.1 wazhack.gdc |
|---|---|---|---|---|
| `RELIC RECOVERED` | 1 | 0 | 1 | 0 |
| `relic_state` | 1 | 0 | 1 | 0 |
| `pedestal` | 3 | 0 | 1 | 0 |
| `relic_pedestal` | 2 | 0 | 0 | 0 |
| `relic-warden` | 1 | 1 | 0 | 0 |

(`relic-warden` is 1/1 by design — the boss slug pre-existed in v2.1; the
relic build reuses it. `relic_held` is 0/0 in both — the identifier does not
survive as a literal in the compiled bytecode; it is not a marker.)

**Strongest check — byte identity with the verified relic playtest APK:**
v2.2 `main.gdc` md5 `5baff5d9b849e9c3a35f52b538491f36` and `wazhack.gdc` md5
`fd70b55c57ec5e4c44ff80cb4a3b628d` match the `.gdc` files extracted from the
Nov 28 relic playtest APK exactly. The v2.2 release APK ships the same
compiled relic code that was already verified end-to-end. (v2.1 control
`main.gdc` md5 `9875c8a550861b958715d2c1a008a7dc` matches the known v2.1
value.)

## NOT done (his calls)

- No upload to remote storage, no itch re-upload, no Game Off entry update,
  no GitHub push. This report covers the build + verify only.
- On-device install/run not verified from here (no phone in the sandbox);
  his S25 verdict is still the last word on feel.
