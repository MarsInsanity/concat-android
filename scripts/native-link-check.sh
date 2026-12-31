# Compatibility entry point for older callers. The former APK-wide symbol pool
# could resolve one ELF using an unrelated library; all callers now share the
# per-ELF transitive-closure implementation instead.
# shellcheck source=native-payload-check.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/native-payload-check.sh"

verify_native_links_apk() {
  [ "$#" -ge 1 ] && [ "$#" -le 2 ] || {
    echo 'error: verify_native_links_apk requires an APK and optional ABI' >&2
    return 1
  }
  verify_native_payload_apk "$@"
}
