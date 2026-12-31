#!/usr/bin/env bash
# Offline transaction tests for publish-android.sh; no network or Python needed.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
REAL_GIT="$(command -v git)"
REAL_GREP="$(command -v grep)"
REAL_SED="$(command -v sed)"
t="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$t"' EXIT
mkdir -p "$t/scripts" "$t/dist" "$t/sdk/build-tools/35.0.0" "$t/bin" "$t/port" "$t/rt" "$t/state"
cp "$root/scripts/publish-android.sh" "$t/scripts/"
cat >"$t/scripts/native-payload-check.sh" <<'EOF'
# The real payload helper has its own binary/failure-injection test suite.
verify_native_payload_apk() { [ "${MOCK_NATIVE_PAYLOAD_FAIL:-0}" -eq 0 ]; }
EOF
export ANDROID_HOME="$t/sdk" RUNNER_TEMP="$t/rt" GH_REPO=o/r GH_TOKEN=fake MODE=upstream
export ANDROID_MIN_SDK=26 ANDROID_COMPILE_SDK=35
export VERSION=0.2.15
export TAG="v$VERSION-android.1"
PORT_SHA="$(printf 'a%.0s' {1..40})"
UPSTREAM_SHA="$(printf 'b%.0s' {1..40})"
PROVENANCE_SHA="$(printf 'f%.0s' {1..40})"
OLD_SHA="$(printf 'd%.0s' {1..40})"
SIGNER_SHA256="$(printf 'c%.0s' {1..64})"
BAD_CERT="$(printf 'e%.0s' {1..64})"
export PORT_SHA UPSTREAM_SHA SIGNER_SHA256 KEYSTORE_B64=ZmFrZQ== KEYSTORE_PASSWORD=x
export LOG="$t/calls" CAP="$t/checksums" STATE="$t/state" PROVENANCE_SHA
export LOCK_FILE="$t/port/upstream.lock"
printf '%s\n' "$PORT_SHA" >"$STATE/head"
printf 'UPSTREAM_COMMIT=%s\nCONCAT_VERSION=%s\nANDROID_MIN_SDK=26\nANDROID_COMPILE_SDK=35\nANDROID_BUILD_TOOLS=35.0.0\n' "$UPSTREAM_SHA" "$VERSION" >"$t/port/upstream.lock"
printf 'fake apk\n' >"$t/dist/Notcat-$VERSION-arm64-v8a.apk"
printf 'fake apk\n' >"$t/dist/Notcat-$VERSION-x86_64.apk"

cat >"$t/sdk/build-tools/35.0.0/aapt2" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "dump badging" ] || exit 1
IFS=. read -r ma mi pa <<<"$VERSION"
abi=arm64-v8a; [[ "$3" == *x86_64* ]] && abi=x86_64
vc="${BAD_VERSION_CODE:-$((16777216 + 10#$ma * 65536 + 10#$mi * 256 + 10#$pa))}"
pkg="${BAD_PACKAGE:-com.marsinsanity.notcat}"
label="${BAD_LABEL:-Notcat}"
compile="${BAD_COMPILE_SDK:-$ANDROID_COMPILE_SDK}"
min="${BAD_MIN_SDK:-$ANDROID_MIN_SDK}"
target="${BAD_TARGET_SDK:-$ANDROID_COMPILE_SDK}"
launcher="${BAD_LAUNCHER:-android.app.NativeActivity}"
printf "package: name='%s' versionCode='%s' versionName='%s' compileSdkVersion='%s'\nminSdkVersion:'%s'\ntargetSdkVersion:'%s'\napplication-label:'%s'\nlaunchable-activity: name='%s'  label='' icon=''\nnative-code: '%s'\n" \
  "$pkg" "$vc" "$VERSION" "$compile" "$min" "$target" "$label" "$launcher" "$abi"
[ "${EXTRA_LAUNCHER:-0}" -eq 0 ] || printf "launchable-activity: name='extra.Activity'  label='' icon=''\n"
EOF
cat >"$t/sdk/build-tools/35.0.0/apksigner" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  sign) cp "${@: -1}" "${@: -2:1}" ;;
  verify)
    if [[ " $* " == *" --print-certs "* ]]; then
      if [[ " $* " == *" --verbose "* ]]; then
        printf 'Verifies\nVerified using v2 scheme (APK Signature Scheme v2): true\nVerified using v3 scheme (APK Signature Scheme v3): true\n'
      fi
      printf 'Signer #1 certificate SHA-256 digest: %s\n' "${MOCK_BAD_CERT:-$SIGNER_SHA256}"
    fi
    ;;
  *) exit 1 ;;
esac
EOF
cat >"$t/bin/unzip" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "-tq" ] || exit 1
EOF
cat >"$t/bin/grep" <<'EOF'
#!/usr/bin/env bash
if [ -f "$STATE/release" ] && [ "$(cat "$STATE/release")" = published ] &&
   [ -n "${MOCK_GREP_PUBLISHED_RC:-}" ] && [[ " $* " == *"Notcat-"* ]]; then
  exit "$MOCK_GREP_PUBLISHED_RC"
fi
exec "$REAL_GREP" "$@"
EOF
cat >"$t/bin/sed" <<'EOF'
#!/usr/bin/env bash
if [ -n "${MOCK_SED_RC:-}" ] && [[ " $* " == *"/^[[:space:]]*$/d"* ]]; then
  printf '504820148\n'
  exit "$MOCK_SED_RC"
