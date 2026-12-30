#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"; source "$root/port/upstream.lock"
die() { echo "error: $*" >&2; exit 1; }
is_hex() { [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }
is_semver() {
  [[ "$1" =~ ^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$ ]] || return 1
  local -a v; local IFS=.; read -r -a v <<<"$1"
  ((v[0] <= 255 && v[1] <= 255 && v[2] <= 255))
}
valid_tag() { [[ "$1" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)-android\.([1-9][0-9]*)$ ]] && [ "${BASH_REMATCH[1]}" = "$2" ]; }
emit() {
  local k v
  for k in "$@"; do v="${!k}"; case "$k" in mode|version|sha|tag|port) ;; *) die "invalid output key: $k" ;; esac; case "$v" in *$'\n'*|*$'\r'*) die "unsafe output value for $k" ;; esac; done
  for k in "$@"; do v="${!k}"; if [ -n "${GITHUB_OUTPUT:-}" ]; then printf '%s=%s\n' "$k" "$v" >>"$GITHUB_OUTPUT"; else printf '%s=%s\n' "$k" "$v"; fi; done
}
emit_plan() {
  is_semver "$version" || die "invalid version output"; is_hex "$sha" || die "invalid upstream sha output"; is_hex "$port" || die "invalid port commit output"
  case "$mode" in
    ci) [ -z "$tag" ] || valid_tag "$tag" "$version" || die "invalid tag output" ;;
    tag|upstream) valid_tag "$tag" "$version" || die "invalid tag output" ;;
    *) die "invalid mode output" ;;
  esac
  emit mode version sha tag port
}
skip() { mode=skip; emit mode; exit 0; }
is_semver "$CONCAT_VERSION" || die "invalid CONCAT_VERSION in port/upstream.lock"; is_hex "$UPSTREAM_COMMIT" || die "invalid UPSTREAM_COMMIT in port/upstream.lock"
port="$(git rev-parse HEAD)" || die "invalid HEAD commit"; is_hex "$port" || die "invalid HEAD commit"
mode=skip; version="$CONCAT_VERSION"; sha="$UPSTREAM_COMMIT"; tag=""
event="${GITHUB_EVENT_NAME:-}"; ref="${GITHUB_REF:-}"; branch=""; tag_ref=""
if [[ "$ref" == refs/heads/* ]]; then branch="${ref#refs/heads/}"; elif [[ "$ref" == refs/tags/* ]]; then tag_ref="${ref#refs/tags/}"; fi
case "$event" in
  pull_request) mode=ci; emit_plan; exit 0 ;;
  push)
    if [ -n "$tag_ref" ]; then
      valid_tag "$tag_ref" "$CONCAT_VERSION" || die "tag must be v${CONCAT_VERSION}-android.<positive integer>"
      git merge-base --is-ancestor HEAD origin/main || die "tag commit is not an ancestor of origin/main"
      mode=tag; tag="$tag_ref"; emit_plan; exit 0
    fi
    [ "$branch" = main ] || skip; mode=ci; emit_plan; exit 0 ;;
  schedule|workflow_dispatch) [ "$branch" = main ] || skip ;;
  *) skip ;;
esac
releases="$(gh api repos/jub0t/Concat/releases --paginate --jq '.[] | select(.draft != true and .prerelease != true) | .tag_name')" || die "failed to list upstream releases"
latest="$(while IFS= read -r t; do [[ "$t" == v* ]] || continue; t="${t#v}"; if is_semver "$t"; then printf '%s\n' "$t"; fi; done <<<"$releases" | sort -V | tail -n 1)"
[ -n "$latest" ] || skip
versions=("$CONCAT_VERSION")
tags="$(git tag --list 'v*-android.*')" || die "failed to list android tags"
while IFS= read -r t; do
  t="${t#v}"
  if [[ "$t" =~ ^(.+)-android\.[0-9]+$ ]]; then
    candidate="${BASH_REMATCH[1]}"
    if is_semver "$candidate"; then
      versions+=("$candidate")
    fi
  fi
done <<<"$tags"
newest="$(printf '%s\n' "${versions[@]}" | sort -V | tail -n 1)"; { [ "$latest" != "$newest" ] && [ "$(printf '%s\n%s\n' "$latest" "$newest" | sort -V | tail -n 1)" = "$latest" ]; } || skip
issue_title="Port Concat v${latest} to Notcat"
open_titles="$(gh api 'repos/{owner}/{repo}/issues?state=open&per_page=100' --paginate --jq '.[] | select(.pull_request == null) | .title')" || die "failed to list open issues"
if grep -Fxq -- "$issue_title" <<<"$open_titles"; then skip; fi
sha="$(gh api "repos/jub0t/Concat/commits/v${latest}" --jq .sha)" || die "failed to resolve upstream commit for v${latest}"
is_hex "$sha" || die "invalid upstream commit for v${latest}"
mode=upstream; version="$latest"; tag="v${latest}-android.1"; emit_plan
