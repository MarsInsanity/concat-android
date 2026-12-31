# Verification record

## Physical tablet (local builds, 2026-12-29)

Xiaomi Pad 8, Android 17 (API 37), arm64, Adreno 825, 3200×2136 at 440 dpi
(smallest width 777 dp). Tests used ADB touch, keyboard and mouse-wheel
events on hardware, not a physical trackpad. Updates were installed in place.

With patches 0001–0003 (the phone build below):

- Imported a generated eight-second H.264/AAC clip, dragged it from the bin
  onto the timeline, played and paused it. Checked scrolling over the
  timeline, properties and media tabs. The gestures left the manifest unchanged.
- Split at 2.75 s, undid and redid the split. Closed before the autosave
  delay and compared the local manifest with the Documents copy. Both
  contained two clips. Reopened through the folder picker after a cold start.
- Decoded the hardware-encoded exports: 192 frames of 1280×720 video at
  24 fps with non-silent 48 kHz stereo AAC, and 72 frames of a separate
  three-second title project with the edited title visible.

With patches 0001–0005 (arm64 APK SHA-256
`0d155da44273dff1ce924d1aec324c7c970f00607df1fab26d3e6b7e972ecd3c`):

- Open rejected an empty folder previously used as the New Project
  location. The legacy two-title project under its private copy still
  opened from Recents. A new project went into the app's `files/Concat/`
  directory, not the old private copy.
- Opened Auto Captions from Text, entered a script, chose centre placement
  and added a caption. The sheet fit on screen. Save to a new Documents
  folder produced a byte-identical manifest. Export showed Movies/Concat
  instead of desktop paths. Decoded all 24 frames of the hardware H.264
  export (1280×720) and checked the centred text.
- Opened a new 16-clip, four-track folder twice through the picker. Both
  opens used the same working directory. Playback crossed cuts; the log
  reported 425 frames shown, 11 skipped, 0 repeated and a 126 ms worst wait.

Back and preview regression (0006): Edit a title and press Back. The old
build closed the project and subsequent previews could stay black until a
process restart. Check focus, close and reopen the title, then switch to
video in the same process and check the picture, not just the playhead.

Trackpad regression (0007): Android can send a two-finger swipe as a
buttonless `SOURCE_MOUSE` down/move/up sequence with a finger tool,
`CLASSIFICATION_TWO_FINGER_SWIPE` and generated-gesture flag `0x8`.
`adb shell input ... scroll` alone does not reproduce this. On 0001–0003,
replaying a 120-pixel left swipe over an empty lane changed the paused
timecode from `00:00:13:21` to `00:00:16:02` without moving the ruler.

1. Repeat over a lane and a clip. The ruler and clips should move together,
   with the timecode, selection and saved manifest unchanged.
2. Swipe vertically over a stack taller than the viewport. Only the stack
   should scroll. In Hand mode, either axis should pan the ruler instead.
3. Cancel a swipe, then tap the ruler. The tap should still seek.

Recents regression (0008): first opening a new Documents project used
`/data/user/0/…/Opened/<id>`, then reopening through the picker used
`/data/data/…/Opened/<id>`. The two paths showed as two cards on 0001–0005.
Reopen the project and check for a single card after closing it.

## Phone project folders (unreleased, 2026-12-29)

Physical OnePlus Nord N200 5G, Android 12, 1080×2400, Adreno 619. The
published `v0.2.12-android.3` arm64 APK exported a three-second title
(72 frames, 1920×1080, 24 fps, `h264_mediacodec`) but the portrait UI had
no Open or Save controls.

Applied patches 0001–0003 to the pinned commit in a clean Git index and
compared it with the build checkout. The local arm64 APK (99,058,568 bytes,
SHA-256 `90671cd2fa2a15b665b79a9a4ab52f6fc1500216281dcf530d437fb36208ff73`)
verified with the development certificate (v2/v3). Installing it over the
previous build preserved the test project. To repeat the checks:

1. Open a recent one-title project. Tap the disk icon and choose a disposable
   folder containing a different `concat.json`. Confirm the error and verify
   the existing file's SHA-256 is unchanged.
2. Save to an empty folder in Documents. Compare its `concat.json` with the
   one under `Android/data/com.marsinsanity.notcat/files/Concat/<project>/`.
