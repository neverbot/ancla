#!/bin/bash
# Builds and launches the app for trying it by hand.
#   scripts/run.sh [app arguments…]                          # debug bundle in .build/run-app: sandboxed, localised,
#                                                            # with snapshot mode and the probe
#   scripts/run.sh --release [app arguments…]                # the release bundle, as distributed
#   scripts/run.sh --release --development [app arguments…]  # release with snapshot mode and the probe, for timings
#
# The debug bundle is built from the same objects as scripts/build.sh and scripts/test.sh, and snapshots
# (scripts/snapshot.sh) run in it too.
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
options=(--debug)
if [ "${1:-}" = "--release" ]; then
  shift
  options=()
  if [ "${1:-}" = "--development" ]; then
    shift
    options=(--development)
  fi
fi
scripts/make-app.sh --output "$repo/.build/run-app" "${options[@]+"${options[@]}"}" >/dev/null
exec "$repo/.build/run-app/Ancla.app/Contents/MacOS/Ancla" "$@"
