#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; source "$root/port/upstream.lock"
die() { echo "error: $*" >&2; exit 1; }
is_hex() { [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }
valid_commitish() {
  local target="$1" rc
  [ -n "$target" ] || return 1
  [[ "$target" =~ ^[0-9a-fA-F]{40}$ ]] && return 0
  # Do not mistake a short/ malformed hexadecimal string or a 40-character
  # non-SHA for a commit. Named refs are checked by Git itself below.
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
is_semver() {
  [[ "$1" =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] || return 1
  local -a v; local IFS=.; read -r -a v <<<"$1"
  ((v[0] <= 255 && v[1] <= 255 && v[2] <= 255))
}
valid_tag() { [[ "$1" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$2" ]; }
emit() {
  local k v
  for k in "$@"; do v="${!k}"; case "$k" in mode|version|sha|tag|port) ;; *) die "invalid output key: $k" ;; esac; case "$v" in *$'\n'*|*$'\r'*) die "unsafe output value for $k" ;; esac; done
  for k in "$@"; do v="${!k}"; if [ -n "${GITHUB_OUTPUT:-}" ]; then printf '%s=%s\n' "$k" "$v" >>"$GITHUB_OUTPUT"; else printf '%s=%s\n' "$k" "$v"; fi; done
}
emit_plan() {
  is_semver "$version" || die "invalid version output"; is_hex "$sha" || die "invalid upstream sha output"; is_hex "$port" || die "invalid port commit output"
  case "$mode" in
    ci) [ -z "$tag" ] || valid_tag "$tag" "$version" || die "invalid tag output" ;;
    tag|upstream) valid_tag "$tag" "$version" || die "invalid tag output" ;;
    *) die "invalid mode output" ;;
  esac
  emit mode version sha tag port
}
skip() { mode=skip; emit mode; exit 0; }
# Print published, draft, or absent. Only a confirmed 404 means absent;
# authentication, network, and malformed-response failures are fatal.
release_status() {
  local tag="$1" response rc draft
  set +e
  response="$(gh api --include "repos/{owner}/{repo}/releases/tags/$tag" 2>&1)"
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then
    if grep -Eq 'HTTP/[0-9.]+ 404([[:space:]]|$)' <<<"$response"; then
      printf 'absent\n'
      return 0
    fi
    printf '%s\n' "$response" >&2
    die "failed to query Notcat release $tag"
  fi
  draft="$(gh api "repos/{owner}/{repo}/releases/tags/$tag" --jq '.draft')" \
    || die "failed to read draft state for Notcat release $tag"
  case "$draft" in
    true) printf 'draft\n' ;;
    false) printf 'published\n' ;;
    *) die "invalid draft state for Notcat release $tag: $draft" ;;
  esac
}
# Print tag names only after validating every entry in every response page.
# Missing, null, or wrong-typed state is an operational error, never a default
# which could turn a draft or prerelease into a stable release.
release_tags() {
  local repo="$1" selection="$2" condition query
  case "$selection" in
    stable) condition='.draft == false and .prerelease == false' ;;
    published) condition='.draft == false' ;;
    prerelease) condition='.prerelease == true' ;;
    all) condition='true' ;;
    *) die "invalid release-list selection: $selection" ;;
  esac
  query="if type != \"array\" then error(\"expected a release array\") else .[] | if (.tag_name|type) != \"string\" or (.draft|type) != \"boolean\" or (.prerelease|type) != \"boolean\" then error(\"malformed release entry\") else select($condition) | .tag_name end end"
  gh api "repos/$repo/releases?per_page=100" --paginate --jq "$query"
}
# Print the peeled commit for a remote tag. Status 1 means the tag is absent;
# status 2 is an operational lookup failure and must never become a skip.
remote_tag_sha() {
  local tag="$1" refs rc remote_sha remote_ref tag_sha="" peeled_sha=""
  if refs="$(git ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}")"; then
    rc=0
  else
    rc=$?
  fi
  [ "$rc" -eq 0 ] || return 2
  while IFS=$'\t' read -r remote_sha remote_ref; do
    [ -n "${remote_ref:-}" ] || continue
    case "$remote_ref" in
      "refs/tags/$tag") tag_sha="$remote_sha" ;;
      "refs/tags/$tag^{}") peeled_sha="$remote_sha" ;;
    esac
  done <<<"$refs"
  [ -n "$tag_sha" ] || return 1
  printf '%s\n' "${peeled_sha:-$tag_sha}"
}
# Print the bare arm64/x86_64/SHA256SUMS hashes from GitHub's current asset
# digests. Schema and query failures remain fatal; a different valid digest is
# returned to the caller, which decides whether the release is still verified.
github_asset_hashes() {
  local tag="$1" version="$2" digests name digest extra rows
  local -A asset_digest=()
  digests="$(gh api "repos/{owner}/{repo}/releases/tags/$tag" --jq '.assets[] | [.name, .digest] | @tsv')" \
    || die "failed to read asset digests for Notcat release $tag"
  rows="$(wc -l <<<"$digests")" || die "could not count asset digests for Notcat release $tag"
  [ "$rows" -eq 3 ] || die "invalid asset-digest response for Notcat release $tag"
  while IFS=$'\t' read -r name digest extra; do
    [ -z "${extra:-}" ] || die "malformed asset-digest row for Notcat release $tag"
    case "$name" in
      "Notcat-${version}-arm64-v8a.apk"|"Notcat-${version}-x86_64.apk"|SHA256SUMS) ;;
      *) die "unexpected asset in digest response for Notcat release $tag: $name" ;;
    esac
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] \
      || die "invalid asset digest for Notcat release $tag: $name"
    asset_digest["$name"]="${digest#sha256:}"
  done <<<"$digests"
  [ "${#asset_digest[@]}" -eq 3 ] || die "incomplete asset-digest response for Notcat release $tag"
  printf '%s %s %s\n' \
    "${asset_digest["Notcat-${version}-arm64-v8a.apk"]}" \
    "${asset_digest["Notcat-${version}-x86_64.apk"]}" \
    "${asset_digest[SHA256SUMS]}"
}
# Tri-state marker lookup: 0=present, 1=ordinary no-match, 2=operational error.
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
release_verified() {
  local tag="$1" version="$2" actual expected body body_after marker asset_marker target resolved rc prerelease
  local asset_hashes after
  actual="$(gh api "repos/{owner}/{repo}/releases/tags/$tag" --jq '.assets[].name' | sort)" \
    || die "failed to list assets for Notcat release $tag"
  expected="$(printf '%s\n' \
    "Notcat-${version}-arm64-v8a.apk" \
    "Notcat-${version}-x86_64.apk" \
    'SHA256SUMS' | sort)"
  [ "$actual" = "$expected" ] || return 1
  asset_hashes="$(github_asset_hashes "$tag" "$version")" || exit $?
  target="$(gh api "repos/{owner}/{repo}/releases/tags/$tag" --jq '.target_commitish // ""')" \
    || die "failed to read target for Notcat release $tag"
  # GitHub can report a branch/tag name instead of a SHA. It is only metadata:
  # the immutable peeled remote tag below is authoritative in either case.
  if valid_commitish "$target"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) ;;
    1) return 1 ;;
    *) die "could not validate target for Notcat release $tag because Git failed operationally" ;;
  esac
  if [[ "$target" =~ ^[0-9a-fA-F]{40}$ ]]; then
    [ "${target,,}" = "$port" ] || return 1
  fi
  prerelease="$(gh api "repos/{owner}/{repo}/releases/tags/$tag" --jq '.prerelease')" \
    || die "failed to read prerelease state for Notcat release $tag"
  case "$prerelease" in
    true) return 1 ;;
    false) ;;
    *) die "invalid prerelease state for Notcat release $tag: $prerelease" ;;
  esac
  if resolved="$(remote_tag_sha "$tag")"; then
    rc=0
  else
    rc=$?
  fi
  case "$rc" in
    0) [ "$resolved" = "$port" ] || return 1 ;;
    1) return 1 ;;
    *) die "failed to query remote tag $tag" ;;
  esac
  # Asset names are not proof of verification. The publisher writes these
  # markers only after downloading and checking the bytes, signatures, manifest,
  # and immutable tag target. The asset line must match GitHub's current
  # digest of every file, so same-name mutation cannot inherit a skip.
  body="$(gh api "repos/{owner}/{repo}/releases/tags/$tag" --jq '.body // ""')" \
    || die "failed to read notes for Notcat release $tag"
  marker="Notcat-Verified: $port $sha"
  asset_marker="Notcat-Assets: $asset_hashes"
  if marker_line_present "$marker" "$body"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) ;;
    1) return 1 ;;
    *) die "could not read verification marker for Notcat release $tag because grep failed operationally" ;;
  esac
  if marker_line_present "$asset_marker" "$body"; then rc=0; else rc=$?; fi
  case "$rc" in
    0) ;;
    1) return 1 ;;
    *) die "could not read asset marker for Notcat release $tag because grep failed operationally" ;;
  esac
  # Digest and notes requests are not atomic. Require two further identical
  # snapshots after the first body read so replacement between requests cannot
  # inherit an older verification and suppress a needed build.
  after="$(github_asset_hashes "$tag" "$version")" || exit $?
  [ "$after" = "$asset_hashes" ] || return 1
  body_after="$(gh api "repos/{owner}/{repo}/releases/tags/$tag" --jq '.body // ""')" \
    || die "failed to reread notes for Notcat release $tag"
  [ "$body_after" = "$body" ] || return 1
  after="$(github_asset_hashes "$tag" "$version")" || exit $?
  [ "$after" = "$asset_hashes" ] || return 1
}
lock_value() {
  local file="$1" key="$2"
  sed -n -E "s|^${key}=(.*)$|\1|p" "$file"
}
resume_pin_matches() {
  local queue="port/queues/v$latest" key expected actual
  local toolchain="$root/$queue/toolchain.lock" lock="$root/port/upstream.lock"
  [ -f "$toolchain" ] && [ -f "$lock" ] || return 1
  for key in RUST_TOOLCHAIN FFMPEG_VERSION CARGO_APK_VERSION ANDROID_NDK_VERSION ANDROID_MIN_SDK ANDROID_COMPILE_SDK ANDROID_BUILD_TOOLS; do
    expected="$(lock_value "$toolchain" "$key")"
    actual="$(lock_value "$lock" "$key")"
    [ -n "$expected" ] && [ "$actual" = "$expected" ] || return 1
  done
  [ "$(lock_value "$lock" UPSTREAM_DESCRIBE)" = "v$latest" ] || return 1
  [ "$(lock_value "$lock" PATCH_QUEUE)" = "$queue" ] || return 1
  [ "$UPSTREAM_COMMIT" = "$sha" ] && [ "$CONCAT_VERSION" = "$latest" ]
}
is_semver "$CONCAT_VERSION" || die "invalid CONCAT_VERSION in port/upstream.lock"; is_hex "$UPSTREAM_COMMIT" || die "invalid UPSTREAM_COMMIT in port/upstream.lock"
port="$(git rev-parse HEAD)" || die "invalid HEAD commit"; is_hex "$port" || die "invalid HEAD commit"
mode=skip; version="$CONCAT_VERSION"; sha="$UPSTREAM_COMMIT"; tag=""
event="${GITHUB_EVENT_NAME:-}"; ref="${GITHUB_REF:-}"; branch=""; tag_ref=""
if [[ "$ref" == refs/heads/* ]]; then branch="${ref#refs/heads/}"; elif [[ "$ref" == refs/tags/* ]]; then tag_ref="${ref#refs/tags/}"; fi
case "$event" in
  pull_request) mode=ci; emit_plan; exit 0 ;;
  push)
    if [ -n "$tag_ref" ]; then
      valid_tag "$tag_ref" "$CONCAT_VERSION" || die "tag must be v${CONCAT_VERSION}-android.<positive integer>"
      # Validate lineage before any release-based shortcut, including skip.
      git merge-base --is-ancestor HEAD origin/main || die "tag commit is not an ancestor of origin/main"
      # Release creation also emits a tag push event. Skip only a published
      # release with the expected assets and current post-verification marker;
      # drafts, partial releases, and stale targets remain eligible for repair.
      release_state="$(release_status "$tag_ref")" || exit $?
      if [ "$release_state" = published ] && release_verified "$tag_ref" "$CONCAT_VERSION"; then
        skip
      fi
      # Tag events exit before the scheduled allocation below, so they need
      # their own newest-revision guard. Otherwise an older queued tag push
      # could finalize its draft after a newer release or untagged draft appeared.
      # Query every release/draft and remote tag for this Concat version; any
      # operational failure remains fatal rather than proving the tag is newest.
      [[ "$tag_ref" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] \
        || die "invalid Notcat tag revision: $tag_ref"
      tag_revision="${BASH_REMATCH[2]}"
      newest_tag_revision=$tag_revision
      tag_release_list="$(release_tags '{owner}/{repo}' all)" \
        || die "failed to list all Notcat releases and drafts for tag event $tag_ref"
      while IFS= read -r t; do
        if [[ "$t" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$CONCAT_VERSION" ]; then
          n="${BASH_REMATCH[2]}"
          if (( n > newest_tag_revision )); then newest_tag_revision=$n; fi
        fi
      done <<<"$tag_release_list"
      tag_remote_refs="$(git ls-remote --tags origin "refs/tags/v${CONCAT_VERSION}-android.*")" \
        || die "failed to list Notcat tags for tag event $tag_ref"
      while IFS=$'\t' read -r remote_sha ref; do
        [ -n "${ref:-}" ] || continue
        ref="${ref%'^{}'}"
        t="${ref#refs/tags/}"
        if [[ "$t" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$CONCAT_VERSION" ]; then
          n="${BASH_REMATCH[2]}"
          if (( n > newest_tag_revision )); then newest_tag_revision=$n; fi
        fi
      done <<<"$tag_remote_refs"
      if (( tag_revision < newest_tag_revision )); then
        printf 'warning: tag %s is older than newest known Notcat revision %d; leaving publication to main scheduling\n' \
          "$tag_ref" "$newest_tag_revision" >&2
        skip
      fi
      mode=tag; tag="$tag_ref"; emit_plan; exit 0
    fi
    [ "$branch" = main ] || skip; mode=ci; emit_plan; exit 0 ;;
  schedule|workflow_dispatch) [ "$branch" = main ] || skip ;;
  *) skip ;;
esac
releases="$(release_tags jub0t/Concat stable)" || die "failed to list upstream releases"
latest="$(while IFS= read -r t; do [[ "$t" == v* ]] || continue; t="${t#v}"; if is_semver "$t"; then printf '%s\n' "$t"; fi; done <<<"$releases" | sort -V | tail -n 1)"
[ -n "$latest" ] || skip
sha="$(gh api "repos/jub0t/Concat/commits/v${latest}" --jq .sha)" || die "failed to resolve upstream commit for v${latest}"
is_hex "$sha" || die "invalid upstream commit for v${latest}"
# A lock or tag is not a release. In particular, a reviewed Slint backport
# on main must still build when its version equals the locked version.
# Published tags and every prerelease (including a draft prerelease) are
# excluded from draft/tag resume. Only stable releases can satisfy the skip.
port_releases="$(release_tags '{owner}/{repo}' published)" || die "failed to list Notcat releases"
port_stable_releases="$(release_tags '{owner}/{repo}' stable)" || die "failed to list stable Notcat releases"
port_prereleases="$(release_tags '{owner}/{repo}' prerelease)" || die "failed to list Notcat prereleases"
port_all_releases="$(release_tags '{owner}/{repo}' all)" || die "failed to list all Notcat releases and drafts"
highest_verified_revision=0
highest_release_revision=0
# Every release and draft counts for newest-revision allocation, including a
# stable or prerelease draft whose remote tag was deleted or never created.
# Otherwise an untagged draft could be selected forever while the publisher
# correctly refuses to mutate it without an immutable target. Only published
# stable releases are evaluated for verification below.
while IFS= read -r t; do
  if [[ "$t" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$latest" ]; then
    n="${BASH_REMATCH[2]}"
    if (( n > highest_release_revision )); then highest_release_revision=$n; fi
  fi
done <<<"$port_all_releases"
while IFS= read -r t; do
  if [[ "$t" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$latest" ]; then
    n="${BASH_REMATCH[2]}"
    if release_verified "$t" "$latest"; then
      if (( n > highest_verified_revision )); then highest_verified_revision=$n; fi
    else
      printf 'warning: Notcat release %s is not verified for this port/upstream pair; planning a replacement\n' "$t" >&2
    fi
  fi
done <<<"$port_stable_releases"
# Allocate from the remote tags, not this checkout's possibly stale tag set.
# An unreleased tag at the exact planned HEAD is resumable (including a draft
# left by an upload failure). Do not reuse it when pinning would change HEAD.
revision=0
remote_tags="$(git ls-remote --tags origin "refs/tags/v${latest}-android.*")" || die "failed to list Notcat tags"
declare -A tag_object=() tag_peeled=() tag_revision=()
while IFS=$'\t' read -r remote_sha ref; do
  [ -n "${ref:-}" ] || continue
  peeled=0
  if [[ "$ref" == *'^{}' ]]; then
    peeled=1
    ref="${ref%'^{}'}"
  fi
  t="${ref#refs/tags/}"
  if [[ "$t" =~ ^v(.+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$latest" ]; then
    n="${BASH_REMATCH[2]}"
    tag_revision["$t"]="$n"
    if [ "$peeled" -eq 1 ]; then
      tag_peeled["$t"]="$remote_sha"
    else
      tag_object["$t"]="$remote_sha"
    fi
    if (( n > revision )); then revision=$n; fi
  fi
done <<<"$remote_tags"
# A release or draft can outlive a deleted remote tag, so include every
# revision in allocation as well. Skip only when the newest release/draft AND
# newest tag are the same verified revision; an older verified release must
# never hide a newer corrupt/incomplete release, draft, or unrepaired newer tag.
if (( highest_release_revision > revision )); then revision=$highest_release_revision; fi
if (( highest_verified_revision > 0 &&
      highest_verified_revision == revision &&
      highest_verified_revision == highest_release_revision )); then
  skip
fi
candidate_tag=""; candidate_revision=0
for t in "${!tag_revision[@]}"; do
  # Published releases, including incomplete ones, are not draft-resume
  # candidates. The release loop above handles complete ones and replacement
  # planning for incomplete ones.
  released=0
  while IFS= read -r released_tag; do
    if [ "$released_tag" = "$t" ]; then released=1; break; fi
  done <<<"$port_releases"
  [ "$released" -eq 0 ] || continue
  prerelease=0
  while IFS= read -r released_tag; do
    if [ "$released_tag" = "$t" ]; then prerelease=1; break; fi
  done <<<"$port_prereleases"
  [ "$prerelease" -eq 0 ] || continue
  resolved="${tag_object[$t]:-}"
  if [ -n "${tag_peeled[$t]:-}" ]; then resolved="${tag_peeled[$t]}"; fi
  [ "$resolved" = "$port" ] || continue
  resume_pin_matches || continue
  n="${tag_revision[$t]}"
  if (( n > candidate_revision )); then
    candidate_tag="$t"; candidate_revision=$n
  fi
done
# Resume only the newest known revision. An older resumable tag must not
# override a newer release, draft, or stranded tag: otherwise the planner could
# keep finalizing the older draft while the newer untagged draft blocks every
# subsequent run. A newer untagged draft has no candidate, so allocation moves
# past it instead of reusing either revision.
if [ -n "$candidate_tag" ] && [ "$candidate_revision" -eq "$revision" ]; then
  tag="$candidate_tag"
else
  tag="v${latest}-android.$((revision + 1))"
fi
mode=upstream; version="$latest"; emit_plan
