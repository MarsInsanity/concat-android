#!/usr/bin/env bash
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
export GITHUB_OUTPUT=/dev/stdout
git() { case "$1" in rev-parse) echo bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb;; tag) printf '%s\n' "$GH_TAGS";; merge-base) return 0;; *) return 1;; esac; }
gh() { case "$*" in *releases*) printf '%s\n' "$GH_RELEASES";; *issues*) printf '%s\n' "$GH_ISSUES";; *commits*) echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa;; *) return 1;; esac; }
export -f git gh
run() { env GITHUB_EVENT_NAME="$1" GITHUB_REF="$2" GH_RELEASES="$3" GH_ISSUES="$4" GH_TAGS="$5" bash -c "source '$root/scripts/plan-android.sh'" 2>&1; }
fail() { echo "FAIL: $1" >&2; exit 1; }
o="$(run workflow_dispatch refs/heads/main $'v0.2.20\nv0.2.12' '' 'v0.2.12-android.1')" || fail "candidate stable: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "expected upstream: $o"
grep -qx 'version=0.2.20' <<<"$o" || fail "expected version: $o"
grep -qx 'tag=v0.2.20-android.1' <<<"$o" || fail "expected tag: $o"
o="$(run workflow_dispatch refs/heads/main v0.2.20 '' 'v0.2.20-android.1')" || fail "higher tag: $o"
[ "$o" = "mode=skip" ] || fail "expected skip for higher android tag: $o"
o="$(run workflow_dispatch refs/heads/main v0.2.20 'Port Concat v0.2.20 to Notcat' '')" || fail "open issue: $o"
[ "$o" = "mode=skip" ] || fail "expected skip for open issue: $o"
o="$(run push refs/tags/v0.2.20-android.1 v0.2.20 '' '')" && fail "mismatched tag accepted: $o"
grep -q 'tag must be' <<<"$o" || fail "unexpected mismatch error: $o"
o="$(run pull_request refs/pull/1/merge '' '' '')" || fail "pr ci: $o"
grep -qx 'mode=ci' <<<"$o" || fail "expected ci: $o"
grep -qx 'tag=' <<<"$o" || fail "expected empty tag in ci: $o"
echo "PASS"
