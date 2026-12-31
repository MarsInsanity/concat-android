# Concat v0.2.15 / Notcat verification evidence

This record covers the **minimal v0.2.15 backport**, not full parity with all historical SAF/storage, phone-shell, or gesture patches. It proves a local development-signed candidate and its physical-tablet behavior; it does not by itself prove a private-signed GitHub release or an end-to-end Actions publication.

## Source and automation

- Upstream is `v0.2.15`, commit `00d2365aeb0efbd77ac02a5229e46b8ea7546773`.
- The active queue is `port/queues/v0.2.15/`: eleven patches, Rust 1.95.0, cargo-apk 0.10.0, NDK 30.0.16248370, minimum SDK 26, compile/target SDK 35, build-tools 35.0.0, and FFmpeg 8.1.4.
- `PATCH_QUEUE_SHA256` is `556ab174c87f59a55dc3d3504213a6482a080076f68e688c903f3dec6b54fced`. It covers every root `*.patch` file plus `toolchain.lock`, hashing each relative filename and bytes in C-locale filename order with NUL delimiters. `pin-upstream.sh` rejects a mismatch before sourcing the queue toolchain or writing lock fields; `verify-source.sh` rejects it before source comparison. CI does not recompute and bless an unreviewed queue.
- A clean fetch applied all eleven patches. Independent clean-worktree/full-tree comparison passed on Git Bash and WSL. The pinned tree has no legacy `ui/phone` shell: `App` directly wires the desktop `Editor` and `Workspace`, and `StartScreen` selects `WideHome` at widths of at least 680 px.
- Negative fixtures cover unpatched/edited trees, wrong HEAD, nested vendor changes, rogue vendor trees, symlink comparison roots, patch and toolchain changes without a reviewed digest update, missing lock digests, and operational grep/digest failures. The upstream-mode toolchain fixture also proves an unreviewed edit is not sourced and leaves `port/upstream.lock` byte-identical; a separate reviewed-digest fixture preserves toolchain-value mismatch coverage.
- Draft regressions prove an untagged stable or prerelease draft advances revision allocation instead of being selected forever, a tagged stable draft at the planned HEAD and pins resumes only when it is the newest known revision, an older tagged draft cannot override a newer untagged stable or prerelease draft, stale tag-push events skip when a newer draft or remote tag exists while the newest tag remains repairable, and the publisher refuses an untagged draft before any provenance, tag, main-branch, or release mutation. Publisher race fixtures also prove a newer revision visible after the build stops shared mutations, one injected during upload stops finalization, and one injected during the final publish edit forces the older release back to draft. Combined fixtures also cover GitHub applying finalization while the client returns an error: cleanup revalidates global order before any leave-public shortcut, forces draft when the newer revision is confirmed, and emits a critical manual-intervention warning without mutation when that query is uncertain.
- The final-21 local suite runs (`.cache/automation-suites-final-21-gitbash.log` and `.cache/automation-suites-final-21-wsl.log`, both rc 0) passed all seven automation suites, every shell syntax check, and `git diff --check` on both platforms. Real `upstream`, `ci`, and `tag` pin modes passed on Git Bash and WSL without changing the lock SHA-256 (`e40a1ddd7d046351ce5257411aca7764cd1e2157c914caa72c74801b7413d836`). The live pre-commit planner selected `mode=upstream`, upstream `0.2.15` at `00d2365aeb0efbd77ac02a5229e46b8ea7546773`, and tag `v0.2.15-android.1`; its old `port` HEAD is expected until the reviewed commit is created.

- The final-24 local suite runs (`.cache/automation-suites-final-24-gitbash.log` and `.cache/automation-suites-final-24-wsl.log`, both rc 0) passed all seven automation suites, every shell syntax check, and `git diff --check` after the draft-resolution fix. Real Actions run `52882304430` built both ABIs but exposed GitHub's draft by-tag 404 behavior; the draft remained private, and the local fallback/cleanup fix has independent no-findings review.

See [source-automation-verification.txt](source-automation-verification.txt) and [draft-resolution-verification.txt](draft-resolution-verification.txt) for the preserved outputs. The latter records the real failed publish attempt and explicitly does not claim a successful retry.

## Rejected generation 7 and the export fix

Generation 7 passed both-ABI static verification and most tablet interactions, but its real export failed. `/system/bin/app_process64` aborted before `main` with `Error changing dalvik-cache ownership` and SIGABRT; no MP4 was finished. That artifact was rejected and is not the candidate documented here.

Patch `0011-android-helper-processes.patch` keeps Android encoder probing and export in their existing in-process fallback paths because a NativeActivity's `current_exe` is `app_process64`. Desktop keeps upstream's separate-worker behavior. Android does not claim desktop-style crash isolation for these in-process operations.

