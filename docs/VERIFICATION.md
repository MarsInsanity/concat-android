# Verification record

All timestamps are from the reference build on 2026-12-28 (UTC), on Ubuntu 24.04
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
