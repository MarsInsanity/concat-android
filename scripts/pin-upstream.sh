#!/usr/bin/env bash
# Validate and apply the planned upstream revision and its reviewed port queue.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
# shellcheck source=queue-digest.sh
source "$root/scripts/queue-digest.sh"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
command -v cat >/dev/null 2>&1 || die "cat is required"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required"

[[ "${MODE:-}" =~ ^(upstream|tag|ci)$ ]] || die "MODE must be upstream, tag, or ci"
[[ "${VERSION:-}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "invalid Concat version: ${VERSION:-}"
[[ "${UPSTREAM_SHA:-}" =~ ^[0-9a-f]{40}$ ]] || die "invalid upstream SHA: ${UPSTREAM_SHA:-}"
source port/upstream.lock

if [ "$MODE" = upstream ]; then
  queue="port/queues/v$VERSION"
else
  queue="${PATCH_QUEUE:-patches}"
fi
case "$queue" in
  /*|*..*) die "invalid patch queue path: $queue" ;;
esac
[ -d "$queue" ] || die "no reviewed Slint patch queue for Concat v$VERSION at $queue"
if [ "$MODE" = upstream ]; then
  if ! find "$queue" -maxdepth 1 -type f -name '*.patch' -print -quit | grep -q .; then
    die "Slint patch queue is empty: $queue"
  fi
  [ -f "$queue/toolchain.lock" ] || die "missing reviewed toolchain: $queue/toolchain.lock"
fi

# The queue digest is a reviewed lock input, never recomputed and blessed here.
# Check it before set_lock changes anything so an unreviewed queue fails closed
# without leaving a partially updated port/upstream.lock.
queue_digest="$(patch_queue_digest "$queue")" \
  || die "could not hash reviewed patch queue $queue"
[ -n "${PATCH_QUEUE_SHA256:-}" ] \
  || die "PATCH_QUEUE_SHA256 is missing from port/upstream.lock"
[ "$queue_digest" = "$PATCH_QUEUE_SHA256" ] \
  || die "patch queue digest mismatch for $queue: lock $PATCH_QUEUE_SHA256, actual $queue_digest; review the queue and update PATCH_QUEUE_SHA256"

set_lock() {
  local key="$1" value="$2"
  if grep -q "^${key}=" port/upstream.lock; then
    sed -i -E "s|^${key}=.*|${key}=${value}|" port/upstream.lock
  else
    printf '%s=%s\n' "$key" "$value" >> port/upstream.lock
  fi
  grep -Fqx "${key}=${value}" port/upstream.lock || die "could not set $key"
}

if [ -f "$queue/toolchain.lock" ]; then
  # The queue is reviewed port input, just like the patches themselves.
  source "$queue/toolchain.lock"
  for key in RUST_TOOLCHAIN FFMPEG_VERSION CARGO_APK_VERSION ANDROID_NDK_VERSION ANDROID_MIN_SDK ANDROID_COMPILE_SDK ANDROID_BUILD_TOOLS; do
    value="${!key:-}"
    [ -n "$value" ] || die "queue toolchain is missing $key"
    if [ "$MODE" = upstream ]; then
      set_lock "$key" "$value"
    else
      grep -Fqx "${key}=${value}" port/upstream.lock \
        || die "port/upstream.lock $key does not match $queue/toolchain.lock"
    fi
  done
fi

if [ "$MODE" = upstream ]; then
  set_lock UPSTREAM_COMMIT "$UPSTREAM_SHA"
  set_lock CONCAT_VERSION "$VERSION"
  set_lock UPSTREAM_DESCRIBE "v$VERSION"
  set_lock PATCH_QUEUE "$queue"
else
  grep -Fqx "UPSTREAM_COMMIT=$UPSTREAM_SHA" port/upstream.lock \
    || die "port/upstream.lock UPSTREAM_COMMIT does not match the plan"
  grep -Fqx "CONCAT_VERSION=$VERSION" port/upstream.lock \
    || die "port/upstream.lock CONCAT_VERSION does not match the plan"
  if grep -q '^PATCH_QUEUE=' port/upstream.lock; then
    grep -Fqx "PATCH_QUEUE=$queue" port/upstream.lock \
      || die "port/upstream.lock PATCH_QUEUE does not match the plan"
  fi
fi

printf 'Pinned Concat %s at %s with queue %s\n' "$VERSION" "$UPSTREAM_SHA" "$queue"
