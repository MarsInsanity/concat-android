#!/usr/bin/env bash
# Fetch the pinned upstream Concat snapshot and apply the port's patch queue.
set -euo pipefail

# Fetching and validating source patches does not require an Android SDK.
# Build scripts leave this unset and retain android-common.sh's strict check.
export CONCAT_SKIP_NDK_CHECK=1
# shellcheck source=android-common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/android-common.sh"

command -v git >/dev/null 2>&1 || die "git is required"

if [ ! -d "$UPSTREAM_DIR/.git" ]; then
  if [ -d "$UPSTREAM_DIR" ] && [ -n "$(ls -A "$UPSTREAM_DIR" 2>/dev/null)" ]; then
    die "$UPSTREAM_DIR exists but is not a git checkout; move it away or set CONCAT_UPSTREAM_DIR"
  fi
  mkdir -p "$UPSTREAM_DIR"
  git init -q "$UPSTREAM_DIR"
  git -C "$UPSTREAM_DIR" remote add origin "$UPSTREAM_REPO"
else
  git -C "$UPSTREAM_DIR" remote set-url origin "$UPSTREAM_REPO"
fi

# Keep shell scripts and deps.lock at LF even when the checkout is on a Windows drive.
git -C "$UPSTREAM_DIR" config core.autocrlf false
git -C "$UPSTREAM_DIR" config core.eol lf

if ! git -C "$UPSTREAM_DIR" cat-file -e "${UPSTREAM_COMMIT}^{commit}" 2>/dev/null; then
  echo "=== Fetching $UPSTREAM_REPO at $UPSTREAM_COMMIT ==="
  if ! git -C "$UPSTREAM_DIR" fetch --depth 1 --no-tags origin "$UPSTREAM_COMMIT"; then
    if [[ "${UPSTREAM_DESCRIBE:-}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      echo "Direct commit fetch unavailable; fetching the pinned release tag $UPSTREAM_DESCRIBE."
      git -C "$UPSTREAM_DIR" fetch --depth 1 --no-tags origin \
        "refs/tags/$UPSTREAM_DESCRIBE:refs/tags/$UPSTREAM_DESCRIBE"
    else
      echo "Direct commit fetch unavailable; fetching branch metadata for the pinned commit."
      git -C "$UPSTREAM_DIR" fetch --filter=blob:none --no-tags origin main
    fi
  fi
fi

git -C "$UPSTREAM_DIR" checkout --force --detach "$UPSTREAM_COMMIT"
git -C "$UPSTREAM_DIR" reset --hard "$UPSTREAM_COMMIT"
git -C "$UPSTREAM_DIR" clean -fd

head="$(git -C "$UPSTREAM_DIR" rev-parse HEAD)"
[ "$head" = "$UPSTREAM_COMMIT" ] || die "upstream checkout is $head, expected $UPSTREAM_COMMIT"

patch_queue="${PATCH_QUEUE:-patches}"
case "$patch_queue" in
  /*|*..*) die "invalid patch queue path: $patch_queue" ;;
esac
patch_dir="$PORT_ROOT/$patch_queue"
[ -d "$patch_dir" ] || die "patch queue not found: $patch_dir; a Slint backport is required for this upstream release"
shopt -s nullglob
patches=("$patch_dir"/*.patch)
shopt -u nullglob
if [ "${#patches[@]}" -eq 0 ]; then
  [ -z "${PATCH_QUEUE:-}" ] || die "patch queue is empty: $patch_dir"
  echo "No Android source patches queued; using the pinned upstream Slint shell unchanged."
else
  for patch in "${patches[@]}"; do
    echo "=== Applying $(basename "$patch") from $patch_queue ==="
    git -C "$UPSTREAM_DIR" apply --check "$patch"
    git -C "$UPSTREAM_DIR" apply "$patch"
  done
fi

# Never silently turn an upstream Compose-only release into a Notcat release.
[ -f "$UPSTREAM_DIR/src/crates/concat-android/Cargo.toml" ] \
  || die "Slint Android activity is missing after $patch_queue; refusing to build a different UI"
[ -f "$UPSTREAM_DIR/src/crates/concat/ui/app.slint" ] \
  || die "desktop Slint workspace is missing after $patch_queue; refusing to build a different UI"

CONCAT_UPSTREAM_DIR="$UPSTREAM_DIR" CONCAT_PORT_CACHE="$PORT_CACHE" \
  bash "$PORT_ROOT/scripts/verify-source.sh"
echo "Upstream source ready at $UPSTREAM_DIR/src (Concat $CONCAT_VERSION, commit ${head:0:7}, queue $patch_queue)."
