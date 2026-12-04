#!/bin/bash
# Replaces the bundled fonts in packaging/fonts and their licence texts in packaging/licenses with the files of
# the pinned releases below, copied unmodified. Every download is checked against its SHA-256.
#
#   scripts/fetch-fonts.sh                  # download, verify, copy
#   scripts/fetch-fonts.sh --print-hashes   # download and print the SHA-256 of each download, copy nothing
#
# Afterwards: update the versions in third-party-licenses.md, then run scripts/test.sh.
set -euo pipefail

print_hashes=0
case "${1:-}" in
  "") ;;
  --print-hashes) print_hashes=1 ;;
  *) echo "usage: scripts/fetch-fonts.sh [--print-hashes]" >&2; exit 2 ;;
esac

repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

plex_mono_zip="https://github.com/IBM/plex/releases/download/%40ibm%2Fplex-mono%402.5.0/ibm-plex-mono.zip"
plex_sans_zip="https://github.com/IBM/plex/releases/download/%40ibm%2Fplex-sans%401.3.6/ibm-plex-sans.zip"
source_serif_zip="https://github.com/adobe-fonts/source-serif/releases/download/4.005R/source-serif-4.005_Desktop.zip"
writer_duo="https://raw.githubusercontent.com/iaolo/iA-Fonts/c6588670c71e9ac628acc27b72cde4bf12726b7f/iA%20Writer%20Duo"

# Download name, URL, SHA-256.
downloads=(
  "ibm-plex-mono.zip|$plex_mono_zip|6d23f01257663d8cc49a0d64c22ced630b79e0e2a0ac08a0da86e9a38bbc481c"
  "ibm-plex-sans.zip|$plex_sans_zip|a52bd405930040a6bfdb5c8aff67f1b7205538999986e2186d8f8895ca6a5de1"
  "source-serif-4.zip|$source_serif_zip|549fdb8f9a682bd06944298621404969f6de77c2e422ff3b8244a1dcd6a0c425"
  "iAWriterDuoS-Regular.ttf|$writer_duo/Static/iAWriterDuoS-Regular.ttf|454a20d2b4569ba66810f0f710bb022065cbaac11c82fdcef677545ab27329f2"
  "iAWriterDuoS-Italic.ttf|$writer_duo/Static/iAWriterDuoS-Italic.ttf|8e15abab476026abd362d079fd519e9c1220e0ab32b3ce3e4c13695af53e7153"
  "iAWriterDuoS-Bold.ttf|$writer_duo/Static/iAWriterDuoS-Bold.ttf|779963585007973753ba1c4aa85d67b21c29854c1f9730411d80dc0c879b0908"
  "iAWriterDuoS-BoldItalic.ttf|$writer_duo/Static/iAWriterDuoS-BoldItalic.ttf|830443f3ec75a277ec00917a7ed0523a93869ea9a7ea5f8d9f1d643b25b6cd47"
  "writer-duo-LICENSE.md|$writer_duo/LICENSE.md|2eb84d6d03a9af6e99816f82f50a77c26e7ff6681293f4619cd33a392a8c13b6"
)

mkdir -p "$work/downloads"
for entry in "${downloads[@]}"; do
  IFS='|' read -r name url expected <<< "$entry"
  curl -fsSL -o "$work/downloads/$name" "$url"
  actual="$(shasum -a 256 "$work/downloads/$name" | cut -d ' ' -f 1)"
  if [ "$print_hashes" -eq 1 ]; then
    echo "$actual  $name"
  elif [ "$actual" != "$expected" ]; then
    echo "SHA-256 mismatch for $name: expected $expected, got $actual" >&2
    exit 1
  fi
done
[ "$print_hashes" -eq 0 ] || exit 0

unzip -q "$work/downloads/ibm-plex-mono.zip" -d "$work/plex-mono"
unzip -q "$work/downloads/ibm-plex-sans.zip" -d "$work/plex-sans"
unzip -q "$work/downloads/source-serif-4.zip" -d "$work/source-serif-4"

if ! cmp -s "$work/plex-mono/ibm-plex-mono/LICENSE.txt" "$work/plex-sans/ibm-plex-sans/LICENSE.txt"; then
  echo "The IBM Plex Mono and IBM Plex Sans licence texts differ; ship both." >&2
  exit 1
fi

# copy_fonts <folder in packaging/fonts> <source folder> <file>…
copy_fonts() {
  local target="$repo/packaging/fonts/$1" source="$2"
  shift 2
  rm -rf "$target"
  mkdir -p "$target"
  for file in "$@"; do cp "$source/$file" "$target/$file"; done
}

copy_fonts plex-mono "$work/plex-mono/ibm-plex-mono/fonts/complete/ttf" \
  IBMPlexMono-Regular.ttf IBMPlexMono-Italic.ttf IBMPlexMono-Bold.ttf IBMPlexMono-BoldItalic.ttf
copy_fonts plex-sans "$work/plex-sans/ibm-plex-sans/fonts/complete/ttf" \
  IBMPlexSans-Regular.ttf IBMPlexSans-Italic.ttf IBMPlexSans-SemiBold.ttf IBMPlexSans-SemiBoldItalic.ttf \
  IBMPlexSans-Bold.ttf IBMPlexSans-BoldItalic.ttf
copy_fonts source-serif-4 "$work/source-serif-4/source-serif-4.005_Desktop/OTF" \
  SourceSerif4-Regular.otf SourceSerif4-It.otf SourceSerif4-Semibold.otf SourceSerif4-SemiboldIt.otf \
  SourceSerif4-Bold.otf SourceSerif4-BoldIt.otf
copy_fonts writer-duo "$work/downloads" \
  iAWriterDuoS-Regular.ttf iAWriterDuoS-Italic.ttf iAWriterDuoS-Bold.ttf iAWriterDuoS-BoldItalic.ttf

mkdir -p "$repo/packaging/licenses"
cp "$work/plex-mono/ibm-plex-mono/LICENSE.txt" "$repo/packaging/licenses/ibm-plex.txt"
cp "$work/source-serif-4/source-serif-4.005_Desktop/LICENSE.md" "$repo/packaging/licenses/source-serif-4.txt"
cp "$work/downloads/writer-duo-LICENSE.md" "$repo/packaging/licenses/writer-duo.txt"
chmod 644 "$repo"/packaging/fonts/*/* "$repo"/packaging/licenses/{ibm-plex,source-serif-4,writer-duo}.txt

du -sh "$repo/packaging/fonts"
