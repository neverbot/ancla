#!/bin/bash
# Makes the screenshots of the documentation site and leaves them in .build/docs-shots/, which make-site.sh reads.
# usage: scripts/make-shots.sh [--output <directory>]
#
# Runs the `docs-` steps of snapshot mode, which photograph invented garden notes by day and by night, then copies
# each picture with a stable name: `NN-docs-<name>-day.png` becomes `<name>.png` and `NN-docs-<name>-night.png`
# becomes `<name>-night.png`. `readme-window.png` and its night version are the note window framed for the readme.
# Fails when a step fails or a picture has no partner.
set -euo pipefail

usage="usage: scripts/make-shots.sh [--output <directory>]"
repo=$(cd "$(dirname "$0")/.." && pwd)
out="$repo/.build/docs-shots"
while [ $# -gt 0 ]; do
  case "$1" in
    --output)
      [ $# -ge 2 ] || { echo "$usage" >&2; exit 2; }
      out="$2"; shift ;;
    *) echo "$usage" >&2; exit 2 ;;
  esac
  shift
done

"$repo/scripts/snapshot.sh" docs docs- -- -AppleLanguages '(en)'
snap="$repo/.scratch/snap/docs"

rm -rf "$out"
mkdir -p "$out"
count=0
for file in "$snap"/*-docs-*-day.png "$snap"/*-docs-*-night.png; do
  [ -e "$file" ] || continue
  base=$(basename "$file" .png)
  name=${base#*-docs-}
  case "$name" in
    *-day) name=${name%-day} ;;
  esac
  cp "$file" "$out/$name.png"
  count=$((count + 1))
done

# The readme's picture: the note window, framed as macOS shows a window.
[ -e "$out/index-note.png" ] || { echo "make-shots: no index-note.png for the readme" >&2; exit 1; }
swift "$repo/scripts/frame-window.swift" "$out/index-note.png" "$out/readme-window.png" day
swift "$repo/scripts/frame-window.swift" "$out/index-note-night.png" "$out/readme-window-night.png" night
count=$((count + 2))

missing=0
for file in "$out"/*.png; do
  [ -e "$file" ] || continue
  case "$file" in
    *-night.png) partner=${file%-night.png}.png ;;
    *) partner=${file%.png}-night.png ;;
  esac
  [ -e "$partner" ] || { echo "make-shots: $(basename "$file") has no $(basename "$partner")" >&2; missing=1; }
done
[ "$count" -gt 0 ] || { echo "make-shots: no pictures in $snap" >&2; exit 1; }
[ "$missing" = 0 ] || exit 1
echo "make-shots: $count pictures in $out"
