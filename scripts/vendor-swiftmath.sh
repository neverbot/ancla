#!/bin/bash
# Replaces the vendored SwiftMath sources with those of the given release tag, copied unmodified, with the three
# math fonts the themes use and their math tables, and prints the tag's commit for third-party-licenses.md.
#
#   scripts/vendor-swiftmath.sh 1.8.0
#
# Sources/SwiftMath/SwiftMath holds the release's sources; Sources/SwiftMath/Additions holds our own files, kept.
# Afterwards: update the version and commit in third-party-licenses.md, check that each font's licence and version
# still match packaging/licenses (latin-modern-math.txt, libertinus-math.txt, fira-math.txt), then run
# scripts/test.sh.
set -euo pipefail

[ $# -eq 1 ] || { echo "usage: scripts/vendor-swiftmath.sh <SwiftMath tag>" >&2; exit 2; }
repo="$(cd "$(dirname "$0")/.." && pwd)"
target="$repo/Sources/SwiftMath/SwiftMath"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

git -c advice.detachedHead=false clone -q --depth 1 -b "$1" https://github.com/mgriebling/SwiftMath.git "$work/swiftmath"
upstream="$work/swiftmath/Sources/SwiftMath"
[ -d "$upstream/MathRender" ] || { echo "the release has no Sources/SwiftMath/MathRender" >&2; exit 1; }

rm -rf "$target"
mkdir -p "$target/mathFonts.bundle"
cp -R "$upstream/MathBundle" "$upstream/MathRender" "$target/"
# The one change to the sources: the tokenization files lose the "Created by" line of their header comment, which
# names a tool and no author.
find "$target/MathRender" -name '*Tokeniz*.swift' -o -path '*/Tokenization/*.swift' | while IFS= read -r file; do
  sed -i '' -E '/^\/\/  Created by [^,]* on 2025-12-16\.$/d' "$file"
done
for font in latinmodern-math LibertinusMath-Regular FiraMath-Regular; do
  cp "$upstream/mathFonts.bundle/$font.otf" "$upstream/mathFonts.bundle/$font.plist" "$target/mathFonts.bundle/"
done

mkdir -p "$repo/packaging/licenses"
cp "$work/swiftmath/LICENSE" "$repo/packaging/licenses/swiftmath.txt"
# The bundle's LICENSE is the licence of the code SwiftMath is translated from.
cp "$upstream/mathFonts.bundle/LICENSE" "$repo/packaging/licenses/iosmath.txt"

echo "SwiftMath $1: $(git -C "$work/swiftmath" rev-parse HEAD)"