3. Add a second title and immediately close the project. Both taps completed
   in 323 ms, before the 1.5 s autosave delay. Both manifests were identical
   (6,033 bytes) and contained both titles.
4. Cold-start the app and use the welcome screen's folder icon to reopen the
   same folder. Both titles returned. Add a third title, let autosave run,
   then undo. The original local and external manifests matched after each
   change. Explicit Save reused the folder without another picker.
5. Import the previously exported MP4 and add it to the timeline. Both
   manifests matched with two titles and the video clip. Only the manifest
   is mirrored, not the video.

The updated build was not tested for export completion, tablet layout or
third-party storage providers. The following records describe earlier builds.

## Reference environment

The reference build on 2026-12-28 (UTC) used Ubuntu 24.04
under WSL2 on a Windows host, with Android SDK build-tools 35.0.0, NDK
27.2.12479018 and Rust 1.93.1. The emulator is Android 15 (API 35),
`google_apis`, x86_64, 1080×2400 at 420 dpi, with KVM acceleration and
SwiftShader software Vulkan rendering.

## Tablet interaction fixes (v0.2.12-android.3)

This update applies both patches in `patches/` to the pinned upstream commit:
`0001-tablet-desktop-mode.patch` and
`0002-android-interaction-fixes.patch`. The patch queue was applied to a clean
worktree at `b89dd8a20d490424bf612748e61d08b77cade4d8` and the resulting 14
modified files were compared with the build checkout; there were no
differences.

### x86_64 emulator run

The x86_64 smoke-enabled APK was installed on the Android 15 Pixel Tablet AVD
at 2560×1600 and 320 dpi with SwiftShader software Vulkan. No smoke clip was
present, so the app took its normal launch path. Logcat reported
`display: tablet desktop shell: true` and `start: done in 829 ms`, with no fatal
lines.

- **Open Project and Save.** The project `External Open Test` was opened from
  the shared `Documents/ConcatOpenTest` tree through Android's system folder
  picker. The editor showed its three imported media items, four tracks and two
  clips. After a force-stop and cold launch, the recent-projects list still
  listed the project and tapping it reopened the editor. The synced manifest at
  `/storage/emulated/0/Documents/ConcatOpenTest/concat.json` contained the
  project name, media and clips. See
  [tablet-open-project.png](screenshots/tablet-open-project.png).
- **Fresh import drag-and-drop.** A new file, `FreshDragTest.mp4`, was pushed to
  `Download`, imported through the system file picker, and appeared as the
  fourth media card. Without double-clicking it, a single drag gesture from the
  card to the timeline placed it at about 25.15 s. The project duration grew
  from 10:21 to 27:03, and the synced manifest recorded clip `c10` with media
  `m9` (`FreshDragTest.mp4`). See
  [tablet-fresh-import-drag.png](screenshots/tablet-fresh-import-drag.png).
- **Timeline scrolling.** Finger swipes up and down over an empty lane moved
  the track view down and back up. A finger swipe starting on a clip scrolled
  the tracks without moving the clip or drawing a selection band. Mouse-wheel
  `VSCROLL` events at the timeline also scrolled it down and back up. See
  [tablet-timeline-finger-scroll.png](screenshots/tablet-timeline-finger-scroll.png).
- **Asset properties.** With a clip selected, a finger swipe in the right-hand
  properties pane scrolled from the top controls down to Canvas, Blend and
  Stabilize. Mouse-wheel `VSCROLL` events scrolled the same pane up and down.
  See
  [tablet-properties-finger-scroll.png](screenshots/tablet-properties-finger-scroll.png).
- **Media pane and tabs.** On the x86_64 build carrying the same `PaneScroll`
  and media-pane changes, touch and wheel input scrolled the overflowing Text &
  Captions preset list, touch and wheel input scrolled the Stickers pane, and
  horizontal swipes moved the media tab strip to later tabs. See
  [tablet-media-text-scroll.png](screenshots/tablet-media-text-scroll.png) and
  [tablet-media-tabs-swipe.png](screenshots/tablet-media-tabs-swipe.png).
