# Concat v0.2.15 Notcat backport

Upstream v0.2.15 removed the Slint Android activity. This queue restores the
native Slint entry point while retaining upstream's desktop `ui/app.slint`
workspace. It does not substitute the upstream Compose application.

This upstream tree no longer has the older `ui/phone` shell or its
`TABLET_DESKTOP` selection switch. `App` directly wires the desktop `Editor`
and `Workspace`; `StartScreen` selects `WideHome` when the real window is at
least 680 px wide and `NarrowHome` below that. Do not reintroduce the older
tablet boolean merely because its patch applies to an older tree. The source
gate checks this architecture, but the log marker alone is not proof of the
rendered UI: tablet screenshots and interaction checks remain required.

## Patches

1. `0001-slint-android-backport.patch` restores `concat-android`, the Java
   activity bridge, Android Slint dependencies, and separate Android/desktop
   platform implementations. Desktop uses upstream's v0.2.15 implementation.
2. `0002-notcat-package.patch` sets `com.marsinsanity.notcat`.
3. `0003-notcat-label.patch` sets the visible label `Notcat`.
4. `0004-slint-renderer-android-1.19.patch` forwards Slint 1.19's new
   `transparent` surface-factory argument through the Android wgpu/OpenGL
   fallback.
5. `0005-android-project-location.patch` keeps desktop known-folder behavior
   and uses the app home instead of a nonexistent Android desktop folder.
6. `0006-android-bindgen-target.patch` supplies the API-26 versioned target
   triple required by NDK r30 bindgen.
7. `0007-android-exit.patch` restores Android's flushed `libc::_exit` path.
   Upstream v0.2.15 otherwise calls `std::process::exit`, which runs C exit
   handlers while Android binder/Java threads still use system-library
   mutexes; the tablet reproduced the resulting destroyed-mutex SIGABRT.
8. `0008-android-file-picker.patch` routes shared file imports through the
   Android activity's asynchronous system picker and back onto Slint's event
   loop. The backported Android `pick_files` is intentionally a nonblocking
   stub; calling it through the desktop helper made every Import return
   `None`. Desktop keeps the original blocking `after_dialog` path.
9. `0009-android-picker-races.patch` binds each asynchronous answer to the
   project epoch which requested it and cancels overlapping picker requests
   instead of replacing their Rust callbacks. A slow copy therefore cannot
   import into a newly opened project, and an older Java answer cannot consume
   a newer request's continuation.
10. `0010-android-sdk-pin.patch` makes `mobile-env.sh` require the locked
    minimum/compile SDK and build-tools versions, exports
    `ANDROID_BUILD_TOOLS_VERSION`, and names the locked `android.jar` and NDK
    API target instead of selecting the newest installed SDK components.
11. `0011-android-helper-processes.patch` keeps encoder probing and export in
    Android's existing in-process fallback paths. A NativeActivity's
    `current_exe` is `/system/bin/app_process64`; execing it as a helper
    aborts before `main` with `Error changing dalvik-cache ownership`.
    The physical tablet reproduced this during both probing and export.
    Desktop keeps upstream's separate-worker isolation.

`toolchain.lock` pins NDK 30.0.16248370 because rust-skia 0.157.0's prebuilt
Android `libskia.a` references `std::__ndk1::__hash_memory`, which the r30
libc++ exports and r27 does not. Use a fresh target directory when changing
NDK versions; Cargo does not reliably invalidate every native build script.

## Reviewed queue digest

`port/upstream.lock` records `PATCH_QUEUE_SHA256`, a deterministic SHA-256 over
every root `*.patch` file plus `toolchain.lock`. Each consumed input's relative
filename and bytes are hashed in C-locale filename order with NUL delimiters.
After an intentional queue or toolchain edit, compute the new value with
`bash scripts/queue-digest.sh port/queues/vX.Y.Z` and update the lock in the
same reviewed change. `pin-upstream.sh` refuses a mismatch before sourcing
`toolchain.lock` or changing any lock field; `verify-source.sh` refuses the
same mismatch before building its comparison worktree. CI never recomputes and
blesses an unreviewed queue. The independent clean-worktree/full-tree
comparison then proves the build source is exactly the pinned upstream plus
that digest-pinned queue, without parsing Rust comments or string literals.

## Validate a change

```bash
bash scripts/fetch-upstream.sh
bash scripts/build-android.sh --target both
bash scripts/verify-apk.sh dist/Notcat-0.2.15-arm64-v8a.apk
bash scripts/verify-apk.sh dist/Notcat-0.2.15-x86_64.apk
```

The verifier requires the Notcat package/label/version/SDK levels, exactly one
`android.app.NativeActivity` launcher and expected ABI, the expected signer,
and v2/v3 signatures. Every packaged ELF's hard-undefined `std::__ndk1`
symbols must resolve in that ELF's own transitive packaged `DT_NEEDED` closure;
an unrelated APK library cannot satisfy them. This rejects the r27/Skia
runtime mismatch and unloadable dependency graphs before a device install.

On a tablet, install only the separate Notcat package and verify the actual
desktop Slint layout, the log marker `display: tablet desktop shell: true`,
and supported project Open/Save/export flows. A successful compile or the log
marker alone is not proof of the rendered workspace.

## Scope limit

This is the minimal compile-driven v0.2.15 backport plus identity and runtime
compatibility fixes. The older `patches/` queue's SAF/storage, phone-shell,
and tablet gesture changes have not all been rebased here. Android encoder
probing and export run in the app process because `app_process64` helpers
cannot start; desktop-style crash isolation for those operations is not
claimed on Android. Do not claim full feature parity until the remaining
behaviors are ported and tested independently.
