#!/bin/bash
# Compares the vendored libgit2 with the latest release and lists the project's security advisories for a person to
# read. It reports and never changes anything.
#
#   scripts/check-libgit2.sh
#
# Lists every advisory published after the vendored release or with no patched version. One published after the
# release whose patched versions do not name the vendored version is marked "new" and changes the exit status.
#
# Exit status: 0 up to date and nothing new, 3 a newer release or a new advisory, 1 failure.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
api="https://api.github.com/repos/libgit2/libgit2"

vendored="$(sed -n 's/^#define LIBGIT2_VERSION *"\([0-9.]*\)".*/\1/p' "$repo/Sources/CLibgit2/include/git2/version.h")"
recorded="$(sed -n 's/^| \[libgit2\]([^)]*) | v\([0-9.]*\) .*/\1/p' "$repo/third-party-licenses.md")"
[ -n "$vendored" ] || { echo "no LIBGIT2_VERSION in Sources/CLibgit2/include/git2/version.h" >&2; exit 1; }
if [ "$vendored" != "$recorded" ]; then
  echo "vendored libgit2 is $vendored, third-party-licenses.md says ${recorded:-nothing}" >&2
  exit 1
fi

fetch() { curl -fsS --max-time 30 -H "Accept: application/vnd.github+json" "$1"; }
field() { plutil -extract "$1" raw -o - - 2>/dev/null <<<"$2" || true; }

status=0

latest_json="$(fetch "$api/releases/latest")" || { echo "could not read the latest release" >&2; exit 1; }
latest="$(field tag_name "$latest_json")"
latest="${latest#v}"
[ -n "$latest" ] || { echo "the latest release has no tag name" >&2; exit 1; }
if [ "$latest" = "$vendored" ]; then
  echo "libgit2 $vendored is the latest release."
elif [ "$(printf '%s\n%s\n' "$vendored" "$latest" | sort -V | tail -1)" = "$latest" ]; then
  echo "libgit2 $latest is out (vendored: $vendored): $(field html_url "$latest_json")"
  status=3
else
  echo "libgit2 $vendored is newer than the latest release, $latest."
fi

release_json="$(fetch "$api/releases/tags/v$vendored")" || { echo "could not read release v$vendored" >&2; exit 1; }
released="$(field published_at "$release_json")"
[ -n "$released" ] || { echo "release v$vendored has no publication date" >&2; exit 1; }

advisories="$(fetch "$api/security-advisories?per_page=100")" || { echo "could not read the advisories" >&2; exit 1; }
echo
echo "Advisories published after v$vendored ($released), or with no patched version:"
shown=0
i=0
while ghsa="$(plutil -extract "$i.ghsa_id" raw -o - - 2>/dev/null <<<"$advisories")"; do
  published="$(field "$i.published_at" "$advisories")"
  patched=""
  j=0
  while version="$(plutil -extract "$i.vulnerabilities.$j.patched_versions" raw -o - - 2>/dev/null <<<"$advisories")"; do
    patched="$patched${patched:+, }$version"
    j=$((j + 1))
  done
  if [[ "$published" > "$released" ]] || [ -z "$patched" ]; then
    mark=" "
    if [[ "$published" > "$released" ]] && ! [[ ", $patched," == *", $vendored,"* ]]; then
      mark="new"
      status=3
    fi
    echo "  $mark $ghsa $(field "$i.cve_id" "$advisories") $published"
    echo "      $(field "$i.summary" "$advisories")"
    echo "      patched: ${patched:-none listed}"
    shown=$((shown + 1))
  fi
  i=$((i + 1))
done
[ "$shown" -gt 0 ] || echo "  none"
echo "$i advisories read."
exit "$status"
