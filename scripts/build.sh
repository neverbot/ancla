#!/bin/bash
# Builds ancla and forwards any arguments to `swift build`. Every script builds with SwiftPM's default engine, so
# all builds live in one tree under `.build/out`.
#
#   scripts/build.sh                          # build everything
#   scripts/build.sh --configuration release  # or any other `swift build` arguments
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"

# On Command Line Tools the default engine passes the linker two search paths of a full developer install that do
# not exist here; the linker's warning about each is dropped, every other line passes through.
swift build "$@" 2>&1 | { grep -v "ld: warning: search path '$(xcode-select -p)/Developer/" || true; }
