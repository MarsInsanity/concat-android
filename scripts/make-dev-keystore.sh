#!/usr/bin/env bash
# Regenerate the public development keystore. Existing installations signed
# with the old key will not accept updates from a regenerated key.
set -euo pipefail

PORT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
key="$PORT_ROOT/keys/concat-dev.keystore"

if [ -f "$key" ] && [ "${1:-}" != "--force" ]; then
  echo "$key already exists; pass --force to replace it."
  exit 0
fi
command -v keytool >/dev/null 2>&1 || { echo "error: keytool from a JDK is required" >&2; exit 1; }
rm -f "$key"
keytool -genkeypair \
  -keystore "$key" -storetype PKCS12 \
  -alias concat -keyalg RSA -keysize 2048 -validity 10000 \
  -storepass concat -keypass concat \
  -dname "CN=Concat, OU=Android Port, O=Concat, L=Local, ST=Local, C=US"
echo "Created development keystore at $key (alias and password: concat)."
