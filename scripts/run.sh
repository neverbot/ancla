#!/bin/bash
# Builds and launches the app for manual testing.
#   scripts/run.sh [app arguments…]            # debug executable, unsandboxed, English only
#   scripts/run.sh --bundle [app arguments…]   # release bundle in .build/run-app, sandboxed and localised
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
if [ "${1:-}" = "--bundle" ]; then
  shift
  scripts/make-app.sh --output "$repo/.build/run-app"
  exec "$repo/.build/run-app/Ancla.app/Contents/MacOS/Ancla" "$@"
fi
scripts/build.sh --product Ancla
exec "$(scripts/build.sh --product Ancla --show-bin-path)/Ancla" "$@"
