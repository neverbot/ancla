#!/bin/bash
# Builds Ancla.app with Command Line Tools only: release build, icon, bundle layout, fonts, math fonts, translations,
# licence notices, ad-hoc signature with the hardened runtime and the App Sandbox, verification.
# usage: scripts/make-app.sh [--output <directory>] [--development | --debug]      # default: dist/
#
# A release build has no snapshot mode and no performance probe. `--development` compiles them in (the
# `ANCLA_DEVELOPMENT` condition), still optimised, for timings; switching between the two rebuilds the release tree.
# `--debug` bundles the debug build that scripts/build.sh and scripts/test.sh compile, with snapshot mode and the
# probe, for running the app by hand and for snapshots (scripts/run.sh, scripts/snapshot.sh). It is never
# distributed: it keeps this machine's paths in its debug information.
set -euo pipefail

usage="usage: scripts/make-app.sh [--output <directory>] [--development | --debug]"
repo=$(cd "$(dirname "$0")/.." && pwd)
out="$repo/dist"
development=0
debug=0
while [ $# -gt 0 ]; do
  case "$1" in
    --output)
      [ $# -ge 2 ] || { echo "$usage" >&2; exit 2; }
      mkdir -p "$2"; out=$(cd "$2" && pwd); shift ;;
    --development) development=1 ;;
    --debug) debug=1; development=1 ;;
    *) echo "$usage" >&2; exit 2 ;;
  esac
  shift
done
app="$out/Ancla.app"
entitlements="$repo/packaging/ancla.entitlements"

# 1. Build on the same engine as scripts/build.sh and scripts/test.sh, so `--show-bin-path` names the binary that
#    was just compiled. A debug bundle takes the debug build with exactly their flags, so it reuses their objects.
#    In release, the prefix maps keep absolute source paths out of the binary; mapping only Sources (not the
#    repository root) leaves Clang's module cache under .build working.
source "$repo/scripts/lib/swift-flags.sh"
if [ "$debug" = 1 ]; then
  flags=("${swift_flags[@]}")
else
  flags=(-c release
    -Xswiftc -file-prefix-map -Xswiftc "$repo/Sources=Sources"
    -Xcc -ffile-prefix-map="$repo/Sources=Sources")
  [ "$development" = 0 ] || flags+=(-Xswiftc -DANCLA_DEVELOPMENT)
fi
# The debug build compiles every product, as scripts/build.sh does: building one product alone invalidates the
# objects the other scripts left, and the next build of theirs starts over.
product=(--product Ancla)
[ "$debug" = 0 ] || product=()
(cd "$repo" && swift build "${flags[@]}" "${product[@]+"${product[@]}"}") 2>&1 | drop_missing_search_paths
bin_dir=$(cd "$repo" && swift build "${flags[@]}" --show-bin-path)

# 2. Icon, regenerated only when its script changes.
icon_dir="$repo/.build/ancla-icon"
if [ ! -f "$icon_dir/AppIcon.icns" ] || [ "$repo/scripts/make-icon.swift" -nt "$icon_dir/AppIcon.icns" ]; then
  rm -rf "$icon_dir"
  mkdir -p "$icon_dir"
  swift "$repo/scripts/make-icon.swift" "$icon_dir/AppIcon.iconset"
  iconutil -c icns -o "$icon_dir/AppIcon.icns" "$icon_dir/AppIcon.iconset"
fi

# 3. Bundle layout.
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/fonts" "$app/Contents/Resources/licenses"
cp "$repo/packaging/Info.plist" "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist" >/dev/null
exe="$app/Contents/MacOS/Ancla"
cp "$bin_dir/Ancla" "$exe"
cp "$icon_dir/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
# FontRegistry registers every .ttf and .otf in Contents/Resources/fonts.
for font in "$repo"/packaging/fonts/*/*; do
  case "$font" in
    *.ttf|*.otf) cp "$font" "$app/Contents/Resources/fonts/" ;;
  esac
done
# The math fonts the themes use and their math tables, from SwiftMath's release, read by SwiftMath from the folder
# FontRegistry names to it.
mkdir -p "$app/Contents/Resources/mathFonts.bundle"
math_fonts="$repo/Sources/SwiftMath/SwiftMath/Sources/SwiftMath/mathFonts.bundle"
for font in latinmodern-math LibertinusMath-Regular FiraMath-Regular; do
  cp "$math_fonts/$font.otf" "$math_fonts/$font.plist" "$app/Contents/Resources/mathFonts.bundle/"
done
# Bundles with snapshot mode carry the example notes that snapshot steps open.
if [ "$development" = 1 ]; then
  mkdir -p "$app/Contents/Resources/examples"
  cp "$repo"/Tests/AnclaEditorTests/Fixtures/*.md "$app/Contents/Resources/examples/"
fi
for table in "$repo"/packaging/*.lproj; do
  plutil -lint "$table/Localizable.strings" >/dev/null
  cp -R "$table" "$app/Contents/Resources/"
done
cp "$repo/license.md" "$repo/third-party-licenses.md" "$repo"/packaging/licenses/*.txt "$app/Contents/Resources/licenses/"

# 4. Replace SwiftPM's build-machine rpaths with the bundle-relative one.
#    The linker signs debug builds; that signature goes first, since the bundle is signed again at the end.
codesign --remove-signature "$exe" 2>/dev/null || true
otool -l "$exe" | awk '/cmd LC_RPATH/ { getline; getline; print $2 }' | while IFS= read -r rpath; do
  [ -n "$rpath" ] || continue
  install_name_tool -delete_rpath "$rpath" "$exe"
done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$exe"

# 5. The executable links system libraries only.
# `|| true`: grep exits 1 when every dependency is a system one, which pipefail + set -e would turn into an abort.
outside=$({ otool -L "$exe" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/System/Library/|/usr/lib/)' || true; })
[ -z "$outside" ] || { echo "the executable links libraries outside the system: $outside" >&2; exit 1; }

# 6. No absolute paths from this machine in a release executable, and without --development no development aids.
if [ "$debug" = 0 ]; then
  leaks=$(strings -a "$exe" | grep -c "$HOME" || true)
  [ "$leaks" = 0 ] || { echo "the executable contains $leaks strings with the home directory path" >&2; exit 1; }
fi
if [ "$development" = 0 ]; then
  aids=$(strings -a "$exe" | grep -c -E 'ANCLA_(SNAPSHOT|PERF|MEMORY)' || true)
  [ "$aids" = 0 ] || { echo "the release executable contains snapshot or probe code" >&2; exit 1; }
fi

# 7. Sign. The bundle holds no other code, so signing inside-out is signing the bundle (never --deep).
codesign --force --options runtime --timestamp=none --entitlements "$entitlements" --sign - "$app"

# 8. Verify.
codesign --verify --strict --verbose=2 "$app"
signed=$(codesign -d --entitlements - --xml "$app" 2>/dev/null)
for key in com.apple.security.app-sandbox com.apple.security.files.user-selected.read-write \
  com.apple.security.files.bookmarks.app-scope com.apple.security.network.client; do
  grep -q "$key" <<<"$signed" || { echo "entitlement $key missing from the signature" >&2; exit 1; }
done
codesign -dvv "$app" 2>&1 | grep -E '^(Identifier|Format|CodeDirectory|Signature)='
du -sh "$app"