- **Export smoke.** `scripts/smoke-test.sh --export --wait 360` installed the
  rebuilt x86_64 smoke APK, imported the upstream fixture, rendered and encoded
  all 48 frames at 1920×1080/24 fps with `h264_mediacodec`, and exited cleanly
  after 5.0 s. The exported MP4 was pulled from
  `Movies/Concat/Untitled project 2.mp4` and is byte-for-byte identical to
  [verification/exported-smoke.mp4](verification/exported-smoke.mp4), SHA-256
  `54f665349244c47d8b06f0171e2725db906307265749fc6e75a80a8772f06661`.

### Artifacts

- x86_64 smoke update: `dist/Concat-0.2.12-x86_64-smoke.apk`, 106,062,796
  bytes, SHA-256
  `4d3a20a1022a35e7c2fc23e1594361114dc56ae115d3290dd2f40e8364b2895e`.
  `verify-apk.sh` reports valid v2/v3 signatures with the development
  certificate, package `app.concat.editor` 0.2.12 (versionCode 16777740),
  minSdk 26, targetSdk 35 and ABI x86_64.
- arm64-v8a update: `dist/Concat-0.2.12-arm64-v8a.apk`, 99,029,896 bytes,
  SHA-256
  `daf70947ada6f432f070540b4707558f92abb7a4c8dc5f3ee3c9a60aec13ca5f`.
  `verify-apk.sh` reports valid v2/v3 signatures with the same development
  certificate, package `app.concat.editor` 0.2.12 (versionCode 16777740),
  minSdk 26, targetSdk 35 and ABI arm64-v8a. `readelf` reports all four LOAD
  segments aligned to `0x4000` (16 KB) and ELF build ID
  `46de43168f82d349889ad375ef7b1e8865e1ec3a`. Both APKs' binary manifests
  report `screenOrientation = -1` (`unspecified`).

Not exercised on this update: a physical arm64 tablet, a real hardware
trackpad (wheel input was synthesized with `adb shell input mouse scroll`),
arbitrary third-party document providers, or a full edited export. The
emulator uses software rendering.

## Tablet desktop build (v0.2.12-android.2)

The phone verification below is retained from the initial v0.2.12-android.1
port. For the tablet desktop update, the same pinned upstream was rebuilt from
a clean fetch with `patches/0001-tablet-desktop-mode.patch` applied.

### Tablet emulator run

The x86_64 smoke-enabled APK was installed on an Android 15 Pixel Tablet AVD
at 2560×1600 and 320 dpi, with software SwiftShader Vulkan. No smoke clip was
supplied, so the app took its normal launch path. Logcat reported:

```text
concat_android::display: display: tablet desktop shell: true
```

- The welcome workspace filled the landscape display with the left rail and
  main panel. The desktop New project sheet opened and created an
  `Untitled project` in the default app location.
- The editor opened with the desktop menu bar (`File`, `Edit`, `View`), left
  tool rail and media pane, preview monitor, right details panel and bottom
  timeline. The File menu showed the desktop commands. The decorative
  minimize/maximize/close buttons were absent; Android supplies the system
  window controls.
- Screenshots: [welcome](screenshots/tablet-welcome.png),
  [new project](screenshots/tablet-new-project-sheet.png),
  [editor](screenshots/tablet-editor.png), and
  [File menu](screenshots/tablet-file-menu.png).

### Phone-size regression

The same installed x86_64 APK was relaunched after temporarily setting the
emulator display to 1080×2400 at 420 dpi (`adb shell wm size` / `wm density`).
Logcat reported `display: tablet desktop shell: false`; the portrait phone
shell filled the display (`_research/tablet-on-phone.png`, kept outside the
distribution repository). Resetting the display overrides and relaunching
reported `display: tablet desktop shell: true` and restored the full desktop
workspace. The activity stayed resumed in both modes with no fatal log lines.

### Updated artifacts

- x86_64 smoke update: `dist/Concat-0.2.12-x86_64-smoke.apk`, 106,021,836
  bytes, SHA-256
  `f6093d90b6b766e289d909e060bb0948d6dd0c5c0593137b64cf1aa0c86b784e`.
  Signature v2/v3 verify with the development certificate; manifest has
  `orientation="unspecified"`, minSdk 26, targetSdk 35 and ABI x86_64.
