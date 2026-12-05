#!/bin/bash
# Replaces the vendored libgit2 sources with those of the given release, copied unmodified, after checking the
# SHA-256 of the release tarball. Keeps Sources/CLibgit2/features/git2_features.h and rewrites the module map.
#
#   scripts/vendor-libgit2.sh 1.9.7 1a4fbe7589e814777ae76b64734ad80f4ecad22cd33a22682a2aaea4ae5375e7
#
# Afterwards: compare the release's src/util/git2_features.h.in with features/git2_features.h, update the version
# and commit in third-party-licenses.md, compare the licence notices in source file headers with
# packaging/licenses/libgit2-notices.txt, then run scripts/test.sh.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: scripts/vendor-libgit2.sh <version> <sha256 of the tarball>" >&2; exit 2; }
version="$1" expected="$2"
repo="$(cd "$(dirname "$0")/.." && pwd)"
target="$repo/Sources/CLibgit2"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl -fsSL --retry 3 -o "$work/libgit2.tar.gz" "https://github.com/libgit2/libgit2/archive/refs/tags/v$version.tar.gz"
actual="$(shasum -a 256 "$work/libgit2.tar.gz" | awk '{print $1}')"
[ "$actual" = "$expected" ] || { echo "checksum mismatch: expected $expected, got $actual" >&2; exit 1; }
tar -xzf "$work/libgit2.tar.gz" -C "$work"
upstream="$work/libgit2-$version"
[ -f "$upstream/include/git2.h" ] || { echo "the tarball has no libgit2-$version/include/git2.h" >&2; exit 1; }

rm -rf "$target/include" "$target/src" "$target/deps"
mkdir -p "$target/src" "$target/deps"
cp -R "$upstream/include" "$target/include"
cp -R "$upstream/src/libgit2" "$upstream/src/util" "$target/src/"
cp -R "$upstream/deps/xdiff" "$upstream/deps/llhttp" "$target/deps/"

# Parts this build does not compile: other platforms, other TLS and hash backends, build files and templates.
rm -rf "$target/src/util/win32" "$target/src/util/allocators/win32_leakcheck.c" \
  "$target/src/util/hash/openssl.c" "$target/src/util/hash/openssl.h" \
  "$target/src/util/hash/mbedtls.c" "$target/src/util/hash/mbedtls.h" \
  "$target/src/util/hash/win32.c" "$target/src/util/hash/win32.h" \
  "$target/src/util/hash/common_crypto.c" "$target/src/util/hash/common_crypto.h"
find "$target/include" "$target/src" "$target/deps" \
  \( -name CMakeLists.txt -o -name '*.in' -o -name '*.rc' \) -delete

# The module map is ours. It names the headers Swift imports; an umbrella directory would also pull in
# git2/stdint.h (for compilers without stdint.h) and every git2/sys header.
cat > "$target/include/module.modulemap" <<'MAP'
module CLibgit2 {
    header "git2.h"
    header "git2/sys/transport.h"
    header "git2/sys/credential.h"
    header "git2/sys/config.h"
    header "git2/sys/errors.h"
    link "z"
    link "iconv"
    export *
}
MAP

mkdir -p "$repo/packaging/licenses"
cp "$upstream/COPYING" "$repo/packaging/licenses/libgit2.txt"
grep -q "LIBGIT2_VERSION *\"$version\"" "$target/include/git2/version.h" \
  || { echo "include/git2/version.h does not say $version" >&2; exit 1; }
echo "libgit2 $version vendored. Tarball SHA-256 $actual."
