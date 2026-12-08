#!/bin/bash
# Runs `swift test` on Command Line Tools-only machines, where SwiftPM does not pass a framework search path for
# Testing.framework. Arguments are forwarded, so `--filter` works.
#
# The compiler is also pointed at the testing macro plugin: without it, every test file fails with "external macro
# implementation type 'TestingMacros.…Macro' could not be found".
#
# A test target that crashes or fails to build can drop out of the run while the process still exits 0, so an
# unfiltered run checks that every test target printed its "Test run with N tests" summary line. A filtered run
# (`--filter`/`--skip`) and the informational flags (`--list-tests`, `--help`, `-h`, `--show-codecov-path`) skip the
# check; a mistyped filter runs nothing and exits 0, so read the reported count.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"

developer_dir="$(xcode-select -p)"
frameworks="$developer_dir/Library/Developer/Frameworks"
libraries="$developer_dir/Library/Developer/usr/lib"
plugins="$developer_dir/usr/lib/swift/host/plugins/testing"

filtered=0
for arg in "$@"; do
  case "$arg" in
    --filter*|--skip*|--list-tests|--help|-h|--show-codecov-path) filtered=1 ;;
  esac
done

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

flags=(
  -Xswiftc -F -Xswiftc "$frameworks"
  -Xswiftc -plugin-path -Xswiftc "$plugins"
  -Xlinker -F -Xlinker "$frameworks"
  -Xlinker -rpath -Xlinker "$frameworks"
  -Xlinker -rpath -Xlinker "$libraries"
)

set +e
# The linker's warnings about two missing search paths of a full developer install are dropped (see scripts/build.sh).
swift test "${flags[@]}" "$@" 2>&1 | grep -v "ld: warning: search path '$developer_dir/Developer/" | tee "$log"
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
