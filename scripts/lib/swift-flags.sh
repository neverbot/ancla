# Sourced by the build scripts. Every build of the debug configuration passes the same flags, so tests, the app run
# by hand and snapshot runs reuse one set of compiled objects.
#
# libgit2, the tree-sitter runtime and SwiftMath are git submodules; without them the build stops with errors that do
# not name the cause. Each is checked through one file it holds.
sources_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/Sources"
for check in CLibgit2/libgit2:include/git2.h CTreeSitter/tree-sitter:lib/src/lib.c \
  SwiftMath/SwiftMath:Sources/SwiftMath/MathRender/MTFont.swift; do
  submodule="${check%%:*}"
  if [ ! -f "$sources_dir/$submodule/${check#*:}" ]; then
    echo "error: the git submodule in Sources/$submodule is missing." >&2
    echo "Clone with \`git clone --recursive\`, or run \`git submodule update --init\` in this repository." >&2
    exit 1
  fi
done

# On Command Line Tools-only machines SwiftPM finds neither Testing.framework nor the testing macro plugin; without
# the plugin path every test file fails with "external macro implementation type 'TestingMacros.…Macro' could not
# be found".
developer_dir="$(xcode-select -p)"
swift_flags=(
  -Xswiftc -F -Xswiftc "$developer_dir/Library/Developer/Frameworks"
  -Xswiftc -plugin-path -Xswiftc "$developer_dir/usr/lib/swift/host/plugins/testing"
  -Xlinker -F -Xlinker "$developer_dir/Library/Developer/Frameworks"
  -Xlinker -rpath -Xlinker "$developer_dir/Library/Developer/Frameworks"
  -Xlinker -rpath -Xlinker "$developer_dir/Library/Developer/usr/lib"
)

# SwiftPM's default engine passes the linker two search paths of a full developer install, which do not exist on
# Command Line Tools; this drops the linker's warning about each and passes every other line through.
drop_missing_search_paths() {
  grep -v "ld: warning: search path '$developer_dir/Developer/" || true
}
