#!/bin/bash
# Runs `swift test` with the flags in scripts/lib/swift-flags.sh, which Command Line Tools-only machines need for
# Testing.framework and its macros. Arguments are forwarded, so `--filter` works.
#
# A test target that crashes or fails to build can drop out of the run while the process still exits 0, so an
# unfiltered run checks that every test target printed its "Test run with N tests" summary line. A filtered run
# (`--filter`/`--skip`) and the informational flags (`--list-tests`, `--help`, `-h`, `--show-codecov-path`) skip the
# check; a mistyped filter runs nothing and exits 0, so read the reported count.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"

source scripts/lib/swift-flags.sh
source "$repo/scripts/lib/prune-caches.sh"
prune_build_caches "$repo"

filtered=0
for arg in "$@"; do
  case "$arg" in
    --filter*|--skip*|--list-tests|--help|-h|--show-codecov-path) filtered=1 ;;
  esac
done

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

set +e
swift test "${swift_flags[@]}" "$@" 2>&1 | drop_missing_search_paths | tee "$log"
status="${PIPESTATUS[0]}"
set -e

if [ "$filtered" -eq 0 ]; then
  expected="$(grep -c '^[[:space:]]*\.testTarget(' "$repo/Package.swift" || true)"
  reported="$(grep -cE '^(✔|✘) Test run with [0-9]+ tests? in [0-9]+ suites? (passed|failed)' "$log" || true)"
  if [ "$reported" -ne "$expected" ]; then
    echo "scripts/test.sh: expected $expected test summary line(s), one per test target, got $reported." >&2
    echo "scripts/test.sh: a target's run did not report; look for a build failure or a crash above." >&2
    status=1
  fi
fi

exit "$status"
