#!/usr/bin/env bash
# Re-sign the two downloaded Notcat APKs with the private release key and publish them.
set -Eeuo pipefail
umask 077
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
export -n KEYSTORE_PASSWORD KEYSTORE_B64 GH_TOKEN 2>/dev/null || true
UPSTREAM_REPO_URL="https://github.com/jub0t/Concat"
cleanup() {
  local rc=$? rollback_mode=""; trap - EXIT
  # A create/upload can race another publisher, and finalization can succeed
  # remotely while the client reports failure. Revalidate current public state:
  # leave a valid concurrent release alone, return a confirmed mismatch to
  # draft, and report uncertainty without mutating it. A confirmed newer
  # revision is different: even valid older assets must not remain published
  # out of order, so that case forces the rollback. Private drafts remain
  # resumable and need no mutation.
  if [ "$rc" -ne 0 ] && [ "${release_mutation_started:-0}" -eq 1 ] &&
     [ "${publication_verified:-0}" -eq 0 ]; then
    if [ "${newer_revision_detected:-0}" -eq 1 ]; then rollback_mode=force; fi
    rollback_public_release "$rollback_mode" || \
      printf 'CRITICAL: release %s may remain public with unverified assets; manual intervention is required\n' "$TAG" >&2
  fi
  export -n KEYSTORE_PASSWORD KEYSTORE_B64 GH_TOKEN 2>/dev/null || true
  unset KEYSTORE_PASSWORD KEYSTORE_B64 GH_TOKEN || true
  [ -z "${work:-}" ] || rm -rf -- "$work" || true
  exit "$rc"
}
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || die "cannot resolve repository root"
lock="$root/port/upstream.lock"
[ -f "$lock" ] && [ ! -L "$lock" ] || die "port/upstream.lock must be a regular file"
# shellcheck source=../port/upstream.lock
source "$lock"
case "${ANDROID_BUILD_TOOLS:-}" in
  ''|*[!0-9.]*) die "port/upstream.lock has an invalid ANDROID_BUILD_TOOLS" ;;
esac
case "${ANDROID_MIN_SDK:-}" in
  ''|*[!0-9]*) die "port/upstream.lock has an invalid ANDROID_MIN_SDK" ;;
esac
case "${ANDROID_COMPILE_SDK:-}" in
  ''|*[!0-9]*) die "port/upstream.lock has an invalid ANDROID_COMPILE_SDK" ;;
