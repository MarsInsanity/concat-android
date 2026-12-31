#!/usr/bin/env bash
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
source "$root/port/upstream.lock"
locked_version="$CONCAT_VERSION"
ARM_DIGEST=1111111111111111111111111111111111111111111111111111111111111111
X86_DIGEST=2222222222222222222222222222222222222222222222222222222222222222
SUMS_DIGEST=3333333333333333333333333333333333333333333333333333333333333333
mock_state="$(mktemp -d)" || exit 1
trap 'rm -rf -- "$mock_state"' EXIT
export GITHUB_OUTPUT=/dev/stdout
git() {
  local ref
  case "$1" in
    rev-parse) echo bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb ;;
    ls-remote)
      [ "${GH_REMOTE_TAG_RC:-0}" -eq 0 ] || return "$GH_REMOTE_TAG_RC"
      if [ -n "${GH_REMOTE_TAG_SHA:-}" ]; then
        for ref in "$@"; do
          case "$ref" in
            *'^{}') continue ;;
            refs/tags/*)
              printf '%s\t%s\n' "${GH_REMOTE_TAG_OBJECT_SHA:-$GH_REMOTE_TAG_SHA}" "$ref"
              printf '%s\t%s^{}\n' "$GH_REMOTE_TAG_SHA" "$ref"
              ;;
          esac
        done
      elif [ -n "${GH_TAGS:-}" ]; then
        printf '%s\n' "$GH_TAGS"
      else
        # A verified-release fixture has a matching lightweight remote tag
        # unless a test explicitly supplies tags or a wrong peeled SHA.
        for ref in "$@"; do
          case "$ref" in
            *'^{}') continue ;;
            refs/tags/*) printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\t%s\n' "$ref" ;;
          esac
        done
      fi
      ;;
    merge-base) return "${GH_MERGE_BASE_RC:-0}" ;;
    check-ref-format)
      [ -z "${GH_CHECK_REF_RC:-}" ] || return "$GH_CHECK_REF_RC"
      command git "$@"
      ;;
    *) return 1 ;;
  esac
}
gh() {
  case "$*" in
    *"--include"*"releases/tags/"*)
      case "${GH_TAG_RELEASE_STATE:-404}" in
        ok) printf 'HTTP/2 200 OK\n{}\n'; return 0 ;;
        error) printf 'HTTP/2 500 Internal Server Error\n'; return 1 ;;
        *) printf 'HTTP/2 404 Not Found\n'; return 1 ;;
      esac
      ;;
    *"releases/tags/"*"--jq"*"draft"*) printf '%s\n' "${GH_TAG_DRAFT:-false}"; return 0 ;;
    *"releases/tags/"*"--jq"*"prerelease"*) printf '%s\n' "${GH_TAG_PRERELEASE:-false}"; return 0 ;;
    *"releases/tags/"*"--jq"*"digest"*)
      version=0.2.20
      [[ "$*" =~ releases/tags/v([0-9]+\.[0-9]+\.[0-9]+)-android ]] && version="${BASH_REMATCH[1]}"
      arm_digest="${MOCK_ARM_DIGEST:-$ARM_DIGEST}"
      if [ "${MOCK_DIGEST_SEQUENCE:-0}" -eq 1 ]; then
        digest_count=0
        [ ! -f "$MOCK_STATE/digest-count" ] || digest_count="$(cat "$MOCK_STATE/digest-count")"
        digest_count=$((digest_count + 1))
        printf '%s\n' "$digest_count" >"$MOCK_STATE/digest-count"
        if [ "$digest_count" -ge 2 ] && [ -n "${MOCK_SECOND_ARM_DIGEST:-}" ]; then
          arm_digest="$MOCK_SECOND_ARM_DIGEST"
        fi
      fi
      tag=""
      [[ "$*" =~ releases/tags/(v[^[:space:]]+) ]] && tag="${BASH_REMATCH[1]}"
      revision="${tag##*.}"
      if [ -n "${GH_CORRUPT_REVISION:-}" ] && [ "$revision" = "$GH_CORRUPT_REVISION" ]; then
        arm_digest=4444444444444444444444444444444444444444444444444444444444444444
      fi
      if [ "${GH_TAG_DIGEST_NULL:-0}" -eq 1 ]; then
        printf 'Notcat-%s-arm64-v8a.apk\tnull\n' "$version"
        printf 'Notcat-%s-x86_64.apk\tsha256:%s\n' "$version" "$X86_DIGEST"
        printf 'SHA256SUMS\tsha256:%s\n' "$SUMS_DIGEST"
      else
        printf 'Notcat-%s-arm64-v8a.apk\tsha256:%s\n' "$version" "$arm_digest"
        printf 'Notcat-%s-x86_64.apk\tsha256:%s\n' "$version" "${MOCK_X86_DIGEST:-$X86_DIGEST}"
        printf 'SHA256SUMS\tsha256:%s\n' "${MOCK_SUMS_DIGEST:-$SUMS_DIGEST}"
      fi
      return 0
      ;;
    *"releases/tags/"*"--jq"*"assets"*)
      if [ "${GH_TAG_ASSETS_EMPTY:-0}" -eq 1 ]; then
        return 0
      elif [ -n "${GH_TAG_ASSETS:-}" ]; then
        printf '%s\n' "$GH_TAG_ASSETS"
      else
        version=0.2.20
        [[ "$*" =~ releases/tags/v([0-9]+\.[0-9]+\.[0-9]+)-android ]] && version="${BASH_REMATCH[1]}"
        printf 'Notcat-%s-arm64-v8a.apk\nNotcat-%s-x86_64.apk\nSHA256SUMS\n' "$version" "$version"
      fi
      return 0
      ;;
    *"releases/tags/"*"--jq"*"target_commitish"*)
      printf '%s\n' "${GH_TAG_TARGET-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb}"
      return 0
      ;;
    *"releases/tags/"*"--jq"*"body"*)
      if [ "${GH_TAG_BODY_EMPTY:-0}" -eq 1 ]; then
        return 0
      elif [ -n "${GH_TAG_BODY:-}" ]; then
        printf '%s\n' "$GH_TAG_BODY"
      else
        expected_sha="${GH_UPSTREAM_SHA:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}"
        if [ "${GITHUB_EVENT_NAME:-}" = push ]; then expected_sha="$LOCK_UPSTREAM_SHA"; fi
        printf 'Notcat-Verified: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb %s\n' "$expected_sha"
        printf 'Notcat-Assets: %s %s %s\n' \
          "${MOCK_BODY_ARM_DIGEST:-${MOCK_ARM_DIGEST:-$ARM_DIGEST}}" \
          "${MOCK_BODY_X86_DIGEST:-${MOCK_X86_DIGEST:-$X86_DIGEST}}" \
          "${MOCK_BODY_SUMS_DIGEST:-${MOCK_SUMS_DIGEST:-$SUMS_DIGEST}}"
      fi
      return 0
      ;;
    *repos/jub0t/Concat/releases*)
      [ "${GH_MALFORMED_LIST:-0}" -eq 0 ] || { echo 'malformed release entry'; return 1; }
      printf '%s\n' "$GH_RELEASES"
      ;;
    *repos/*/releases*)
      [ "${GH_MALFORMED_LIST:-0}" -eq 0 ] || { echo 'malformed release entry'; return 1; }
      if [[ "$*" == *'.prerelease == true'* ]]; then
        printf '%s\n' "${GH_PORT_PRERELEASE_RELEASES:-}"
      elif [[ "$*" == *'.draft == false and .prerelease == false'* ]]; then
        printf '%s\n' "${GH_PORT_STABLE_RELEASES-$GH_PORT_RELEASES}"
      elif [[ "$*" == *'select(true)'* ]]; then
        printf '%s\n' "${GH_PORT_ALL_RELEASES-$GH_PORT_RELEASES}"
      else
        printf '%s\n' "$GH_PORT_RELEASES"
      fi
      ;;
    *commits*) echo "${GH_UPSTREAM_SHA:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" ;;
    *) return 1 ;;
  esac
}
grep() {
  if [ -n "${GH_GREP_RC:-}" ] && [[ " $* " == *"Notcat-"* ]]; then
    return "$GH_GREP_RC"
  fi
  command grep "$@"
}
export -f git gh grep
run() {
  local plan_root="${PLAN_ROOT:-$root}"
  env GITHUB_EVENT_NAME="$1" GITHUB_REF="$2" GH_RELEASES="$3" GH_PORT_RELEASES="$4" GH_TAGS="$5" \
    GH_TAG_RELEASE_STATE="${6:-404}" GH_TAG_DRAFT="${GH_TAG_DRAFT-${7:-false}}" GH_TAG_ASSETS="${8:-}" \
    GH_UPSTREAM_SHA="${9:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" \
    LOCK_UPSTREAM_SHA="$UPSTREAM_COMMIT" GH_TAG_TARGET="${10-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb}" \
    GH_TAG_BODY="${11:-}" GH_MERGE_BASE_RC="${12:-0}" \
    GH_REMOTE_TAG_SHA="${13:-}" GH_REMOTE_TAG_RC="${14:-0}" \
    GH_REMOTE_TAG_OBJECT_SHA="${GH_REMOTE_TAG_OBJECT_SHA:-}" \
    GH_TAG_PRERELEASE="${GH_TAG_PRERELEASE:-false}" GH_CORRUPT_REVISION="${GH_CORRUPT_REVISION:-}" \
    GH_PORT_STABLE_RELEASES="${GH_PORT_STABLE_RELEASES-$4}" \
    GH_PORT_PRERELEASE_RELEASES="${GH_PORT_PRERELEASE_RELEASES:-}" \
    GH_PORT_ALL_RELEASES="${GH_PORT_ALL_RELEASES-$4}" \
    GH_MALFORMED_LIST="${GH_MALFORMED_LIST:-0}" GH_CHECK_REF_RC="${GH_CHECK_REF_RC:-}" GH_GREP_RC="${GH_GREP_RC:-}" \
    ARM_DIGEST="$ARM_DIGEST" X86_DIGEST="$X86_DIGEST" SUMS_DIGEST="$SUMS_DIGEST" \
    MOCK_ARM_DIGEST="${MOCK_ARM_DIGEST:-}" MOCK_X86_DIGEST="${MOCK_X86_DIGEST:-}" MOCK_SUMS_DIGEST="${MOCK_SUMS_DIGEST:-}" \
    MOCK_BODY_ARM_DIGEST="${MOCK_BODY_ARM_DIGEST:-}" MOCK_BODY_X86_DIGEST="${MOCK_BODY_X86_DIGEST:-}" MOCK_BODY_SUMS_DIGEST="${MOCK_BODY_SUMS_DIGEST:-}" \
    MOCK_DIGEST_SEQUENCE="${MOCK_DIGEST_SEQUENCE:-0}" MOCK_SECOND_ARM_DIGEST="${MOCK_SECOND_ARM_DIGEST:-}" MOCK_STATE="$mock_state" \
    GH_TAG_DIGEST_NULL="${GH_TAG_DIGEST_NULL:-0}" \
    GH_TAG_ASSETS_EMPTY="${GH_TAG_ASSETS_EMPTY:-0}" GH_TAG_BODY_EMPTY="${GH_TAG_BODY_EMPTY:-0}" \
    bash -c "source '$plan_root/scripts/plan-android.sh'" 2>&1
}
fail() { echo "FAIL: $1" >&2; exit 1; }

