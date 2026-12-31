# Verify the loadable Notcat payload, not merely the presence of arbitrary .so
# files. Source this file and call verify_native_payload_apk APK [ABI].

verify_native_payload_apk() (
  # Callers commonly use this function in an || context, which disables
  # errexit throughout the body. Check every inspection/parsing status explicitly.
  set -uo pipefail
  export LC_ALL=C
  local apk expected_abi inspect_dir native rc entry entry_abi so abi_dir abi app_so
  local header dynamic needed needed_rows parsed_rows symbols defined filtered undefined missing
  local name current dependency qindex machine symbol parse_rc
  local -a abis=() so_files=() queue=()
  local -A packaged_path=() system=() needed_by_lib=() defined_by_lib=() undefined_by_lib=() closure=()
  [ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo 'error: verify_native_payload_apk requires an APK and optional ABI' >&2; exit 1; }
  apk="$1"
  expected_abi="${2:-}"
  [ -f "$apk" ] || { printf 'error: no APK at %s\n' "$apk" >&2; exit 1; }
  for tool in unzip nm readelf strings comm awk sort mktemp sed grep; do
    command -v "$tool" >/dev/null 2>&1 || { printf 'error: %s is required\n' "$tool" >&2; exit 1; }
  done
  case "$expected_abi" in
    ''|arm64-v8a|x86_64) ;;
    *) printf 'error: unsupported ABI %s\n' "$expected_abi" >&2; exit 1 ;;
  esac
  inspect_dir="$(mktemp -d)" || { echo 'error: mktemp failed' >&2; exit 1; }
  trap 'rm -rf -- "$inspect_dir" || true' EXIT

  native="$(unzip -Z1 "$apk" 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    printf '%s\n' "$native" >&2
    echo 'error: could not list APK contents' >&2
    exit 1
  fi
  while IFS= read -r entry; do
    if [[ "$entry" =~ ^lib/([^/]+)/([^/]+[.]so)$ ]]; then
      entry_abi="${BASH_REMATCH[1]}"
      case "$entry_abi" in
        arm64-v8a|x86_64) ;;
        *) printf 'error: unsupported native ABI path %s\n' "$entry" >&2; exit 1 ;;
      esac
      if ! unzip -q "$apk" "$entry" -d "$inspect_dir"; then
        printf 'error: could not extract %s\n' "$entry" >&2
        exit 1
      fi
    elif [[ "$entry" == lib/*.so ]]; then
      printf 'error: unsupported native library path %s; expected lib/<abi>/<name>.so\n' "$entry" >&2
      exit 1
    fi
  done <<<"$native"
  [ -d "$inspect_dir/lib" ] || { echo 'error: APK contains no native library directory' >&2; exit 1; }
  for abi_dir in "$inspect_dir"/lib/*; do
    [ -d "$abi_dir" ] && abis+=("${abi_dir##*/}")
  done
  [ "${#abis[@]}" -eq 1 ] || { echo 'error: APK must contain exactly one native ABI directory' >&2; exit 1; }
  abi="${abis[0]}"
  case "$abi" in arm64-v8a|x86_64) ;; *) printf 'error: unsupported native ABI directory %s\n' "$abi" >&2; exit 1 ;; esac
  if [ -n "$expected_abi" ] && [ "$abi" != "$expected_abi" ]; then
    printf 'error: manifest ABI %s does not match payload ABI %s\n' "$expected_abi" "$abi" >&2
    exit 1
  fi
  app_so="$inspect_dir/lib/$abi/libconcat_android.so"
  [ -f "$app_so" ] || { printf 'error: missing application library lib/%s/libconcat_android.so\n' "$abi" >&2; exit 1; }

  shopt -s nullglob
  so_files=("$inspect_dir/lib/$abi"/*.so)
  shopt -u nullglob
  [ "${#so_files[@]}" -gt 0 ] || { echo 'error: APK contains no native libraries' >&2; exit 1; }
  for so in "${so_files[@]}"; do
    name="${so##*/}"
    [ -z "${packaged_path[$name]+present}" ] || { printf 'error: duplicate packaged soname %s\n' "$name" >&2; exit 1; }
    packaged_path["$name"]="$so"
  done
  for name in \
    libaaudio.so libandroid.so libc.so libdl.so libEGL.so libGLESv2.so \
    liblog.so libm.so libmediandk.so libz.so; do
    system["$name"]=1
  done

  # Read each ELF once. Besides architecture and dependency presence, retain
  # its direct NEEDED list and its own hard-undefined/libc++ definitions for
  # the per-library closure checks below.
  for so in "${so_files[@]}"; do
    name="${so##*/}"
    header="$(readelf -h "$so" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
      printf '%s\n' "$header" >&2
      printf 'error: could not read ELF header for %s\n' "$so" >&2
      exit 1
    fi
    grep -Eq 'Class:[[:space:]]+ELF64' <<<"$header" \
      || { printf 'error: %s is not ELF64\n' "$so" >&2; exit 1; }
    case "$abi" in
      arm64-v8a) machine='Machine:.*AArch64' ;;
      x86_64) machine='Machine:.*Advanced Micro Devices X86-64' ;;
    esac
    grep -Eq "$machine" <<<"$header" \
      || { printf 'error: %s has the wrong ELF machine for %s\n' "$so" "$abi" >&2; exit 1; }

    dynamic="$(readelf -d "$so" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
      printf '%s\n' "$dynamic" >&2
      printf 'error: could not read ELF dependencies for %s\n' "$so" >&2
      exit 1
    fi
    grep -Fq 'Dynamic section at offset' <<<"$dynamic" \
      || { printf 'error: malformed ELF dynamic output for %s\n' "$so" >&2; exit 1; }
    needed="$(sed -n 's/.*Shared library: \[\(.*\)\].*/\1/p' <<<"$dynamic" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
      printf '%s\n' "$needed" >&2
      printf 'error: could not parse ELF dependencies for %s\n' "$so" >&2
      exit 1
    fi
    needed_rows="$(awk '/\(NEEDED\)/ { n++ } END { print n+0 }' <<<"$dynamic" 2>&1)"
    rc=$?
    parsed_rows="$(awk 'NF { n++ } END { print n+0 }' <<<"$needed" 2>&1)"
    parse_rc=$?
    if [ "$rc" -ne 0 ] || [ "$parse_rc" -ne 0 ] || [ "$needed_rows" != "$parsed_rows" ]; then
      printf 'error: could not parse every ELF NEEDED entry for %s (dynamic=%s parsed=%s)\n' \
        "$so" "$needed_rows" "$parsed_rows" >&2
      exit 1
    fi
    needed_by_lib["$name"]="$needed"
    while IFS= read -r dependency; do
      [ -n "$dependency" ] || continue
      if [ -z "${system[$dependency]+present}" ] && [ -z "${packaged_path[$dependency]+present}" ]; then
        printf 'error: %s needs missing packaged/system library %s\n' "$so" "$dependency" >&2
        exit 1
      fi
    done <<<"$needed"

    defined="$(nm -D --defined-only "$so" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
      printf '%s\n' "$defined" >&2
      printf 'error: could not inspect defined symbols in %s\n' "$so" >&2
      exit 1
    fi
    if [ "$so" = "$app_so" ]; then
      for symbol in ANativeActivity_onCreate android_main; do
        if ! awk -v symbol="$symbol" '$NF == symbol { found=1 } END { exit !found }' <<<"$defined"; then
          printf 'error: application library does not export %s\n' "$symbol" >&2
          exit 1
        fi
      done
    fi
    # Preserve symbol versions. A default definition (name@@V) satisfies an
    # exact versioned reference (name@V) and an unversioned reference (name).
    # A non-default definition (name@V) satisfies only the exact version.
    filtered="$(awk '
      NF >= 2 {
        s=$NF
        if (!index(s, "St6__ndk1")) next
        if (index(s, "@@")) {
          base=substr(s, 1, index(s, "@@")-1)
          version=substr(s, index(s, "@@")+2)
          print base "@" version
          print base
        } else if (index(s, "@")) {
          base=substr(s, 1, index(s, "@")-1)
          version=substr(s, index(s, "@")+1)
          print base "@" version
        } else {
          print s
        }
      }' <<<"$defined" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
      printf '%s\n' "$filtered" >&2
      printf 'error: could not collect libc++ definitions for %s\n' "$so" >&2
      exit 1
    fi
    defined_by_lib["$name"]="$filtered"

    symbols="$(nm -D "$so" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
      printf '%s\n' "$symbols" >&2
      printf 'error: could not inspect undefined symbols in %s\n' "$so" >&2
      exit 1
    fi
    # Undefined version metadata is significant: name@V2 must never be
    # collapsed into name@V1 or into an unversioned definition.
    filtered="$(awk '$1 == "U" { s=$NF; if (index(s, "St6__ndk1")) print s }' <<<"$symbols" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
      printf '%s\n' "$filtered" >&2
      printf 'error: could not collect undefined libc++ symbols for %s\n' "$so" >&2
      exit 1
    fi
    undefined_by_lib["$name"]="$filtered"
  done

  # Resolve every ELF independently. A definition counts only when it is in
  # that ELF or its transitive packaged DT_NEEDED closure. An unrelated library
  # elsewhere in the APK cannot make an unloadable dependency graph pass.
  for so in "${so_files[@]}"; do
    name="${so##*/}"
    closure=()
    queue=("$name")
    closure["$name"]=1
    qindex=0
    while [ "$qindex" -lt "${#queue[@]}" ]; do
      current="${queue[$qindex]}"
      qindex=$((qindex + 1))
      [ -n "${needed_by_lib[$current]+present}" ] \
        || { printf 'error: internal dependency-list gap for %s\n' "$current" >&2; exit 1; }
      while IFS= read -r dependency; do
        [ -n "$dependency" ] || continue
        if [ -n "${packaged_path[$dependency]+present}" ] && [ -z "${closure[$dependency]+present}" ]; then
          closure["$dependency"]=1
          queue+=("$dependency")
        fi
      done <<<"${needed_by_lib[$current]}"
    done

    : >"$inspect_dir/available" || { echo 'error: could not initialize symbol list' >&2; exit 1; }
    : >"$inspect_dir/undefined" || { echo 'error: could not initialize symbol list' >&2; exit 1; }
    for current in "${!closure[@]}"; do
      [ -n "${defined_by_lib[$current]+present}" ] \
        || { printf 'error: internal definition-list gap for %s\n' "$current" >&2; exit 1; }
      if [ -n "${defined_by_lib[$current]}" ]; then
        printf '%s\n' "${defined_by_lib[$current]}" >>"$inspect_dir/available" \
          || { echo 'error: could not collect closure definitions' >&2; exit 1; }
      fi
    done
    if [ -n "${undefined_by_lib[$name]}" ]; then
      printf '%s\n' "${undefined_by_lib[$name]}" >"$inspect_dir/undefined" \
        || { echo 'error: could not collect undefined symbols' >&2; exit 1; }
    fi
    if ! sort -u -o "$inspect_dir/available" "$inspect_dir/available" ||
       ! sort -u -o "$inspect_dir/undefined" "$inspect_dir/undefined"; then
      printf 'error: could not sort symbol closure for %s\n' "$name" >&2
      exit 1
    fi
    missing="$(comm -23 "$inspect_dir/undefined" "$inspect_dir/available" 2>&1)"
    rc=$?
    if [ "$rc" -ne 0 ]; then
      printf '%s\n' "$missing" >&2
      printf 'error: could not compare symbol closure for %s\n' "$name" >&2
      exit 1
    fi
    if [ -n "$missing" ]; then
      if ! printf '%s\n' "$missing" | sed -n '1,20p' >&2; then
        echo 'error: could not report unresolved packaged native symbols' >&2
        exit 1
      fi
      printf 'error: %s has libc++ symbols unresolved in its transitive packaged DT_NEEDED closure: %s\n' "$name" "$apk" >&2
      exit 1
    fi
  done

  if ! strings -a "$app_so" >"$inspect_dir/strings"; then
    echo 'error: could not read application UI strings' >&2
    exit 1
  fi
  for marker in \
    'display: tablet desktop shell:' \
    '"start.newProject": "New project"' \
    '"start.welcome": "Welcome to Concat"' \
    '"start.importCapcut": "Import from CapCut"'; do
    if ! grep -Fq "$marker" "$inspect_dir/strings"; then
      printf 'error: desktop Slint payload marker is missing: %s\n' "$marker" >&2
      exit 1
    fi
  done
)