fi
exec "$REAL_SED" "$@"
EOF
cat >"$t/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$LOG"
mkdir -p "$STATE/remote"
write_published_fixture() {
  local arm_sum x86_sum sums_sum
  arm_sum="$(sha256sum "$STATE/remote/Notcat-$VERSION-arm64-v8a.apk")"; arm_sum="${arm_sum%% *}"
  x86_sum="$(sha256sum "$STATE/remote/Notcat-$VERSION-x86_64.apk")"; x86_sum="${x86_sum%% *}"
  sums_sum="$(sha256sum "$STATE/remote/SHA256SUMS")"; sums_sum="${sums_sum%% *}"
  {
    printf 'Notcat-Verified: %s %s\n' "$(cat "$STATE/head")" "$UPSTREAM_SHA"
    printf 'Notcat-Assets: %s %s %s\n' "$arm_sum" "$x86_sum" "$sums_sum"
  } >"$STATE/body"
  printf 'published\n' >"$STATE/release"
}
if [ "$1" = api ]; then
  if [[ " $* " == *" --include "* ]]; then
    if [ "${MOCK_API_MODE:-auto}" = error ]; then
      printf 'HTTP/2 500 Internal Server Error\n'; exit 1
    fi
    if [[ " $* " == *"releases/tags/"* ]] && [ "${MOCK_REST_TAG_404:-0}" -eq 1 ]; then
      printf 'HTTP/2 404 Not Found\n'; exit 1
    fi
    if [ -f "$STATE/release" ] || [ "${MOCK_API_MODE:-auto}" = ok ]; then
      printf 'HTTP/2 200 OK\n{}\n'; exit 0
    fi
    printf 'HTTP/2 404 Not Found\n'; exit 1
  fi
  if [[ " $* " == *"releases?per_page=100"* ]]; then
    if [[ " $* " == *"select(.tag_name"* ]]; then
      if [ "${MOCK_RESOLVE_RC:-0}" -ne 0 ]; then exit "$MOCK_RESOLVE_RC"; fi
      if [ -f "$STATE/release" ]; then
        if [ "${MOCK_RESOLVE_ALWAYS_MISSING:-0}" -eq 1 ]; then
          count=0
          [ ! -f "$STATE/resolve-delayed" ] || count="$(cat "$STATE/resolve-delayed")"
          count=$((count + 1))
          printf '%s\n' "$count" >"$STATE/resolve-delayed"
          exit 0
        fi
        if [ "${MOCK_RESOLVE_DELAY:-0}" -gt 0 ]; then
          count=0
          [ ! -f "$STATE/resolve-delayed" ] || count="$(cat "$STATE/resolve-delayed")"
          count=$((count + 1))
          printf '%s\n' "$count" >"$STATE/resolve-delayed"
          if [ "$count" -le "${MOCK_RESOLVE_DELAY}" ]; then exit 0; fi
        fi
        printf '504820148\n'
      fi
      exit 0
    fi
    if [ -f "$STATE/fail-all-releases" ]; then exit 2; fi
    if [ "${MOCK_ALL_RELEASES_RC:-0}" -ne 0 ]; then exit "$MOCK_ALL_RELEASES_RC"; fi
    if [ -f "$STATE/newer-revision" ]; then
      printf 'v%s-android.%s\n' "$VERSION" "$(cat "$STATE/newer-revision")"
    fi
    exit 0
  fi
  query="${@: -1}"
  case "$query" in
    *draft*)
      if [ -n "${MOCK_DRAFT:-}" ]; then
        printf '%s\n' "$MOCK_DRAFT"
      elif [ -f "$STATE/release" ] && [ "$(cat "$STATE/release")" = draft ]; then
        printf 'true\n'
      else
        printf 'false\n'
      fi
      ;;
    *prerelease*) printf '%s\n' "${MOCK_PRERELEASE:-false}" ;;
    *target_commitish*)
      if [ -f "$STATE/target" ]; then cat "$STATE/target"; else cat "$STATE/head"; fi
      ;;
    *body*)
      if [ "${MOCK_MUTATE_BEFORE_MARKER:-0}" -eq 1 ] &&
         [ -f "$STATE/release" ] && [ "$(cat "$STATE/release")" = published ] &&
         [ ! -f "$STATE/mutated-before-marker" ]; then
        touch "$STATE/mutated-before-marker"
        printf 'mutation between digest and body reads\n' >>"$STATE/remote/Notcat-$VERSION-arm64-v8a.apk"
      fi
      if [ -f "$STATE/body" ]; then cat "$STATE/body"; fi
      ;;
    *digest*)
      for file in "$STATE/remote"/*; do
        [ -f "$file" ] || continue
        sum="$(sha256sum "$file")"; sum="${sum%% *}"
        if [ "${MOCK_DIGEST_BAD:-0}" -eq 1 ] && [[ "$file" == *arm64-v8a.apk ]]; then
          sum="$(printf '0%.0s' {1..64})"
        fi
        printf '%s\tsha256:%s\n' "$(basename "$file")" "$sum"
      done
      ;;
    *assets*) find "$STATE/remote" -maxdepth 1 -type f -printf '%f\n' ;;
    *) exit 2 ;;
  esac
  exit 0
fi
case "$1 $2" in
  "release create")
    printf '%s\n' "$@" >"$STATE/release-args"
    target=""
    previous=""
    for a in "$@"; do
      if [ "$previous" = --target ]; then target="$a"; fi
      if [ "$previous" = --notes ]; then printf '%s\n' "$a" >"$STATE/body"; fi
      previous="$a"
    done
    if [ -z "$target" ] && [ -f "$STATE/tag" ]; then target="$(cat "$STATE/tag")"; fi
    [ -n "$target" ] || target="$(cat "$STATE/head")"
    [ "${MOCK_NAMED_TARGET:-0}" -eq 0 ] || target=main
    printf '%s\n' "$target" >"$STATE/target"
    # Real GitHub does not create a missing tag during draft creation.
    printf 'draft\n' >"$STATE/release"
    for a in "$@"; do
      case "$a" in
        */SHA256SUMS)
          cp "$a" "$CAP"
          if [ "${MOCK_RELEASE_RC:-0}" -eq 0 ]; then cp "$a" "$STATE/remote/"; fi
          ;;
        */Notcat-*.apk)
          # A nonzero create status simulates an upload failure after the
          # draft and first asset were created.
          if [ "${MOCK_RELEASE_RC:-0}" -eq 0 ] || [ ! -f "$STATE/remote/$(basename "$a")" ]; then
            cp "$a" "$STATE/remote/" 2>/dev/null || true
          fi
          ;;
      esac
    done
    if [ "${MOCK_RELEASE_RC:-0}" -ne 0 ]; then
      rm -f "$STATE/remote/Notcat-$VERSION-x86_64.apk" "$STATE/remote/SHA256SUMS"
    fi
    if [ "${MOCK_CREATE_PUBLISHED_ERROR:-0}" -eq 1 ]; then
      write_published_fixture
      if [ "${MOCK_NEWER_DURING_CREATE:-0}" -eq 1 ]; then
        printf '%s\n' "${MOCK_NEWER_REVISION:-2}" >"$STATE/newer-revision"
      fi
      exit 1
    fi
    exit "${MOCK_RELEASE_RC:-0}"
    ;;
  "release upload")
    printf '%s\n' "$@" >"$STATE/upload-args"
    if [ "${MOCK_UPLOAD_APPLIED:-1}" -eq 1 ]; then
      for a in "$@"; do
        case "$a" in */Notcat-*.apk|*/SHA256SUMS) cp "$a" "$STATE/remote/" ;; esac
      done
    fi
    if [ "${MOCK_PUBLISH_DURING_UPLOAD:-0}" -eq 1 ]; then
      printf 'published\n' >"$STATE/release"
      if [ "${MOCK_RACE_VALID:-1}" -eq 1 ]; then
        arm_sum="$(sha256sum "$STATE/remote/Notcat-$VERSION-arm64-v8a.apk")"; arm_sum="${arm_sum%% *}"
        x86_sum="$(sha256sum "$STATE/remote/Notcat-$VERSION-x86_64.apk")"; x86_sum="${x86_sum%% *}"
        sums_sum="$(sha256sum "$STATE/remote/SHA256SUMS")"; sums_sum="${sums_sum%% *}"
        {
          printf 'Notcat-Verified: %s %s\n' "$PORT_SHA" "$UPSTREAM_SHA"
          printf 'Notcat-Assets: %s %s %s\n' "$arm_sum" "$x86_sum" "$sums_sum"
        } >"$STATE/body"
      else
        printf 'concurrent corruption\n' >>"$STATE/remote/Notcat-$VERSION-arm64-v8a.apk"
      fi
    fi
    if [ "${MOCK_NEWER_DURING_UPLOAD:-0}" -eq 1 ]; then
      printf '%s\n' "${MOCK_NEWER_REVISION:-2}" >"$STATE/newer-revision"
    fi
    exit "${MOCK_UPLOAD_RC:-0}"
    ;;
  "release download")
    dir=""; pattern=""; previous=""
    for a in "$@"; do
      case "$previous" in
        --dir) dir="$a" ;;
        --pattern) pattern="$a" ;;
      esac
      previous="$a"
    done
    [ -n "$dir" ] && [ -n "$pattern" ] && [ -f "$STATE/remote/$pattern" ] || exit 1
    [ "${MOCK_DOWNLOAD_RC:-0}" -eq 0 ] || exit "$MOCK_DOWNLOAD_RC"
    mkdir -p "$dir"
    cp "$STATE/remote/$pattern" "$dir/"
    if [ "${MOCK_CORRUPT_DOWNLOAD:-0}" -eq 1 ] && [[ "$pattern" == *.apk ]]; then
      printf 'corruption\n' >>"$dir/$pattern"
    fi
    ;;
  "release edit")
    printf '%s\n' "$@" >>"$STATE/edit-args"
    previous=""; publish=0; rollback=0; have_notes=0; new_notes=""
    for a in "$@"; do
      case "$a" in
        --repo|--notes|--draft=false|--draft=true|--verify-tag) ;;
        --*) printf 'unknown flag: %s\n' "$a" >&2; exit 2 ;;
      esac
      if [ "$previous" = --notes ]; then have_notes=1; new_notes="$a"; fi
      if [ "$a" = --draft=false ]; then publish=1; fi
      if [ "$a" = --draft=true ]; then rollback=1; fi
      previous="$a"
    done
    rc="${MOCK_EDIT_RC:-0}"; applied="${MOCK_EDIT_APPLIED:-0}"
    if [ "$publish" -eq 1 ] && [ -n "${MOCK_FINAL_EDIT_RC:-}" ]; then
      rc="$MOCK_FINAL_EDIT_RC"; applied="${MOCK_FINAL_EDIT_APPLIED:-0}"
    fi
    if [ "$rollback" -eq 1 ]; then
      rc="${MOCK_ROLLBACK_RC:-0}"; applied="${MOCK_ROLLBACK_APPLIED:-1}"
    fi
    if [ "$rc" -eq 0 ] || [ "$applied" -eq 1 ]; then
      if [ "$have_notes" -eq 1 ]; then printf '%s\n' "$new_notes" >"$STATE/body"; fi
      if [ "$publish" -eq 1 ]; then
        printf 'published\n' >"$STATE/release"
        if [ "${MOCK_MUTATE_FINAL:-0}" -eq 1 ]; then
          printf 'post-finalization mutation\n' >>"$STATE/remote/Notcat-$VERSION-arm64-v8a.apk"
        fi
      fi
      if [ "$rollback" -eq 1 ]; then printf 'draft\n' >"$STATE/release"; fi
      if [ "$publish" -eq 1 ] && [ "${MOCK_NEWER_DURING_FINAL:-0}" -eq 1 ]; then
        printf '%s\n' "${MOCK_NEWER_REVISION:-2}" >"$STATE/newer-revision"
      fi
      if [ "$publish" -eq 1 ] && [ "${MOCK_ORDERING_ERROR_DURING_FINAL:-0}" -eq 1 ]; then
        : >"$STATE/fail-all-releases"
      fi
    fi
    exit "$rc"
    ;;
  *) exit 1 ;;
