#!/bin/bash
# Runs snapshot mode in the debug bundle and leaves the images in .scratch/snap/<topic>/, emptied first.
#   scripts/snapshot.sh <topic> [steps] [-- app arguments…]
#     steps: comma-separated words; a step runs when its name contains one of them (all steps when omitted)
#   scripts/snapshot.sh tables tables,frame
#   scripts/snapshot.sh save-es git-popover -- -AppleLanguages '(es)'
# The sandboxed app writes into its container; the images are moved out when it quits. The app never comes to the
# front, so the keyboard stays with whatever is in use.
set -euo pipefail
usage="usage: scripts/snapshot.sh <topic> [steps] [-- app arguments…]"
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
[ $# -ge 1 ] || { echo "$usage" >&2; exit 2; }
topic="$1"; shift
case "$topic" in ""|*/*|.*) echo "$usage" >&2; exit 2 ;; esac
steps=""
if [ $# -ge 1 ] && [ "$1" != "--" ]; then steps="$1"; shift; fi
[ "${1:-}" != "--" ] || shift

target="$repo/.scratch/snap/$topic"
bundle_id="$(plutil -extract CFBundleIdentifier raw "$repo/packaging/Info.plist")"
container="$HOME/Library/Containers/$bundle_id/Data/tmp/ancla-snap/$topic"
rm -rf "$target" "$container"
mkdir -p "$target"

scripts/make-app.sh --debug --output "$repo/.build/run-app" >/dev/null
set +e
ANCLA_SNAPSHOT="$target" ANCLA_SNAPSHOT_ONLY="$steps" "$repo/.build/run-app/Ancla.app/Contents/MacOS/Ancla" "$@"
status=$?
set -e
if [ -d "$container" ]; then
  find "$container" -maxdepth 1 -type f -exec mv {} "$target/" \;
  rm -rf "$container"
fi
echo "snapshot: $(find "$target" -maxdepth 1 -name '*.png' | wc -l | tr -d ' ') images in $target"
exit "$status"
