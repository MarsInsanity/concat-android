#!/usr/bin/env bash
# Offline failure-injection tests for native-payload-check.sh.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
t="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$t"' EXIT
mkdir -p "$t/bin"
printf 'fake apk\n' >"$t/fake.apk"
tree="$t/apk-tree"
real_sed="$(command -v sed)"

cat >"$t/bin/unzip" <<'EOF'
#!/usr/bin/env bash
set -u
[ "${MOCK_UNZIP_FAIL:-0}" -eq 0 ] || { echo 'mock unzip failure'; exit 1; }
if [ "$1" = '-Z1' ]; then
  (cd "$MOCK_APK_TREE" && find lib -type f -name '*.so' -print)
  exit $?
fi
if [ "$1" = '-q' ]; then
  entry="$3"
  destination="$5"
  mkdir -p "$destination/$(dirname "$entry")"
  cp "$MOCK_APK_TREE/$entry" "$destination/$entry" || exit 1
  for suffix in header dynamic defined symbols strings; do
    if [ -f "$MOCK_APK_TREE/$entry.$suffix" ]; then
      cp "$MOCK_APK_TREE/$entry.$suffix" "$destination/$entry.$suffix" || exit 1
    fi
  done
  exit 0
fi
exit 1
EOF
cat >"$t/bin/readelf" <<'EOF'
#!/usr/bin/env bash
set -u
[ "${MOCK_READELF_FAIL:-0}" -eq 0 ] || { echo 'mock readelf failure'; exit 1; }
case "$1" in
  -h) cat "$2.header" ;;
  -d) cat "$2.dynamic" ;;
  *) exit 1 ;;
esac
EOF
cat >"$t/bin/nm" <<'EOF'
#!/usr/bin/env bash
set -u
[ "${MOCK_NM_FAIL:-0}" -eq 0 ] || { echo 'mock nm failure'; exit 1; }
so="${@: -1}"
case " $* " in
  *' --defined-only '*) cat "$so.defined" ;;
  *) cat "$so.symbols" ;;
esac
EOF
cat >"$t/bin/strings" <<'EOF'
#!/usr/bin/env bash
set -u
[ "${MOCK_STRINGS_FAIL:-0}" -eq 0 ] || { echo 'mock strings failure' >&2; exit 1; }
cat "${@: -1}.strings"
EOF
cat >"$t/bin/sed" <<'EOF'
#!/usr/bin/env bash
set -u
[ "${MOCK_SED_FAIL:-0}" -eq 0 ] || { echo 'mock sed failure' >&2; exit 1; }
exec "$REAL_SED" "$@"
EOF
chmod +x "$t/bin/unzip" "$t/bin/readelf" "$t/bin/nm" "$t/bin/strings" "$t/bin/sed"