- arm64-v8a update: `dist/Concat-0.2.12-arm64-v8a.apk`, 99,033,992 bytes,
  SHA-256
  `2a7ad032e8ffdf52a8e53f43ae559355143a31127f5d1194b2eb49ecd24ae56c`.
  `verify-apk.sh` reports valid v2/v3 signatures with the development
  certificate, package `app.concat.editor` versionName 0.2.12 versionCode
  16777740, minSdk 26, targetSdk 35, ABI arm64-v8a. `readelf` reports all
  LOAD segments aligned to `0x4000` (16 KB) and ELF build ID
  `ab42c5568ed29c743b6994869de3866f8ba4416f`. Both APKs' binary manifests
  report `screenOrientation = -1` (`unspecified`).

Not exercised on the tablet build: a full edited export, arbitrary Android
storage providers, arm64 tablet hardware, or real GPU rendering. Desktop
folder Browse / Open project still lacks an Android folder-picker bridge.

## Initial x86_64 phone build (v0.2.12-android.1)

Artifact: `Concat-0.2.12-x86_64-smoke.apk` (smoke-enabled build;
106,017,740 bytes; SHA-256
`d74056c03dd78eb8724a5b011b34825f4a4f3dbadba0d42eee7b5f9d8e7a9645`).

- `aapt2`: package `app.concat.editor`, versionName `0.2.12`, versionCode
  `16777740`, minSdk 26, compileSdk/targetSdk 35, label `Concat`, launcher
  `android.app.NativeActivity`, ABI `x86_64`.
- APK signature: v2 and v3 verify; certificate DN `CN=Concat, O=Concat`, SHA-256
  `3f6c4c8dd9caa7f6495fe07e8d0e06f044fcda6a211c5aa3f5845734eec3bcf4`.
- Bundled native libraries: `libconcat_android.so` (234 MB unstripped,
  93 MB compressed), `libonnxruntime.so` (34.6 MB unstripped), and
  `libc++_shared.so`.
- `readelf`: ELF64 x86-64 shared object with exported
  `ANativeActivity_onCreate` and `android_main`.

### Launch smoke

The app installed, cold-launched, and stayed resumed/focused for the full
observation window. Log lines:

```text
build: Concat 0.2.12 · android-x86_64 · commit local · optimised build
Concat 0.2.12 starting
start: done in 818 ms
start: window drew and ran 3.00 s more
```

The screenshot in [screenshots/welcome.png](screenshots/welcome.png) shows the
desktop welcome screen. The wgpu compositor reported that SwiftShader lacks
some optional surface-view format capabilities; these were warnings and did
not prevent drawing.

### Import and export smoke

The smoke build uses upstream's CI-only `--features smoke` hook. The wrapper
pushes upstream's `picture-starts-late.mov` fixture as `smoke-export.mov`; the
app imports it, exports a 1080p MP4, and exits without fatal log lines.

```text
export: 1920x1080 24fps, H.264, 8000 kbps, 1 clip, 48 frames
export: video h264_mediacodec, drawing SwiftShader CPU
export: frames 48/48, audio mix 1.29s, mux 28ms
export: done in 4.23s · 48 frames at 11.4 fps
```

The produced file is [verification/exported-smoke.mp4](verification/exported-smoke.mp4)
(58,441 bytes; SHA-256
`54f665349244c47d8b06f0171e2725db906307265749fc6e75a80a8772f06661`,
non-empty and complete file transfer from the emulator).
The repository's `scripts/smoke-test.sh --export` was then run against the
packaged smoke APK; it exported again in 5.7 s and produced the same byte-for-byte
SHA-256.

After the export, the test clip was removed from the device and the app was
launched normally to capture
[screenshots/projects.png](screenshots/projects.png), which lists the two
created desktop projects. Opening the newer project then showed the expected
missing-media dialog because its clip had been removed; the dialog was
dismissed to capture the editor with its timeline and tool panels in
[screenshots/editor.png](screenshots/editor.png).

## Initial arm64-v8a phone build (v0.2.12-android.1)

Artifact: `dist/Concat-0.2.12-arm64-v8a.apk` (release, without the smoke
feature). Size 99,038,088 bytes; SHA-256
`b3f52e4630bf54f89c16c2febf92715d496cb50a17a15940c3bf03cd9220a534`.

