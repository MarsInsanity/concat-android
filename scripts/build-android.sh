#!/usr/bin/env bash
# Fetch, patch, and build Concat's Slint desktop front end as signed Android APKs.
set -euo pipefail

# shellcheck source=android-common.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/android-common.sh"

usage() {
  cat <<'EOF'
usage: scripts/build-android.sh [options]

Options:
  --target arm64|x86_64|both   ABI to build (default: arm64)
  --smoke                      Add the x86_64 smoke-test export feature (x86_64 only)
  --rebuild-deps               Rebuild FFmpeg even when its archives are already cached
  --skip-fetch                 Verify and use the existing checkout without resetting it
  -h, --help                   Show this help

Environment overrides:
  CONCAT_PORT_CACHE            Cache root (default: <repo>/.cache)
  CONCAT_UPSTREAM_DIR          Upstream checkout (default: <cache>/upstream)
  CARGO_TARGET_DIR             Cargo output (default: <cache>/target)
  ANDROID_HOME                 Android SDK root (default: ~/Android/Sdk)
  ANDROID_NDK_HOME             NDK root (default: exact pinned SDK NDK; no newest-version fallback)
  CARGO_APK_RELEASE_KEYSTORE   Signing keystore (default: keys/concat-dev.keystore)
  CARGO_APK_RELEASE_KEYSTORE_PASSWORD
                               Keystore password (default: concat)

Outputs go to dist/Notcat-<upstream-version>-<abi>[-smoke].apk plus dist/SHA256SUMS.
SHA256SUMS contains only the APKs built by this invocation.
EOF
}

target_choice=arm64
smoke=0
rebuild_deps=0
skip_fetch=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --target)
      [ "$#" -ge 2 ] || die "--target needs a value"
      target_choice="$2"
      shift 2
      ;;
    --target=*)
      target_choice="${1#*=}"
      shift
      ;;
    --smoke) smoke=1; shift ;;
    --rebuild-deps) rebuild_deps=1; shift ;;
    --skip-fetch) skip_fetch=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "unknown option: $1" ;;
  esac
done

case "$target_choice" in
  arm64) targets=(aarch64-linux-android) ;;
  x86_64) targets=(x86_64-linux-android) ;;
  both|all) targets=(aarch64-linux-android x86_64-linux-android) ;;
  *) die "--target must be arm64, x86_64, or both" ;;
esac
if [ "$smoke" -eq 1 ] && [ "${targets[*]}" != "x86_64-linux-android" ]; then
  die "--smoke is the x86_64 emulator test feature and cannot be combined with arm64; build x86_64 separately"
fi

for tool in git curl tar make cmake unzip java; do
  command -v "$tool" >/dev/null 2>&1 || die "missing required tool: $tool"
done
command -v cargo >/dev/null 2>&1 || die "missing cargo; install Rust with rustup"
command -v rustup >/dev/null 2>&1 || die "missing rustup"
rustup run "$RUST_TOOLCHAIN" rustc --version >/dev/null 2>&1 \
  || die "Rust $RUST_TOOLCHAIN is not installed; run: rustup toolchain install $RUST_TOOLCHAIN --profile minimal"
cargo "+$RUST_TOOLCHAIN" apk --help >/dev/null 2>&1 \
  || die "cargo-apk $CARGO_APK_VERSION is not installed; run: cargo +$RUST_TOOLCHAIN install cargo-apk --version $CARGO_APK_VERSION --locked"
for triple in "${targets[@]}"; do
  rustup target list --toolchain "$RUST_TOOLCHAIN" --installed | grep -qx "$triple" \
    || die "Rust target $triple is missing; run: rustup target add --toolchain $RUST_TOOLCHAIN $triple"
done
[ -f "$CARGO_APK_RELEASE_KEYSTORE" ] \
  || die "keystore not found: $CARGO_APK_RELEASE_KEYSTORE (restore keys/concat-dev.keystore or set CARGO_APK_RELEASE_KEYSTORE)"

if [ "$skip_fetch" -eq 0 ]; then
  bash "$PORT_ROOT/scripts/fetch-upstream.sh"
else
  [ -d "$UPSTREAM_DIR/src" ] \
    || die "--skip-fetch needs an existing checkout at $UPSTREAM_DIR"
  CONCAT_UPSTREAM_DIR="$UPSTREAM_DIR" CONCAT_PORT_CACHE="$PORT_CACHE" \
    bash "$PORT_ROOT/scripts/verify-source.sh"
fi

SOURCE="$UPSTREAM_DIR/src"
cd "$SOURCE"

built_apks=()
build_one() {
  local triple="$1" abi="$2" label="$3"
  cd "$SOURCE"

  if [ "$rebuild_deps" -eq 1 ] || [ ! -f "vendor/ffmpeg/$triple/lib/libavcodec.a" ]; then
    echo
    echo "=== Building FFmpeg $FFMPEG_VERSION for $triple ==="
    bash scripts/ffmpeg-mobile.sh "$triple"
  else
    echo
    echo "=== Reusing FFmpeg $FFMPEG_VERSION at $SOURCE/vendor/ffmpeg/$triple ==="
  fi

  echo "=== Staging Android runtime libraries for $abi ==="
  bash scripts/android-libs.sh "$triple"

  # mobile-env.sh exports FFMPEG_DIR, CONCAT_ANDROID_LIBS, NDK/SDK paths for the
  # target, the x86_64 ONNX location, and the 16 KB-page linker flags.
  local mobile_env
  mobile_env="$(bash scripts/mobile-env.sh "$triple")" \
    || die "mobile-env.sh failed for $triple (FFmpeg build output missing or incomplete)"
  eval "$mobile_env"

  local cargo_args=(apk build --release -p concat-android --target "$triple")
  if [ "$smoke" -eq 1 ]; then
    cargo_args+=(--features smoke)
  fi
  # cargo-apk 0.10.0 writes one final path, shared by target triples. Remove
  # only its generated outputs first so a failed or stale build can never be
  # packaged as this target's result.
  local apk="$CARGO_TARGET_DIR/release/apk/Concat.apk"
  rm -f -- "$apk" "$apk.idsig" "$CARGO_TARGET_DIR/release/apk/Concat-unaligned.apk"
  echo "=== Building concat-android for $triple with Rust $RUST_TOOLCHAIN ==="
  echo "CARGO_TARGET_DIR=$CARGO_TARGET_DIR"
  cargo "+$RUST_TOOLCHAIN" "${cargo_args[@]}"

  [ -f "$apk" ] && [ -s "$apk" ] \
    || die "cargo-apk finished without producing $apk"

  local suffix=""
  [ "$smoke" -eq 1 ] && suffix="-smoke"
  local name="Notcat-${CONCAT_VERSION}-${label}${suffix}.apk"
  mkdir -p "$PORT_ROOT/dist"
  install -m 0644 "$apk" "$PORT_ROOT/dist/$name"
  built_apks+=("$name")
  echo "Built dist/$name"
  sha256_file "$PORT_ROOT/dist/$name"
}

for triple in "${targets[@]}"; do
  case "$triple" in
    aarch64-linux-android) build_one "$triple" arm64-v8a arm64-v8a ;;
    x86_64-linux-android) build_one "$triple" x86_64 x86_64 ;;
  esac
done

(
  cd "$PORT_ROOT/dist"
  [ "${#built_apks[@]}" -gt 0 ] || die "no APKs were built"
  for apk in "${built_apks[@]}"; do
    sha256_file "$apk"
  done | sort -k 2 > SHA256SUMS
)
echo
echo "Artifacts are in $PORT_ROOT/dist"