o="$(run workflow_dispatch refs/heads/main $'v0.2.20\nv0.2.12' '' '')" || fail "candidate stable: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "expected upstream: $o"
grep -qx 'version=0.2.20' <<<"$o" || fail "expected version: $o"
grep -qx 'tag=v0.2.20-android.1' <<<"$o" || fail "expected first revision: $o"

# Equality with the checked-in lock must not suppress a reviewed backport
# which has not been released yet.
o="$(run schedule refs/heads/main "v$locked_version" '' '')" || fail "locked but unreleased: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "locked but unreleased was skipped: $o"
grep -qx "version=$locked_version" <<<"$o" || fail "wrong locked version: $o"

o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '')" || fail "released version: $o"
[ "$o" = "mode=skip" ] || fail "released version was not skipped: $o"

# A published but partially uploaded release is not complete and must not
# suppress a replacement build.
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false 'Notcat-0.2.20-arm64-v8a.apk')" || fail "partial release: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "partial release was skipped: $o"

# Complete names with a stale marker or wrong literal target are not proof of
# a verified release and must not suppress a build.
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb 'Notcat-Verified: stale')" || fail "stale marker: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "stale marker was skipped: $o"
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa)" || fail "wrong target: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "wrong target was skipped: $o"

# Empty and malformed target metadata never prove a release, even with a
# current marker and matching asset names.
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa '')" || fail "empty target: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "empty target was skipped: $o"
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 'not a sha')" || fail "malformed target: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "malformed target was skipped: $o"
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa deadbeef)" || fail "short target: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "short hexadecimal target was skipped: $o"
for bad_target in 'main..bad' 'main/' 'deadbeef.'; do
  o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa "$bad_target")" || fail "malformed ref $bad_target: $o"
  grep -qx 'mode=upstream' <<<"$o" || fail "malformed ref $bad_target was skipped: $o"