esac
EOF
cat >"$t/bin/git" <<'EOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >>"$LOG"
case "$*" in
  *"rev-parse HEAD"*) cat "$STATE/head" ;;
  # The index is clean in this fixture, while HEAD still has the old lock:
  # this is the staged-edit case which a worktree-only diff would miss.
  *"diff --quiet -- port/upstream.lock"*) exit 0 ;;
  *"diff --quiet HEAD -- port/upstream.lock"*)
    if [ -f "$STATE/committed" ] || [ "${MOCK_DIFF_RC:-1}" -eq 0 ]; then
      exit 0
    fi
    exit 1
    ;;
  *"show HEAD:port/upstream.lock"*) cat "$LOCK_FILE" ;;
  *"commit "*"--only -- port/upstream.lock"*)
    printf '%s\n' "$PROVENANCE_SHA" >"$STATE/head"
    touch "$STATE/committed"
    ;;
  *"ls-remote"*)
    if [ "${MOCK_LS_REMOTE_RC:-0}" -ne 0 ]; then
      exit "$MOCK_LS_REMOTE_RC"
    fi
    if [ -f "$STATE/newer-revision" ] && [[ " $* " == *"refs/tags/v$VERSION-android.*"* ]]; then
      printf '%s\trefs/tags/v%s-android.%s\n' "$PROVENANCE_SHA" "$VERSION" "$(cat "$STATE/newer-revision")"
    fi
    if [ -f "$STATE/tag" ]; then
      printf '%s\trefs/tags/%s\n' "$(cat "$STATE/tag")" "$TAG"
    fi
    ;;
  *"push --no-force origin HEAD:refs/heads/main"*) touch "$STATE/main-pushed" ;;
  *"push --no-force origin HEAD:refs/tags/"*)
    printf '%s\n' "$(cat "$STATE/head")" >"$STATE/tag"
    touch "$STATE/tag-pushed"
    ;;
  *"check-ref-format"*)
    if [ -f "$STATE/release" ] && [ "$(cat "$STATE/release")" = published ] &&
       [ -n "${MOCK_CHECK_REF_PUBLISHED_RC:-}" ]; then
      exit "$MOCK_CHECK_REF_PUBLISHED_RC"
    fi
    "$REAL_GIT" "$@"
    ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$t/sdk/build-tools/35.0.0/aapt2" "$t/sdk/build-tools/35.0.0/apksigner" "$t/bin/unzip" "$t/bin/grep" "$t/bin/sed" "$t/bin/gh" "$t/bin/git"

