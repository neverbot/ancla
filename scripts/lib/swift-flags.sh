# Sourced by the build scripts. Every build of the debug configuration passes the same flags, so tests, the app run
# by hand and snapshot runs reuse one set of compiled objects.
#
# libgit2 is a git submodule; without it the build stops with errors that do not name the cause.
libgit2_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/Sources/CLibgit2/libgit2"
if [ ! -f "$libgit2_dir/include/git2.h" ]; then
  echo "error: the libgit2 submodule in Sources/CLibgit2/libgit2 is missing." >&2
  echo "Clone with \`git clone --recursive\`, or run \`git submodule update --init\` in this repository." >&2
  exit 1
fi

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
