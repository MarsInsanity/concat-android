#!/usr/bin/env bash
# Fetch the pinned upstream Concat snapshot and apply the port's patch queue.
set -euo pipefail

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
    echo "Direct commit fetch unavailable; fetching branch metadata for the pinned commit."
    git -C "$UPSTREAM_DIR" fetch --filter=blob:none --no-tags origin main
  fi
fi

git -C "$UPSTREAM_DIR" checkout --force --detach "$UPSTREAM_COMMIT"
git -C "$UPSTREAM_DIR" reset --hard "$UPSTREAM_COMMIT"
git -C "$UPSTREAM_DIR" clean -fd

head="$(git -C "$UPSTREAM_DIR" rev-parse HEAD)"
[ "$head" = "$UPSTREAM_COMMIT" ] || die "upstream checkout is $head, expected $UPSTREAM_COMMIT"

shopt -s nullglob
patches=("$PORT_ROOT"/patches/*.patch)
shopt -u nullglob
if [ "${#patches[@]}" -eq 0 ]; then
  echo "No Android source patches queued; using the pinned upstream Slint shell unchanged."
else
  for patch in "${patches[@]}"; do
    echo "=== Applying $(basename "$patch") ==="
    git -C "$UPSTREAM_DIR" apply --check "$patch"
    git -C "$UPSTREAM_DIR" apply "$patch"
  done
fi

echo "Upstream source ready at $UPSTREAM_DIR/src (Concat $CONCAT_VERSION, commit ${head:0:7})."
