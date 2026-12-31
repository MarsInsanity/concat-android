#!/usr/bin/env bash
# Run the historical upstream Android smoke script against an emulator or phone.
set -euo pipefail

# shellcheck source=android-common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/android-common.sh"

usage() {
  cat <<'EOF'
usage: scripts/smoke-test.sh [--export] [--no-install] [--wait SECONDS] [APK]

Without --export: installs the APK unless --no-install is given, launches it, and checks that the native
window stays in front without fatal log lines.

With --export: also pushes upstream's picture-starts-late.mov fixture as
smoke-export.mov, lets the smoke build import it, export a 1080p H.264 MP4,
and exits. Requires an x86_64 APK built with --smoke.

Default APK: dist/Notcat-<version>-x86_64-smoke.apk
--no-install launches the already installed package without replacing its data.
Requires an adb-visible device and an existing upstream checkout (.cache/upstream).
EOF
}

do_export=0
no_install=0
wait_secs=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --export) do_export=1; shift ;;
    --no-install) no_install=1; shift ;;
    --wait)
      [ "$#" -ge 2 ] || die "--wait needs a value"
      wait_secs="$2"
      shift 2
      ;;
    -h|--help) usage; exit 0 ;;
    --*) usage >&2; die "unknown option: $1" ;;
    *) break ;;
  esac
done

apk="${1:-$PORT_ROOT/dist/Notcat-${CONCAT_VERSION}-x86_64-smoke.apk}"
[ -f "$apk" ] || die "no APK at $apk; build with: scripts/build-android.sh --target x86_64 --smoke"
apk="$(cd "$(dirname "$apk")" && pwd)/$(basename "$apk")"
[ -d "$UPSTREAM_DIR/src" ] || die "no upstream checkout at $UPSTREAM_DIR; run scripts/fetch-upstream.sh"
command -v adb >/dev/null 2>&1 || die "adb not found; install Android platform-tools"

args=(scripts/ci/smoke-android.sh --package com.marsinsanity.notcat --out "$PORT_ROOT/.cache/smoke-x86_64")
if [ "$no_install" -eq 1 ]; then
  args+=(--no-install)
fi
if [ "$do_export" -eq 1 ]; then
  args+=(--export "$UPSTREAM_DIR/src/crates/concat-media/fixtures/picture-starts-late.mov" --wait "${wait_secs:-360}")
else
  args+=(--wait "${wait_secs:-150}")
fi
cd "$UPSTREAM_DIR"
exec bash "${args[@]}" "$apk"