run_check() {
  env PATH="$t/bin:$PATH" MOCK_APK_TREE="$tree" REAL_SED="$real_sed" \
    MOCK_UNZIP_FAIL="${MOCK_UNZIP_FAIL:-0}" MOCK_READELF_FAIL="${MOCK_READELF_FAIL:-0}" \
    MOCK_NM_FAIL="${MOCK_NM_FAIL:-0}" MOCK_STRINGS_FAIL="${MOCK_STRINGS_FAIL:-0}" \
    MOCK_SED_FAIL="${MOCK_SED_FAIL:-0}" \
    bash -c 'source "$1"; verify_native_payload_apk "$2" arm64-v8a' _ \
      "$root/scripts/native-payload-check.sh" "$t/fake.apk" 2>&1
}
fail() { echo "FAIL: $*" >&2; exit 1; }
expect_pass() {
  local name="$1" o
  if ! o="$(run_check)"; then fail "$name: $o"; fi
}
expect_fail() {
  local name="$1" pattern="$2" o
  if o="$(run_check)"; then fail "$name unexpectedly passed: $o"; fi
  grep -Fq "$pattern" <<<"$o" || fail "$name had wrong error: $o"
}
header() {
  cat >"$1.header" <<EOF
  Class:                             ELF64
  Machine:                           $2
EOF
}
marker_strings() {
  cat >"$1.strings" <<'EOF'
display: tablet desktop shell: true
"start.newProject": "New project"
"start.welcome": "Welcome to Concat"
"start.importCapcut": "Import from CapCut"
EOF
}
reset_fixture() {
  rm -rf "$tree"
  mkdir -p "$tree/lib/arm64-v8a"
  app="$tree/lib/arm64-v8a/libconcat_android.so"
  dep="$tree/lib/arm64-v8a/libc++_shared.so"
  unrelated="$tree/lib/arm64-v8a/libunrelated.so"
  printf 'app\n' >"$app"
  printf 'dependency\n' >"$dep"
  printf 'unrelated\n' >"$unrelated"
  for so in "$app" "$dep" "$unrelated"; do
    header "$so" 'AArch64'
    printf 'Dynamic section at offset 0x0 contains 1 entries:\n 0x0000000000000001 (NEEDED) Shared library: [libc.so]\n' >"$so.dynamic"
    : >"$so.defined"
    : >"$so.symbols"
  done
  cat >"$app.dynamic" <<'EOF'
Dynamic section at offset 0x0 contains 2 entries:
 0x0000000000000001 (NEEDED) Shared library: [libc++_shared.so]
 0x0000000000000001 (NEEDED) Shared library: [libc.so]
EOF
  function_symbol='_ZNSt6__ndk113__hash_memoryEPKvm'
  cat >"$app.defined" <<EOF
0000000000000000 T ANativeActivity_onCreate
0000000000000000 T android_main
EOF
  cat >"$app.symbols" <<EOF
0000000000000000 T ANativeActivity_onCreate
0000000000000000 T android_main
                 U $function_symbol
EOF
  printf '0000000000000000 T %s\n' "$function_symbol" >"$dep.defined"
  marker_strings "$app"
}

reset_fixture
expect_pass 'valid direct packaged dependency closure'

# Default and exact non-default versions resolve only by ELF version rules.
reset_fixture
sed -i '/ U /s/$/@LIBCPP_1/' "$tree/lib/arm64-v8a/libconcat_android.so.symbols"
sed -i 's/$/@@LIBCPP_1/' "$tree/lib/arm64-v8a/libc++_shared.so.defined"
expect_pass 'exact reference to default symbol version'
reset_fixture
sed -i '/ U /s/$/@LIBCPP_1/' "$tree/lib/arm64-v8a/libconcat_android.so.symbols"
sed -i 's/$/@LIBCPP_1/' "$tree/lib/arm64-v8a/libc++_shared.so.defined"
expect_pass 'exact reference to non-default symbol version'
reset_fixture
sed -i 's/$/@@LIBCPP_1/' "$tree/lib/arm64-v8a/libc++_shared.so.defined"
expect_pass 'unversioned reference to default symbol version'
reset_fixture
sed -i '/ U /s/$/@LIBCPP_2/' "$tree/lib/arm64-v8a/libconcat_android.so.symbols"
sed -i 's/$/@@LIBCPP_1/' "$tree/lib/arm64-v8a/libc++_shared.so.defined"
expect_fail 'mismatched symbol version' 'transitive packaged DT_NEEDED closure'
reset_fixture
sed -i 's/$/@LIBCPP_1/' "$tree/lib/arm64-v8a/libc++_shared.so.defined"
expect_fail 'unversioned reference to non-default version' 'transitive packaged DT_NEEDED closure'
reset_fixture
sed -i '/ U /s/$/@LIBCPP_1/' "$tree/lib/arm64-v8a/libconcat_android.so.symbols"
expect_fail 'versioned reference to unversioned definition' 'transitive packaged DT_NEEDED closure'

reset_fixture
rm "$tree/lib/arm64-v8a/libconcat_android.so"
expect_fail 'missing application library' 'missing application library'

reset_fixture
header "$tree/lib/arm64-v8a/libconcat_android.so" 'Advanced Micro Devices X86-64'
expect_fail 'wrong ELF machine' 'wrong ELF machine'

reset_fixture
printf ' 0x1 (NEEDED) Shared library: [libmissing.so]\n' >>"$tree/lib/arm64-v8a/libconcat_android.so.dynamic"
expect_fail 'missing dependency' 'missing packaged/system library libmissing.so'

