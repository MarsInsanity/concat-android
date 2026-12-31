#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)"; trap 'rm -rf -- "$t"' EXIT
mkdir -p "$t/scripts" "$t/port/queues/v0.2.15"
cp "$root/scripts/pin-upstream.sh" "$root/scripts/queue-digest.sh" "$t/scripts/"
cp "$root/port/queues/v0.2.15/toolchain.lock" "$t/port/queues/v0.2.15/"
touch "$t/port/queues/v0.2.15/0001-backport.patch"
queue_sha="$({
  printf '%s\0' '0001-backport.patch'
  cat "$t/port/queues/v0.2.15/0001-backport.patch"
  printf '\0'
  printf '%s\0' 'toolchain.lock'
  cat "$t/port/queues/v0.2.15/toolchain.lock"
  printf '\0'
} | sha256sum)"
queue_sha="${queue_sha%% *}"
old_sha=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
new_sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
other_sha=cccccccccccccccccccccccccccccccccccccccc
cat >"$t/port/upstream.lock" <<EOF
UPSTREAM_COMMIT=$old_sha
UPSTREAM_DESCRIBE=v0.2.12
CONCAT_VERSION=0.2.12
PATCH_QUEUE=port/queues/v0.2.12
PATCH_QUEUE_SHA256=$queue_sha
RUST_TOOLCHAIN=1.93.1
FFMPEG_VERSION=8.1.4
CARGO_APK_VERSION=0.10.0
ANDROID_NDK_VERSION=27.2.12479018
ANDROID_MIN_SDK=26
ANDROID_COMPILE_SDK=35
ANDROID_BUILD_TOOLS=35.0.0
EOF
run() { env MODE="$1" VERSION="$2" UPSTREAM_SHA="$3" bash "$t/scripts/pin-upstream.sh"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

o="$(run upstream 0.2.15 "$new_sha" 2>&1)" || fail "upstream pin: $o"
grep -Fqx "UPSTREAM_COMMIT=$new_sha" "$t/port/upstream.lock" || fail "upstream SHA not pinned"
grep -Fqx 'CONCAT_VERSION=0.2.15' "$t/port/upstream.lock" || fail "version not pinned"
grep -Fqx 'PATCH_QUEUE=port/queues/v0.2.15' "$t/port/upstream.lock" || fail "queue not pinned"
grep -Fqx 'RUST_TOOLCHAIN=1.95.0' "$t/port/upstream.lock" || fail "toolchain not pinned"

o="$(run ci 0.2.15 "$new_sha" 2>&1)" || fail "consistent ci pin: $o"

# A queue edit without a reviewed digest update fails before any lock write.
cp "$t/port/upstream.lock" "$t/lock-before-failed-pin"
printf 'unreviewed queue edit\n' >>"$t/port/queues/v0.2.15/0001-backport.patch"
o="$(run upstream 0.2.15 "$other_sha" 2>&1)" && fail "unreviewed queue digest accepted: $o"
grep -q 'patch queue digest mismatch' <<<"$o" || fail "digest mismatch error missing: $o"
cmp -s "$t/lock-before-failed-pin" "$t/port/upstream.lock" \
  || fail 'failed digest pin modified port/upstream.lock'
: >"$t/port/queues/v0.2.15/0001-backport.patch"
o="$(run ci 0.2.15 "$new_sha" 2>&1)" || fail "restored queue digest: $o"

o="$(run ci 0.2.15 "$old_sha" 2>&1)" && fail "stale CI SHA accepted: $o"
grep -q 'UPSTREAM_COMMIT' <<<"$o" || fail "stale SHA error missing: $o"
o="$(run upstream 0.2.16 "$other_sha" 2>&1)" && fail "missing backport accepted: $o"
grep -q 'no reviewed Slint patch queue' <<<"$o" || fail "missing queue error: $o"

# An unreviewed toolchain edit must fail before the file is sourced or any
# lock field is written. The side-effect marker proves the digest check runs
# first; cmp proves a failed upstream pin leaves the reviewed lock untouched.
cp "$t/port/upstream.lock" "$t/lock-before-toolchain-edit"
cp "$t/port/queues/v0.2.15/toolchain.lock" "$t/toolchain-lock-before-edit"
rm -f "$t/toolchain-was-sourced"
printf 'printf sourced > "%s/toolchain-was-sourced"\n' "$t" \
  >>"$t/port/queues/v0.2.15/toolchain.lock"
o="$(run upstream 0.2.15 "$other_sha" 2>&1)" \
  && fail "unreviewed toolchain digest accepted: $o"
grep -q 'patch queue digest mismatch' <<<"$o" \
  || fail "toolchain digest mismatch error missing: $o"
cmp -s "$t/lock-before-toolchain-edit" "$t/port/upstream.lock" \
  || fail 'failed toolchain digest pin modified port/upstream.lock'
[ ! -e "$t/toolchain-was-sourced" ] \
  || fail 'unreviewed toolchain.lock was sourced before digest validation'
cp "$t/toolchain-lock-before-edit" "$t/port/queues/v0.2.15/toolchain.lock"
o="$(run ci 0.2.15 "$new_sha" 2>&1)" || fail "restored toolchain digest: $o"

# Separately preserve value validation coverage with an intentionally reviewed
# digest: a reviewed queue whose toolchain disagrees with the lock must still
# fail on the actual RUST_TOOLCHAIN value, not on its digest.
sed -i 's/^RUST_TOOLCHAIN=.*/RUST_TOOLCHAIN=1.94.0/' "$t/port/queues/v0.2.15/toolchain.lock"
reviewed_sha="$(bash "$t/scripts/queue-digest.sh" "$t/port/queues/v0.2.15")"
sed -i -E "s/^PATCH_QUEUE_SHA256=.*/PATCH_QUEUE_SHA256=$reviewed_sha/" "$t/port/upstream.lock"
o="$(run ci 0.2.15 "$new_sha" 2>&1)" && fail "toolchain mismatch accepted: $o"
grep -q 'RUST_TOOLCHAIN' <<<"$o" || fail "toolchain mismatch error: $o"

echo PASS
