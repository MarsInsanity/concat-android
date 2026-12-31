#!/usr/bin/env bash
# Self-contained positive/negative tests for verify-source.sh using a tiny
# upstream repository and a real generated patch queue.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$t"' EXIT
real_grep="$(command -v grep)"
real_sha256sum="$(command -v sha256sum)"
mkdir -p "$t/test-bin"
cat >"$t/test-bin/grep" <<'EOF'
#!/usr/bin/env bash
if [ -n "${MOCK_GREP_RC:-}" ] && [ -n "${MOCK_GREP_PATTERN:-}" ] &&
   [[ " $* " == *"$MOCK_GREP_PATTERN"* ]]; then
  exit "$MOCK_GREP_RC"
fi
exec "$REAL_GREP" "$@"
EOF
cat >"$t/test-bin/sha256sum" <<'EOF'
#!/usr/bin/env bash
if [ -n "${MOCK_SHA256SUM_RC:-}" ]; then
  exit "$MOCK_SHA256SUM_RC"
fi
exec "$REAL_SHA256SUM" "$@"
EOF
chmod +x "$t/test-bin/grep" "$t/test-bin/sha256sum"
repo="$t/upstream"
queue="$t/port/queues/test"
mkdir -p "$t/scripts" "$t/port" "$queue" "$repo/src/crates/concat/ui" "$repo/src/crates/concat/src/panes" "$repo/src/crates/concat-android/src" "$repo/src/vendor/keep"
printf 'tracked vendor source\n' >"$repo/src/vendor/keep/source.txt"
printf 'RUST_TOOLCHAIN=1.0.0\n' >"$queue/toolchain.lock"
cp "$root/scripts/verify-source.sh" "$root/scripts/android-common.sh" "$root/scripts/queue-digest.sh" "$t/scripts/"
git -C "$repo" init -q
git -C "$repo" config core.autocrlf false
git -C "$repo" config core.eol lf
git -C "$repo" config user.name test
git -C "$repo" config user.email test@example.invalid
cat >"$repo/src/crates/concat/ui/app.slint" <<'EOF'
component App inherits Window {}
EOF
cat >"$repo/src/crates/concat/ui/start.slint" <<'EOF'
component Home inherits Rectangle {}
EOF
cat >"$repo/src/crates/concat-android/src/lib.rs" <<'EOF'
pub fn android_main() {}
EOF
cat >"$repo/src/crates/concat-android/Cargo.toml" <<'EOF'
[package]
name = "concat-android"
[dependencies]
EOF
cat >"$repo/src/crates/concat/src/lib.rs" <<'EOF'
host::spawn_long(
    || {
        if let Ok(program) = std::env::current_exe()
            && let Err(why) = concat_media::encode::apart::ask(&program, &[concat_media::encode::apart::FLAG])
        {
            log::warn!("export: the encoder helper was no use ({why}); asking here");
        }
        concat_media::encode::probe_encoders();
    },
    |_, _, _, ()| {},
);
EOF
cat >"$repo/src/crates/concat/src/panes/export.rs" <<'EOF'
pub fn export() {
    if std::env::var_os("CONCAT_EXPORT_IN_PROCESS").is_none()
        && let Ok(program) = std::env::current_exe()
    {
        let apart = concat_host::export_apart::Order::new(
            &project, project_dir.clone(), &spec, width, height, num, den,
        );
        if let Some(result) = concat_host::export_apart::run(&program, &apart, cancel, &mut report) {
            return result;
        }
    }
    let Some(titles) = titles.clips_unless(&project, width, height, cancel) else {
        return Err(Halt::Cancelled);
    };
    let titles = titles.into_iter().map(|title| title.clip).collect();
    let mut request = export::request_for(&project, &project_dir, &spec, titles);
    request.width = width;
    request.height = height;
    request.rate_num = num;
    request.rate_den = den;
    let compositor = monitor.off_thread();
    export::run_on(&request, compositor, cancel, &mut report)
}
EOF
git -C "$repo" add .
git -C "$repo" commit -qm base
sha="$(git -C "$repo" rev-parse HEAD)"
cat >"$repo/src/crates/concat/ui/app.slint" <<'EOF'
import { Editor } from "editor.slint";
import { Workspace } from "workspace/workspace.slint";
import { StartScreen } from "start.slint";
export component App inherits Window {}
EOF
cat >"$repo/src/crates/concat/ui/start.slint" <<'EOF'
component Home inherits Rectangle {}
component WideHome inherits Rectangle {}
component ProjectsGrid inherits Rectangle {}
export component StartScreen inherits Rectangle {
    property <bool> narrow: root.width < 680px;
    if !root.narrow: WideHome {}
}
EOF
cat >"$repo/src/crates/concat-android/src/lib.rs" <<'EOF'
pub fn android_main() {
    // display: tablet desktop shell: true
    concat::run();
}
EOF
cat >"$repo/src/crates/concat/src/lib.rs" <<'EOF'
host::spawn_long(
    || {
        if !cfg!(target_os = "android")
            && let Ok(program) = std::env::current_exe()
            && let Err(why) = concat_media::encode::apart::ask(&program, &[concat_media::encode::apart::FLAG])
        {
            log::warn!("export: the encoder helper was no use ({why}); asking here");
        }
        concat_media::encode::probe_encoders();
    },
    |_, _, _, ()| {},
);
EOF
cat >"$repo/src/crates/concat/src/panes/export.rs" <<'EOF'
pub fn export() {
    if !cfg!(target_os = "android")
        && std::env::var_os("CONCAT_EXPORT_IN_PROCESS").is_none()
        && let Ok(program) = std::env::current_exe()
    {
        let apart = concat_host::export_apart::Order::new(
            &project, project_dir.clone(), &spec, width, height, num, den,
        );
        if let Some(result) = concat_host::export_apart::run(&program, &apart, cancel, &mut report) {
            return result;
        }
    }
    let Some(titles) = titles.clips_unless(&project, width, height, cancel) else {
        return Err(Halt::Cancelled);
    };
    let titles = titles.into_iter().map(|title| title.clip).collect();
    let mut request = export::request_for(&project, &project_dir, &spec, titles);
    request.width = width;
    request.height = height;
    request.rate_num = num;
    request.rate_den = den;
    let compositor = monitor.off_thread();
    export::run_on(&request, compositor, cancel, &mut report)
}
EOF
git -C "$repo" diff --binary >"$queue/0001-desktop.patch"
[ -s "$queue/0001-desktop.patch" ] || { echo 'FAIL: empty test patch' >&2; exit 1; }
# Independent calculation of the production filename+NUL+bytes+NUL digest
# format for every consumed input; the lock must pin this exact reviewed queue.
queue_sha="$({
  printf '%s\0' '0001-desktop.patch'
  cat "$queue/0001-desktop.patch"
  printf '\0'
  printf '%s\0' 'toolchain.lock'
  cat "$queue/toolchain.lock"
  printf '\0'
} | sha256sum)"
queue_sha="${queue_sha%% *}"
git -C "$repo" reset --hard -q HEAD
cat >"$t/port/upstream.lock" <<EOF
UPSTREAM_REPO=https://example.invalid/Concat.git
UPSTREAM_COMMIT=$sha
UPSTREAM_DESCRIBE=v0.0.0
CONCAT_VERSION=0.0.0
PATCH_QUEUE=port/queues/test
PATCH_QUEUE_SHA256=$queue_sha
FFMPEG_VERSION=0
RUST_TOOLCHAIN=1.0.0
CARGO_APK_VERSION=0
ANDROID_NDK_VERSION=0
ANDROID_MIN_SDK=26
ANDROID_COMPILE_SDK=35
ANDROID_BUILD_TOOLS=35.0.0
EOF
run_verify() {
  env PATH="$t/test-bin:$PATH" REAL_GREP="$real_grep" REAL_SHA256SUM="$real_sha256sum" \
    MOCK_GREP_RC="${MOCK_GREP_RC:-}" MOCK_GREP_PATTERN="${MOCK_GREP_PATTERN:-}" \
    MOCK_SHA256SUM_RC="${MOCK_SHA256SUM_RC:-}" \
    CONCAT_UPSTREAM_DIR="$repo" CONCAT_SKIP_NDK_CHECK=1 \
    bash "$t/scripts/verify-source.sh" 2>&1
}
fail() { echo "FAIL: $*" >&2; exit 1; }
expect_fail() {
  local name="$1" pattern="$2" o
  if o="$(run_verify)"; then fail "$name unexpectedly passed: $o"; fi
  grep -Fq "$pattern" <<<"$o" || fail "$name had wrong error: $o"
}

