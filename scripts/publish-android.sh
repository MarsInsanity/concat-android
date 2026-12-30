#!/usr/bin/env bash
# Re-sign the two downloaded Notcat APKs with the private release key and publish them.
set -Eeuo pipefail
umask 077
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
export -n KEYSTORE_PASSWORD KEYSTORE_B64 GH_TOKEN 2>/dev/null || true
UPSTREAM_REPO_URL="https://github.com/jub0t/Concat"
cleanup() {
  local rc=$?; trap - EXIT
  export -n KEYSTORE_PASSWORD KEYSTORE_B64 GH_TOKEN 2>/dev/null || true
  unset KEYSTORE_PASSWORD KEYSTORE_B64 GH_TOKEN || true
  [ -z "${work:-}" ] || rm -rf -- "$work" || true
  exit "$rc"
}
[ -n "${ANDROID_HOME:-}" ] && [ -d "$ANDROID_HOME" ] || die "ANDROID_HOME must be a directory"
[ -n "${RUNNER_TEMP:-}" ] && [ -d "$RUNNER_TEMP" ] && [ -w "$RUNNER_TEMP" ] || die "RUNNER_TEMP must be a writable directory"
build_tools="$ANDROID_HOME/build-tools/35.0.0"; apksigner="$build_tools/apksigner"; aapt2="$build_tools/aapt2"
[ -x "$apksigner" ] || die "apksigner not found at $apksigner"
[ -x "$aapt2" ] || die "aapt2 not found at $aapt2"
for tool in unzip sha256sum base64 gh git; do command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool"; done
repo="${GH_REPO:-${GITHUB_REPOSITORY:-}}"
[[ "$repo" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || die "GH_REPO or GITHUB_REPOSITORY must be owner/repo"
[ -n "${GH_TOKEN:-}" ] || die "GH_TOKEN is required"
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
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || die "cannot resolve repository root"
head_sha="$(git -C "$root" rev-parse HEAD 2>/dev/null)" || die "cannot resolve HEAD commit"
[ "$head_sha" = "$PORT_SHA" ] || die "HEAD $head_sha does not match PORT_SHA $PORT_SHA"
lock="$root/port/upstream.lock"
[ -f "$lock" ] && [ ! -L "$lock" ] || die "port/upstream.lock must be a regular file"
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
  [ "$(printf '%s\n' "$badging" | grep '^application-label:' || true)" = "application-label:'Notcat'" ] || die "application-label must be Notcat in $(basename "$apk")"
  [ "$(printf '%s\n' "$badging" | grep '^native-code:' || true)" = "native-code: '$abi'" ] || die "expected only ABI $abi in $(basename "$apk")"
}
verify_signer() {
  local apk="$1" out
  out="$("$apksigner" verify --print-certs "$apk" 2>/dev/null)" || die "apksigner verify --print-certs failed for $(basename "$apk")"
  [ "$(printf '%s\n' "$out" | grep -E '^Signer #[0-9]+ certificate SHA-256 digest: ' || true)" = "Signer #1 certificate SHA-256 digest: $SIGNER_SHA256" ] || die "unexpected signer certificate for $(basename "$apk")"
}
precheck() { "$apksigner" verify "$1" >/dev/null 2>&1 || die "apksigner verify failed for $(basename "$1")"; unzip -tq "$1" >/dev/null 2>&1 || die "unzip -t failed for $(basename "$1")"; check_manifest "$1" "$2"; }
final_check() { verify_signer "$1"; unzip -tq "$1" >/dev/null 2>&1 || die "unzip -t failed for signed $(basename "$1")"; check_manifest "$1" "$2"; }
precheck "$arm_in" arm64-v8a; precheck "$x86_in" x86_64
work="$(mktemp -d "${RUNNER_TEMP%/}/notcat-publish.XXXXXX")" || die "mktemp failed in RUNNER_TEMP"
trap cleanup EXIT; trap 'exit 130' INT; trap 'exit 143' TERM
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
if [ "$MODE" = upstream ]; then
  git -C "$root" -c user.name=github-actions[bot] -c user.email=41898282+github-actions[bot]@users.noreply.github.com commit -m "Record release provenance for ${TAG}" --only -- port/upstream.lock || die "failed to commit port/upstream.lock"
  PORT_SHA="$(git -C "$root" rev-parse HEAD)" || die "failed to resolve HEAD after provenance commit"
  [[ "$PORT_SHA" =~ ^[0-9a-f]{40}$ ]] || die "invalid HEAD after provenance commit"
  GH_TOKEN="$GH_TOKEN" git -C "$root" -c credential.helper= -c 'credential.helper=!gh auth git-credential' push --no-force origin "HEAD:refs/tags/$TAG" || die "failed to push tag $TAG"
fi
remote_refs="$(GH_TOKEN="$GH_TOKEN" git -C "$root" -c credential.helper= -c 'credential.helper=!gh auth git-credential' ls-remote origin "refs/tags/$TAG" "refs/tags/$TAG^{}")" || die "failed to query remote tag $TAG"
tag_sha=""; peeled_sha=""
while read -r remote_sha remote_ref; do
  [ -n "${remote_ref:-}" ] || continue
  case "$remote_ref" in
    "refs/tags/$TAG") tag_sha="$remote_sha" ;;
    "refs/tags/$TAG^{}") peeled_sha="$remote_sha" ;;
  esac
done <<<"$remote_refs"
[ -n "$tag_sha" ] || die "remote tag $TAG not found"
resolved_sha="${peeled_sha:-$tag_sha}"
[ "$resolved_sha" = "$PORT_SHA" ] || die "remote tag $TAG resolves to $resolved_sha, expected $PORT_SHA"
notes="$(printf 'Notcat Android %s - %s\n\nPort commit: %s\nUpstream Concat commit: %s\nUpstream source: %s/commit/%s\n\nWarning: this release is signed with a private release key. Before switching from the public development key, back up private projects: Android requires reinstalling the app, and uninstalling removes app data.\n' "$VERSION" "$TAG" "$PORT_SHA" "$UPSTREAM_SHA" "$UPSTREAM_REPO_URL" "$UPSTREAM_SHA")" || die "failed to build release notes"
export GH_TOKEN; gh release create "$TAG" --repo "$repo" --verify-tag --title "Notcat ${TAG}" --notes "$notes" "$arm_out" "$x86_out" "$sha_file" || die "gh release create failed"; export -n GH_TOKEN