done

# A named target is acceptable only when the peeled remote tag is the planned
# port. A wrong tag must not skip on either the release-list or tag-event path.
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa main)" || fail "matching named target: $o"
[ "$o" = "mode=skip" ] || fail "matching named target was not skipped: $o"
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa main '' 0 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa)" || fail "wrong named-target tag: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "wrong peeled tag with named target was skipped: $o"
# The annotated tag object is not the commit: a matching object with a wrong
# peeled commit must fail, and a wrong object with the right peeled commit must pass.
o="$(GH_REMOTE_TAG_OBJECT_SHA=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa main '' 0 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa)" || fail "wrong annotated peel: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "wrong annotated peeled commit was skipped: $o"
o="$(GH_REMOTE_TAG_OBJECT_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa main '' 0 bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb)" || fail "matching annotated peel: $o"
[ "$o" = "mode=skip" ] || fail "matching annotated peeled commit was not skipped: $o"
o="$(run push "refs/tags/v$locked_version-android.1" '' '' '' ok false '' "$UPSTREAM_COMMIT" main '' 0 aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa)" || fail "wrong tag-event target: $o"
grep -qx 'mode=tag' <<<"$o" || fail "wrong tag-event peeled tag was skipped: $o"

# Remote lookup errors are fatal, not an absent tag or a verified release.
o="$(run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '' 404 false '' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa main '' 0 '' 2)" && fail "remote lookup error accepted: $o"
grep -q 'failed to query remote tag' <<<"$o" || fail "wrong remote lookup error: $o"