# A clean unpatched tree is not sufficient even though its HEAD is correct.
expect_fail 'unpatched checkout' 'differs from the pinned commit plus'

# The exact pinned tree plus queue passes. Generated vendor output is ignored.
git -C "$repo" apply "$queue/0001-desktop.patch"
mkdir -p "$repo/src/vendor/ffmpeg"
printf 'generated\n' >"$repo/src/vendor/ffmpeg/output.txt"
o="$(run_verify)" || fail "exact patched checkout rejected: $o"
grep -Fq 'Source verified at' <<<"$o" || fail "missing positive result: $o"
grep -Fq '1 patches, desktop Slint markers' <<<"$o" || fail "wrong patch count: $o"

# Queue bytes are reviewed lock input. Any edit without a corresponding
# reviewed digest update fails before a worktree is built or a source marker is
# inspected; there is no Rust comment/string lexer to bypass.
cp "$queue/0001-desktop.patch" "$t/desktop-good.patch"
printf '\n# unreviewed queue edit\n' >>"$queue/0001-desktop.patch"
expect_fail 'unreviewed queue edit' 'patch queue digest mismatch'
cp "$t/desktop-good.patch" "$queue/0001-desktop.patch"
o="$(run_verify)" || fail "restored queue digest rejected: $o"
grep -Fq "Patch queue digest verified: $queue_sha" <<<"$o" \
  || fail "missing queue digest evidence: $o"

