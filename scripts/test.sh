#!/bin/bash
# Runs `swift test` on Command Line Tools-only machines, where SwiftPM does not pass a framework search path for
# Testing.framework. Arguments are forwarded, so `--filter` works.
#
# The build system is pinned to `native`: SwiftPM's default engine fails here at random with "external macro
# implementation type 'TestingMacros.…Macro' could not be found", blamed on whichever test file the compiler reached
# first. Pass an explicit `--build-system` to override.
#
# A test target that crashes or fails to build can drop out of the run while the process still exits 0, so an
# unfiltered run checks the number of "Test run with N tests" summary lines: one under `native` (all targets share
# one bundle), one per test target otherwise. A filtered run (`--filter`/`--skip`) and the informational flags (`--list-tests`, `--help`, `-h`,
# `--show-codecov-path`) skip the check; a mistyped
# filter runs nothing and exits 0, so read the reported count.
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo"

developer_dir="$(xcode-select -p)"
frameworks="$developer_dir/Library/Developer/Frameworks"
libraries="$developer_dir/Library/Developer/usr/lib"

filtered=0
chosen_system=""
previous=""
for arg in "$@"; do
  case "$arg" in
    --filter*|--skip*|--list-tests|--help|-h|--show-codecov-path) filtered=1 ;;
    --build-system=*) chosen_system="${arg#--build-system=}" ;;
  esac
  if [ "$previous" = "--build-system" ]; then chosen_system="$arg"; fi
  previous="$arg"
done

log="$(mktemp)"
trap 'rm -f "$log"' EXIT

flags=(
  -Xswiftc -F -Xswiftc "$frameworks"
  -Xlinker -F -Xlinker "$frameworks"
  -Xlinker -rpath -Xlinker "$frameworks"
  -Xlinker -rpath -Xlinker "$libraries"
)

set +e
if [ -z "$chosen_system" ]; then
  chosen_system="native"
  swift test --build-system native "${flags[@]}" "$@" 2>&1 | tee "$log"
else
  swift test "${flags[@]}" "$@" 2>&1 | tee "$log"
fi
status="${PIPESTATUS[0]}"
set -e

if [ "$filtered" -eq 0 ]; then
  if [ "$chosen_system" = "native" ]; then
    expected=1
  else
    expected="$(grep -c '^[[:space:]]*\.testTarget(' "$repo/Package.swift" || true)"
  fi
  # SwiftPM's warning about the pinned build system goes to stderr and can land in the middle of the summary line;
  # it is removed with its newline before counting.
  reported="$(awk -v w="warning: '--build-system native' has been deprecated" \
      '{ while ((i = index($0, w)) > 0) { rest = ""; getline rest; $0 = substr($0, 1, i - 1) rest } print }' "$log" \
    | grep -cE '^(✔|✘) Test run with [0-9]+ tests? in [0-9]+ suites? (passed|failed)' || true)"
  if [ "$reported" -ne "$expected" ]; then
    echo "scripts/test.sh: expected $expected test summary line(s) under --build-system $chosen_system, got $reported." >&2
    echo "scripts/test.sh: a target's run did not report; look for a build failure or a crash above." >&2
    status=1
  fi
fi

exit "$status"
