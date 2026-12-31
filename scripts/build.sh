#!/bin/bash
# Builds ancla and forwards any arguments to `swift build`. Every script builds with SwiftPM's default engine and
# the flags in scripts/lib/swift-flags.sh, so all builds live in one tree under `.build/out`.
#
#   scripts/build.sh                          # build everything
#   scripts/build.sh --configuration release  # or any other `swift build` arguments
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"
source scripts/lib/swift-flags.sh
source "$repo/scripts/lib/prune-caches.sh"
prune_build_caches "$repo"

swift build "${swift_flags[@]}" "$@" 2>&1 | drop_missing_search_paths
