#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)" || exit 1; trap 'rm -rf -- "$t"' EXIT
unset -f git gh apksigner aapt2 2>/dev/null || true
mkdir -p "$t/scripts" "$t/dist" "$t/sdk/build-tools/35.0.0" "$t/bin" "$t/port" "$t/rt"
cp "$root/scripts/publish-android.sh" "$t/scripts/"
export ANDROID_HOME="$t/sdk" RUNNER_TEMP="$t/rt" GH_REPO=o/r GH_TOKEN=fake MODE=upstream
export VERSION=0.2.15
export TAG="v$VERSION-android.1"
PORT_SHA="$(printf 'a%.0s' {1..40})"; UPSTREAM_SHA="$(printf 'b%.0s' {1..40})"; OLD_SHA="$(printf 'd%.0s' {1..40})"
SIGNER_SHA256="$(printf 'c%.0s' {1..64})"; BAD_CERT="$(printf 'e%.0s' {1..64})"
export PORT_SHA UPSTREAM_SHA SIGNER_SHA256 KEYSTORE_B64=ZmFrZQ== KEYSTORE_PASSWORD=x
export LOG="$t/calls" CAP="$t/checksums"
cat >"$t/sdk/build-tools/35.0.0/aapt2" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = "dump badging" ] || exit 1
IFS=. read -r ma mi pa <<<"$VERSION"; abi=arm64-v8a; [[ "$3" == *x86_64* ]] && abi=x86_64
vc="${BAD_VERSION_CODE:-$((16777216 + 10#$ma * 65536 + 10#$mi * 256 + 10#$pa))}"
printf "package: name='com.marsinsanity.notcat' versionCode='%s' versionName='%s'\napplication-label:'Notcat'\nnative-code: '%s'\n" "$vc" "$VERSION" "$abi"
EOF
cat >"$t/sdk/build-tools/35.0.0/apksigner" <<'EOF'
#!/usr/bin/env bash
case "$1" in
sign) cp "${@: -1}" "${@: -2:1}" ;;
verify) if [[ " $* " == *" --print-certs "* ]]; then printf 'Signer #1 certificate SHA-256 digest: %s\n' "${BAD_CERT:-$SIGNER_SHA256}"; fi ;;
*) exit 1 ;;
esac
EOF
cat >"$t/bin/gh" <<'EOF'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >>"$LOG"
[ "$1 $2" = "release create" ] || exit 1
for a in "$@"; do case "$a" in */SHA256SUMS) cp "$a" "$CAP";; esac; done
EOF
cat >"$t/bin/git" <<'EOF'
#!/usr/bin/env bash
printf 'git %s\n' "$*" >>"$LOG"
case "$*" in
*"rev-parse HEAD"*) printf '%s\n' "$PORT_SHA" ;;
*"ls-remote"*) printf '%s\trefs/tags/%s\n' "$PORT_SHA" "$TAG" ;;
*"--only -- port/upstream.lock"*|*"push --no-force origin HEAD:refs/tags/$TAG"*) : ;;
*) exit 1 ;;
esac
EOF
chmod +x "$t/sdk/build-tools/35.0.0/aapt2" "$t/sdk/build-tools/35.0.0/apksigner" "$t/bin/gh" "$t/bin/git"
for p in "$t/dist/Notcat-$VERSION-arm64-v8a.apk" "$t/dist/Notcat-$VERSION-x86_64.apk"; do python3 -c 'import sys,zipfile; z=zipfile.ZipFile(sys.argv[1],"w"); z.writestr("AndroidManifest.xml","x"); z.close()' "$p"; done
printf 'UPSTREAM_COMMIT=%s\nCONCAT_VERSION=%s\n' "$UPSTREAM_SHA" "$VERSION" >"$t/port/upstream.lock"
fail() { echo "FAIL: $*" >&2; exit 1; }
run() { env -u 'BASH_FUNC_git%%' -u 'BASH_FUNC_gh%%' -u 'BASH_FUNC_apksigner%%' -u 'BASH_FUNC_aapt2%%' PATH="$t/bin:$PATH" "$@" bash "$t/scripts/publish-android.sh"; }
: >"$LOG"; o="$(run 2>&1)" || fail "success: $o"
grep -q '^gh release create .*--verify-tag' "$LOG" || fail "missing verified gh release create"
grep -q -- '--only -- port/upstream.lock' "$LOG" || fail "missing lock commit"
grep -q "push --no-force origin HEAD:refs/tags/$TAG" "$LOG" || fail "missing tag-only push"
grep -q 'ls-remote origin refs/tags/' "$LOG" || fail "missing ls-remote check"
[ -s "$CAP" ] && [ "$(wc -l < "$CAP")" -eq 2 ] || fail "checksums not generated"
: >"$LOG"; o="$(run BAD_CERT="$BAD_CERT" 2>&1)" && fail "mismatched cert accepted"
grep -q 'certificate' <<<"$o" || fail "cert error: $o"; ! grep -q '^gh ' "$LOG" || fail "gh called after bad cert"
: >"$LOG"; o="$(run BAD_VERSION_CODE=16777744 2>&1)" && fail "wrong versionCode accepted"
grep -q 'unexpected package/version' <<<"$o" || fail "version error: $o"; ! grep -q '^gh ' "$LOG" || fail "gh called after bad versionCode"
: >"$LOG"; printf 'UPSTREAM_COMMIT=%s\nCONCAT_VERSION=0.2.12\n' "$OLD_SHA" >"$t/port/upstream.lock"; o="$(run 2>&1)" && fail "stale lock accepted"
grep -q 'port/upstream.lock' <<<"$o" || fail "stale error: $o"; ! grep -q '^gh ' "$LOG" || fail "gh called with stale lock"
echo PASS