fail() { echo "FAIL: $*" >&2; exit 1; }
run() {
  env PATH="$t/bin:$PATH" STATE="$STATE" LOG="$LOG" CAP="$CAP" REAL_GIT="$REAL_GIT" REAL_GREP="$REAL_GREP" REAL_SED="$REAL_SED" \
    PROVENANCE_SHA="$PROVENANCE_SHA" LOCK_FILE="$LOCK_FILE" \
    PORT_SHA="$PORT_SHA" UPSTREAM_SHA="$UPSTREAM_SHA" VERSION="$VERSION" TAG="$TAG" MODE="$MODE" \
    MOCK_API_MODE="${MOCK_API_MODE:-auto}" MOCK_DIFF_RC="${MOCK_DIFF_RC:-1}" \
    MOCK_LS_REMOTE_RC="${MOCK_LS_REMOTE_RC:-0}" MOCK_RELEASE_RC="${MOCK_RELEASE_RC:-0}" \
    MOCK_UPLOAD_RC="${MOCK_UPLOAD_RC:-0}" MOCK_UPLOAD_APPLIED="${MOCK_UPLOAD_APPLIED:-1}" \
    MOCK_EDIT_RC="${MOCK_EDIT_RC:-0}" MOCK_EDIT_APPLIED="${MOCK_EDIT_APPLIED:-0}" \
    MOCK_FINAL_EDIT_RC="${MOCK_FINAL_EDIT_RC:-}" MOCK_FINAL_EDIT_APPLIED="${MOCK_FINAL_EDIT_APPLIED:-0}" \
    MOCK_DOWNLOAD_RC="${MOCK_DOWNLOAD_RC:-0}" MOCK_CORRUPT_DOWNLOAD="${MOCK_CORRUPT_DOWNLOAD:-0}" \
    MOCK_DIGEST_BAD="${MOCK_DIGEST_BAD:-0}" MOCK_MUTATE_FINAL="${MOCK_MUTATE_FINAL:-0}" MOCK_BAD_CERT="${MOCK_BAD_CERT:-}" BAD_VERSION_CODE="${BAD_VERSION_CODE:-}" \
    BAD_PACKAGE="${BAD_PACKAGE:-}" BAD_LABEL="${BAD_LABEL:-}" BAD_COMPILE_SDK="${BAD_COMPILE_SDK:-}" \
    BAD_MIN_SDK="${BAD_MIN_SDK:-}" BAD_TARGET_SDK="${BAD_TARGET_SDK:-}" BAD_LAUNCHER="${BAD_LAUNCHER:-}" \
    EXTRA_LAUNCHER="${EXTRA_LAUNCHER:-0}" MOCK_NATIVE_PAYLOAD_FAIL="${MOCK_NATIVE_PAYLOAD_FAIL:-0}" \
    MOCK_PRERELEASE="${MOCK_PRERELEASE:-false}" MOCK_DRAFT="${MOCK_DRAFT:-}" \
    MOCK_ROLLBACK_RC="${MOCK_ROLLBACK_RC:-0}" MOCK_ROLLBACK_APPLIED="${MOCK_ROLLBACK_APPLIED:-1}" \
    MOCK_PUBLISH_DURING_UPLOAD="${MOCK_PUBLISH_DURING_UPLOAD:-0}" MOCK_RACE_VALID="${MOCK_RACE_VALID:-1}" \
    MOCK_MUTATE_BEFORE_MARKER="${MOCK_MUTATE_BEFORE_MARKER:-0}" \
    MOCK_NAMED_TARGET="${MOCK_NAMED_TARGET:-0}" MOCK_CHECK_REF_PUBLISHED_RC="${MOCK_CHECK_REF_PUBLISHED_RC:-}" \
    MOCK_GREP_PUBLISHED_RC="${MOCK_GREP_PUBLISHED_RC:-}" \
    MOCK_ALL_RELEASES_RC="${MOCK_ALL_RELEASES_RC:-0}" \
    MOCK_REST_TAG_404="${MOCK_REST_TAG_404:-0}" \
    MOCK_RESOLVE_DELAY="${MOCK_RESOLVE_DELAY:-0}" \
    MOCK_RESOLVE_ALWAYS_MISSING="${MOCK_RESOLVE_ALWAYS_MISSING:-0}" \
    MOCK_RESOLVE_RC="${MOCK_RESOLVE_RC:-0}" \
    MOCK_SED_RC="${MOCK_SED_RC:-}" \
    MOCK_CREATE_PUBLISHED_ERROR="${MOCK_CREATE_PUBLISHED_ERROR:-0}" \
    MOCK_NEWER_DURING_CREATE="${MOCK_NEWER_DURING_CREATE:-0}" \
    MOCK_NEWER_DURING_UPLOAD="${MOCK_NEWER_DURING_UPLOAD:-0}" \
    MOCK_NEWER_DURING_FINAL="${MOCK_NEWER_DURING_FINAL:-0}" \
    MOCK_ORDERING_ERROR_DURING_FINAL="${MOCK_ORDERING_ERROR_DURING_FINAL:-0}" \
    MOCK_NEWER_REVISION="${MOCK_NEWER_REVISION:-2}" \
    bash "$t/scripts/publish-android.sh"
}
reset_state() {
  rm -rf "$STATE"
  mkdir -p "$STATE/remote"
  rm -f "$LOG" "$CAP"
  printf '%s\n' "$PORT_SHA" >"$STATE/head"
  printf 'UPSTREAM_COMMIT=%s\nCONCAT_VERSION=%s\nANDROID_MIN_SDK=26\nANDROID_COMPILE_SDK=35\nANDROID_BUILD_TOOLS=35.0.0\n' "$UPSTREAM_SHA" "$VERSION" >"$t/port/upstream.lock"
  rm -f "$t/dist"/*.apk
  printf 'fake apk\n' >"$t/dist/Notcat-$VERSION-arm64-v8a.apk"
  printf 'fake apk\n' >"$t/dist/Notcat-$VERSION-x86_64.apk"
}
make_published_fixture() {
  local arm x86 sums
  cp "$t/dist/Notcat-$VERSION-arm64-v8a.apk" "$t/dist/Notcat-$VERSION-x86_64.apk" "$STATE/remote/"
  (cd "$STATE/remote" && sha256sum "Notcat-$VERSION-arm64-v8a.apk" "Notcat-$VERSION-x86_64.apk" >SHA256SUMS)
  arm="$(sha256sum "$STATE/remote/Notcat-$VERSION-arm64-v8a.apk")"; arm="${arm%% *}"
  x86="$(sha256sum "$STATE/remote/Notcat-$VERSION-x86_64.apk")"; x86="${x86%% *}"
  sums="$(sha256sum "$STATE/remote/SHA256SUMS")"; sums="${sums%% *}"
  printf 'published\n' >"$STATE/release"
  printf '%s\n' "$PORT_SHA" >"$STATE/target"
  printf '%s\n' "$PORT_SHA" >"$STATE/tag"
  {
    printf 'Existing verified release notes\n'
    printf 'Notcat-Verified: %s %s\n' "$PORT_SHA" "$UPSTREAM_SHA"
    printf 'Notcat-Assets: %s %s %s\n' "$arm" "$x86" "$sums"
  } >"$STATE/body"
}

# New upstream release: commit provenance, push main, and let gh create tag+release.
reset_state
o="$(run 2>&1)" || fail "upstream success: $o"
grep -q -- '--only -- port/upstream.lock' "$LOG" || fail "missing provenance commit"
grep -q 'push --no-force origin HEAD:refs/heads/main' "$LOG" || fail "missing main provenance push"
grep -q "push --no-force origin HEAD:refs/tags/$TAG" "$LOG" || fail "missing explicit tag push"
grep -qx -- '--draft' "$STATE/release-args" || fail "release was not created as a draft"
grep -qx -- '--verify-tag' "$STATE/release-args" || fail "draft did not verify the explicit tag"
[ "$(cat "$STATE/tag")" = "$PROVENANCE_SHA" ] || fail "tag target is not provenance commit"
main_line="$(grep -n -m1 'push --no-force origin HEAD:refs/heads/main' "$LOG" | cut -d: -f1)"
tag_line="$(grep -n -m1 "push --no-force origin HEAD:refs/tags/$TAG" "$LOG" | cut -d: -f1)"
[ "$main_line" -lt "$tag_line" ] || fail "tag was pushed before main"
grep -q '^gh release edit .*--draft=false' "$LOG" || fail "verified draft was not published"
grep -q '^gh release edit .*--draft=false --verify-tag' "$LOG" || fail "final edit did not verify the tag with the supported gh flag"
[ "$(cat "$STATE/release")" = published ] || fail "final release is not published"
[ -s "$CAP" ] && [ "$(wc -l <"$CAP")" -eq 2 ] || fail "checksums not generated"

# GitHub can return 404 from the REST by-tag endpoint for a draft while the
# release list and numeric-ID endpoint can read it. Creation must fall back to
# that durable identity instead of declaring the new draft disappeared.
reset_state
o="$(MOCK_REST_TAG_404=1 run 2>&1)" || fail "by-tag-404 draft fallback: $o"
[ "$(cat "$STATE/release")" = published ] || fail "by-tag-404 draft was not published"
grep -Fxq "Notcat-Verified: $PROVENANCE_SHA $UPSTREAM_SHA" "$STATE/body" \
  || fail "by-tag-404 draft lost its verification marker"
grep -q '^Notcat-Assets: ' "$STATE/body" || fail "by-tag-404 draft lost its asset marker"

# A short list/ID consistency delay after creation is retried, not treated as
# proof of disappearance. The marker file proves the delayed path was exercised.
reset_state
o="$(MOCK_REST_TAG_404=1 MOCK_RESOLVE_DELAY=1 run 2>&1)" \
  || fail "delayed draft resolution: $o"
[ -f "$STATE/resolve-delayed" ] || fail "delayed resolver path was not exercised"
[ "$(cat "$STATE/resolve-delayed")" -eq 2 ] || fail "single-delay resolver count was wrong"
[ "$(cat "$STATE/release")" = published ] || fail "delayed draft was not published"
reset_state
o="$(MOCK_REST_TAG_404=1 MOCK_RESOLVE_DELAY=2 run 2>&1)" \
  || fail "third-attempt draft resolution: $o"
[ "$(cat "$STATE/resolve-delayed")" -eq 3 ] || fail "third-attempt resolver count was wrong"
[ "$(cat "$STATE/release")" = published ] || fail "valid third resolution was discarded"

# Resolver operational failures remain fatal before any shared mutation.
reset_state
o="$(MOCK_RESOLVE_RC=2 run 2>&1)" && fail "resolver operational error accepted: $o"
grep -q 'failed to resolve existing release' <<<"$o" || fail "wrong resolver error: $o"
[ ! -e "$STATE/main-pushed" ] || fail "resolver error pushed main"
! grep -q '^gh release \(create\|upload\|edit\)' "$LOG" \
  || fail "resolver error mutated the release"
reset_state
o="$(MOCK_SED_RC=2 run 2>&1)" && fail "resolver sed failure accepted: $o"
grep -q 'could not filter release IDs' <<<"$o" || fail "resolver sed failure was hidden: $o"
! grep -q 'did not become readable' <<<"$o" \
  || fail "truncated sed output was accepted as an ID: $o"
[ ! -e "$STATE/main-pushed" ] || fail "resolver sed failure pushed main"
! grep -q '^gh release \(create\|upload\|edit\)' "$LOG" \
  || fail "resolver sed failure mutated the release"

# An already published release is an idempotent no-op only after its actual
# assets and signatures verify, including tag events.
reset_state
make_published_fixture
o="$(MOCK_DIFF_RC=0 run 2>&1)" || fail "existing release: $o"
grep -q 'already exists' <<<"$o" || fail "missing idempotent message: $o"
! grep -q '^gh release create' "$LOG" || fail "duplicate release created"
[ ! -e "$STATE/main-pushed" ] || fail "existing release pushed main"
grep -Fxq "Notcat-Verified: $PORT_SHA $UPSTREAM_SHA" "$STATE/body" \
  || fail "verified existing release lost its marker"
! grep -q '^gh release edit' "$LOG" || fail "idempotent existing release was mutated"

# A legacy public release without current markers is not blessed after generic
# asset checks; the planner must build a new provenance-bound replacement.
reset_state
make_published_fixture
printf 'Legacy release notes without provenance markers\n' >"$STATE/body"
o="$(MOCK_DIFF_RC=0 run 2>&1)" && fail "legacy public release was blessed"
grep -q 'lacks the current post-verification marker' <<<"$o" || fail "wrong legacy-marker error: $o"
! grep -q '^gh release edit' "$LOG" || fail "legacy public release was marked"

# An uncommitted lock edit must not be wrapped into an existing release's
# provenance marker or pushed as a side effect of accepting that release.
reset_state
make_published_fixture
o="$(MOCK_DIFF_RC=1 run 2>&1)" && fail "dirty existing release accepted"
grep -q 'uncommitted lock change' <<<"$o" || fail "wrong dirty-lock error: $o"
[ ! -e "$STATE/main-pushed" ] || fail "dirty existing release pushed main"
! grep -q '^gh release edit' "$LOG" || fail "dirty existing release was marked"

# GitHub may report a branch name for an existing-tag release; the peeled
# remote tag, not a literal-SHA comparison, is authoritative in that case.
reset_state
make_published_fixture
printf 'main\n' >"$STATE/target"
o="$(MOCK_DIFF_RC=0 run 2>&1)" || fail "non-SHA target with matching tag: $o"

# Literal SHAs are compared case-insensitively, and malformed commitishes are
# rejected instead of bypassing target validation.
reset_state
make_published_fixture
printf '%s\n' "${PORT_SHA^^}" >"$STATE/target"
o="$(MOCK_DIFF_RC=0 run 2>&1)" || fail "matching uppercase SHA target: $o"
reset_state
make_published_fixture
printf '%s\n' "${OLD_SHA^^}" >"$STATE/target"
o="$(MOCK_DIFF_RC=0 run 2>&1)" && fail "wrong uppercase SHA target accepted"
grep -q 'targets' <<<"$o" || fail "wrong uppercase-SHA error: $o"
for bad_target in 'not a sha' 'main..bad' 'main/' 'deadbeef.'; do
  reset_state
  make_published_fixture
  printf '%s\n' "$bad_target" >"$STATE/target"
  o="$(MOCK_DIFF_RC=0 run 2>&1)" && fail "malformed target accepted: $bad_target"
  grep -q 'invalid target metadata' <<<"$o" || fail "wrong malformed-target error for $bad_target: $o"
  [ ! -e "$STATE/main-pushed" ] || fail "malformed target $bad_target pushed main"
  ! grep -q '^gh release edit' "$LOG" || fail "malformed target $bad_target was marked"
done

# A prerelease is never resumed or marked as a stable Notcat release.
reset_state
make_published_fixture
o="$(MOCK_PRERELEASE=true MOCK_DIFF_RC=0 run 2>&1)" && fail "prerelease accepted"
grep -q 'prerelease' <<<"$o" || fail "wrong prerelease error: $o"
[ ! -e "$STATE/main-pushed" ] || fail "prerelease pushed main"
! grep -q '^gh release edit' "$LOG" || fail "prerelease was marked"

# Null state is rejected rather than defaulted to a stable release.
reset_state
make_published_fixture
o="$(MOCK_DRAFT=null MOCK_DIFF_RC=0 run 2>&1)" && fail "null draft state accepted"
grep -q 'invalid draft state' <<<"$o" || fail "wrong null-draft error: $o"
! grep -q '^gh release edit' "$LOG" || fail "null draft state was marked"
reset_state
make_published_fixture
o="$(MOCK_PRERELEASE=null MOCK_DIFF_RC=0 run 2>&1)" && fail "null prerelease state accepted"
grep -q 'invalid prerelease state' <<<"$o" || fail "wrong null-prerelease error: $o"
! grep -q '^gh release edit' "$LOG" || fail "null prerelease state was marked"

# A published release with a missing asset is not accepted as idempotent.
reset_state
make_published_fixture
rm -f "$STATE/remote/Notcat-$VERSION-x86_64.apk"
o="$(MOCK_DIFF_RC=0 run 2>&1)" && fail "incomplete published release accepted"
grep -q 'exactly the expected' <<<"$o" || fail "wrong incomplete-release error: $o"
[ ! -e "$STATE/main-pushed" ] || fail "incomplete release pushed main"

# API errors are not treated as a missing release.
reset_state
o="$(MOCK_API_MODE=error run 2>&1)" && fail "API error accepted"
grep -q 'failed to query existing release' <<<"$o" || fail "wrong API error: $o"
! grep -q '^gh release create' "$LOG" || fail "release created after API error"
[ ! -e "$STATE/main-pushed" ] || fail "main pushed after API error"

# A remote-tag query failure is not an absent tag and must not push main.
reset_state
o="$(MOCK_LS_REMOTE_RC=2 run 2>&1)" && fail "remote query error accepted"
grep -q 'failed to query remote tag' <<<"$o" || fail "wrong remote query error: $o"
[ ! -e "$STATE/main-pushed" ] || fail "main pushed after remote query error"
! grep -q '^gh release create' "$LOG" || fail "release created after remote query error"

# An invalid existing draft is rejected before provenance commit or main push.
reset_state
printf 'draft\n' >"$STATE/release"
printf '%s\n' "$OLD_SHA" >"$STATE/target"
printf '%s\n' "$OLD_SHA" >"$STATE/tag"
o="$(MOCK_DIFF_RC=0 run 2>&1)" && fail "invalid draft accepted"
grep -q 'remote tag' <<<"$o" || fail "wrong invalid-draft error: $o"
[ ! -e "$STATE/committed" ] || fail "invalid draft caused a provenance commit"
[ ! -e "$STATE/main-pushed" ] || fail "invalid draft pushed main"

# An untagged draft is likewise refused before any mutation. The planner's
# no-remote-tag regression must allocate a newer revision instead of repeatedly
# sending this same blocked tag back to the publisher.
reset_state
printf 'draft\n' >"$STATE/release"
o="$(MOCK_DIFF_RC=0 run 2>&1)" && fail "untagged draft accepted"
grep -q 'remote tag' <<<"$o" || fail "wrong untagged-draft error: $o"
[ ! -e "$STATE/committed" ] || fail "untagged draft caused a provenance commit"
[ ! -e "$STATE/main-pushed" ] || fail "untagged draft pushed main"
[ ! -e "$STATE/tag-pushed" ] || fail "untagged draft pushed a tag before validation"
! grep -q '^gh release \(create\|upload\|edit\)' "$LOG" \
  || fail "untagged draft mutated the release"

# A newer revision which appears while the build is running must stop the
# publisher before any shared mutation. Operational list failures are equally
# fail-closed and cannot be treated as proof that this tag is newest.
reset_state
printf '2\n' >"$STATE/newer-revision"
o="$(MOCK_DIFF_RC=0 run 2>&1)" && fail "publisher accepted a visible newer revision: $o"
grep -Fq 'newer Notcat revision v0.2.15-android.2' <<<"$o" \
  || fail "wrong visible-newer error: $o"
[ ! -e "$STATE/committed" ] || fail "visible newer revision caused a provenance commit"
[ ! -e "$STATE/main-pushed" ] || fail "visible newer revision pushed main"
[ ! -e "$STATE/tag-pushed" ] || fail "visible newer revision pushed a tag"
! grep -q '^gh release \(create\|upload\|edit\)' "$LOG" \
  || fail "visible newer revision mutated the release"
reset_state
o="$(MOCK_ALL_RELEASES_RC=2 run 2>&1)" && fail "publisher accepted a newest-query failure: $o"
grep -Fq 'failed to list all Notcat releases and drafts' <<<"$o" \
  || fail "wrong newest-query error: $o"
[ ! -e "$STATE/main-pushed" ] || fail "newest-query failure pushed main"
! grep -q '^gh release \(create\|upload\|edit\)' "$LOG" \
  || fail "newest-query failure mutated the release"

# Inject revision 2 after revision 1's upload. The publisher must detect it
# before marker/finalization edits and leave revision 1 as a private draft.
reset_state
o="$(MOCK_RELEASE_RC=1 run 2>&1)" && fail "newer-upload fixture setup: $o"
: >"$LOG"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 MOCK_NEWER_DURING_UPLOAD=1 run 2>&1)" \
  && fail "publisher finalized after a newer upload-time revision: $o"
grep -Fq 'newer Notcat revision v0.2.15-android.2' <<<"$o" \
  || fail "wrong upload-time newer-revision error: $o"
[ "$(cat "$STATE/release")" = draft ] || fail "upload-time newer revision published the older draft"
! grep -q '^gh release edit .*--draft=false' "$LOG" \
  || fail "upload-time newer revision reached finalization"

# Inject revision 2 during revision 1's final publish edit, after the last
# pre-edit check. Post-finalization revalidation must force the older release
# back to draft even though its own assets and markers are otherwise valid.
reset_state
o="$(MOCK_FINAL_EDIT_RC=1 MOCK_FINAL_EDIT_APPLIED=0 run 2>&1)" \
  && fail "newer-final fixture setup: $o"
: >"$LOG"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 MOCK_NEWER_DURING_FINAL=1 run 2>&1)" \
  && fail "publisher accepted a finalization-time newer revision: $o"
grep -Fq 'newer Notcat revision v0.2.15-android.2' <<<"$o" \
  || fail "wrong final-time newer-revision error: $o"
grep -Fq 'returned to draft because a newer revision exists' <<<"$o" \
  || fail "final-time newer revision did not force rollback: $o"
grep -q '^gh release edit .*--draft=true' "$LOG" \
  || fail "final-time newer revision did not attempt rollback"
[ "$(cat "$STATE/release")" = draft ] || fail "final-time newer revision left the older release public"

# The final edit can apply remotely while the client reports failure, skipping
# the forward post-final check. Cleanup must still perform the global check
# before its leave-public shortcut and force the older release back to draft.
reset_state
o="$(MOCK_FINAL_EDIT_RC=1 MOCK_FINAL_EDIT_APPLIED=1 MOCK_NEWER_DURING_FINAL=1 run 2>&1)" \
  && fail "applied-error/newer-race combination was accepted: $o"
grep -Fq 'newer Notcat revision v0.2.15-android.2' <<<"$o" \
  || fail "cleanup missed the applied-error newer revision: $o"
grep -Fq 'returned to draft because a newer revision exists' <<<"$o" \
  || fail "applied-error/newer race did not force rollback: $o"
[ "$(cat "$STATE/release")" = draft ] || fail "applied-error/newer race left the older release public"

# If that cleanup-time global query is uncertain, it must not take either the
# leave-public shortcut or a rollback mutation. The critical ordering warning
# and preserved public state make manual intervention explicit.
reset_state
o="$(MOCK_FINAL_EDIT_RC=1 MOCK_FINAL_EDIT_APPLIED=1 MOCK_ORDERING_ERROR_DURING_FINAL=1 run 2>&1)" \
  && fail "applied-error/ordering-uncertainty combination was accepted: $o"
grep -Fq 'CRITICAL: could not revalidate global revision order' <<<"$o" \
  || fail "cleanup hid global ordering uncertainty: $o"
! grep -Fq 'leaving it published' <<<"$o" \
  || fail "ordering uncertainty took the leave-public shortcut: $o"
! grep -q '^gh release edit .*--draft=true' "$LOG" \
  || fail "ordering uncertainty caused a rollback mutation"
[ "$(cat "$STATE/release")" = published ] || fail "ordering-uncertainty fixture did not preserve public state"

# If create applies and a concurrent publisher finalizes before the client
# error, cleanup starts with no resolved endpoint. A by-tag 404 must not be
# treated as absence when the list/numeric ID can revalidate the public release.
reset_state
o="$(MOCK_REST_TAG_404=1 MOCK_CREATE_PUBLISHED_ERROR=1 run 2>&1)" \
  && fail "applied-create client error was accepted: $o"
grep -Fq 'revalidated after another failure; leaving it published' <<<"$o" \
  || fail "cleanup bypassed numeric revalidation of a valid public release: $o"
[ "$(cat "$STATE/release")" = published ] || fail "valid concurrent release was rolled back"
reset_state
o="$(MOCK_REST_TAG_404=1 MOCK_CREATE_PUBLISHED_ERROR=1 MOCK_NEWER_DURING_CREATE=1 run 2>&1)" \
  && fail "applied-create/newer-race combination was accepted: $o"
grep -Fq 'returned to draft because a newer revision exists' <<<"$o" \
  || fail "cleanup bypassed global ordering after numeric resolution: $o"
[ "$(cat "$STATE/release")" = draft ] || fail "applied-create/newer race left the older release public"
reset_state
o="$(MOCK_REST_TAG_404=1 MOCK_CREATE_PUBLISHED_ERROR=1 MOCK_RESOLVE_DELAY=1 run 2>&1)" \
  && fail "cleanup-delay valid-release case was accepted: $o"
grep -Fq 'revalidated after another failure; leaving it published' <<<"$o" \
  || fail "cleanup accepted transient list absence without revalidation: $o"
[ "$(cat "$STATE/resolve-delayed")" -eq 2 ] || fail "cleanup did not retry the delayed list result"
[ "$(cat "$STATE/release")" = published ] || fail "valid delayed release was rolled back"
reset_state
o="$(MOCK_REST_TAG_404=1 MOCK_CREATE_PUBLISHED_ERROR=1 MOCK_NEWER_DURING_CREATE=1 MOCK_RESOLVE_DELAY=1 run 2>&1)" \
  && fail "cleanup-delay/newer-race combination was accepted: $o"
grep -Fq 'returned to draft because a newer revision exists' <<<"$o" \
  || fail "cleanup-delay/newer race skipped global revalidation: $o"
[ "$(cat "$STATE/resolve-delayed")" -eq 2 ] || fail "cleanup/newer case did not retry the delayed list"
[ "$(cat "$STATE/release")" = draft ] || fail "cleanup-delay/newer race left the older release public"
reset_state
o="$(MOCK_REST_TAG_404=1 MOCK_CREATE_PUBLISHED_ERROR=1 MOCK_RESOLVE_ALWAYS_MISSING=1 run 2>&1)" \
  && fail "persistent cleanup uncertainty was accepted: $o"
grep -Fq 'CRITICAL: could not confirm whether release' <<<"$o" \
  || fail "persistent cleanup uncertainty was hidden: $o"
[ "$(cat "$STATE/resolve-delayed")" -eq 3 ] || fail "cleanup did not bound persistent list retries"
! grep -Fq 'leaving it published' <<<"$o" \
  || fail "persistent uncertainty took the leave-public shortcut: $o"
! grep -q '^gh release edit .*--draft=true' "$LOG" \
  || fail "persistent uncertainty caused a rollback mutation"
[ "$(cat "$STATE/release")" = published ] || fail "persistent-uncertainty fixture did not preserve public state"

# A retry with the provenance lock already committed does not require a diff.
reset_state
o="$(MOCK_DIFF_RC=0 run 2>&1)" || fail "no-op provenance retry: $o"
[ ! -e "$STATE/committed" ] || fail "empty provenance commit attempted"
grep -q 'push --no-force origin HEAD:refs/heads/main' "$LOG" || fail "retry did not push main"

# Create succeeds but an asset upload fails: the draft remains private and a
# retry repairs the same tag instead of skipping or publishing partial assets.
reset_state
o="$(MOCK_RELEASE_RC=1 run 2>&1)" && fail "simulated asset failure accepted"
[ "$(cat "$STATE/release")" = draft ] || fail "failed upload did not leave a draft"
[ ! -f "$STATE/remote/Notcat-$VERSION-x86_64.apk" ] || fail "fixture did not simulate partial upload"
! grep -q '^gh release edit' "$LOG" || fail "partial draft was published"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 MOCK_UPLOAD_RC=1 MOCK_UPLOAD_APPLIED=0 run 2>&1)" && fail "failed repair upload accepted"
[ "$(cat "$STATE/release")" = draft ] || fail "failed repair upload published the draft"
! grep -q '^gh release edit .*--draft=false' "$LOG" || fail "failed repair upload reached finalization"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 run 2>&1)" || fail "draft retry: $o"
[ "$(cat "$STATE/release")" = published ] || fail "draft retry did not publish"
[ -f "$STATE/remote/Notcat-$VERSION-x86_64.apk" ] && [ -f "$STATE/remote/SHA256SUMS" ] \
  || fail "draft retry did not repair all assets"
grep -q '^gh release upload .*--clobber' "$LOG" || fail "draft retry did not clobber/repair assets"
grep -q '^gh release edit .*--draft=false' "$LOG" || fail "draft retry did not finalize"

# Corrupt downloaded bytes fail verification and leave the release draft;
# a clean retry can then repair and finalize it.
reset_state
o="$(MOCK_CORRUPT_DOWNLOAD=1 run 2>&1)" && fail "corrupt downloaded APK accepted"
grep -q 'checksums do not match' <<<"$o" || fail "wrong corrupt-download error: $o"
[ "$(cat "$STATE/release")" = draft ] || fail "corrupt download was published"
! grep -q '^gh release edit .*--draft=false' "$LOG" || fail "corrupt download reached finalization"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 run 2>&1)" || fail "corrupt-download retry: $o"
[ "$(cat "$STATE/release")" = published ] || fail "corrupt-download retry did not publish"

# GitHub's own digest must agree with the downloaded bytes, not just the
# SHA256SUMS file supplied beside them.
reset_state
o="$(MOCK_DIGEST_BAD=1 run 2>&1)" && fail "mismatched GitHub digest accepted"
grep -q 'GitHub digest does not match' <<<"$o" || fail "wrong digest-mismatch error: $o"
[ "$(cat "$STATE/release")" = draft ] || fail "digest mismatch was published"
! grep -q '^gh release edit .*--draft=false' "$LOG" || fail "digest mismatch reached finalization"

# Another publisher can finalize while this publisher is uploading. A valid
# concurrent release is accepted only through its existing markers; a corrupted
# one is returned to draft instead of being blessed or left public.
reset_state
o="$(MOCK_RELEASE_RC=1 run 2>&1)" && fail "race fixture setup failed"
: >"$LOG"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 MOCK_PUBLISH_DURING_UPLOAD=1 MOCK_RACE_VALID=1 run 2>&1)" \
  || fail "valid concurrent publication: $o"
grep -q 'published concurrently and verifies' <<<"$o" || fail "valid race took wrong path: $o"
[ "$(cat "$STATE/release")" = published ] || fail "valid concurrent release was rolled back"
! grep -q '^gh release edit .*--draft=\(true\|false\)' "$LOG" || fail "valid race mutated release state"

# A later operational error must not roll back that valid concurrent release.
reset_state
o="$(MOCK_RELEASE_RC=1 run 2>&1)" && fail "valid race/error fixture setup failed"
: >"$LOG"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 MOCK_PUBLISH_DURING_UPLOAD=1 MOCK_RACE_VALID=1 MOCK_DOWNLOAD_RC=1 run 2>&1)" \
  && fail "operational error after valid concurrent publication accepted"
grep -q 'revalidated after another failure; leaving it published' <<<"$o" \
  || fail "valid concurrent release was not revalidated after error: $o"
[ "$(cat "$STATE/release")" = published ] || fail "valid concurrent release was rolled back after error"
! grep -q '^gh release edit .*--draft=true' "$LOG" || fail "valid concurrent release received a rollback edit"

reset_state
o="$(MOCK_RELEASE_RC=1 run 2>&1)" && fail "invalid race fixture setup failed"
: >"$LOG"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 MOCK_PUBLISH_DURING_UPLOAD=1 MOCK_RACE_VALID=0 run 2>&1)" \
  && fail "corrupted concurrent publication accepted"
grep -q 'returned to draft after verification failure' <<<"$o" || fail "corrupted race was not rolled back: $o"
[ "$(cat "$STATE/release")" = draft ] || fail "corrupted concurrent release remained public"

# Finalization failure before GitHub applies it leaves a resumable draft.
reset_state
o="$(MOCK_FINAL_EDIT_RC=1 MOCK_FINAL_EDIT_APPLIED=0 run 2>&1)" && fail "unapplied final edit failure accepted"
[ "$(cat "$STATE/release")" = draft ] || fail "unapplied final edit published the draft"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 run 2>&1)" || fail "unapplied final-edit retry: $o"
[ "$(cat "$STATE/release")" = published ] || fail "unapplied final-edit retry did not publish"
[ "$(grep -c '^gh release create' "$LOG")" -eq 1 ] || fail "final-edit retry created a duplicate release"

# If GitHub applies finalization but the client reports failure, cleanup
# revalidates the current target/assets/markers and leaves a valid release public.
reset_state
o="$(MOCK_FINAL_EDIT_RC=1 MOCK_FINAL_EDIT_APPLIED=1 run 2>&1)" && fail "applied final edit failure accepted"
grep -q 'revalidated after another failure; leaving it published' <<<"$o" || fail "valid applied release was not revalidated: $o"
[ "$(cat "$STATE/release")" = published ] || fail "valid applied release was rolled back"
: >"$LOG"
o="$(PORT_SHA="$PROVENANCE_SHA" MOCK_DIFF_RC=0 run 2>&1)" || fail "applied final-edit retry: $o"
grep -q 'already exists and verifies' <<<"$o" || fail "applied final-edit retry did not verify existing release: $o"
! grep -q '^gh release create' "$LOG" || fail "applied final-edit retry created a duplicate"
! grep -q '^gh release upload' "$LOG" || fail "applied final-edit retry uploaded duplicates"
! grep -q '^gh release edit' "$LOG" || fail "applied final-edit retry mutated a valid release"

# Asset mutation during finalization is detected by the post-publish download,
# and the compensating action makes the corrupted release private again.
reset_state
o="$(MOCK_MUTATE_FINAL=1 run 2>&1)" && fail "post-finalization asset mutation accepted: $o"
grep -q 'checksums do not match\|GitHub digest does not match' <<<"$o" \
  || fail "wrong post-finalization mutation error: $o"
grep -q 'returned to draft after verification failure' <<<"$o" || fail "rollback did not run: $o"
[ "$(cat "$STATE/release")" = draft ] || fail "corrupted release remained public"
grep -q '^gh release edit .*--draft=true' "$LOG" || fail "rollback edit was not attempted"

# Replacement between the downloaded-digest snapshot and the notes read must
# not inherit the old marker. The repeated current snapshot detects it.
reset_state
o="$(MOCK_MUTATE_BEFORE_MARKER=1 run 2>&1)" && fail "mutation between digest and body reads accepted: $o"
grep -q 'assets for .* changed during verification' <<<"$o" || fail "digest/body interleaving was not detected: $o"
grep -q 'returned to draft after verification failure' <<<"$o" || fail "digest/body interleaving was not rolled back: $o"
[ "$(cat "$STATE/release")" = draft ] || fail "digest/body interleaving left new bytes public"

# A rollback transport failure is explicit and can never be mistaken for success.
reset_state
o="$(MOCK_MUTATE_FINAL=1 MOCK_ROLLBACK_RC=1 MOCK_ROLLBACK_APPLIED=0 run 2>&1)" && fail "failed rollback accepted"
grep -q 'CRITICAL: release .*may remain public' <<<"$o" || fail "rollback failure was hidden: $o"
[ "$(cat "$STATE/release")" = published ] || fail "fixture did not model failed rollback"

# Operational Git/grep failures are uncertainty, not proof of corruption. They
# must produce a critical warning without a rollback mutation.
reset_state
o="$(MOCK_NAMED_TARGET=1 MOCK_CHECK_REF_PUBLISHED_RC=2 run 2>&1)" && fail "operational Git failure triggered acceptance"
grep -q 'CRITICAL: release .*may remain public' <<<"$o" || fail "operational Git failure did not report uncertainty: $o"
[ "$(cat "$STATE/release")" = published ] || fail "operational Git failure rolled back a valid release"
! grep -q '^gh release edit .*--draft=true' "$LOG" || fail "operational Git failure caused rollback"

reset_state
o="$(MOCK_GREP_PUBLISHED_RC=2 run 2>&1)" && fail "operational grep failure triggered acceptance"
grep -q 'CRITICAL: release .*may remain public' <<<"$o" || fail "operational grep failure did not report uncertainty: $o"
[ "$(cat "$STATE/release")" = published ] || fail "operational grep failure rolled back a valid release"
! grep -q '^gh release edit .*--draft=true' "$LOG" || fail "operational grep failure caused rollback"

# Manual tag mode verifies the existing tag and never pushes main.
reset_state
printf '%s\n' "$PORT_SHA" >"$STATE/tag"
o="$(MODE=tag MOCK_DIFF_RC=0 run 2>&1)" || fail "tag mode: $o"
grep -qx -- '--verify-tag' "$STATE/release-args" || fail "tag mode did not verify tag"
[ ! -e "$STATE/main-pushed" ] || fail "tag mode pushed main"
[ ! -e "$STATE/tag-pushed" ] || fail "tag mode pushed a replacement tag"
[ ! -e "$STATE/committed" ] || fail "tag mode committed provenance"

# A mismatched remote tag fails before any main push or release.
reset_state
printf '%s\n' "$OLD_SHA" >"$STATE/tag"
o="$(run 2>&1)" && fail "mismatched tag accepted"
grep -q 'remote tag' <<<"$o" || fail "wrong tag mismatch error: $o"
[ ! -e "$STATE/main-pushed" ] || fail "mismatched tag pushed main"
! grep -q '^gh release create' "$LOG" || fail "mismatched tag published"

# Signing and manifest checks still fail closed before publication.
reset_state
o="$(MOCK_BAD_CERT="$BAD_CERT" run 2>&1)" && fail "mismatched cert accepted"
grep -q 'certificate' <<<"$o" || fail "cert error: $o"
! grep -q '^gh release create' "$LOG" || fail "gh release called after bad cert"
reset_state
o="$(BAD_VERSION_CODE=16777744 run 2>&1)" && fail "wrong versionCode accepted"
grep -q 'unexpected package/version' <<<"$o" || fail "version error: $o"
! grep -q '^gh ' "$LOG" || fail "gh called after bad versionCode"
reset_state
printf 'UPSTREAM_COMMIT=%s\nCONCAT_VERSION=0.2.12\nANDROID_MIN_SDK=26\nANDROID_COMPILE_SDK=35\nANDROID_BUILD_TOOLS=35.0.0\n' "$OLD_SHA" >"$t/port/upstream.lock"
o="$(run 2>&1)" && fail "stale lock accepted"
grep -q 'UPSTREAM_COMMIT does not match UPSTREAM_SHA' <<<"$o" || fail "stale error: $o"
! grep -q '^gh ' "$LOG" || fail "gh called with stale lock"
reset_state
printf 'UPSTREAM_COMMIT=%s\nCONCAT_VERSION=0.2.12\nANDROID_MIN_SDK=26\nANDROID_COMPILE_SDK=35\nANDROID_BUILD_TOOLS=35.0.0\n' "$UPSTREAM_SHA" >"$t/port/upstream.lock"
o="$(run 2>&1)" && fail "wrong CONCAT_VERSION accepted"
grep -q 'CONCAT_VERSION does not match VERSION' <<<"$o" || fail "wrong version error: $o"
! grep -q '^gh ' "$LOG" || fail "gh called with wrong CONCAT_VERSION"

reject_before_release() {
  local name="$1" pattern="$2" assignment="$3"
  reset_state
  o="$(export "$assignment"; run 2>&1)" && fail "$name accepted"
  grep -Fq "$pattern" <<<"$o" || fail "$name had wrong error: $o"
  ! grep -q '^gh release \(create\|upload\|edit\)' "$LOG" || fail "$name reached a release mutation"
}
reject_before_release 'wrong compile SDK' 'compileSdkVersion must be 35' BAD_COMPILE_SDK=34
reject_before_release 'wrong min SDK' 'minSdkVersion must be 26' BAD_MIN_SDK=25
reject_before_release 'wrong target SDK' 'targetSdkVersion must be 35' BAD_TARGET_SDK=34
reject_before_release 'wrong package' 'unexpected package/version' BAD_PACKAGE=org.example.other
reject_before_release 'wrong label' 'application-label must be Notcat' BAD_LABEL=Other
reject_before_release 'wrong launcher' 'launcher is not android.app.NativeActivity' BAD_LAUNCHER=other.Activity
reject_before_release 'multiple launchers' 'expected exactly one launcher' EXTRA_LAUNCHER=1
reject_before_release 'invalid native payload' 'native payload verification failed' MOCK_NATIVE_PAYLOAD_FAIL=1

echo PASS