# Git/grep execution failures are operational errors, not an unverified release
# which can emit tag mode or allocate a replacement.
o="$(GH_CHECK_REF_RC=2 run push "refs/tags/v$locked_version-android.1" '' '' '' ok false '' "$UPSTREAM_COMMIT" main)" \
  && fail "operational check-ref-format failure accepted"
grep -Fq 'Git failed operationally' <<<"$o" || fail "wrong check-ref-format operational error: $o"
if grep -Eq '^mode=' <<<"$o"; then fail "operational Git failure emitted a plan: $o"; fi
o="$(GH_GREP_RC=2 run push "refs/tags/v$locked_version-android.1" '' '' '' ok)" \
  && fail "operational tag-event grep failure accepted"
grep -Fq 'grep failed operationally' <<<"$o" || fail "wrong tag-event grep error: $o"
if grep -Eq '^mode=' <<<"$o"; then fail "operational tag-event grep failure emitted a plan: $o"; fi
o="$(GH_GREP_RC=2 run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '')" \
  && fail "operational scheduled grep failure accepted"
grep -Fq 'grep failed operationally' <<<"$o" || fail "wrong scheduled grep error: $o"
if grep -Eq '^mode=' <<<"$o"; then fail "operational scheduled grep failure emitted a plan: $o"; fi