## Generation 8 local APK candidate

The generation-8 build exited `0`; both APK hashes changed from generation 7, `SHA256SUMS` contains exactly two entries, checksum validation passed, and strict verification passed for both ABIs.

| Artifact | SHA-256 |
|---|---|
| `Notcat-0.2.15-arm64-v8a.apk` | `87106587b28dc73c84a103fc347932fa9b2bb2b9bb9152ad4e1f2a9c431cdb3f` |
| `Notcat-0.2.15-x86_64.apk` | `69c9426bd7182b1b7a9277bb36e72fa149199f7f8f776176af20c17c4b4c1fcc` |
| `SHA256SUMS` | `885a454235318ed0b57653a9daee478335a9dcd84728abe934e4ddfe8366c4cd` |

Both APKs report package `com.marsinsanity.notcat`, version `0.2.15` (`16777743`), label `Notcat`, minimum SDK 26, compile/target SDK 35, one `android.app.NativeActivity` launcher, and exactly the expected ABI. The development signer is `3f6c4c8dd9caa7f6495fe07e8d0e06f044fcda6a211c5aa3f5845734eec3bcf4`; v2 and v3 signatures verify. Native exports, ELF machines, desktop Slint markers, packaged dependency closures, and per-ELF symbol versions also pass. Private release APKs use a different signer.

See [generation8-verification.txt](generation8-verification.txt).

## Physical tablet: Xiaomi `25097RP43C`

Device `9197758`, Android 17/API 37, arm64-v8a, Adreno 825, landscape 3200×2136. The installed `base.apk` hash exactly matches the generation-8 arm64 artifact. The original `app.concat.editor` package remains installed at version `0.2.12`, and the original `Untitled project` and `Untitled project 2` hashes are unchanged.

The complete fresh-project flow used `Untitled project 4`:

1. **Desktop Create:** the wide Slint welcome/editor rendered with `display: tablet desktop shell: true`; Create opened the project with `4 tracks, 0 clips`.
2. **Asynchronous Import:** `com.android.fileexplorer/.picker.PickMainNavigatorActivity` returned exactly one selected fixture. Because project 3 already used the filename, the new copy is `notcat-smoke (2).mov`; its 18,384 bytes and SHA-256 `83527d6ebbba789189e3890c0ac607f61fbccca3c4e7542f32f20e21d8091dbb` match the original fixture.
3. **One timeline clip:** **File › Add selected to timeline** logged `Add to timeline 1 clip at 0.00 s (menu)`. The document contains one media entry and exactly one item. See [project4-editor.png](project4-editor.png) and [project4.concat](project4.concat).
4. **Explicit Save and cold persistence:** Save logged `project: saved Untitled project 4 in 15 ms`. After force-stop and a cold launch, Recents reopened it with `4 tracks, 1 clip, 2.00 s`; the reopened document is byte-identical to the saved document, SHA-256 `3cf8820a4bde179a9bef59debc20d708669677139fa67d7b1cb6a866bd1e70d7`.
5. **Real export:** the default project-folder destination produced `Untitled project 4_final_8.mp4`. All 48 frames rendered and muxed in 715 ms with H.264 MediaCodec and Adreno Vulkan. The [MP4](project4-export.mp4) is 60,456 bytes, SHA-256 `9416c72dfb07b6bb1542e63786eeda968053caf4bee14ef5cfc3cd2641e6c0ac`. [ffprobe](project4-ffprobe.json) reports 2.000 seconds, 1920×1080 H.264 at 24 fps with 48 frames and stereo AAC; independent full decode returned `0` ([record](project4-decode.rc)). See [project4-export.png](project4-export.png).
6. **Clean Back:** logcat was cleared immediately before Back. The fresh window contained no `destroyed mutex`, `FATAL [RenderThread]`, `FATAL EXCEPTION`, SIGABRT, dalvik-cache helper error, or `app_process64` line. The next cold launch recorded `its own exit, status 0`. See [project4-welcome.png](project4-welcome.png).

A second export from the existing one-clip project 3 also succeeded (48 frames in 796 ms), with the same MP4 hash and a clean full decode. Exact log excerpts and package-preservation records are in [tablet-log-excerpts.txt](tablet-log-excerpts.txt).

## Remaining scope limits

Empty import results can still conflate cancellation with copy/activity failures. Folder-picker and legacy gesture behavior is not inferred from older releases. Large projects, every editor feature, thermal/battery behavior, and desktop-style crash isolation for Android's in-process probe/export are not claimed. Final independent review and real automated publication are separate gates, not implied by this local evidence bundle.
