#!/bin/bash
# Builds and launches the app for manual testing.
#   scripts/run.sh [app arguments…]                         # debug executable, unsandboxed, English only
#   scripts/run.sh --bundle [app arguments…]                # release bundle in .build/run-app, sandboxed and localised
#   scripts/run.sh --bundle --development [app arguments…]  # the same bundle with snapshot mode and the probe
#
# Snapshot mode (`ANCLA_SNAPSHOT=<dir>`) and the performance probe (`ANCLA_PERF=1`) exist only in the debug
# executable and in a `--development` bundle; a localised snapshot run, for example:
#   ANCLA_SNAPSHOT=<dir> scripts/run.sh --bundle --development -AppleLanguages '(es)'
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
if [ "${1:-}" = "--bundle" ]; then
  shift
  options=()
  if [ "${1:-}" = "--development" ]; then
    shift
    options+=(--development)
  fi
  scripts/make-app.sh --output "$repo/.build/run-app" ${options[@]+"${options[@]}"}
  exec "$repo/.build/run-app/Ancla.app/Contents/MacOS/Ancla" "$@"
fi
scripts/build.sh --product Ancla
exec "$(scripts/build.sh --product Ancla --show-bin-path)/Ancla" "$@"
