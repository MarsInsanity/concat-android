# Handoff — Concat Android tablet interaction fixes

**Status:** complete and published.
**Release:** [v0.2.12-android.3](https://github.com/MarsInsanity/concat-android/releases/tag/v0.2.12-android.3)
**Repository:** [MarsInsanity/concat-android](https://github.com/MarsInsanity/concat-android)
**Commit/tag:** `8535a8c` (`Fix tablet project persistence and touch scrolling`) / `v0.2.12-android.3`

This handoff covers the five tablet problems reported after the tablet-desktop
release: Open Project/Save, timeline scrolling, dragging a freshly imported
asset, media-panel/tab scrolling, and asset-properties scrolling.

## Published artifacts

| Artifact | Size | SHA-256 | Runtime status |
|---|---:|---|---|
| `Concat-0.2.12-arm64-v8a.apk` | 99,029,896 bytes | `daf70947ada6f432f070540b4707558f92abb7a4c8dc5f3ee3c9a60aec13ca5f` | Built and signed; not run on physical hardware |
| `Concat-0.2.12-x86_64-smoke.apk` | 106,062,796 bytes | `4d3a20a1022a35e7c2fc23e1594361114dc56ae115d3290dd2f40e8364b2895e` | Installed and tested on the x86_64 tablet emulator |
| `SHA256SUMS` | 191 bytes | — | Attached to the release |

Both APKs verify with v2/v3 signatures from the repository's development key
(`CN=Concat, O=Concat`; certificate SHA-256
`3f6c4c8dd9caa7f6495fe07e8d0e06f044fcda6a211c5aa3f5845734eec3bcf4`).
Package `app.concat.editor`, versionName `0.2.12`, versionCode `16777740`,
minSdk 26, targetSdk 35. The arm64 `LOAD` segments are aligned to 16 KB.
This remains a **development-signed** build; use a private release key for
production distribution. See [README](../README.md#development-signing-key).

## Repository model — read this before editing

This repository intentionally does **not** check in a fork of Concat's Rust or
Java sources. Upstream's Slint Android shell is pinned to:

```text
b89dd8a20d490424bf612748e61d08b77cade4d8
```

- [`port/upstream.lock`](../port/upstream.lock) owns the upstream commit and
  toolchain versions.
- [`scripts/fetch-upstream.sh`](../scripts/fetch-upstream.sh) checks out that
  commit into `.cache/upstream` and applies every `patches/*.patch` in filename
  order.
- All port-only source changes live in [`patches/`](../patches/README.md):
  - `0001-tablet-desktop-mode.patch` — tablet detection, landscape/full
    desktop shell, manifest orientation unlock.
  - `0002-android-interaction-fixes.patch` — all five fixes from this handoff.
- The build checkout is `.cache/upstream` (upstream layout starts at
  `.cache/upstream/src`). `.cache/`, `_research/`, `dist/`, and `*.log` are
  ignored.

**Critical:** before running `scripts/build-android.sh`, make sure any edits in
`.cache/upstream` have been exported to a patch. The build fetches/resets the
cache and reapplies `patches/*.patch`. Export with:

```bash
git -C .cache/upstream diff > patches/0002-android-interaction-fixes.patch
```

Run `scripts/fetch-upstream.sh` in a clean state and compare against the build
checkout before publishing.

## What changed

### 1. Open Project and Save use Android's folder picker

**Problem:** the desktop folder-picker path returned nothing on Android, so
Open Project and Save did not work.

**Implementation:** Android Storage Access Framework (SAF) bridge around the
existing desktop actions.

- `src/crates/concat-android/java/ConcatFiles.java` opens a document tree
  through `ACTION_OPEN_DOCUMENT_TREE`, persists the tree grant, copies the
  chosen tree into app-internal storage (`filesDir/Opened/<tree-uuid>`), and
  returns that ordinary filesystem path to Rust.
- `src/crates/concat-android/src/lib.rs` registers the JNI callbacks and
  dispatches results back to the UI.
- `src/crates/concat/src/platform.rs` and `host.rs` expose async folder picking
  and project sync hooks; `panes/start.rs`, `panes/export.rs`, and
  `panes/relink.rs` use them. `studio/edit.rs` calls project sync after a
  successful local save (including autosave).
- Bindings are stored in preferences under `concat.projects`, keyed by
  `tree:<canonical local dir>`.
- Save mirrors only the project manifest (`concat.json`) into the bound tree.
  Imported media stays in app storage and continues to be referenced from
  there.

**Boundaries:** arbitrary third-party document providers, grant revocation,
large projects, and conflict handling during concurrent saves were not tested.

### 2. Freshly imported media drags immediately

**Root cause:** `Studio::handle` temporarily takes the media pane with
`std::mem::take`, then restores it. `apply(AddMedia)` assigned row IDs while
the pane was detached, so the restored pane lost the new card's row ID and
drag payload.

**Fix:** `src/crates/concat/src/studio/project_files.rs` calls
`assign_media_rows()` again after restoring the pane. New cards now get valid
row IDs without a preliminary double-click.

### 3. Timeline touch and wheel scrolling

Files: `src/crates/concat/ui/timeline/lanes.slint`.

- Real touches are distinguished from mouse pointers with
  `event.touch-finger-id != 0`.
- A vertical finger drag starting on an empty lane now routes to the existing
  finger scroll path instead of drawing a selection band.
- A finger drag starting on a clip scrolls tracks instead of moving the clip;
  mouse clip dragging and mouse band selection remain unchanged.
- Ruler touches follow the same touch-versus-mouse split.
- Existing wheel handling handles pan, zoom, and vertical track scrolling;
  wheel input was verified on the rebuilt APK.

### 4 and 5. Pane and properties scrolling, plus horizontal media tabs

Files: `src/crates/concat/ui/workspace/pane.slint` and `media-pane.slint`.

- `PaneScroll` was rewritten from a custom mouse-wheel-only `TouchArea` to a
  native Slint `Flickable` with `interactive: true` and
  `mouse-drag-pan-enabled: false`. This gives touch panning and wheel input
  while preserving mouse clicks/drags on controls inside the pane.
- `Flickable.content-width` is pinned to the pane width so vertical panning is
  the only gesture; `content-height` follows the child layout. The existing
  thin scrollbar is synced to `flick.content-y`.
- The media tab strip is an interactive `Flickable` with the same
  mouse-drag-pan guard, enabling horizontal swipes while keeping tab clicks
  working.
- All `PaneScroll` users inherit the behavior, including asset properties and
  the media/audio/text/stickers panels.

## Verification performed

Full evidence and screenshots are in [VERIFICATION.md](VERIFICATION.md) and
[screenshots](screenshots/). Summary:

- Built and installed the x86_64 smoke-enabled APK on Android 15 Pixel Tablet
  AVD `concat_tablet_api35` at 2560×1600/320 dpi (SwiftShader).
- **Open/Save:** opened `External Open Test` from a DocumentsUI tree, saved,
  force-stopped and cold-launched, reopened it from recents, and confirmed
  `concat.json` in the chosen tree.
- **Fresh drag:** imported `FreshDragTest.mp4`, dragged it straight onto the
  timeline, and confirmed the new clip/media IDs in the synced manifest.
- **Timeline:** finger swipes up/down, a swipe starting on a clip, and
  mouse-wheel `VSCROLL` up/down all scrolled the view. The clip did not move
  during the vertical swipe.
- **Properties:** finger swipe and mouse wheel moved the pane between edit
  controls and Canvas/Blend/Stabilize.
- **Media panes/tabs:** touch and wheel scrolled overflowing Text presets and
  Stickers; horizontal touch swipes moved the media tab strip.
- **Export smoke:** `scripts/smoke-test.sh --export --wait 360` exported 48/48
  frames at 1920×1080/24 fps H.264, matching the reference MP4 byte-for-byte
  (SHA-256 `54f665349244c47d8b06f0171e2725db906307265749fc6e75a80a8772f06661`).

**Not verified:** physical arm64 devices, a real hardware trackpad (wheel
events were synthesized with `adb shell input mouse scroll`), third-party SAF
providers, full edited exports, and real-GPU performance. Manual UI checks
were focused on the reported paths, not an exhaustive editor regression.

## Build and test runbook

Reference environment: Windows host with WSL2 Ubuntu 24.04; Rust 1.93.1;
`cargo-apk` 0.10.0; Android SDK/build-tools 35.0.0; NDK 27.2.12479018; JDK 21;
FFmpeg 8.1.4.

From the repository root:

```bash
# Shipping arm64 build (apply patch queue, build dependencies/app, sign)
scripts/build-android.sh

# x86_64 emulator build with the optional smoke hook
scripts/build-android.sh --target x86_64 --smoke

# Verify signature/manifest/ABI/hash
scripts/verify-apk.sh dist/Concat-0.2.12-arm64-v8a.apk
scripts/verify-apk.sh dist/Concat-0.2.12-x86_64-smoke.apk

# Launch smoke and full export smoke
scripts/smoke-test.sh
scripts/smoke-test.sh --export --wait 360
```

`scripts/build-android.sh --help` documents `--target both`, `--skip-fetch`,
`--rebuild-deps`, and signing overrides. Do not redirect binary adb output
through PowerShell; use WSL/bash redirection.

### Local-only helpers in this workspace

These are ignored and are not part of the release:

- `_research/build_incremental.sh` rebuilds x86_64 smoke against
  `.cache/upstream` with `--skip-fetch`. It does not reapply patches.
- `_research/build_arm64.sh` built the arm64 APK incrementally.
- `_research/run_tablet_emulator.sh` launches headless AVD
  `concat_tablet_api35` with `-gpu swiftshader_indirect`.
- `_research/tablet_query.sh`, `_research/adb.sh`, `_research/list_project.sh`,
  and the `_research/*.png` captures were used for adb screenshots and project
  inspection.
- The emulator helper was still running as background job
  `pwsh-5dbb991d7b4947f4` at handoff time on the original host. All build and
  upload jobs finished.

### Debugging notes

- Useful logcat filter: `adb logcat -s concat:V AndroidRuntime:E`.
  The x86 build logs `display: tablet desktop shell: true`.
- Release APKs are not debuggable, so `adb shell run-as` fails. App external
  files are still readable at
  `/storage/emulated/0/Android/data/app.concat.editor/files/`.
- The editor's local working copy under app external files can be stale from
  earlier sessions. When testing Open/Save, inspect the manifest in the
  DocumentsUI tree that was actually opened/saved, e.g.
  `/storage/emulated/0/Documents/ConcatOpenTest/concat.json`.
- SAF Open/Save runs on a worker thread and calls back into the UI through JNI.
  If Open/Save fails on another device, capture both `concat` logcat and
  `ConcatFiles` Java exceptions.

## Suggested next steps

1. Install the arm64 APK on a physical Android tablet and repeat the five
   interaction checks, especially touch scrolling and SAF folder picking.
2. Test a real trackpad/precision touchpad on hardware; current evidence is
   synthesized wheel events plus touch.
3. Exercise third-party document providers and large projects. Consider making
   saved projects portable by exporting/copying referenced media alongside the
   manifest, or by resolving paths relative to the project root.
4. Treat `PaneScroll` as the highest regression-risk area: it now wraps many
   panes in a native `Flickable`. Recheck nested controls, text selection,
   dropdowns, and drag interactions before upstream rebases.
5. When moving upstream, update `port/upstream.lock`, reapply both patches,
   resolve drift, rebuild both ABIs, rerun the export smoke, and publish fresh
   hashes. Upstream after `b89dd8a2` replaced the Slint Android shell with
   Compose and is not a drop-in bump for this desktop-UI port.

