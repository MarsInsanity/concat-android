# Verify that a cached checkout is the planned upstream plus the exact patch
# queue and still contains Notcat's desktop Slint workspace.
set -euo pipefail

# Source validation does not require an Android SDK.
export CONCAT_SKIP_NDK_CHECK=1
# shellcheck source=android-common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/android-common.sh"
# shellcheck source=queue-digest.sh
source "$PORT_ROOT/scripts/queue-digest.sh"

command -v git >/dev/null 2>&1 || die "git is required"
[ -e "$UPSTREAM_DIR/.git" ] || die "no upstream git checkout at $UPSTREAM_DIR"
head="$(git -C "$UPSTREAM_DIR" rev-parse HEAD 2>/dev/null)" \
  || die "could not resolve upstream HEAD"
[ "$head" = "$UPSTREAM_COMMIT" ] \
  || die "upstream checkout is $head, expected $UPSTREAM_COMMIT"

patch_queue="${PATCH_QUEUE:-patches}"
case "$patch_queue" in
  /*|*..*) die "invalid patch queue path: $patch_queue" ;;
esac
patch_dir="$PORT_ROOT/$patch_queue"
[ -d "$patch_dir" ] || die "patch queue not found: $patch_dir"
shopt -s nullglob
patches=("$patch_dir"/*.patch)
shopt -u nullglob
[ "${#patches[@]}" -gt 0 ] || die "Slint patch queue is empty: $patch_dir"

command -v diff >/dev/null 2>&1 || die "diff is required"
command -v find >/dev/null 2>&1 || die "find is required"
command -v sort >/dev/null 2>&1 || die "sort is required"
command -v cat >/dev/null 2>&1 || die "cat is required"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required"
[ -n "${PATCH_QUEUE_SHA256:-}" ] \
  || die "PATCH_QUEUE_SHA256 is missing from port/upstream.lock; pin the reviewed queue digest"
actual_queue_digest="$(patch_queue_digest "$patch_dir")" \
  || die "could not hash patch queue $patch_queue"
[[ "$actual_queue_digest" =~ ^[0-9a-f]{64}$ ]] \
  || die "invalid patch queue digest produced for $patch_queue"
[ "$actual_queue_digest" = "$PATCH_QUEUE_SHA256" ] \
  || die "patch queue digest mismatch for $patch_queue: lock $PATCH_QUEUE_SHA256, actual $actual_queue_digest; review and update PATCH_QUEUE_SHA256"
printf 'Patch queue digest verified: %s\n' "$actual_queue_digest"
inspect_dir="$(mktemp -d)" || die "mktemp failed"
expected="$inspect_dir/expected"
cleanup() {
  git -C "$UPSTREAM_DIR" worktree remove --force "$expected" >/dev/null 2>&1 || true
  rm -rf -- "$inspect_dir" || true
}
trap cleanup EXIT

# Build the expected tree independently from the pinned commit and queue.
git -C "$UPSTREAM_DIR" worktree add --quiet --detach "$expected" "$UPSTREAM_COMMIT" \
  || die "could not create a clean upstream worktree"
for patch in "${patches[@]}"; do
  git -C "$expected" apply --check "$patch" \
    || die "queue patch does not apply to the pinned upstream: $(basename "$patch")"
  git -C "$expected" apply "$patch" \
    || die "could not build the expected source tree with $(basename "$patch")"
done

compare_trees() {
  local left="$1" right="$2" differences rc
  if { [ ! -e "$left" ] && [ ! -L "$left" ]; } || { [ ! -e "$right" ] && [ ! -L "$right" ]; }; then
    printf 'Missing counterpart while comparing %s and %s\n' "$left" "$right" >&2
    die "upstream checkout differs from the pinned commit plus $patch_queue"
  fi
  set +e
  differences="$(diff --no-dereference -qr "$left" "$right" 2>&1)"
  rc=$?
  set -e
  case "$rc" in
    0) ;;
    1)
      printf '%s\n' "$differences" | sed -n '1,40p' >&2
      die "upstream checkout differs from the pinned commit plus $patch_queue"
      ;;
    *)
      printf '%s\n' "$differences" >&2
      die "could not compare the upstream source trees"
      ;;
  esac
}

compare_serial=0
# Compare the union of the two directories' immediate children. Exclusions are
# exact names at this level only; they never hide a same-named nested source
# directory. Null delimiters keep whitespace in upstream paths significant.
compare_children() {
  local left="$1" right="$2" name list
  shift 2
  local -A skip=()
  for name in "$@"; do skip["$name"]=1; done
  if [ -L "$left" ] || [ -L "$right" ]; then
    printf 'Symbolic-link comparison root is not allowed: %s and %s\n' "$left" "$right" >&2
    die "upstream checkout differs from the pinned commit plus $patch_queue: symbolic-link comparison root"
  fi
  if [ ! -d "$left" ] || [ ! -d "$right" ]; then
    printf 'Missing directory while comparing %s and %s\n' "$left" "$right" >&2
    die "upstream checkout differs from the pinned commit plus $patch_queue"
  fi
  compare_serial=$((compare_serial + 1))
  list="$inspect_dir/children-$compare_serial"
  if ! find "$left" -mindepth 1 -maxdepth 1 -printf '%f\0' >"$list" ||
     ! find "$right" -mindepth 1 -maxdepth 1 -printf '%f\0' >>"$list" ||
     ! LC_ALL=C sort -zu -o "$list" "$list"; then
    die "could not enumerate source-tree children under $left"
  fi
  while IFS= read -r -d '' name; do
    [ -z "${skip[$name]+present}" ] || continue
    compare_trees "$left/$name" "$right/$name"
  done <"$list"
}

# Only the checkout metadata, the separately compared src directory, and the
# generated children of src/vendor are excluded. Every other source path is
# compared recursively, including nested directories named vendor/ffmpeg/etc.
compare_children "$expected" "$UPSTREAM_DIR" .git src
compare_children "$expected/src" "$UPSTREAM_DIR/src" vendor
# Generated vendor children are optional on either side, but every other child
# is significant even when the pinned tree has no src/vendor at all. Substitute
# an empty directory for an absent side so added rogue/source files still fail.
empty_vendor="$inspect_dir/empty-vendor"
mkdir -p "$empty_vendor" || die "could not create empty vendor comparison directory"
vendor_expected="$expected/src/vendor"
vendor_actual="$UPSTREAM_DIR/src/vendor"
[ ! -L "$vendor_expected" ] || die "upstream checkout differs from the pinned commit plus $patch_queue: symbolic-link src/vendor is not allowed in the expected tree"
[ ! -L "$vendor_actual" ] || die "upstream checkout differs from the pinned commit plus $patch_queue: symbolic-link src/vendor is not allowed in the upstream checkout"
if [ -e "$vendor_expected" ] || [ -L "$vendor_expected" ]; then
  [ -d "$vendor_expected" ] || die "expected src/vendor is not a directory"
else
  vendor_expected="$empty_vendor"
fi
if [ -e "$vendor_actual" ] || [ -L "$vendor_actual" ]; then
  [ -d "$vendor_actual" ] || die "upstream checkout differs from the pinned commit plus $patch_queue: src/vendor is not a directory"
else
  vendor_actual="$empty_vendor"
fi
compare_children "$vendor_expected" "$vendor_actual" ffmpeg android shim

# Negative source checks must distinguish an ordinary no-match (1) from an
# operational grep failure (2+). A failed check can never prove source safety.
require_no_source_match() {
  local pattern="$1" message="$2" rc
  shift 2
  if grep -Eiq "$pattern" "$@"; then
    die "$message"
  else
    rc=$?
  fi
  case "$rc" in
    1) return 0 ;;
    *) die "could not perform source check '$pattern' because grep failed operationally" ;;
  esac
}

app="$UPSTREAM_DIR/src/crates/concat/ui/app.slint"
start="$UPSTREAM_DIR/src/crates/concat/ui/start.slint"
android="$UPSTREAM_DIR/src/crates/concat-android/src/lib.rs"
manifest="$UPSTREAM_DIR/src/crates/concat-android/Cargo.toml"
for file in "$app" "$start" "$android" "$manifest"; do
  [ -f "$file" ] || die "required Slint Android source is missing: $file"
done
grep -Fq 'export component App inherits Window' "$app" \
  || die "desktop App window is missing from ui/app.slint"
# v0.2.15 removed the old ui/phone shell. Its App directly wires the desktop
# Editor/Workspace and a responsive StartScreen; WideHome is selected by the
# actual window width, not by a log message or a legacy tablet boolean.
grep -Fq 'import { Editor } from "editor.slint";' "$app" \
  || die "desktop Editor is not wired into ui/app.slint"
grep -Fq 'import { Workspace } from "workspace/workspace.slint";' "$app" \
  || die "desktop Workspace is not wired into ui/app.slint"
grep -Fq 'StartScreen' "$app" && grep -Fq 'from "start.slint";' "$app" \
  || die "responsive StartScreen is not wired into ui/app.slint"
grep -Fq 'export component StartScreen inherits Rectangle' "$start" \
  || die "responsive StartScreen is missing from ui/start.slint"
grep -Fq 'component WideHome inherits Rectangle' "$start" \
  || die "desktop wide home is missing from ui/start.slint"
grep -Fq 'component ProjectsGrid inherits Rectangle' "$start" \
  || die "desktop recent-project grid is missing from ui/start.slint"
grep -Fq 'property <bool> narrow: root.width < 680px;' "$start" \
  || die "StartScreen no longer selects its layout from the real window width"
grep -Fq 'if !root.narrow: WideHome {' "$start" \
  || die "wide windows no longer select the desktop WideHome"
require_no_source_match \
  'ui/phone|phone/editor\.slint|PhoneEditor' \
  'a legacy phone-shell reference replaced the desktop Slint workspace' \
  "$app" "$start" "$android"
grep -Fq 'display: tablet desktop shell:' "$android" \
  || die "tablet desktop-shell marker is missing from concat-android"
grep -Fq 'concat::run' "$android" \
  || die "concat-android does not launch the shared desktop application"
require_no_source_match \
  'androidx\.compose|compose[[:space:]]*=' \
  'concat-android contains a Compose dependency; refusing a different UI' \
  "$manifest"

printf 'Source verified at %s (Concat %s, commit %s, queue %s, %d patches, desktop Slint markers).\n' \
  "$UPSTREAM_DIR/src" "$CONCAT_VERSION" "${head:0:7}" "$patch_queue" "${#patches[@]}"
