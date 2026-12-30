# Concat for Android — desktop UI port

An Android port of [jub0t/Concat](https://github.com/jub0t/Concat) that runs
**Concat's desktop Slint interface** on a phone or tablet, rather than a separate
touch-first UI. Phones keep the portrait phone controls. Tablets (smallest width
at least 600 dp) switch to the complete desktop workspace in landscape, filling
the screen instead of sitting inside a portrait window. The packaging approach follows
[MostafaXS1/artcraft-android](https://github.com/MostafaXS1/artcraft-android):
pin upstream, build it for Android at build time, and keep this repository small
enough to rebase when upstream moves.

**Prebuilt test APKs:** [GitHub Releases — v0.2.12-android.3](https://github.com/MarsInsanity/concat-android/releases/tag/v0.2.12-android.3).

> **Upstream status:** the pinned revision is the last upstream commit that
> contains Concat's complete Slint Android shell. One commit later, upstream
> removed that shell and made a separate Jetpack Compose app the Android app.
> This repository deliberately builds the desktop frontend for Android. See
> [Upstream strategy](#upstream-strategy-and-maintenance).

## Status

| Artifact | What was checked |
|---|---|
| **x86_64 emulator APK** | Built from the pinned upstream Slint shell plus the tablet desktop and interaction-fix patches. The tablet desktop patch was checked at phone size (1080×2400) and tablet size (2560×1600, 320 dpi) on Android 15 (API 35). On the tablet, the interaction-fix build verified Open Project and Save through the system folder picker, reopening after a force-stop, immediate drag-and-drop of a freshly imported asset, finger and wheel scrolling of the timeline, media tabs and asset properties, and horizontal swiping of the media tab strip. The smoke build also imported an upstream video fixture and exported a 1080p H.264 MP4 using MediaCodec. |
| **arm64-v8a APK** | On a OnePlus Nord N200 5G (Android 12), the published `android.3` build exported a 1080p title. A local build through patch 0003 passed phone Open, Save, autosave, quick-close, overwrite protection and media import checks. On a Xiaomi Pad 8 (Android 17), that local build ran the desktop editor and exported 720p video with audio and a separate title project. See [Verification](docs/VERIFICATION.md). |

### Screenshots from the x86_64 emulator

| Welcome | Projects | Editor |
|---|---|---|
| <img src="docs/screenshots/welcome.png" width="240" alt="Concat desktop welcome screen on Android"> | <img src="docs/screenshots/projects.png" width="240" alt="Recent desktop projects on Android"> | <img src="docs/screenshots/editor.png" width="240" alt="Concat desktop editor on Android"> |

The editor screenshot was taken after the smoke test's exported clip was
removed from the device, so the preview is black and the project is reported as
missing media. The timeline and tool panels are the real desktop UI.

The actual MP4 produced by the app during the export smoke test is in
[docs/verification/exported-smoke.mp4](docs/verification/exported-smoke.mp4).

### Tablet desktop mode

These screenshots are from the updated x86_64 build on the Android 15 Pixel
Tablet emulator (2560×1600, 320 dpi):

| Welcome (desktop workspace) | New project sheet | Editor in landscape | File menu |
|---|---|---|---|
| <img src="docs/screenshots/tablet-welcome.png" width="420" alt="Full desktop welcome workspace on a landscape tablet"> | <img src="docs/screenshots/tablet-new-project-sheet.png" width="420" alt="Desktop New project sheet on a tablet"> | <img src="docs/screenshots/tablet-editor.png" width="420" alt="Full desktop editor and timeline on a tablet"> | <img src="docs/screenshots/tablet-file-menu.png" width="420" alt="Desktop File menu on a tablet"> |

The tablet presentation is supplied by [`patches/0001-tablet-desktop-mode.patch`](patches/0001-tablet-desktop-mode.patch):

- the Android activity no longer locks every device to portrait;
- at startup, tablets request sensor landscape and select the desktop Slint
  workspace (`phone = false`), while phones stay in the portrait phone shell;
- the decorative desktop minimize/maximize/close buttons are hidden on Android,
  where the system window supplies those controls.

### Interaction fixes

[`patches/0002-android-interaction-fixes.patch`](patches/0002-android-interaction-fixes.patch)
fixes the tablet interaction problems found after the desktop-mode release:

- **Open Project and Save** use Android's Storage Access Framework folder
  picker. Opening a project copies the chosen document tree into app storage
  and loads it; saving mirrors the project manifest (`concat.json`) back into
  the bound document tree, including on autosave.
- **Freshly imported media** is assigned a media-bin row immediately, so a new
  card can be dragged straight onto the timeline without double-clicking it
  first.
- **Timeline scrolling** works with a finger and with wheel events from a
  mouse or trackpad. A vertical finger drag on an empty lane or on a clip scrolls the
  tracks instead of drawing a selection band or moving the clip.
- **Media, audio, text, stickers and other vertical panes** use native
  flickable scrolling for touch and wheel/trackpad input, and the media tab
  strip can be swiped horizontally.
- **Asset properties** scroll with a finger and with a mouse wheel or
  trackpad.

The unreleased [`0003-phone-project-folders.patch`](patches/0003-phone-project-folders.patch)
adds **Open Project** (folder icon on the welcome screen) and **Save**
(disk icon beside Settings) to the Android phone layout. For the first Save,
choose a new folder. A folder containing a project must be opened instead.
After that, autosave and closing with pending edits update the same manifest.
Opening the folder again reuses its local working copy, not a fresh import.

Unreleased patches 0004–0006 keep the desktop tablet layout but use Android
storage: new projects start in app storage, Save chooses a project folder,
and exports appear in Movies/Concat. Auto Captions opens in a separate tool
sheet. Back leaves a focused text field before closing the project, and
switching projects resets any cancelled preview work.

Unreleased patch 0007 handles trackpads that Android reports as gestures
instead of wheel events. Swipe horizontally with two fingers to pan time
or vertically to scroll tracks without seeking. With the Hand tool, both
directions pan time.

On tablets (patches 0009–0011), drag with one finger to pan time or
scroll tracks. Tap the ruler or an empty lane to seek; tap a clip to
select it. Drag the green playhead line directly to scrub (0010). Hold
still for one second on the ruler, an empty lane or an unselected clip,
then drag to highlight overlapping clips across unlocked tracks — a clip
selection, not a time-export range — and adjust either end with the ruler
grips (0011). To move a clip, tap to select it first, then hold-drag its
body; pinch zooms. Patch 0009's hold gesture is superseded by 0010–0011.

Verified on the Android 15 tablet emulator:

| Open saved project | Finger-scroll timeline | Finger-scroll properties | Fresh import dragged immediately |
|---|---|---|---|
| <img src="docs/screenshots/tablet-open-project.png" width="420" alt="Saved project reopened through the Android folder picker"> | <img src="docs/screenshots/tablet-timeline-finger-scroll.png" width="420" alt="Timeline scrolled down with a finger swipe"> | <img src="docs/screenshots/tablet-properties-finger-scroll.png" width="420" alt="Asset properties scrolled down with a finger swipe"> | <img src="docs/screenshots/tablet-fresh-import-drag.png" width="420" alt="Freshly imported FreshDragTest.mp4 placed on the timeline without double-clicking"> |

The media pane also scrolls with touch and wheel input, and its tab strip
swipes horizontally:

| Text presets scrolled with touch | Media tab strip swiped left |
|---|---|
| <img src="docs/screenshots/tablet-media-text-scroll.png" width="420" alt="Text and captions presets scrolled down with a finger swipe"> | <img src="docs/screenshots/tablet-media-tabs-swipe.png" width="420" alt="Media tab strip swiped left to reveal later tabs"> |

## What is in this port

**No fork of the Rust or Java sources is checked in.** Upstream commit
`b89dd8a20d490424bf612748e61d08b77cade4d8` already has:

- `src/crates/concat-android`, a NativeActivity entry point that calls the same
  `concat` desktop application used on Windows, macOS and Linux;
- Slint's Android Activity backend with its Java helper and asset packaging;
- the `concat-host` Android platform implementation for file picking, sharing,
  links and permissions;
- upstream's FFmpeg, ONNX Runtime, 16 KB page-alignment and APK signing setup.

This repository adds reproducible fetch/patch/build/verify wrappers, records
the toolchain and upstream provenance, ships build artifacts, and carries the
tablet desktop and interaction fixes in the patch queue under
[`patches/`](patches/README.md).

## Build

### Prerequisites

The reference build ran on Ubuntu 24.04 (WSL2 works). You need:

- Rust **1.93.1** with `aarch64-linux-android` and/or `x86_64-linux-android`;
- [`cargo-apk`](https://github.com/rust-mobile/cargo-apk) **0.10.0**;
- Android SDK platform/build-tools **35.0.0**, platform-tools, and NDK
  **27.2.12479018**;
- JDK 21, Git, `cmake`, `make`, `tar`, `unzip`, `curl` and `libclang` for
  building FFmpeg and the Rust native dependencies.

One way to install the Rust side:

```bash
rustup toolchain install 1.93.1 --profile minimal
rustup target add --toolchain 1.93.1 aarch64-linux-android x86_64-linux-android
cargo +1.93.1 install cargo-apk --version 0.10.0 --locked
```

FFmpeg **8.1.4** is downloaded and built on the first build for each ABI.
The build takes tens of minutes from a cold cache.

### Build an APK

```bash
git clone https://github.com/MarsInsanity/concat-android
cd concat-android

# Shipping arm64 build for phones and tablets
scripts/build-android.sh

# Emulator build with the smoke import/export path
scripts/build-android.sh --target x86_64 --smoke
```

`--target both` builds the normal arm64-v8a and x86_64 APKs. Outputs go to
`dist/`:

- `Concat-0.2.12-arm64-v8a.apk`
- `Concat-0.2.12-x86_64.apk`
- `Concat-0.2.12-x86_64-smoke.apk` (only with `--target x86_64 --smoke`)
- `SHA256SUMS`

The script fetches the exact upstream commit into `.cache/upstream`, resets it,
applies every `patches/*.patch`, builds FFmpeg 8.1.4 for the ABI, stages the
runtime libraries, exports upstream's Android linker flags (16 KB page
alignment and a build ID) and runs `cargo apk build --release -p concat-android`.
`GGML_NATIVE=OFF` is set so native CPU instructions are not taken from the
build host.

Useful overrides and options are documented by `scripts/build-android.sh --help`.
For example:

```bash
# Use your own release key instead of the checked-in development key
CARGO_APK_RELEASE_KEYSTORE=/secure/path/release.keystore \
CARGO_APK_RELEASE_KEYSTORE_PASSWORD='…' \
scripts/build-android.sh

# Rebuild the native dependency cache for one ABI
scripts/build-android.sh --target arm64 --rebuild-deps
```

### Development signing key

The checked-in [`keys/concat-dev.keystore`](keys/README.md) is a public,
well-known development key (keystore/alias password `concat`). It exists only
so APKs built from this repository install over each other. **It is not a
production identity.** Regenerate it with `scripts/make-dev-keystore.sh --force`
only if you accept that Android will treat the result as a different app for
upgrade and data-retention purposes. Use the environment variables above for a
private release key.

## Verify

```bash
# APK hash, ABI contents, v2/v3 signature and manifest
scripts/verify-apk.sh dist/Concat-0.2.12-arm64-v8a.apk

# Launch smoke test on a connected emulator or phone (defaults to the x86_64 smoke APK)
scripts/smoke-test.sh

# Full import → hardware/emulator H.264 export → MP4 check
scripts/smoke-test.sh --export --wait 360
```

The smoke wrapper uses upstream's `scripts/ci/smoke-android.sh`. The plain run
checks that the Activity stays in front and draws frames without fatal log
lines. `--export` requires the `--smoke` x86_64 build: it pushes upstream's
`picture-starts-late.mov` fixture, lets the app import and export it, and waits
for the app to finish all frames and exit cleanly. Screenshots and logs are
written under `.cache/smoke-x86_64/`.

For a physical phone or tablet, install a normal (non-smoke) arm64 APK:

```bash
adb install -r dist/Concat-0.2.12-arm64-v8a.apk
adb shell am start -n com.marsinsanity.notcat/android.app.NativeActivity
```

The package ID `com.marsinsanity.notcat` installs separately from older
`app.concat.editor` builds. Back up old private projects before uninstalling
the old app.

## Upstream strategy and maintenance

[`port/upstream.lock`](port/upstream.lock) is the single source of truth for the
upstream repository, exact commit, Concat version, FFmpeg version and toolchain.
The pinned revision is:

```text
b89dd8a20d490424bf612748e61d08b77cade4d8
fix(api): a project's early frame is clamped in one call, which clippy asks for and CI needs
2026-11-24 · v0.2.12-96-gb89dd8a2
```

It is the parent of upstream commit `e10433de` (*“feat(android): the Compose app
is the Android app…”*), which deleted `src/crates/concat-android` and the
Slint Java/Kotlin bridge. Later upstream removed the remaining Slint phone
shell as well. There is therefore **no newer upstream commit that both keeps
the desktop-UI Android shell and is a drop-in version bump**.

To maintain the port:

1. Change `UPSTREAM_COMMIT` in `port/upstream.lock` and update any changed
   versions (Concat, FFmpeg, Rust).
2. Run `scripts/fetch-upstream.sh`. It resets the cached checkout, checks out
   the new commit, and applies `patches/*.patch` in filename order.
3. Resolve any patch drift and put port-only changes in `patches/`, not in the
   cache. Generate a patch from the cached checkout with
   `git -C .cache/upstream diff > patches/0001-my-change.patch`.
4. Rebuild, run `verify-apk.sh` and both smoke tests, then publish new hashes.

For commits after `e10433de`, keeping this desktop frontend means backporting a
Slint shell and bridge (or restoring the removed upstream files) as maintained
patches. This repository does not pretend upstream still supports that path.
The alternative is to adopt upstream's Compose app, which would be a different
UI and is outside this port's goal.

## Repository layout

| Path | Purpose |
|---|---|
| `scripts/` | Fetch/patch, build, sign-check, emulator smoke and development keystore helpers |
| `port/upstream.lock` | Pinned upstream and toolchain versions |
| `patches/` | Ordered `git apply` patch queue, including the tablet desktop mode patch |
| `keys/` | Public development signing key and its warning/regeneration notes |
| `docs/screenshots/` | Emulator screenshots of the running port |
| `docs/verification/` | Real app-exported MP4 and verification record |
| `LICENSE`, `LICENSING.md`, `THIRD_PARTY_NOTICES.md`, `CODE_SIGNING.md` | Upstream AGPL-3.0 license and redistribution notices |

## Scope and limitations

- Verified on an x86_64 Android 15 emulator with SwiftShader rendering. arm64
  and physical-device behavior are reported separately in
  [docs/VERIFICATION.md](docs/VERIFICATION.md).
- Launch, the desktop project/editor UI, project persistence shown by the
  recent-projects list, media-import plumbing and a real hardware-encoded export
  were exercised. That is not a full manual test of every editor feature.
- Tablet desktop mode was exercised on an x86_64 tablet emulator and on a
  physical Xiaomi Pad 8. The tablet hardware checks used local arm64 builds,
  not the published release.
- Open Project and Save use Android's system folder picker and mirror the
  project manifest into the chosen document tree. Imported media stays in app
  storage and is referenced by absolute path; moving a project to another
  device or clearing app data requires relinking its media.
- The build is tied to upstream's last Slint-Android revision until upstream
  changes are adapted as described above.
- ffmpeg is built per ABI at pinned version 8.1.4; the upstream snapshot's
  Cargo manifests and auxiliary crates remain the source of truth.

## Credits and license

Concat is by jub0t and contributors: <https://github.com/jub0t/Concat>. This
port follows the build-time adaptation model of
[artcraft-android](https://github.com/MostafaXS1/artcraft-android) by MostafaXS1.
Upstream Concat is licensed under **GNU AGPL v3**; the license and upstream
notices are retained in this repository. The APK embeds third-party components
such as FFmpeg, ONNX Runtime and the Slint runtime; see upstream's notices and
the full license texts for redistribution terms.
