#!/usr/bin/env bash
# Deterministic digest of every consumed queue input's relative name and bytes:
# all .patch files plus toolchain.lock when present. Source this file for
# patch_queue_digest, or execute it with a queue directory.

patch_queue_digest() {
  local dir="$1" patch output restore_nullglob=0
  local LC_ALL=C
  local -a queue_inputs=()
  if shopt -q nullglob; then restore_nullglob=1; fi
  shopt -s nullglob
  # The C-locale glob orders all root entries; filtering preserves that order.
  for patch in "$dir"/*; do
    case "${patch##*/}" in
      *.patch|toolchain.lock)
        [ -f "$patch" ] && [ ! -L "$patch" ] || return 1
        queue_inputs+=("$patch")
        ;;
    esac
  done
  if [ "$restore_nullglob" -eq 0 ]; then shopt -u nullglob; fi
  [ "${#queue_inputs[@]}" -gt 0 ] || return 1
  output="$(
    set -o pipefail
    for patch in "${queue_inputs[@]}"; do
      printf '%s\0' "${patch##*/}" || exit 1
      cat -- "$patch" || exit 1
      printf '\0' || exit 1
    done | sha256sum
  )" || return 1
  printf '%s\n' "${output%% *}"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  if [ "$#" -ne 1 ] || [ ! -d "$1" ]; then
    echo "usage: bash scripts/queue-digest.sh PATCH_QUEUE_DIRECTORY" >&2
    exit 2
  fi
  command -v sha256sum >/dev/null 2>&1 || { echo 'sha256sum is required' >&2; exit 1; }
  patch_queue_digest "$1"
fi
