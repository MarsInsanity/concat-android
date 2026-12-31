#!/usr/bin/env bash
# Inspect a built APK: hash, native ABIs, signature, manifest and embedded libraries.
set -euo pipefail

# shellcheck source=android-common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/android-common.sh"
# shellcheck source=native-payload-check.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/native-payload-check.sh"

apk="${1:?usage: scripts/verify-apk.sh path/to/app.apk}"
[ -f "$apk" ] || die "no APK at $apk"
apksigner="$ANDROID_HOME/build-tools/$ANDROID_BUILD_TOOLS/apksigner"
aapt2="$ANDROID_HOME/build-tools/$ANDROID_BUILD_TOOLS/aapt2"
[ -x "$apksigner" ] || die "apksigner not found at $apksigner"
[ -x "$aapt2" ] || die "aapt2 not found at $aapt2"
[[ "$CONCAT_VERSION" =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] \
  || die "port/upstream.lock has an invalid CONCAT_VERSION"
major="${BASH_REMATCH[1]}"; minor="${BASH_REMATCH[2]}"; patch="${BASH_REMATCH[3]}"
for n in "$major" "$minor" "$patch"; do (( 10#$n <= 255 )) || die "CONCAT_VERSION component out of range: $n"; done
version_code=$((16777216 + 10#$major * 65536 + 10#$minor * 256 + 10#$patch))
# Local/CI builds use the checked-in development key. Release verification can
# override this with the private signer's SIGNER_SHA256 environment value.
expected_signer="${SIGNER_SHA256:-3f6c4c8dd9caa7f6495fe07e8d0e06f044fcda6a211c5aa3f5845734eec3bcf4}"
[[ "$expected_signer" =~ ^[0-9a-f]{64}$ ]] || die "SIGNER_SHA256 must be 64 lowercase hex characters"

echo "=== APK ==="
sha256_file "$apk"
ls -lh "$apk"

echo "=== Native libraries ==="
native="$(unzip -Z1 "$apk")" || die "could not list APK contents"
grep -q '^lib/.*\.so$' <<<"$native" || die "APK contains no native shared libraries"
printf '%s\n' "$native" | grep '^lib/'

echo "=== Signature ==="
if ! signature="$("$apksigner" verify --verbose --print-certs "$apk" 2>&1)"; then
  printf '%s\n' "$signature" >&2
  die "APK signature verification failed"
fi
grep -Fxq 'Verifies' <<<"$signature" || die "APK does not report a successful verification"
grep -Eq '^Verified using v2 scheme.*: true$' <<<"$signature" \
  || die "APK lacks a valid v2 signature"
grep -Eq '^Verified using v3 scheme.*: true$' <<<"$signature" \
  || die "APK lacks a valid v3 signature"
[ "$(grep -E '^Signer #[0-9]+ certificate SHA-256 digest: ' <<<"$signature" || true)" = \
  "Signer #1 certificate SHA-256 digest: $expected_signer" ] \
  || die "APK signer certificate is not the expected release/development signer"
printf '%s\n' "$signature" | grep -E '^(Verifies|Verified using v[123](\.1)? scheme|Signer #1 certificate (DN|SHA-256 digest))'

echo "=== Manifest ==="
if ! manifest="$("$aapt2" dump badging "$apk" 2>&1)"; then
  printf '%s\n' "$manifest" >&2
  die "could not read APK manifest"
fi
for required in 'package:' 'launchable-activity:' 'native-code:'; do
  grep -Fq "$required" <<<"$manifest" || die "manifest output is missing: $required"
done
[ "$(grep -c '^package: ' <<<"$manifest")" -eq 1 ] || die "manifest must contain exactly one package line"
grep -Fq "package: name='com.marsinsanity.notcat' versionCode='$version_code' versionName='$CONCAT_VERSION'" <<<"$manifest" \
  || die "APK package, versionCode, or versionName does not match the pinned Notcat release"
grep -Fq "compileSdkVersion='$ANDROID_COMPILE_SDK'" <<<"$manifest" \
  || die "APK compileSdkVersion does not match $ANDROID_COMPILE_SDK"
grep -Eq "^minSdkVersion:'$ANDROID_MIN_SDK'$" <<<"$manifest" \
  || die "APK minSdkVersion does not match $ANDROID_MIN_SDK"
grep -Eq "^targetSdkVersion:'$ANDROID_COMPILE_SDK'$" <<<"$manifest" \
  || die "APK targetSdkVersion does not match $ANDROID_COMPILE_SDK"
[ "$(grep -c '^application-label:' <<<"$manifest")" -eq 1 ] \
  || die "manifest must contain exactly one application label"
grep -Fxq "application-label:'Notcat'" <<<"$manifest" \
  || die "APK application label is not Notcat"
[ "$(grep -c '^launchable-activity:' <<<"$manifest")" -eq 1 ] \
  || die "APK must declare exactly one launcher activity"
grep -Fq "launchable-activity: name='android.app.NativeActivity'" <<<"$manifest" \
  || die "APK launcher is not the native Slint activity"
[ "$(grep -c '^native-code:' <<<"$manifest")" -eq 1 ] \
  || die "APK must declare exactly one native ABI"
abi="$(sed -n "s/^native-code: '\([^']*\)'$/\1/p" <<<"$manifest")"
case "$abi" in arm64-v8a|x86_64) ;; *) die "APK declares an unsupported native ABI: $abi" ;; esac
verify_native_payload_apk "$apk" "$abi" || die "native payload verification failed"
echo "Native payload, desktop Slint markers, exports, ELF machines, and dependencies verified for $abi"
printf '%s\n' "$manifest" | grep -E '^(package:|minSdkVersion|sdkVersion|targetSdkVersion|application-label:|launchable-activity:|native-code:)'
