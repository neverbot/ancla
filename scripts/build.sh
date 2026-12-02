#!/bin/bash
# Builds ancla with the build engine pinned, and forwards any arguments to `swift build`.
#
# SwiftPM's two build engines keep separate object trees: the default one fills `.build/out`, the native one
# `.build/<triple>`. `scripts/test.sh` pins the native engine, because the default one fails at random with the
# `TestingMacros` error; a bare `swift build` beside it would compile everything a second time into another tree.
#
#   scripts/build.sh                          # build everything
#   scripts/build.sh --product ancla-cli      # or any other `swift build` arguments
#
# The flag is deprecated in SwiftPM. When it goes, revisit this script and `scripts/test.sh` together.
set -euo pipefail

exec swift build --build-system native "$@"
