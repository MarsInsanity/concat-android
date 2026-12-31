#!/usr/bin/env bash
# Shared paths and toolchain environment for the Concat Android port.
# Source this file from the other scripts; do not execute it directly.

PORT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "$PORT_ROOT/port/upstream.lock"

PORT_CACHE="${CONCAT_PORT_CACHE:-$PORT_ROOT/.cache}"
UPSTREAM_DIR="${CONCAT_UPSTREAM_DIR:-$PORT_CACHE/upstream}"
CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PORT_CACHE/target}"
export CARGO_TARGET_DIR

export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  ANDROID_NDK_HOME="$ANDROID_HOME/ndk/$ANDROID_NDK_VERSION"
fi
if [ "${CONCAT_SKIP_NDK_CHECK:-0}" != 1 ] && [ ! -d "${ANDROID_NDK_HOME:-}" ]; then
  echo "error: pinned Android NDK $ANDROID_NDK_VERSION was not found at ${ANDROID_NDK_HOME:-}. Install that exact version or set ANDROID_NDK_HOME explicitly; other installed NDKs are not substitutes." >&2
  exit 1
fi
export ANDROID_NDK_HOME
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
export ANDROID_NDK="$ANDROID_NDK_HOME"
export ANDROID_HOME
export ANDROID_MIN_SDK
export ANDROID_COMPILE_SDK
export ANDROID_BUILD_TOOLS
export ANDROID_BUILD_TOOLS_VERSION="$ANDROID_BUILD_TOOLS"

export PATH="$HOME/.cargo/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
export RUSTUP_TOOLCHAIN="${RUSTUP_TOOLCHAIN:-$RUST_TOOLCHAIN}"
export GGML_NATIVE=OFF
export CARGO_TERM_COLOR="${CARGO_TERM_COLOR:-never}"
export FFMPEG_VERSION

# Use the checked-in development key unless the caller supplies a keystore.
export CARGO_APK_RELEASE_KEYSTORE="${CARGO_APK_RELEASE_KEYSTORE:-$PORT_ROOT/keys/concat-dev.keystore}"
export CARGO_APK_RELEASE_KEYSTORE_PASSWORD="${CARGO_APK_RELEASE_KEYSTORE_PASSWORD:-concat}"

sha256_file() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1"
  else
    shasum -a 256 "$1"
  fi
}

die() {
  echo "error: $*" >&2
  exit 1
}
