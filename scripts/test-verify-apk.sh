#!/usr/bin/env bash
# Offline manifest/signature/integration tests for verify-apk.sh.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$t"' EXIT
mkdir -p "$t/scripts" "$t/port" "$t/bin" "$t/sdk/build-tools/35.0.0"
cp "$root/scripts/verify-apk.sh" "$root/scripts/android-common.sh" "$t/scripts/"
cp "$root/port/upstream.lock" "$t/port/"
cat >"$t/scripts/native-payload-check.sh" <<'EOF'
verify_native_payload_apk() { [ "${MOCK_NATIVE_PAYLOAD_FAIL:-0}" -eq 0 ]; }
EOF
printf 'fake apk\n' >"$t/fake.apk"
dev_signer=3f6c4c8dd9caa7f6495fe07e8d0e06f044fcda6a211c5aa3f5845734eec3bcf4
bad_signer="$(printf 'e%.0s' {1..64})"

cat >"$t/bin/unzip" <<'EOF'
#!/usr/bin/env bash
[ "$1" = '-Z1' ] || exit 1
printf 'lib/arm64-v8a/libconcat_android.so\n'
EOF
cat >"$t/sdk/build-tools/35.0.0/apksigner" <<'EOF'
#!/usr/bin/env bash
[ "$1" = verify ] || exit 1
printf 'Verifies\n'
printf 'Verified using v2 scheme (APK Signature Scheme v2): %s\n' "${MOCK_V2:-true}"
printf 'Verified using v3 scheme (APK Signature Scheme v3): %s\n' "${MOCK_V3:-true}"
printf 'Signer #1 certificate SHA-256 digest: %s\n' "${MOCK_SIGNER:-$EXPECTED_DEV_SIGNER}"
[ "${EXTRA_SIGNER:-0}" -eq 0 ] || printf 'Signer #2 certificate SHA-256 digest: %s\n' "$EXPECTED_DEV_SIGNER"
EOF
cat >"$t/sdk/build-tools/35.0.0/aapt2" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2" = 'dump badging' ] || exit 1
IFS=. read -r ma mi pa <<<"$VERSION"
vc="${BAD_VERSION_CODE:-$((16777216 + 10#$ma * 65536 + 10#$mi * 256 + 10#$pa))}"
name="${BAD_VERSION_NAME:-$VERSION}"
pkg="${BAD_PACKAGE:-com.marsinsanity.notcat}"
compile="${BAD_COMPILE_SDK:-$ANDROID_COMPILE_SDK}"
min="${BAD_MIN_SDK:-$ANDROID_MIN_SDK}"
target="${BAD_TARGET_SDK:-$ANDROID_COMPILE_SDK}"
label="${BAD_LABEL:-Notcat}"
launcher="${BAD_LAUNCHER:-android.app.NativeActivity}"
abi="${BAD_ABI:-arm64-v8a}"
printf "package: name='%s' versionCode='%s' versionName='%s' compileSdkVersion='%s'\n" "$pkg" "$vc" "$name" "$compile"
printf "minSdkVersion:'%s'\ntargetSdkVersion:'%s'\napplication-label:'%s'\n" "$min" "$target" "$label"
printf "launchable-activity: name='%s'  label='' icon=''\nnative-code: '%s'\n" "$launcher" "$abi"
[ "${EXTRA_LAUNCHER:-0}" -eq 0 ] || printf "launchable-activity: name='extra.Activity'\n"
[ "${EXTRA_ABI:-0}" -eq 0 ] || printf "native-code: 'x86_64'\n"
EOF
chmod +x "$t/bin/unzip" "$t/sdk/build-tools/35.0.0/apksigner" "$t/sdk/build-tools/35.0.0/aapt2"

run() {
  env PATH="$t/bin:$PATH" ANDROID_HOME="$t/sdk" CONCAT_SKIP_NDK_CHECK=1 \
    SIGNER_SHA256="$dev_signer" EXPECTED_DEV_SIGNER="$dev_signer" \
    VERSION=0.2.15 ANDROID_MIN_SDK=26 ANDROID_COMPILE_SDK=35 \
    MOCK_V2="${MOCK_V2:-true}" MOCK_V3="${MOCK_V3:-true}" MOCK_SIGNER="${MOCK_SIGNER:-$dev_signer}" \
    EXTRA_SIGNER="${EXTRA_SIGNER:-0}" BAD_VERSION_CODE="${BAD_VERSION_CODE:-}" \
    BAD_VERSION_NAME="${BAD_VERSION_NAME:-}" BAD_PACKAGE="${BAD_PACKAGE:-}" \
    BAD_COMPILE_SDK="${BAD_COMPILE_SDK:-}" BAD_MIN_SDK="${BAD_MIN_SDK:-}" \
    BAD_TARGET_SDK="${BAD_TARGET_SDK:-}" BAD_LABEL="${BAD_LABEL:-}" \
    BAD_LAUNCHER="${BAD_LAUNCHER:-}" BAD_ABI="${BAD_ABI:-}" \
    EXTRA_LAUNCHER="${EXTRA_LAUNCHER:-0}" EXTRA_ABI="${EXTRA_ABI:-0}" \
    MOCK_NATIVE_PAYLOAD_FAIL="${MOCK_NATIVE_PAYLOAD_FAIL:-0}" \
    bash "$t/scripts/verify-apk.sh" "$t/fake.apk" 2>&1
}
fail() { echo "FAIL: $*" >&2; exit 1; }
expect_pass() {
  local o
  o="$(run)" || fail "valid fixture rejected: $o"
  grep -Fq 'Native payload, desktop Slint markers' <<<"$o" || fail "payload gate did not run: $o"
}
expect_fail() {
  local name="$1" pattern="$2" assignment="$3" o
  o="$(export "$assignment"; run)" && fail "$name unexpectedly passed"
  grep -Fq "$pattern" <<<"$o" || fail "$name had wrong error: $o"
}

expect_pass
expect_fail 'wrong package' 'package, versionCode, or versionName' BAD_PACKAGE=org.example.other
expect_fail 'wrong versionCode' 'package, versionCode, or versionName' BAD_VERSION_CODE=16777744
expect_fail 'wrong versionName' 'package, versionCode, or versionName' BAD_VERSION_NAME=0.2.14
expect_fail 'wrong compile SDK' 'compileSdkVersion does not match 35' BAD_COMPILE_SDK=34
expect_fail 'wrong min SDK' 'minSdkVersion does not match 26' BAD_MIN_SDK=25
expect_fail 'wrong target SDK' 'targetSdkVersion does not match 35' BAD_TARGET_SDK=34
expect_fail 'wrong label' 'application label is not Notcat' BAD_LABEL=Other
expect_fail 'wrong launcher' 'launcher is not the native Slint activity' BAD_LAUNCHER=other.Activity
expect_fail 'multiple launchers' 'exactly one launcher activity' EXTRA_LAUNCHER=1
expect_fail 'multiple ABIs' 'exactly one native ABI' EXTRA_ABI=1
expect_fail 'wrong ABI' 'unsupported native ABI' BAD_ABI=armeabi-v7a
expect_fail 'wrong signer' 'not the expected release/development signer' MOCK_SIGNER="$bad_signer"
expect_fail 'multiple signers' 'not the expected release/development signer' EXTRA_SIGNER=1
expect_fail 'missing v2 signature' 'lacks a valid v2 signature' MOCK_V2=false
expect_fail 'missing v3 signature' 'lacks a valid v3 signature' MOCK_V3=false
expect_fail 'native payload integration' 'native payload verification failed' MOCK_NATIVE_PAYLOAD_FAIL=1

echo PASS
