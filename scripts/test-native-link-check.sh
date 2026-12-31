#!/usr/bin/env bash
# Contract test for the compatibility entry point. Binary/dependency behavior
# is tested exhaustively in test-native-payload-check.sh and against real APKs.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=native-link-check.sh
source "$root/scripts/native-link-check.sh"

verify_native_payload_apk() {
  printf 'argc=%s\n' "$#"
  printf 'arg1=%s\n' "${1:-}"
  printf 'arg2=%s\n' "${2:-}"
  return "${MOCK_PAYLOAD_RC:-0}"
}
fail() { echo "FAIL: $*" >&2; exit 1; }

o="$(verify_native_links_apk fake.apk arm64-v8a)" || fail "valid wrapper call failed: $o"
grep -Fxq 'argc=2' <<<"$o" || fail "arguments were not forwarded: $o"
grep -Fxq 'arg1=fake.apk' <<<"$o" || fail "APK was not forwarded: $o"
grep -Fxq 'arg2=arm64-v8a' <<<"$o" || fail "ABI was not forwarded: $o"
o="$(verify_native_links_apk fake.apk)" || fail "optional ABI call failed: $o"
grep -Fxq 'argc=1' <<<"$o" || fail "optional ABI was not preserved: $o"
if o="$(MOCK_PAYLOAD_RC=1 verify_native_links_apk fake.apk 2>&1)"; then
  fail 'payload failure was hidden by the wrapper'
fi
if o="$(verify_native_links_apk 2>&1)"; then
  fail 'missing APK was accepted'
fi
grep -Fq 'requires an APK' <<<"$o" || fail "wrong argument error: $o"

echo PASS