esac
[ -n "${ANDROID_HOME:-}" ] && [ -d "$ANDROID_HOME" ] || die "ANDROID_HOME must be a directory"
[ -n "${RUNNER_TEMP:-}" ] && [ -d "$RUNNER_TEMP" ] && [ -w "$RUNNER_TEMP" ] || die "RUNNER_TEMP must be a writable directory"
build_tools="$ANDROID_HOME/build-tools/$ANDROID_BUILD_TOOLS"; apksigner="$build_tools/apksigner"; aapt2="$build_tools/aapt2"
[ -x "$apksigner" ] || die "apksigner not found at $apksigner"
[ -x "$aapt2" ] || die "aapt2 not found at $aapt2"
for tool in unzip sha256sum base64 gh git; do command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool"; done
repo="${GH_REPO:-${GITHUB_REPOSITORY:-}}"
[[ "$repo" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "GH_REPO or GITHUB_REPOSITORY must be owner/repo"
[ -n "${GH_TOKEN:-}" ] || die "GH_TOKEN is required"
release_api_base=""
release_endpoint() {
  printf '%s\n' "${release_api_base:-repos/$repo/releases/tags/$TAG}"
}
release_field() {
  local query="$1" endpoint
  endpoint="$(release_endpoint)"
  GH_TOKEN="$GH_TOKEN" gh api "$endpoint" --jq "$query"
}
valid_commitish() {
  local target="$1" rc
  [ -n "$target" ] || return 1
  [[ "$target" =~ ^[0-9a-fA-F]{40}$ ]] && return 0
  [ "${#target}" -ne 40 ] || return 1
  [[ ! "$target" =~ ^[0-9a-fA-F]+$ ]] || return 1
  [[ "$target" =~ ^[A-Za-z0-9][A-Za-z0-9_.\/-]*$ ]] || return 1
  if git check-ref-format --allow-onelevel "$target" >/dev/null 2>&1; then
    return 0
  else
    rc=$?
  fi
  [ "$rc" -eq 1 ] && return 1
  return 2
}
# GitHub can expose a draft in the release list and by numeric ID while the
# REST by-tag endpoint still returns 404 (including an untagged html_url).
# Resolve that representation without treating it as a missing release.
resolve_release_api_base() {
  local ids filtered count
  if ! ids="$(GH_TOKEN="$GH_TOKEN" gh api "repos/$repo/releases?per_page=100" --paginate --jq "if type != \"array\" then error(\"expected a release array\") else .[] | if (.id|type) != \"number\" or (.tag_name|type) != \"string\" or (.draft|type) != \"boolean\" or (.prerelease|type) != \"boolean\" then error(\"malformed release entry\") else select(.tag_name == \"$TAG\") | .id end end")"; then
    printf 'error: failed to list releases while resolving %s\n' "$TAG" >&2
    return 2
  fi
  if ! filtered="$(sed '/^[[:space:]]*$/d' <<<"$ids")"; then
    printf 'error: could not filter release IDs while resolving %s\n' "$TAG" >&2
    return 2
  fi
  ids="$filtered"
  if [ -z "$ids" ]; then
    release_api_base=""
    return 1
  fi
  if ! count="$(wc -l <<<"$ids")"; then
    printf 'error: could not count release IDs while resolving %s\n' "$TAG" >&2
    return 2
  fi
  if [ "$count" -ne 1 ] || [[ ! "$ids" =~ ^[0-9]+$ ]]; then
    printf 'error: ambiguous or invalid release ID while resolving %s\n' "$TAG" >&2
    return 2
  fi
  release_api_base="repos/$repo/releases/$ids"
  return 0
}
# Set release_state to published, draft, or absent. A 404 is negative only
# after the list fallback also finds no matching tag. Other API failures are
# fatal. The optional 'retry' mode is used only immediately after create/upload
# to tolerate a short post-mutation consistency delay.
load_release() {
  local response rc endpoint resolve_rc attempt=0 retry="${1:-}"
  release_prerelease=false
  while :; do
    endpoint="$(release_endpoint)"
    set +e
    response="$(GH_TOKEN="$GH_TOKEN" gh api --include "$endpoint" 2>&1)"
    rc=$?
    set -e
    if [ "$rc" -eq 0 ]; then break; fi
    if ! grep -Eq 'HTTP/[0-9.]+ 404([[:space:]]|$)' <<<"$response"; then
      printf '%s\n' "$response" >&2
      die "failed to query existing release $TAG"
    fi
    attempt=$((attempt + 1))
    [ "$attempt" -le 3 ] || die "release endpoint for $TAG did not become readable"
    set +e
    resolve_release_api_base
    resolve_rc=$?
    set -e
    case "$resolve_rc" in
      0) continue ;;
      1) ;;
      *) die "failed to resolve existing release $TAG" ;;
    esac
    if [ "$retry" = retry ] && [ "$attempt" -lt 3 ]; then
      sleep 2
      continue
    fi
    release_state=absent
    return 0
  done
  release_draft="$(release_field '.draft')" \
    || die "failed to read draft state for $TAG"
  case "$release_draft" in
    true) release_state=draft ;;
    false) release_state=published ;;
    *) die "invalid draft state for $TAG: $release_draft" ;;
  esac
  release_prerelease="$(release_field '.prerelease')" \
    || die "failed to read prerelease state for $TAG"
  case "$release_prerelease" in
    true) die "release $TAG is a prerelease; refusing to resume or mark it as a stable Notcat release" ;;
    false) ;;
    *) die "invalid prerelease state for $TAG: $release_prerelease" ;;
  esac
}
# Compensating action for a failed mutation. Absent and private drafts need no
# action. A public release is first revalidated: a valid concurrent release is
# left alone, a confirmed mismatch is returned to draft, and operational
# uncertainty is reported without mutating shared state.
rollback_public_release() {
  local response rc draft check_rc ordering_rc ordering_mismatch=0 force="${1:-}" endpoint attempt=0 resolve_rc
  while :; do
    endpoint="$(release_endpoint)"
    set +e
    response="$(GH_TOKEN="$GH_TOKEN" gh api --include "$endpoint" 2>&1)"
    rc=$?
    set -e
    if [ "$rc" -eq 0 ]; then break; fi
    if ! grep -Eq 'HTTP/[0-9.]+ 404([[:space:]]|$)' <<<"$response"; then
      printf '%s\n' "$response" >&2
      return 1
    fi
    attempt=$((attempt + 1))
    if [ "$attempt" -gt 3 ]; then
      printf 'error: release endpoint for %s did not become readable during cleanup\n' "$TAG" >&2
      return 1
    fi
    set +e
    resolve_release_api_base
    resolve_rc=$?
    set -e
    case "$resolve_rc" in
      0) continue ;;
      1)
        if [ "$attempt" -lt 3 ]; then
          sleep 2
          continue
        fi
        printf 'CRITICAL: could not confirm whether release %s exists after repeated 404/list lookups; manual intervention is required\n' "$TAG" >&2
        return 1
        ;;
      *) return 1 ;;
    esac
  done
  draft="$(GH_TOKEN="$GH_TOKEN" gh api "$endpoint" --jq '.draft' 2>/dev/null)" || return 1
  case "$draft" in
    true) return 0 ;;
    false) ;;
    *) return 1 ;;
  esac
  if [ "$force" = force ]; then
    # A newer revision is a confirmed ordering mismatch even when this older
    # release's own target, assets, and markers are otherwise valid.
    check_rc=42
    ordering_mismatch=1
  elif verify_public_release_state; then
    # Same-tag validity is not sufficient to leave a release public after an
    # error: a newer different revision may have appeared while the forward
    # check was skipped. Never take the leave-public shortcut without this
    # global check succeeding.
    if check_newest_revision; then
      printf 'Release %s revalidated after another failure; leaving it published.\n' "$TAG" >&2
      return 0
    else
      ordering_rc=$?
      case "$ordering_rc" in
        42) check_rc=42; ordering_mismatch=1 ;;
        *)
          printf 'CRITICAL: could not revalidate global revision order for %s; manual intervention is required\n' "$TAG" >&2
          return 1
          ;;
      esac
    fi
  else
    check_rc=$?
  fi
  [ "$check_rc" -eq 42 ] || {
    printf 'error: could not establish whether release %s is valid; refusing rollback on uncertainty\n' "$TAG" >&2
    return 1
  }
  GH_TOKEN="$GH_TOKEN" gh release edit "$TAG" --repo "$repo" --draft=true || return 1
  draft="$(GH_TOKEN="$GH_TOKEN" gh api "$endpoint" --jq '.draft' 2>/dev/null)" || return 1
  [ "$draft" = true ] || return 1
  if [ "$ordering_mismatch" -eq 1 ]; then
    printf 'Release %s returned to draft because a newer revision exists.\n' "$TAG" >&2
  else
    printf 'Release %s returned to draft after verification failure.\n' "$TAG" >&2
  fi
}
verify_release_target() {
  local actual rc
  # The immutable, peeled remote tag is authoritative. GitHub may report a
  # branch or tag name in target_commitish for an existing-tag release.
  load_remote_tag
  [ "$remote_tag_status" -eq 0 ] || die "remote tag $TAG not found after release creation"
  [ "$resolved_sha" = "$PORT_SHA" ] \
    || die "remote tag $TAG resolves to $resolved_sha, expected $PORT_SHA"
  actual="$(release_field '.target_commitish // ""')" \
    || die "failed to read target commit for $TAG"
  if valid_commitish "$actual"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) ;;
    1) die "release $TAG has invalid target metadata: $actual" ;;
    *) die "could not validate target metadata for $TAG because Git failed operationally" ;;
  esac
  # When GitHub does return a literal SHA, check it too (case-insensitively);
  # non-SHA commitish values are validated through the resolved tag above.
  if [[ "$actual" =~ ^[0-9a-fA-F]{40}$ ]]; then
    [ "${actual,,}" = "$PORT_SHA" ] \
      || die "release $TAG targets $actual, expected $PORT_SHA"
  fi
}
release_marker() {
  printf 'Notcat-Verified: %s %s\n' "$PORT_SHA" "$UPSTREAM_SHA"
}
asset_marker() {
  local dir="$1" arm x86 sums
  arm="$(sha256sum "$dir/Notcat-${VERSION}-arm64-v8a.apk")" || return 1
  x86="$(sha256sum "$dir/Notcat-${VERSION}-x86_64.apk")" || return 1
  sums="$(sha256sum "$dir/SHA256SUMS")" || return 1
  arm="${arm%% *}"; x86="${x86%% *}"; sums="${sums%% *}"
  [[ "$arm" =~ ^[0-9a-f]{64}$ && "$x86" =~ ^[0-9a-f]{64}$ && "$sums" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf 'Notcat-Assets: %s %s %s\n' "$arm" "$x86" "$sums"
}
# Print the marker for GitHub's CURRENT asset digests. Status 1 means an
# operational/query failure; 42 means a confirmed asset/schema mismatch.
remote_asset_marker() {
  local digests rows name digest extra arm_name x86_name sums_name arm x86 sums
  local -A seen=()
  arm_name="Notcat-${VERSION}-arm64-v8a.apk"
  x86_name="Notcat-${VERSION}-x86_64.apk"
  sums_name=SHA256SUMS
  if ! digests="$(release_field '.assets[] | [.name, .digest] | @tsv')"; then
    printf 'error: failed to read current asset digests for %s\n' "$TAG" >&2
    return 1
  fi
  if ! rows="$(awk 'END { print NR }' <<<"$digests")"; then
    echo 'error: could not count current asset digests' >&2
    return 1
  fi
  [ "$rows" -eq 3 ] || { printf 'error: release %s does not have exactly three current asset digests\n' "$TAG" >&2; return 42; }
  while IFS=$'\t' read -r name digest extra; do
    [ -z "${extra:-}" ] || { echo 'error: malformed current asset-digest row' >&2; return 42; }
    case "$name" in "$arm_name"|"$x86_name"|"$sums_name") ;; *) printf 'error: unexpected current asset %s\n' "$name" >&2; return 42 ;; esac
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || { printf 'error: invalid current digest for %s\n' "$name" >&2; return 42; }
    seen["$name"]="$digest"
  done <<<"$digests"
  [ "${#seen[@]}" -eq 3 ] || { echo 'error: incomplete current asset-digest response' >&2; return 42; }
  for name in "$arm_name" "$x86_name" "$sums_name"; do
    [ -n "${seen[$name]+present}" ] || { printf 'error: current asset digest is missing %s\n' "$name" >&2; return 42; }
  done
  arm="${seen[$arm_name]#sha256:}"
  x86="${seen[$x86_name]#sha256:}"
  sums="${seen[$sums_name]#sha256:}"
  printf 'Notcat-Assets: %s %s %s\n' "$arm" "$x86" "$sums"
}