# Empty API fields are not defaults for a complete asset list or marker.
o="$(GH_TAG_ASSETS_EMPTY=1 run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '')" || fail "empty assets: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "empty asset response was skipped: $o"
o="$(GH_TAG_BODY_EMPTY=1 run push "refs/tags/v$locked_version-android.1" '' '' '' ok)" || fail "empty notes: $o"
grep -qx 'mode=tag' <<<"$o" || fail "empty release notes were skipped: $o"
o="$(GH_TAG_DIGEST_NULL=1 run push "refs/tags/v$locked_version-android.1" '' '' '' ok)" && fail "null asset digest accepted: $o"
grep -q 'invalid asset digest' <<<"$o" || fail "wrong null-digest error: $o"

# Same-name asset mutation cannot inherit the old verification notes.
o="$(MOCK_ARM_DIGEST=4444444444444444444444444444444444444444444444444444444444444444 MOCK_BODY_ARM_DIGEST="$ARM_DIGEST" run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '')" || fail "asset mutation query: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "mutated asset was skipped: $o"

# The first digest and notes match, but a later digest changes. Repeated
# snapshots must detect the interleaving instead of skipping on the old marker.
rm -f "$mock_state/digest-count"
o="$(MOCK_DIGEST_SEQUENCE=1 MOCK_SECOND_ARM_DIGEST=4444444444444444444444444444444444444444444444444444444444444444 MOCK_BODY_ARM_DIGEST="$ARM_DIGEST" run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' '')" \
  || fail "digest/body interleaving query: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "digest/body interleaving was skipped: $o"
[ "$(cat "$mock_state/digest-count")" -ge 2 ] || fail "planner did not reread current digests"

# Revision selection is based on the newest matching release/tag, not list
# order. Corrupt .2 listed before valid .1 must not be hidden by the older skip.
tags="$(printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v0.2.20-android.1\nbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v0.2.20-android.2\n')"
releases=$'v0.2.20-android.2\nv0.2.20-android.1'
o="$(GH_CORRUPT_REVISION=2 GH_PORT_STABLE_RELEASES="$releases" GH_TAGS="$tags" run workflow_dispatch refs/heads/main v0.2.20 "$releases" "$tags")" \
  || fail "older verified/newer corrupt revisions: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "older verified release hid newer corrupt release: $o"
grep -qx 'tag=v0.2.20-android.3' <<<"$o" || fail "wrong mixed-revision repair allocation: $o"

# A newest verified revision can satisfy the skip even if an older revision is
# corrupt; the newest release and newest tag must still agree.
o="$(GH_CORRUPT_REVISION=1 GH_PORT_STABLE_RELEASES="$releases" GH_TAGS="$tags" run workflow_dispatch refs/heads/main v0.2.20 "$releases" "$tags")" \
  || fail "newest verified revision: $o"
grep -qx 'mode=skip' <<<"$o" || fail "newest verified revision did not skip: $o"

# A newer stranded tag also blocks an older verified skip and advances allocation.
tags="$(printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v0.2.20-android.2\nbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v0.2.20-android.3\n')"
o="$(GH_PORT_STABLE_RELEASES='v0.2.20-android.2' GH_TAGS="$tags" run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' "$tags")" \
  || fail "newer stranded tag: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "older verified release hid a newer tag: $o"
grep -qx 'tag=v0.2.20-android.4' <<<"$o" || fail "wrong newer-tag allocation: $o"

