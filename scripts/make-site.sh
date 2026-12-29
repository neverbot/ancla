#!/bin/bash
# Builds the documentation site from site/ into docs/, which GitHub Pages serves.
# usage: scripts/make-site.sh [--output <directory>] [--clean]
#
# The version shown in the site comes from packaging/Info.plist. The screenshots come from .build/docs-shots/, made by
# scripts/make-shots.sh when that folder is missing. The generator removes only the files it wrote
# before, listed in the output's `.site-files`, and stops when it finds any other file. Paths in the output that git
# ignores are passed to it to leave alone: it never enters, reads, writes or removes them. `--clean` removes the
# generated files and nothing else.
set -euo pipefail

usage="usage: scripts/make-site.sh [--output <directory>] [--clean]"
repo=$(cd "$(dirname "$0")/.." && pwd)
out="$repo/docs"
clean=0
while [ $# -gt 0 ]; do
  case "$1" in
    --output)
      [ $# -ge 2 ] || { echo "$usage" >&2; exit 2; }
      out="$2"; shift ;;
    --clean) clean=1 ;;
    *) echo "$usage" >&2; exit 2 ;;
  esac
  shift
done
mkdir -p "$out"
out=$(cd "$out" && pwd)

# Ignored paths inside the output, relative to it; git names an ignored folder once, with a trailing slash.
leave=()
while IFS= read -r path; do
  [ -n "$path" ] && [ "$path" != "./" ] && leave+=(--leave "$path")
done < <(git -C "$out" ls-files --others --ignored --exclude-standard --directory -- . 2>/dev/null || true)

# The same debug build as scripts/build.sh and scripts/test.sh, so the generator reuses their objects.
"$repo/scripts/build.sh" >/dev/null
source "$repo/scripts/lib/swift-flags.sh"
bin_dir=$(cd "$repo" && swift build "${swift_flags[@]}" --show-bin-path)

if [ "$clean" = 1 ]; then
  "$bin_dir/ancla-docs" --clean --output "$out" "${leave[@]+"${leave[@]}"}"
  exit 0
fi

shots="$repo/.build/docs-shots"
[ -d "$shots" ] || "$repo/scripts/make-shots.sh" --output "$shots"

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$repo/packaging/Info.plist")
fonts="$repo/packaging/fonts/plex-mono"
"$bin_dir/ancla-docs" --site "$repo/site" --output "$out" --version "$version" \
  --font "$fonts/IBMPlexMono-Regular.ttf" --font "$fonts/IBMPlexMono-Italic.ttf" \
  --font "$fonts/IBMPlexMono-Bold.ttf" --font-licence "$repo/packaging/licenses/ibm-plex.txt" \
  --shots "$shots" \
  "${leave[@]+"${leave[@]}"}"