# Return 0 for a present line, 1 for an ordinary no-match, and 2 for an
# operational grep failure. Only an ordinary no-match proves a bad marker.
marker_line_present() {
  local line="$1" body="$2" rc
  if grep -Fxq "$line" <<<"$body"; then
    return 0
  else
    rc=$?
  fi
  [ "$rc" -eq 1 ] && return 1
  return 2
}

# Revalidate mutable public state without confusing an operational failure with
# proof of corruption. An optional argument is the asset marker of locally
# verified bytes; when present, GitHub's current digest marker must equal it.
# Status 0=valid, 42=confirmed mismatch, 1=operational uncertainty.
verify_public_release_state() {
  local expected_local="${1:-}" actual resolved prerelease assets after marker body body_after rc
  if ! actual="$(release_field '.target_commitish // ""')"; then
    return 1
  fi
  if valid_commitish "$actual"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) ;;
    1) printf 'error: release %s has invalid target metadata: %s\n' "$TAG" "$actual" >&2; return 42 ;;
    *) return 1 ;;
  esac
  if [[ "$actual" =~ ^[0-9a-fA-F]{40}$ ]] && [ "${actual,,}" != "$PORT_SHA" ]; then
    printf 'error: release %s targets %s, expected %s\n' "$TAG" "$actual" "$PORT_SHA" >&2
    return 42
  fi
  if resolved="$(remote_tag_sha)"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) [ "$resolved" = "$PORT_SHA" ] || { printf 'error: remote tag %s resolves to %s, expected %s\n' "$TAG" "$resolved" "$PORT_SHA" >&2; return 42; } ;;
    1) printf 'error: remote tag %s is missing\n' "$TAG" >&2; return 42 ;;
    *) return 1 ;;
  esac
  if ! prerelease="$(release_field '.prerelease')"; then
    return 1
  fi
  case "$prerelease" in
    true) printf 'error: release %s is a prerelease\n' "$TAG" >&2; return 42 ;;
    false) ;;
    *) return 1 ;;
  esac
  if assets="$(remote_asset_marker)"; then rc=0; else rc=$?; fi
  [ "$rc" -eq 0 ] || return "$rc"
  if [ -n "$expected_local" ] && [ "$assets" != "$expected_local" ]; then
    printf 'error: current assets for %s differ from the verified bytes\n' "$TAG" >&2
    return 42
  fi
  if ! body="$(release_field '.body // ""')"; then
    return 1
  fi
  marker="$(release_marker)"
  if marker_line_present "$marker" "$body"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) ;;
    1) printf 'error: release %s lacks the current post-verification marker\n' "$TAG" >&2; return 42 ;;
    *) return 1 ;;
  esac
  if marker_line_present "$assets" "$body"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) ;;
    1) printf 'error: release %s lacks the current asset-digest marker\n' "$TAG" >&2; return 42 ;;
    *) return 1 ;;
  esac

  # The first digest/download and body are separate HTTP requests. Re-read both
  # after the body and require a second identical snapshot so replacement between
  # those requests cannot inherit the old verification.
  if after="$(remote_asset_marker)"; then rc=0; else rc=$?; fi
  [ "$rc" -eq 0 ] || return "$rc"
  [ "$after" = "$assets" ] || { printf 'error: assets for %s changed during verification\n' "$TAG" >&2; return 42; }
  if ! body_after="$(release_field '.body // ""')"; then
    return 1
  fi
  [ "$body_after" = "$body" ] || { printf 'error: release notes for %s changed during verification\n' "$TAG" >&2; return 42; }
  if after="$(remote_asset_marker)"; then rc=0; else rc=$?; fi
  [ "$rc" -eq 0 ] || return "$rc"
  [ "$after" = "$assets" ] || { printf 'error: assets for %s changed during final snapshot' "$TAG" >&2; return 42; }
}