# A newer published prerelease counts for allocation even when its remote tag
# was deleted; it must not be hidden by an older stable verified release.
tags="$(printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v0.2.20-android.1\n')"
all_releases=$'v0.2.20-android.1\nv0.2.20-android.2'
o="$(GH_PORT_STABLE_RELEASES='v0.2.20-android.1' GH_PORT_PRERELEASE_RELEASES='v0.2.20-android.2' GH_TAGS="$tags" run workflow_dispatch refs/heads/main v0.2.20 "$all_releases" "$tags")" \
  || fail "newer published prerelease with deleted tag: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "older stable release hid a newer published prerelease: $o"
grep -qx 'tag=v0.2.20-android.3' <<<"$o" || fail "wrong deleted-tag prerelease allocation: $o"

# A prerelease never satisfies a stable release and is never a resume candidate.
o="$(GH_TAG_PRERELEASE=true run push "refs/tags/v$locked_version-android.1" '' '' '' ok)" || fail "prerelease tag event: $o"
grep -qx 'mode=tag' <<<"$o" || fail "prerelease tag event was skipped: $o"
tags="$(printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\trefs/tags/v0.2.20-android.2\n')"
o="$(GH_PORT_STABLE_RELEASES='' run workflow_dispatch refs/heads/main v0.2.20 'v0.2.20-android.2' "$tags")" || fail "prerelease allocation: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "prerelease suppressed a stable build: $o"
grep -qx 'tag=v0.2.20-android.3' <<<"$o" || fail "prerelease tag was resumed instead of allocating: $o"

# Null state is malformed operational data, not a stable/default value.
o="$(GH_TAG_DRAFT=null run push "refs/tags/v$locked_version-android.1" '' '' '' ok)" && fail "null draft state accepted: $o"
grep -q 'invalid draft state' <<<"$o" || fail "wrong null-draft error: $o"
o="$(GH_TAG_PRERELEASE=null run push "refs/tags/v$locked_version-android.1" '' '' '' ok)" && fail "null prerelease state accepted: $o"
grep -q 'invalid prerelease state' <<<"$o" || fail "wrong null-prerelease error: $o"
o="$(GH_MALFORMED_LIST=1 run workflow_dispatch refs/heads/main v0.2.20 '' '')" && fail "malformed release list accepted: $o"
grep -q 'failed to list upstream releases' <<<"$o" || fail "wrong malformed-list error: $o"

# A draft prerelease with a matching tag and pins is still not resumable.
tags="$(printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\trefs/tags/v%s-android.7\nbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v%s-android.7^{}\n' "$locked_version" "$locked_version")"
o="$(GH_PORT_STABLE_RELEASES='' GH_PORT_PRERELEASE_RELEASES="v$locked_version-android.7" run schedule refs/heads/main "v$locked_version" '' "$tags" 404 false '' "$UPSTREAM_COMMIT")" || fail "draft prerelease allocation: $o"
grep -qx "tag=v$locked_version-android.8" <<<"$o" || fail "draft prerelease was resumed: $o"

# A tag without a release is not success. Allocate from remote tags rather
# than treating it as released or relying on this checkout's local tags.
tags="$(printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\trefs/tags/v0.2.20-android.1\naaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\trefs/tags/v0.2.20-android.3\n')"
o="$(run schedule refs/heads/main v0.2.20 '' "$tags")" || fail "tag without release: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "tag without release was skipped: $o"
grep -qx 'tag=v0.2.20-android.4' <<<"$o" || fail "wrong remote revision allocation: $o"

# A tagged stable draft at the planned HEAD is still resumed instead of
# allocating a new revision. Counting that draft for allocation must not break
# retries. The annotated-tag peeled SHA is the commit which must match.
tags="$(printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\trefs/tags/v%s-android.7\nbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v%s-android.7^{}\n' "$locked_version" "$locked_version")"
o="$(GH_PORT_ALL_RELEASES="v$locked_version-android.7" run schedule refs/heads/main "v$locked_version" '' "$tags" 404 false '' "$UPSTREAM_COMMIT")" || fail "resumable tag: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "resumable tag was skipped: $o"
grep -qx "tag=v$locked_version-android.7" <<<"$o" || fail "did not resume planned tag: $o"

