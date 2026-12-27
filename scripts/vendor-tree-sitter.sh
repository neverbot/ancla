#!/bin/bash
# Replaces the vendored tree-sitter runtime with the sources of the given release tag, copied unmodified, and prints
# the tag's commit for third-party-licenses.md.
#
#   scripts/vendor-tree-sitter.sh v0.27.2
#
# Afterwards: update the version and commit in third-party-licenses.md, then run scripts/test.sh.
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: scripts/vendor-tree-sitter.sh <tree-sitter tag>" >&2; exit 2; }
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

git clone -q --depth 1 -b "$1" https://github.com/tree-sitter/tree-sitter.git "$work/runtime"

mkdir -p "$repo/packaging/licenses"

runtime="$repo/Sources/CTreeSitter"
rm -rf "$runtime"
mkdir -p "$runtime"
cp -R "$work/runtime/lib/src" "$runtime/src"
cp -R "$work/runtime/lib/include" "$runtime/include"
cp "$work/runtime/LICENSE" "$repo/packaging/licenses/tree-sitter.txt"
cp "$work/runtime/lib/src/unicode/LICENSE" "$repo/packaging/licenses/icu.txt"

echo "tree-sitter $1: $(git -C "$work/runtime" rev-parse HEAD)"
