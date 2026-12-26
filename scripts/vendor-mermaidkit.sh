#!/bin/bash
# Replaces the vendored MermaidKit sources with those of the given release tag and prints the tag's commit for
# third-party-licenses.md.
#
#   scripts/vendor-mermaidkit.sh v2.9.1
#
# Only the Swift sources of the MermaidLayout and MermaidRender targets are copied, into Sources/MermaidLayout and
# Sources/MermaidRender; the release's other targets, tests, tools, documentation catalogues and the Linux drawing
# layer (PlatformLinux.swift, compiled only where Cairo is linked) are left out. The copied files are unmodified.
# Afterwards: update the version and commit in third-party-licenses.md, then run scripts/test.sh.
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: scripts/vendor-mermaidkit.sh <MermaidKit tag>" >&2; exit 2; }
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

git -c advice.detachedHead=false clone -q --depth 1 -b "$1" https://github.com/2389-research/MermaidKit.git \
  "$work/mermaidkit"
for target in MermaidLayout MermaidRender; do
  upstream="$work/mermaidkit/Sources/$target"
  [ -d "$upstream" ] || { echo "the release has no Sources/$target" >&2; exit 1; }
  rm -rf "${repo:?}/Sources/$target"
  mkdir -p "$repo/Sources/$target"
  find "$upstream" -maxdepth 1 -type f -name '*.swift' ! -name 'PlatformLinux.swift' \
    -exec cp {} "$repo/Sources/$target/" \;
done

mkdir -p "$repo/packaging/licenses"
cp "$work/mermaidkit/LICENSE" "$repo/packaging/licenses/mermaidkit.txt"

echo "MermaidKit $1: $(git -C "$work/mermaidkit" rev-parse HEAD)"