# A maintainer-created draft or a draft whose tag was deleted can have no
# remote tag. It must advance allocation rather than being selected forever
# while the publisher correctly refuses to mutate an untagged draft. Cover both
# stable and prerelease drafts; neither may suppress or reuse revision 1.
o="$(GH_PORT_ALL_RELEASES='v0.2.20-android.1' GH_PORT_STABLE_RELEASES='' run workflow_dispatch refs/heads/main v0.2.20 '' $'\n')" || fail "untagged stable draft: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "untagged stable draft was skipped: $o"
grep -qx 'tag=v0.2.20-android.2' <<<"$o" || fail "untagged stable draft reused a blocked revision: $o"
o="$(GH_PORT_ALL_RELEASES='v0.2.20-android.1' GH_PORT_PRERELEASE_RELEASES='v0.2.20-android.1' GH_PORT_STABLE_RELEASES='' run workflow_dispatch refs/heads/main v0.2.20 '' $'\n')" || fail "untagged prerelease draft: $o"
grep -qx 'mode=upstream' <<<"$o" || fail "untagged prerelease draft was skipped: $o"
grep -qx 'tag=v0.2.20-android.2' <<<"$o" || fail "untagged prerelease draft reused a blocked revision: $o"

# An older resumable tagged draft must not override a newer untagged draft.
# Revision 7 is at the planned HEAD with matching pins; revision 8 has no tag.
# Both stable and prerelease revision-8 drafts must therefore allocate .9,
# rather than repeatedly finalizing the older .7 draft.
tags="$(printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v%s-android.7\n' "$locked_version")"
all_drafts="$(printf 'v%s-android.7\nv%s-android.8\n' "$locked_version" "$locked_version")"
o="$(GH_PORT_ALL_RELEASES="$all_drafts" run schedule refs/heads/main "v$locked_version" '' "$tags" 404 false '' "$UPSTREAM_COMMIT")" || fail "older tagged/newer untagged stable drafts: $o"
grep -qx "tag=v$locked_version-android.9" <<<"$o" || fail "older tagged draft overrode newer untagged stable draft: $o"
o="$(GH_PORT_ALL_RELEASES="$all_drafts" GH_PORT_PRERELEASE_RELEASES="v$locked_version-android.8" run schedule refs/heads/main "v$locked_version" '' "$tags" 404 false '' "$UPSTREAM_COMMIT")" || fail "older tagged/newer untagged prerelease drafts: $o"
grep -qx "tag=v$locked_version-android.9" <<<"$o" || fail "older tagged draft overrode newer untagged prerelease draft: $o"

# Tag-push events exit before scheduled allocation, so they need the same
# newest-revision guard. A queued .7 push must not publish after a newer .8
# stable/prerelease draft or remote tag appeared. The newest .8 tag remains
# eligible for tag-mode repair.
o="$(GH_PORT_ALL_RELEASES="$all_drafts" run push "refs/tags/v$locked_version-android.7" '' '' "$tags" 404 false '' "$UPSTREAM_COMMIT")" || fail "stale tag push with newer stable draft: $o"
grep -qx 'mode=skip' <<<"$o" || fail "stale tag push with newer stable draft was not skipped: $o"
! grep -qx 'mode=tag' <<<"$o" || fail "stale stable-draft tag push emitted tag mode: $o"
o="$(GH_PORT_ALL_RELEASES="$all_drafts" GH_PORT_PRERELEASE_RELEASES="v$locked_version-android.8" run push "refs/tags/v$locked_version-android.7" '' '' "$tags" 404 false '' "$UPSTREAM_COMMIT")" || fail "stale tag push with newer prerelease draft: $o"
grep -qx 'mode=skip' <<<"$o" || fail "stale tag push with newer prerelease draft was not skipped: $o"
! grep -qx 'mode=tag' <<<"$o" || fail "stale prerelease-draft tag push emitted tag mode: $o"
tags_with_newer="$(printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v%s-android.7\nbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v%s-android.8\n' "$locked_version" "$locked_version")"
o="$(run push "refs/tags/v$locked_version-android.7" '' '' "$tags_with_newer" 404 false '' "$UPSTREAM_COMMIT")" || fail "stale tag push with newer remote tag: $o"
grep -qx 'mode=skip' <<<"$o" || fail "stale tag push with newer remote tag was not skipped: $o"
! grep -qx 'mode=tag' <<<"$o" || fail "stale remote-tag push emitted tag mode: $o"
o="$(run push "refs/tags/v$locked_version-android.8" '' '' "$tags_with_newer" 404 false '' "$UPSTREAM_COMMIT")" || fail "newest tag push: $o"
grep -qx 'mode=tag' <<<"$o" || fail "newest tag push was not eligible for repair: $o"
grep -qx "tag=v$locked_version-android.8" <<<"$o" || fail "newest tag push selected wrong tag: $o"