verify_release_marker() {
  local dir="$1" asset rc
  asset="$(asset_marker "$dir")" || die "failed to hash verified release assets for $TAG"
  if verify_public_release_state "$asset"; then
    return 0
  else
    rc=$?
  fi
  case "$rc" in
    42) die "release $TAG failed current target/asset/marker revalidation" ;;
    *) die "could not revalidate release $TAG; operational state is uncertain" ;;
  esac
}
ensure_release_marker() {
  local dir="$1" body marker asset updated marker_state asset_state
  body="$(release_field '.body // ""')" || die "failed to read release notes for $TAG"
  marker="$(release_marker)"
  asset="$(asset_marker "$dir")" || die "failed to hash verified release assets for $TAG"
  if marker_line_present "$marker" "$body"; then marker_state=0; else marker_state=$?; fi
  if marker_line_present "$asset" "$body"; then asset_state=0; else asset_state=$?; fi
  [ "$marker_state" -le 1 ] && [ "$asset_state" -le 1 ] \
    || die "could not read release markers for $TAG because grep failed operationally"
  if [ "$marker_state" -eq 0 ] && [ "$asset_state" -eq 0 ]; then
    return 0
  fi
  # Replace stale markers only after the actual release assets and target have
  # verified. The asset line binds the notes to GitHub's digest of each byte
  # stream, so a same-name replacement cannot inherit an earlier verification.
  updated="$(sed -e '/^Notcat-Verified: /d' -e '/^Notcat-Assets: /d' <<<"$body")"
  updated="${updated}"$'\n\n'"$marker"$'\n'"$asset"
  verify_newest_revision
  GH_TOKEN="$GH_TOKEN" gh release edit "$TAG" --repo "$repo" --notes "$updated" \
    || die "failed to record verification marker for $TAG"
}
remote_tag_sha() {
  local refs remote_sha remote_ref tag_sha="" peeled_sha=""
  if ! refs="$(GH_TOKEN="$GH_TOKEN" git -C "$root" -c credential.helper= -c 'credential.helper=!gh auth git-credential' ls-remote origin "refs/tags/$TAG" "refs/tags/$TAG^{}")"; then
    printf 'error: failed to query remote tag %s\n' "$TAG" >&2
    return 2
  fi
  while read -r remote_sha remote_ref; do
    [ -n "${remote_ref:-}" ] || continue
    case "$remote_ref" in
      "refs/tags/$TAG") tag_sha="$remote_sha" ;;
      "refs/tags/$TAG^{}") peeled_sha="$remote_sha" ;;
    esac
  done <<<"$refs"
  [ -n "$tag_sha" ] || return 1
  printf '%s\n' "${peeled_sha:-$tag_sha}"
}
# Load a tag without collapsing operational errors into the "absent" case.
load_remote_tag() {
  set +e
  resolved_sha="$(remote_tag_sha)"
  remote_tag_status=$?
  set -e
  [ "$remote_tag_status" -le 1 ] || die "failed to query remote tag $TAG"
}
# Revalidate global revision order after the long build and immediately before
# shared mutations. TAG may be one revision newer than every currently visible
# release/tag (the normal upstream allocation), but it must never be older than
# any known release, draft, or remote tag for this Concat version.
check_newest_revision() {
  local releases refs t ref remote_sha n tag_revision newest_revision
  [[ "$TAG" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$VERSION" ] || {
    printf 'error: invalid tag %s while checking newest revision\n' "$TAG" >&2
    return 1
  }
  tag_revision="${BASH_REMATCH[2]}"
  newest_revision=$tag_revision
  if ! releases="$(GH_TOKEN="$GH_TOKEN" gh api "repos/$repo/releases?per_page=100" --paginate --jq 'if type != "array" then error("expected a release array") else .[] | if (.tag_name|type) != "string" or (.draft|type) != "boolean" or (.prerelease|type) != "boolean" then error("malformed release entry") else .tag_name end end')"; then
    printf 'error: failed to list all Notcat releases and drafts while checking newest revision for %s\n' "$TAG" >&2
    return 1
  fi
  while IFS= read -r t; do
    if [[ "$t" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$VERSION" ]; then
      n="${BASH_REMATCH[2]}"
      if (( n > newest_revision )); then newest_revision=$n; fi
    fi
  done <<<"$releases"
  if ! refs="$(GH_TOKEN="$GH_TOKEN" git -C "$root" -c credential.helper= -c 'credential.helper=!gh auth git-credential' ls-remote --tags origin "refs/tags/v${VERSION}-android.*")"; then
    printf 'error: failed to query remote tag revisions while checking newest revision for %s\n' "$TAG" >&2
    return 1
  fi
  while IFS=$'\t' read -r remote_sha ref; do
    [ -n "${ref:-}" ] || continue
    ref="${ref%'^{}'}"
    t="${ref#refs/tags/}"
    if [[ "$t" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$VERSION" ]; then
      n="${BASH_REMATCH[2]}"
      if (( n > newest_revision )); then newest_revision=$n; fi
    fi
  done <<<"$refs"
  if (( tag_revision < newest_revision )); then
    newer_revision_detected=1
    printf 'error: refusing to mutate %s because newer Notcat revision v%s-android.%s exists\n' \
      "$TAG" "$VERSION" "$newest_revision" >&2
    return 42
  fi
  return 0
}
verify_newest_revision() {
  local rc
  if check_newest_revision; then return 0; else rc=$?; fi
  case "$rc" in
    42) die "newest-revision revalidation failed for $TAG" ;;
    *) die "could not revalidate newest revision for $TAG because the query failed operationally" ;;
  esac
}
VERSION="${VERSION:-}"
[[ "$VERSION" =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] || die "VERSION must be canonical major.minor.patch"
major="${BASH_REMATCH[1]}"; minor="${BASH_REMATCH[2]}"; patch="${BASH_REMATCH[3]}"
for n in "$major" "$minor" "$patch"; do (( 10#$n <= 255 )) || die "VERSION component out of range: $n"; done
version_code=$((16777216 + 10#$major * 65536 + 10#$minor * 256 + 10#$patch))
[[ "${TAG:-}" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$VERSION" ] || die "TAG must be v${VERSION}-android.N with positive N"
MODE="${MODE:-}"
case "$MODE" in upstream|tag) ;; *) die "MODE must be upstream or tag" ;; esac
[[ "${PORT_SHA:-}" =~ ^[0-9a-fA-F]{40}$ ]] || die "PORT_SHA must be 40 hex characters"
[[ "${UPSTREAM_SHA:-}" =~ ^[0-9a-fA-F]{40}$ ]] || die "UPSTREAM_SHA must be 40 hex characters"
PORT_SHA="${PORT_SHA,,}"; UPSTREAM_SHA="${UPSTREAM_SHA,,}"
[[ "${SIGNER_SHA256:-}" =~ ^[0-9a-f]{64}$ ]] || die "SIGNER_SHA256 must be 64 lowercase hex characters without colons"
[ -n "${KEYSTORE_B64:-}" ] || die "KEYSTORE_B64 is required"
[ -n "${KEYSTORE_PASSWORD:-}" ] || die "KEYSTORE_PASSWORD is required"
# shellcheck source=native-payload-check.sh
source "$root/scripts/native-payload-check.sh"
head_sha="$(git -C "$root" rev-parse HEAD 2>/dev/null)" || die "cannot resolve HEAD commit"
[ "$head_sha" = "$PORT_SHA" ] || die "HEAD $head_sha does not match PORT_SHA $PORT_SHA"
grep -Fxq -- "UPSTREAM_COMMIT=$UPSTREAM_SHA" "$lock" || die "port/upstream.lock UPSTREAM_COMMIT does not match UPSTREAM_SHA"
grep -Fxq -- "CONCAT_VERSION=$VERSION" "$lock" || die "port/upstream.lock CONCAT_VERSION does not match VERSION"
dist="$root/dist"; [ -d "$dist" ] || die "dist directory not found at $dist"
arm_in="$dist/Notcat-${VERSION}-arm64-v8a.apk"; x86_in="$dist/Notcat-${VERSION}-x86_64.apk"
shopt -s nullglob; found_apks=("$dist"/*.apk); shopt -u nullglob
[ "${#found_apks[@]}" -eq 2 ] || die "dist must contain exactly the two expected APKs"
for f in "$arm_in" "$x86_in"; do [ -f "$f" ] && [ ! -L "$f" ] || die "missing expected APK: $f"; done
check_manifest() {
  local apk="$1" abi="$2" badging pkg re="^package: name='([^']+)' versionCode='([^']+)' versionName='([^']+)'"
  badging="$("$aapt2" dump badging "$apk" 2>/dev/null)" || die "aapt2 dump badging failed for $(basename "$apk")"
  pkg="$(printf '%s\n' "$badging" | grep '^package: ' || true)"
  [[ "$pkg" != *$'\n'* && "$pkg" =~ $re ]] || die "malformed package line in $(basename "$apk")"
  [ "${BASH_REMATCH[1]}" = com.marsinsanity.notcat ] && [ "${BASH_REMATCH[2]}" = "$version_code" ] && [ "${BASH_REMATCH[3]}" = "$VERSION" ] || die "unexpected package/version in $(basename "$apk")"
  grep -Fq "compileSdkVersion='$ANDROID_COMPILE_SDK'" <<<"$badging" \
    || die "compileSdkVersion must be $ANDROID_COMPILE_SDK in $(basename "$apk")"
  grep -Fxq "minSdkVersion:'$ANDROID_MIN_SDK'" <<<"$badging" \
    || die "minSdkVersion must be $ANDROID_MIN_SDK in $(basename "$apk")"
  grep -Fxq "targetSdkVersion:'$ANDROID_COMPILE_SDK'" <<<"$badging" \
    || die "targetSdkVersion must be $ANDROID_COMPILE_SDK in $(basename "$apk")"
  [ "$(printf '%s\n' "$badging" | grep '^application-label:' || true)" = "application-label:'Notcat'" ] || die "application-label must be Notcat in $(basename "$apk")"
  [ "$(grep -c '^launchable-activity:' <<<"$badging")" -eq 1 ] \
    || die "expected exactly one launcher in $(basename "$apk")"
  grep -Fq "launchable-activity: name='android.app.NativeActivity'" <<<"$badging" \
    || die "launcher is not android.app.NativeActivity in $(basename "$apk")"
  [ "$(printf '%s\n' "$badging" | grep '^native-code:' || true)" = "native-code: '$abi'" ] || die "expected only ABI $abi in $(basename "$apk")"
}
verify_signer() {
  local apk="$1" out
  out="$("$apksigner" verify --verbose --print-certs "$apk" 2>/dev/null)" || die "apksigner verify --verbose --print-certs failed for $(basename "$apk")"
  grep -Fxq 'Verifies' <<<"$out" || die "APK does not verify: $(basename "$apk")"
  grep -Eq '^Verified using v2 scheme.*: true$' <<<"$out" \
    || die "APK lacks a valid v2 signature: $(basename "$apk")"
  grep -Eq '^Verified using v3 scheme.*: true$' <<<"$out" \
    || die "APK lacks a valid v3 signature: $(basename "$apk")"
  [ "$(printf '%s\n' "$out" | grep -E '^Signer #[0-9]+ certificate SHA-256 digest: ' || true)" = "Signer #1 certificate SHA-256 digest: $SIGNER_SHA256" ] || die "unexpected signer certificate for $(basename "$apk")"
}
precheck() { "$apksigner" verify "$1" >/dev/null 2>&1 || die "apksigner verify failed for $(basename "$1")"; unzip -tq "$1" >/dev/null 2>&1 || die "unzip -t failed for $(basename "$1")"; check_manifest "$1" "$2"; }
final_check() {
  verify_signer "$1"
  unzip -tq "$1" >/dev/null 2>&1 || die "unzip -t failed for signed $(basename "$1")"
  check_manifest "$1" "$2"
  verify_native_payload_apk "$1" "$2" || die "native payload verification failed for $(basename "$1")"
}
verify_release_assets() {
  local dir="$1" name actual_names expected_names
  local -a files
  actual_names="$(release_field '.assets[].name' | sort)" \
    || die "failed to list assets for $TAG"
  expected_names="$(printf '%s\n' \
    "Notcat-${VERSION}-arm64-v8a.apk" \
    "Notcat-${VERSION}-x86_64.apk" \
    'SHA256SUMS' | sort)"
  [ "$actual_names" = "$expected_names" ] \
    || die "release $TAG does not contain exactly the expected APKs and SHA256SUMS"
  mkdir -p "$dir"
  for name in "Notcat-${VERSION}-arm64-v8a.apk" "Notcat-${VERSION}-x86_64.apk" SHA256SUMS; do
    GH_TOKEN="$GH_TOKEN" gh release download "$TAG" --repo "$repo" --dir "$dir" --pattern "$name" \
      || die "failed to download $name for $TAG"
  done
  shopt -s nullglob; files=("$dir"/*); shopt -u nullglob
  [ "${#files[@]}" -eq 3 ] || die "downloaded release $TAG has unexpected files"
  for name in "${files[@]}"; do
    [ -f "$name" ] && [ -s "$name" ] || die "downloaded release asset is empty: $name"
  done
  [ "$(wc -l < "$dir/SHA256SUMS")" -eq 2 ] || die "downloaded SHA256SUMS must have two entries"
  grep -Eq "^[0-9a-f]{64} [ *]Notcat-${VERSION}-arm64-v8a\\.apk$" "$dir/SHA256SUMS" \
    || die "downloaded SHA256SUMS has an unsafe or wrong arm64 entry"
  grep -Eq "^[0-9a-f]{64} [ *]Notcat-${VERSION}-x86_64\\.apk$" "$dir/SHA256SUMS" \
    || die "downloaded SHA256SUMS has an unsafe or wrong x86_64 entry"
  (cd "$dir" && sha256sum -c SHA256SUMS) || die "downloaded release checksums do not match"
  local digests name digest extra sum
  digests="$(release_field '.assets[] | [.name, .digest] | @tsv')" \
    || die "failed to read GitHub asset digests for $TAG"
  [ "$(wc -l <<<"$digests")" -eq 3 ] || die "release $TAG has an invalid asset-digest response"
  while IFS=$'\t' read -r name digest extra; do
    [ -z "${extra:-}" ] || die "release $TAG has a malformed asset-digest row"
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] \
      || die "release $TAG has an invalid asset digest for $name"
  done <<<"$digests"
  for name in "Notcat-${VERSION}-arm64-v8a.apk" "Notcat-${VERSION}-x86_64.apk" SHA256SUMS; do
    sum="$(sha256sum "$dir/$name")" || die "failed to hash downloaded $name"
    sum="${sum%% *}"
    grep -Fqx "$name"$'\t'"sha256:$sum" <<<"$digests" \
      || die "GitHub digest does not match downloaded $name"
  done
  final_check "$dir/Notcat-${VERSION}-arm64-v8a.apk" arm64-v8a
  final_check "$dir/Notcat-${VERSION}-x86_64.apk" x86_64
}
precheck "$arm_in" arm64-v8a; precheck "$x86_in" x86_64
release_mutation_started=0
publication_verified=0
newer_revision_detected=0
work="$(mktemp -d "${RUNNER_TEMP%/}/notcat-publish.XXXXXX")" || die "mktemp failed in RUNNER_TEMP"
trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
# A published release is accepted only after its actual assets, checksums,
# signer, target commit, and pre-existing current verification markers all
# verify. The publisher never blesses a legacy public release by adding a marker.
# A draft is resumed below, never mistaken for a successful publication.
load_release
verify_newest_revision
if [ "$release_state" = published ]; then
  git -C "$root" diff --quiet HEAD -- port/upstream.lock \
    || die "existing release $TAG has an uncommitted lock change; refusing to mark it"
  verify_release_target
  verify_release_assets "$work/existing"
  verify_release_marker "$work/existing"
  verify_newest_revision
  printf 'Release %s already exists and verifies; nothing to publish.\n' "$TAG"
  exit 0
fi
if [ "$release_state" = draft ]; then
  # A draft must be valid before any provenance mutation. If pinning would
  # change the lock, its future commit is unknown, so refuse rather than push
  # main and only then discover that the draft target is wrong.
  git -C "$root" diff --quiet HEAD -- port/upstream.lock \
    || die "existing draft $TAG would require a new provenance commit; refusing to mutate main"
  verify_release_target
fi
keystore="$work/release.keystore"
printf '%s' "$KEYSTORE_B64" | base64 -d > "$keystore" || die "KEYSTORE_B64 is not valid base64"
[ -s "$keystore" ] || die "decoded KEYSTORE_B64 is empty"; unset KEYSTORE_B64
stage="$work/release"; mkdir -m 700 "$stage"
arm_out="$stage/Notcat-${VERSION}-arm64-v8a.apk"; x86_out="$stage/Notcat-${VERSION}-x86_64.apk"
sign_apk() { "$apksigner" sign --ks "$keystore" --ks-pass env:KEYSTORE_PASSWORD --out "$2" "$1" || die "apksigner sign failed for $(basename "$1")"; [ -s "$2" ] || die "apksigner produced no output for $(basename "$1")"; }
export KEYSTORE_PASSWORD; sign_apk "$arm_in" "$arm_out"; sign_apk "$x86_in" "$x86_out"; export -n KEYSTORE_PASSWORD; unset KEYSTORE_PASSWORD; rm -f -- "$keystore" || true
final_check "$arm_out" arm64-v8a; final_check "$x86_out" x86_64
sha_file="$stage/SHA256SUMS"
( cd "$stage" && sha256sum "Notcat-${VERSION}-arm64-v8a.apk" "Notcat-${VERSION}-x86_64.apk" > SHA256SUMS ) || die "failed to generate SHA256SUMS"
[ "$(wc -l < "$sha_file")" -eq 2 ] || die "SHA256SUMS must contain exactly two entries"
release_target=()
if [ "$MODE" = upstream ]; then
  # Record the exact lock used by the build on main. If a previous attempt
  # already pushed it, this is intentionally a no-op so the release can retry.
  # Compare with HEAD, not just the index: a staged lock edit must still be
  # included in the provenance commit.
  if ! git -C "$root" diff --quiet HEAD -- port/upstream.lock; then
    git -C "$root" -c user.name=github-actions[bot] -c user.email=41898282+github-actions[bot]@users.noreply.github.com commit -m "Record release provenance for ${TAG}" --only -- port/upstream.lock || die "failed to commit port/upstream.lock"
  fi
  git -C "$root" diff --quiet HEAD -- port/upstream.lock \
    || die "port/upstream.lock differs from HEAD after the provenance commit"
  committed_lock="$(git -C "$root" show HEAD:port/upstream.lock)" \
    || die "failed to read committed port/upstream.lock"
  grep -Fxq -- "UPSTREAM_COMMIT=$UPSTREAM_SHA" <<<"$committed_lock" \
    || die "committed lock has the wrong UPSTREAM_COMMIT"
  grep -Fxq -- "CONCAT_VERSION=$VERSION" <<<"$committed_lock" \
    || die "committed lock has the wrong CONCAT_VERSION"
  PORT_SHA="$(git -C "$root" rev-parse HEAD)" || die "failed to resolve HEAD after provenance commit"
  [[ "$PORT_SHA" =~ ^[0-9a-f]{40}$ ]] || die "invalid HEAD after provenance commit"
  load_remote_tag
  if [ "$remote_tag_status" -eq 0 ]; then
    [ "$resolved_sha" = "$PORT_SHA" ] || die "remote tag $TAG resolves to $resolved_sha, expected $PORT_SHA"
  fi
  # The tag must point at a commit reachable from main. Push the provenance
  # commit first. GitHub does not create a new tag when a draft is created, so
  # create the exact lightweight tag explicitly. If an upload later fails, the
  # provenance commit and tag remain only as resumable source intent: the
  # planner requires the same HEAD and pins. They are not publication evidence;
  # no public stable release is accepted without verified assets and markers,
  # and a failed post-publication check returns the release to draft.
  verify_newest_revision
  GH_TOKEN="$GH_TOKEN" git -C "$root" -c credential.helper= -c 'credential.helper=!gh auth git-credential' push --no-force origin HEAD:refs/heads/main || die "failed to push provenance commit to main"
  load_remote_tag
  if [ "$remote_tag_status" -ne 0 ]; then
    verify_newest_revision
    GH_TOKEN="$GH_TOKEN" git -C "$root" -c credential.helper= -c 'credential.helper=!gh auth git-credential' push --no-force origin "HEAD:refs/tags/$TAG" \
      || die "failed to push release tag $TAG"
    load_remote_tag
  fi
  [ "$remote_tag_status" -eq 0 ] || die "remote tag $TAG not found after tag creation"
  [ "$resolved_sha" = "$PORT_SHA" ] || die "remote tag $TAG resolves to $resolved_sha, expected $PORT_SHA"
  release_target=(--verify-tag)
else
  git -C "$root" diff --quiet HEAD -- port/upstream.lock \
    || die "tag mode requires port/upstream.lock to match HEAD"
  load_remote_tag
  [ "$remote_tag_status" -eq 0 ] || die "remote tag $TAG not found"
  [ "$resolved_sha" = "$PORT_SHA" ] || die "remote tag $TAG resolves to $resolved_sha, expected $PORT_SHA"
  release_target=(--verify-tag)
fi
port_queue="${PATCH_QUEUE:-patches}"
notes="$(printf 'Notcat Android %s - %s\n\nPort commit: %s\nUpstream Concat commit: %s\nUpstream source: %s/commit/%s\nPort queue: %s\nScope and limitations: https://github.com/%s/blob/%s/%s/README.md#scope-limit\n\nWarning: this release is signed with a private release key. Before switching from the public development key, back up private projects: Android requires reinstalling the app, and uninstalling removes app data.\n' \
  "$VERSION" "$TAG" "$PORT_SHA" "$UPSTREAM_SHA" "$UPSTREAM_REPO_URL" "$UPSTREAM_SHA" \
  "$port_queue" "$repo" "$PORT_SHA" "$port_queue")" || die "failed to build release notes"
# The provenance push and tag checks above can take long enough for another
# publisher to finish. Reload immediately before creating or repairing anything.
load_release
if [ "$release_state" = published ]; then
  verify_release_target
  verify_release_assets "$work/racing-existing"
  verify_release_marker "$work/racing-existing"
  verify_newest_revision
  printf 'Release %s was published concurrently and verifies; nothing to publish.\n' "$TAG"
  exit 0
fi
export GH_TOKEN
verify_newest_revision
if [ "$release_state" = draft ]; then
  verify_release_target
  release_mutation_started=1
  gh release upload "$TAG" --repo "$repo" --clobber "$arm_out" "$x86_out" "$sha_file" \
    || die "failed to repair draft release $TAG"
else
  release_mutation_started=1
  # Keep the release draft until every asset has been downloaded and verified.
  # If creation or an upload fails, the next run resumes this draft instead of
  # treating a partial public release as success.
  gh release create "$TAG" --repo "$repo" --draft "${release_target[@]}" \
    --title "Notcat ${TAG}" --notes "$notes" "$arm_out" "$x86_out" "$sha_file" \
    || die "failed to create draft release $TAG"
fi

# Upload/create is not atomic with another publisher's finalization. If the
# release became public, accept it only when its pre-existing markers and actual
# assets verify. Otherwise the EXIT cleanup returns it to draft. Retry briefly
# because a new draft can briefly be absent from tag/list lookup endpoints.
load_release retry
if [ "$release_state" = published ]; then
  verify_release_target
  verify_release_assets "$work/concurrent-existing"
  verify_release_marker "$work/concurrent-existing"
  verify_newest_revision
  publication_verified=1
  printf 'Release %s was published concurrently and verifies; nothing else to publish.\n' "$TAG"
  exit 0
fi
[ "$release_state" = draft ] || die "release $TAG disappeared during asset upload"
verify_release_target
verify_release_assets "$work/verify"
ensure_release_marker "$work/verify"
verify_release_marker "$work/verify"

# Do not finalize through a stale draft state. A concurrent valid publication
# is an idempotent success; an invalid one is rolled back by cleanup on failure.
load_release
if [ "$release_state" = published ]; then
  verify_release_target
  verify_release_assets "$work/pre-final-existing"
  verify_release_marker "$work/pre-final-existing"
  verify_newest_revision
  publication_verified=1
  printf 'Release %s became published after verification and is valid.\n' "$TAG"
  exit 0
fi
[ "$release_state" = draft ] || die "release $TAG is not a draft before finalization"
verify_release_target
verify_newest_revision
gh release edit "$TAG" --repo "$repo" --draft=false "${release_target[@]}" \
  || die "failed to publish verified release $TAG"
load_release
[ "$release_state" = published ] || die "release $TAG is not published after finalization"
verify_release_target
verify_release_assets "$work/final"
verify_release_marker "$work/final"
verify_newest_revision
publication_verified=1
export -n GH_TOKEN