cp "$queue/toolchain.lock" "$t/toolchain-good.lock"
printf '\n# unreviewed toolchain edit\n' >>"$queue/toolchain.lock"
expect_fail 'unreviewed toolchain edit' 'patch queue digest mismatch'
cp "$t/toolchain-good.lock" "$queue/toolchain.lock"
o="$(run_verify)" || fail "restored toolchain digest rejected: $o"

cp "$t/port/upstream.lock" "$t/upstream-good.lock"
sed -i '/^PATCH_QUEUE_SHA256=/d' "$t/port/upstream.lock"
expect_fail 'missing queue digest lock' 'PATCH_QUEUE_SHA256 is missing'
cp "$t/upstream-good.lock" "$t/port/upstream.lock"

# Any additional source edit outside generated vendor output fails closed.
printf '// additional edit\n' >>"$repo/src/crates/concat/ui/app.slint"
expect_fail 'additional source edit' 'differs from the pinned commit plus'
git -C "$repo" reset --hard -q HEAD
git -C "$repo" apply "$queue/0001-desktop.patch"
mkdir -p "$repo/src/crates/concat/vendor"
printf 'unreviewed source\n' >"$repo/src/crates/concat/vendor/rogue.txt"
expect_fail 'nested vendor source edit' 'differs from the pinned commit plus'
rm -rf "$repo/src/crates/concat/vendor"
mkdir -p "$repo/src/vendor/keep/ffmpeg"
printf 'unreviewed nested generated-name source\n' >"$repo/src/vendor/keep/ffmpeg/rogue.txt"
expect_fail 'nested generated-name source edit' 'differs from the pinned commit plus'
git -C "$repo" reset --hard -q HEAD
git -C "$repo" clean -fdq

# A different HEAD fails before tree comparison, even with the same files.
git -C "$repo" apply "$queue/0001-desktop.patch"
git -C "$repo" add .
git -C "$repo" commit -qm 'wrong head'
expect_fail 'wrong HEAD' "expected $sha"
git -C "$repo" reset --hard -q "$sha"