# A release-created tag event is idempotent; a real tag without a release is
# built, while an API failure remains an error rather than a false 404.
o="$(run push "refs/tags/v$locked_version-android.1" '' '' '' ok)" || fail "published tag event: $o"
[ "$o" = "mode=skip" ] || fail "published tag event was not skipped: $o"
o="$(run push "refs/tags/v$locked_version-android.1" '' '' '' ok false '' "$UPSTREAM_COMMIT" bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb '' 1)" && fail "non-main tag was skipped: $o"
grep -q 'tag commit is not an ancestor' <<<"$o" || fail "wrong ancestor error: $o"
o="$(run push "refs/tags/v$locked_version-android.1" '' '' '' ok true)" || fail "draft tag event: $o"
grep -qx 'mode=tag' <<<"$o" || fail "draft tag event was skipped: $o"
o="$(run push "refs/tags/v$locked_version-android.1" '' '' '' 404)" || fail "unpublished tag event: $o"
grep -qx 'mode=tag' <<<"$o" || fail "expected tag mode: $o"
grep -qx "tag=v$locked_version-android.1" <<<"$o" || fail "wrong tag mode tag: $o"
o="$(run push "refs/tags/v$locked_version-android.1" '' '' '' error)" && fail "tag API error accepted: $o"
grep -q 'failed to query Notcat release' <<<"$o" || fail "wrong tag API error: $o"

o="$(run push refs/tags/v0.2.20-android.1 v0.2.20 '' '')" && fail "mismatched tag accepted: $o"
grep -q 'tag must be' <<<"$o" || fail "unexpected mismatch error: $o"
o="$(run pull_request refs/pull/1/merge '' '' '')" || fail "pr ci: $o"
grep -qx 'mode=ci' <<<"$o" || fail "expected ci: $o"
grep -qx 'tag=' <<<"$o" || fail "expected empty tag in ci: $o"
o="$(run push refs/heads/main '' '' '')" || fail "main ci: $o"
grep -qx 'mode=ci' <<<"$o" || fail "expected main ci: $o"

# A secondary pin-managed field mismatch must not resume a tag whose target
# would change when pin-upstream.sh rewrites the lock.
fixture="$(mktemp -d)" || fail "mktemp fixture"
mkdir -p "$fixture/scripts" "$fixture/port/queues/v$locked_version"
cp "$root/scripts/plan-android.sh" "$fixture/scripts/"
cp "$root/port/upstream.lock" "$fixture/port/"
cp "$root/port/queues/v$locked_version/toolchain.lock" "$fixture/port/queues/v$locked_version/"
sed -i 's/^FFMPEG_VERSION=.*/FFMPEG_VERSION=0.0.0/' "$fixture/port/upstream.lock"
tags="$(printf 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb\trefs/tags/v%s-android.7\n' "$locked_version")"
o="$(PLAN_ROOT="$fixture" run schedule refs/heads/main "v$locked_version" '' "$tags" 404 false '' "$UPSTREAM_COMMIT")" || fail "secondary pin mismatch: $o"
grep -qx "tag=v$locked_version-android.8" <<<"$o" || fail "secondary pin mismatch resumed a mutable tag: $o"
rm -rf "$fixture"
echo "PASS"