reset_fixture
sed -i '/ANativeActivity_onCreate/d' "$tree/lib/arm64-v8a/libconcat_android.so.defined"
expect_fail 'missing native export' 'does not export ANativeActivity_onCreate'

reset_fixture
sed -i '/start.welcome/d' "$tree/lib/arm64-v8a/libconcat_android.so.strings"
expect_fail 'missing desktop UI marker' 'desktop Slint payload marker is missing'

reset_fixture
function_symbol='_ZNSt6__ndk113__hash_memoryEPKvm'
: >"$tree/lib/arm64-v8a/libc++_shared.so.defined"
printf '0000000000000000 T %s\n' "$function_symbol" >"$tree/lib/arm64-v8a/libunrelated.so.defined"
expect_fail 'unrelated library cannot resolve app symbols' 'transitive packaged DT_NEEDED closure'

# A definition in an indirect packaged dependency is valid for both the app
# and the direct dependency which reaches it.
reset_fixture
direct="$tree/lib/arm64-v8a/libdirect.so"
printf 'direct\n' >"$direct"
header "$direct" 'AArch64'
cat >"$direct.dynamic" <<'EOF'
Dynamic section at offset 0x0 contains 1 entries:
 0x1 (NEEDED) Shared library: [libc++_shared.so]
EOF
: >"$direct.defined"
: >"$direct.symbols"
cat >"$tree/lib/arm64-v8a/libconcat_android.so.dynamic" <<'EOF'
Dynamic section at offset 0x0 contains 2 entries:
 0x1 (NEEDED) Shared library: [libdirect.so]
 0x1 (NEEDED) Shared library: [libc.so]
EOF
expect_pass 'valid transitive packaged dependency closure'

# The app can resolve its own symbol, but its direct dependency cannot borrow
# that definition or one from an unrelated, unloaded library.
reset_fixture
function_symbol='_ZNSt6__ndk113__hash_memoryEPKvm'
printf '0000000000000000 T %s\n' "$function_symbol" >>"$tree/lib/arm64-v8a/libconcat_android.so.defined"
sed -i '/ U /d' "$tree/lib/arm64-v8a/libconcat_android.so.symbols"
: >"$tree/lib/arm64-v8a/libc++_shared.so.defined"
printf '                 U %s\n' "$function_symbol" >"$tree/lib/arm64-v8a/libc++_shared.so.symbols"
printf '0000000000000000 T %s\n' "$function_symbol" >"$tree/lib/arm64-v8a/libunrelated.so.defined"
expect_fail 'unresolved direct dependency' 'libc++_shared.so has libc++ symbols unresolved in its transitive packaged DT_NEEDED closure'

reset_fixture
sed -i '/Dynamic section at offset/d' "$tree/lib/arm64-v8a/libconcat_android.so.dynamic"
expect_fail 'malformed dynamic output' 'malformed ELF dynamic output'

reset_fixture
sed -i 's/Shared library: \[libc.so\]/Shared library libc.so/' "$tree/lib/arm64-v8a/libc++_shared.so.dynamic"
expect_fail 'unparsed NEEDED row' 'could not parse every ELF NEEDED entry'

reset_fixture
mkdir -p "$tree/lib/arm64-v8a/nested"
printf 'nested\n' >"$tree/lib/arm64-v8a/nested/librogue.so"
expect_fail 'nested native library path' 'unsupported native library path'

reset_fixture
mkdir -p "$tree/lib/x86_64"
printf 'other\n' >"$tree/lib/x86_64/libother.so"
expect_fail 'multiple ABI directories' 'exactly one native ABI directory'

reset_fixture
MOCK_READELF_FAIL=1 expect_fail 'readelf failure' 'mock readelf failure'
reset_fixture
MOCK_NM_FAIL=1 expect_fail 'nm failure' 'mock nm failure'
reset_fixture
MOCK_STRINGS_FAIL=1 expect_fail 'strings failure' 'mock strings failure'
reset_fixture
MOCK_SED_FAIL=1 expect_fail 'sed failure' 'could not parse ELF dependencies'
reset_fixture
MOCK_UNZIP_FAIL=1 expect_fail 'unzip failure' 'mock unzip failure'

echo PASS