`scripts/verify-apk.sh` and Android NDK `llvm-readelf` report:

- `aapt2`: package `app.concat.editor`, versionName `0.2.12`, versionCode
  `16777740`, minSdk 26, compileSdk/targetSdk 35, label `Concat`, launcher
  `android.app.NativeActivity`, ABI `arm64-v8a`.
- APK signature: v2 and v3 verify; certificate DN `CN=Concat, O=Concat`, SHA-256
  `3f6c4c8dd9caa7f6495fe07e8d0e06f044fcda6a211c5aa3f5845734eec3bcf4`.
- Libraries: `lib/arm64-v8a/libconcat_android.so` (257,001,816 bytes,
  98,514,133 compressed; Build ID `30182c88de2f2eac4bb21282cbe8603b66d12cb3`)
  and `lib/arm64-v8a/libc++_shared.so` (1,770,920 bytes, 495,041 compressed).
  There is no separate `libonnxruntime.so`: the arm64 ONNX Runtime is linked
  statically into the app library by upstream's build setup.
- `readelf`: ELF64 `DYN` shared object, machine `AArch64`. All four `LOAD`
  segments are aligned to `0x4000` (16 KB). Exported dynamic symbols include
  `ANativeActivity_onCreate` and `android_main`; its direct non-system
  dependency is `libc++_shared.so`.

The final packaging script was exercised incrementally against the already
compiled cache and reproduced this SHA-256. A cold rebuild takes about 20
minutes for the Rust release crate in this environment. The APK has **not**
been run on arm64 hardware or an arm64 emulator because none is available in
this environment; launch, rendering and export runtime checks above are on
x86_64. Physical-device validation is the remaining runtime gap.

## Not covered

- Installation or runtime behavior on a physical arm64 device.
- Real GPU rendering performance; the emulator used software SwiftShader.
- Every editor feature, large projects, or thermal/battery behavior.

## Current minimal v0.2.15 backport (2026-12-30)

The historical gaps above describe the earlier v0.2.12 artifacts, not the
current Notcat package. The active v0.2.15 evidence is preserved in
[verification/v0.2.15/README.md](verification/v0.2.15/README.md). It covers the
eleven-patch minimal backport and the digest of every queued patch plus
`toolchain.lock`; it does not claim parity with every historical SAF/storage,
phone-shell, or gesture patch.

Generation 8 passed strict static verification for both development-signed
APKs. On the physical Xiaomi `25097RP43C` tablet, the installed arm64 APK's
hash matched that candidate and the rendered desktop Slint workspace completed
a fresh Create, asynchronous Import, one-clip timeline insertion, explicit
Save, cold-launch persistence check, real H.264/AAC export, independent full
decode, and isolated clean Back test. The original `app.concat.editor` package
and its original project hashes remained unchanged. Generation 7 was rejected
when its separate `app_process64` export helper aborted; it is not the
candidate documented here.

The final-21 offline automation evidence includes all seven failure-injection
suites, shell syntax checks, real clean-worktree/source verification, and
`upstream`/`ci`/`tag` pin checks. An unreviewed patch or toolchain edit fails
before the queue toolchain is sourced or lock fields are written. Planner and
publisher race fixtures cover untagged and newer drafts, stale tag pushes,
global revision revalidation before shared mutations/finalization, and cleanup
when GitHub applies finalization but the client reports an error. A confirmed
newer revision forces the older release back to draft; ordering-query
uncertainty produces a critical manual-intervention warning. These local
records do not by themselves prove a private-signed GitHub Actions release;
publication requires the downloaded-asset, immutable-tag, signature, checksum,
`Notcat-Verified`, and `Notcat-Assets` checks enforced by the release workflow.

A subsequent real Actions attempt (`52882304430`) passed plan and both APK
builds but failed during draft publication when GitHub's REST by-tag endpoint
returned 404 while the list and numeric-ID endpoints found the private draft.
The final-24 suites passed on Git Bash and WSL after adding bounded
list/numeric-ID resolution and cleanup retry/uncertainty handling, with
independent no-findings review. See
[verification/v0.2.15/draft-resolution-verification.txt](verification/v0.2.15/draft-resolution-verification.txt)
for the exact remote state and evidence. That record does not claim a
successful publication retry.
