#!/usr/bin/env bash
# Inspect a built APK: hash, native ABIs, signature, manifest and embedded libraries.
set -euo pipefail

# shellcheck source=android-common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/android-common.sh"

apk="${1:?usage: scripts/verify-apk.sh path/to/app.apk}"
[ -f "$apk" ] || die "no APK at $apk"
apksigner="$ANDROID_HOME/build-tools/$ANDROID_BUILD_TOOLS/apksigner"
aapt2="$ANDROID_HOME/build-tools/$ANDROID_BUILD_TOOLS/aapt2"
[ -x "$apksigner" ] || die "apksigner not found at $apksigner"
[ -x "$aapt2" ] || die "aapt2 not found at $aapt2"

echo "=== APK ==="
sha256_file "$apk"
ls -lh "$apk"

echo "=== Native libraries ==="
unzip -Z1 "$apk" | grep '^lib/' || true
unzip -v "$apk" | grep -E 'libconcat_android|libonnxruntime|libc\+\+_shared' || true

echo "=== Signature ==="
"$apksigner" verify --verbose --print-certs "$apk" 2>&1 \
  | grep -E '^(Verifies|Verified using v[123](\.1)? scheme|Signer #1 certificate (DN|SHA-256 digest))' || true

echo "=== Manifest ==="
"$aapt2" dump badging "$apk" 2>/dev/null \
  | grep -E '^(package:|minSdkVersion|sdkVersion|targetSdkVersion|application-label:|launchable-activity:|native-code:)' || true