# Restore the exact positive state once more to prove cleanup did not hide a
# stale worktree or generated-file dependency.
git -C "$repo" apply "$queue/0001-desktop.patch"
o="$(run_verify)" || fail "final exact checkout rejected: $o"

# When the pinned tree has no vendor directory, generated children remain
# optional but an arbitrary added source directory must not be ignored.
git -C "$repo" reset --hard -q "$sha"
git -C "$repo" clean -fdq
git -C "$repo" rm -qr src/vendor/keep
git -C "$repo" commit -qm 'remove tracked vendor tree'
sha_without_vendor="$(git -C "$repo" rev-parse HEAD)"
sed -i -E "s|^UPSTREAM_COMMIT=.*|UPSTREAM_COMMIT=$sha_without_vendor|" "$t/port/upstream.lock"
git -C "$repo" clean -fdq
git -C "$repo" apply "$queue/0001-desktop.patch"
mkdir -p "$repo/src/vendor/ffmpeg" "$repo/src/vendor/android" "$repo/src/vendor/shim"
printf 'generated\n' >"$repo/src/vendor/ffmpeg/output.txt"
o="$(run_verify)" || fail "generated-only absent vendor tree rejected: $o"
mkdir -p "$repo/src/vendor/rogue"
printf 'unreviewed\n' >"$repo/src/vendor/rogue/source.rs"
expect_fail 'rogue vendor tree with absent expected vendor' 'differs from the pinned commit plus'
rm -rf "$repo/src/vendor/rogue"
o="$(run_verify)" || fail "generated-only vendor tree did not recover: $o"
rm -rf "$repo/src/vendor"
mkdir -p "$t/rogue-vendor"
printf 'unreviewed\n' >"$t/rogue-vendor/source.rs"
ln -s "$t/rogue-vendor" "$repo/src/vendor"
if [ -L "$repo/src/vendor" ]; then
  expect_fail 'symlinked vendor comparison root' 'symbolic-link src/vendor'
else
  echo 'SKIP: Git Bash ln -s did not create a vendor symlink'
fi
rm -rf "$repo/src/vendor"

mv "$repo/src" "$t/src-real"
ln -s "$t/src-real" "$repo/src"
if [ -L "$repo/src" ]; then
  expect_fail 'symlinked src comparison root' 'symbolic-link comparison root'
else
  echo 'SKIP: Git Bash ln -s did not create a src symlink'
fi
rm -rf "$repo/src"
mv "$t/src-real" "$repo/src"

cp -a "$repo" "$t/checkout-copy"
ln -s "$t/checkout-copy" "$t/checkout-link"
if [ -L "$t/checkout-link" ]; then
  if o="$(env CONCAT_UPSTREAM_DIR="$t/checkout-link" CONCAT_SKIP_NDK_CHECK=1 bash "$t/scripts/verify-source.sh" 2>&1)"; then
    fail "symlinked checkout root unexpectedly passed: $o"
  fi
  grep -Fq 'symbolic-link comparison root' <<<"$o" || fail "wrong checkout-root symlink error: $o"
else
  echo 'SKIP: Git Bash ln -s did not create a checkout-root symlink'
fi

# Operational failures in negative phone/Compose checks can never degrade into
# a no-match and print the success marker.
for pattern in ui/phone androidx; do
  if o="$(MOCK_GREP_RC=2 MOCK_GREP_PATTERN="$pattern" run_verify)"; then
    fail "operational $pattern grep failure printed success: $o"
  fi
  grep -Fq 'grep failed operationally' <<<"$o" || fail "wrong $pattern operational error: $o"
  if grep -Fq 'Source verified at' <<<"$o"; then
    fail "operational $pattern grep failure printed Source verified: $o"
  fi
done

# Digest tool failures also fail closed before any success marker.
if o="$(MOCK_SHA256SUM_RC=2 run_verify)"; then
  fail "operational sha256sum failure printed success: $o"
fi
grep -Fq 'could not hash patch queue' <<<"$o" \
  || fail "wrong sha256sum operational error: $o"
if grep -Fq 'Source verified at' <<<"$o"; then
  fail "operational sha256sum failure printed Source verified: $o"
fi

echo PASS
