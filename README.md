# Notcat for Android

Notcat builds [jub0t/Concat](https://github.com/jub0t/Concat) for Android while preserving Concat's desktop Slint workspace. It does not substitute upstream's Jetpack Compose application.

The current port pins Concat **v0.2.15** at commit `00d2365aeb0efbd77ac02a5229e46b8ea7546773`, with package `com.marsinsanity.notcat` and visible label **Notcat**. It installs separately from the older `app.concat.editor` package.

On tablets, `App` directly uses the desktop `Editor` and `Workspace`. `StartScreen` selects `WideHome` at widths of at least 680 px and `NarrowHome` below that. The old `ui/phone` shell and its `TABLET_DESKTOP` switch are not part of this upstream tree.

## Current scope

This is a **minimal, compile-driven v0.2.15 backport**, not full parity with every older SAF/storage, phone-shell, or tablet-gesture patch. The eleven-patch versioned queue restores the native Slint activity and includes identity, renderer, project-location, binder/exit, asynchronous file-import, picker-race, SDK/NDK, and Android helper-process compatibility fixes.

Known limitations are documented in [the v0.2.15 queue](port/queues/v0.2.15/README.md). In particular:

- An empty import result can still conflate cancellation with a copy/activity failure.
- Folder-picker and legacy gesture behavior must not be inferred from older releases.
- Android encoder probing and export run in the app process because `/system/bin/app_process64` cannot be execed as a helper. Desktop-style crash isolation for those operations is not claimed on Android; desktop keeps upstream's separate workers.

## Automated releases

[`.github/workflows/android.yml`](.github/workflows/android.yml) runs on a 15-minute schedule, relevant pushes/tags, and manual dispatch:

1. `plan-android.sh` finds the newest stable upstream release and allocates the Notcat `vX.Y.Z-android.N` revision. Every published release and draft counts during allocation: an untagged draft advances to a fresh revision instead of blocking publication forever, while a tagged stable draft at the same HEAD and pins can resume only when it is the newest known revision. Tag-push events apply the same newest-revision guard; stale tag events skip publication and leave repair to main scheduling. Only the newest fully verified release/tag pair can suppress a build.
2. `pin-upstream.sh` selects the exact upstream commit and reviewed `port/queues/vX.Y.Z/` queue and toolchain. It refuses a queue whose digest differs from `PATCH_QUEUE_SHA256` in `port/upstream.lock`, before changing any lock fields.
3. The build job fetches the pinned tree, applies every queued patch, verifies the digest and the complete source tree against an independent clean worktree, checks the desktop architecture, builds arm64-v8a and x86_64, and checks each APK.
4. The publisher re-signs with the private release key, verifies downloaded assets, signer, manifest, native dependency closures, tag target, checksums, and GitHub digests, and keeps the release draft until those checks pass. It revalidates global revision order after the build and before shared mutations/finalization; a newer release, draft, or tag stops an older publication, and a newer revision detected after finalization forces the older release back to draft, including when the client reports an error after GitHub applied finalization. Cleanup must revalidate global order before leaving a same-tag-valid release public; ordering-query uncertainty produces a critical manual-intervention warning instead. Draft lookup falls back from a REST by-tag 404 to a validated release-list/numeric-ID endpoint. Initial absence requires a confirming empty list; post-create lookups use bounded retries, and cleanup applies the same resolution before any absence or leave-public decision, reporting critical uncertainty after persistent empty results. Current verification and asset markers are required for idempotent publication; confirmed post-publication mismatches return the release to draft.

A new upstream version needs a reviewed `port/queues/vX.Y.Z/` queue, `toolchain.lock`, and corresponding `PATCH_QUEUE_SHA256` lock update. The automation fails closed and opens an issue when a new upstream tree cannot be ported safely; it does not silently apply an older queue or publish a different UI. See [Upstream strategy](#upstream-strategy) below.

## Build

### Prerequisites

- Rust **1.95.0** with `aarch64-linux-android` and `x86_64-linux-android`
- [`cargo-apk`](https://github.com/rust-mobile/cargo-apk) **0.10.0**
- Android SDK platform **35**, build-tools **35.0.0**, and NDK **30.0.16248370**
- Android minimum SDK **26**, JDK 21, Git, CMake, Make, Nasm, Unzip, Curl, pkg-config, and libclang

```bash
rustup toolchain install 1.95.0 --profile minimal
rustup target add --toolchain 1.95.0 aarch64-linux-android x86_64-linux-android
cargo +1.95.0 install cargo-apk --version 0.10.0 --locked
```

FFmpeg **8.1.4** is built for each ABI on a cold cache. Use the exact pinned NDK; r27 is incompatible with the prebuilt Skia libc++ symbols used by this tree.

### Build both release APKs

```bash
git clone https://github.com/MarsInsanity/notcat
cd notcat
scripts/build-android.sh --target both
```

Outputs:

- `dist/Notcat-0.2.15-arm64-v8a.apk`
- `dist/Notcat-0.2.15-x86_64.apk`
- `dist/SHA256SUMS` with exactly the two APKs built by that invocation

The build resets and verifies the cached upstream checkout against the pinned commit plus the digest-pinned queue. Generated `src/vendor/{ffmpeg,android,shim}` output is optional; other source edits, including nested vendor directories and symlink comparison roots, fail verification.

## Verify

```bash
scripts/verify-apk.sh dist/Notcat-0.2.15-arm64-v8a.apk
scripts/verify-apk.sh dist/Notcat-0.2.15-x86_64.apk
(cd dist && sha256sum -c SHA256SUMS)
```

APK verification requires the exact package/version/SDK levels, label, one `android.app.NativeActivity` launcher, one expected ABI, the expected signer, v2/v3 signatures, desktop Slint payload markers, native exports, ELF machines, packaged dependency closure, and per-ELF libc++ symbol resolution. An unrelated APK library or a mismatched symbol version cannot satisfy a dependency.

Check the reviewed queue and source with:

```bash
bash scripts/queue-digest.sh port/queues/v0.2.15
bash scripts/fetch-upstream.sh
```

The digest covers every root `*.patch` file plus `toolchain.lock`, hashing each input's relative filename and bytes in C-locale filename order with NUL delimiters. `pin-upstream.sh` checks it before sourcing the queue toolchain or changing any lock field; `fetch-upstream.sh` and `verify-source.sh` require the same match. The source check applies the queue to an independent clean worktree and compares the complete source tree. It does not parse Rust comments or string literals to establish provenance.

Run the offline automation suites with:

```bash
bash scripts/test-native-link-check.sh
bash scripts/test-native-payload-check.sh
bash scripts/test-verify-source.sh
bash scripts/test-verify-apk.sh
bash scripts/test-plan-android.sh
bash scripts/test-pin-upstream.sh
bash scripts/test-publish-android.sh
```

For a physical tablet, install the development-signed arm64 APK and check the rendered desktop workspace and real project/import/save/export flows, not only the log marker:

```bash
adb install -r dist/Notcat-0.2.15-arm64-v8a.apk
adb shell am start -n com.marsinsanity.notcat/android.app.NativeActivity
```

The checked-in development key is public and intended only for development. Private release APKs use a different signer: back up projects before switching signers because Android requires reinstalling and uninstalling removes app data.

## Upstream strategy

[`port/upstream.lock`](port/upstream.lock) records the exact upstream commit, version, patch queue and digest, FFmpeg, Rust, cargo-apk, NDK, and SDK pins. To port a new release:

1. Create `port/queues/vX.Y.Z/` with the reviewed patches and `toolchain.lock`.
2. Resolve patch drift in the queue, never only in the cache. Compute `bash scripts/queue-digest.sh port/queues/vX.Y.Z` and update `PATCH_QUEUE_SHA256` in the same reviewed change.
3. Update the other pins in `port/upstream.lock` and run `scripts/fetch-upstream.sh`.
4. Build both ABIs, run every verification suite, and prove the desktop tablet flows on hardware.
5. Let the scheduled/tag workflow build and publish the new `vX.Y.Z-android.N` release. A digest mismatch or incompatible tree stops the build rather than silently applying an older queue.

Historical patches and verification records are retained for context, but the active queue is the versioned directory named by the lock file.

## Verification history and license

See [docs/VERIFICATION.md](docs/VERIFICATION.md) for current and historical hardware/emulator evidence. Concat is by jub0t and contributors. This port follows the upstream AGPL-3.0 license and redistribution notices; see `LICENSE`, `LICENSING.md`, `THIRD_PARTY_NOTICES.md`, and `CODE_SIGNING.md`.
