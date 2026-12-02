#!/bin/bash
# Replaces the vendored tree-sitter runtime and markdown grammars with the sources of the given release tags,
# copied unmodified, and prints the commit of each tag for third-party-licenses.md.
#
#   scripts/vendor-tree-sitter.sh v0.27.2 v0.5.4
#
# Afterwards: update the versions and commits in third-party-licenses.md, then run scripts/test.sh.
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: scripts/vendor-tree-sitter.sh <tree-sitter tag> <tree-sitter-markdown tag>" >&2; exit 2; }
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

git clone -q --depth 1 -b "$1" https://github.com/tree-sitter/tree-sitter.git "$work/runtime"
git clone -q --depth 1 -b "$2" https://github.com/tree-sitter-grammars/tree-sitter-markdown.git "$work/markdown"

mkdir -p "$repo/packaging/licenses"

runtime="$repo/Sources/CTreeSitter"
rm -rf "$runtime"
mkdir -p "$runtime"
cp -R "$work/runtime/lib/src" "$runtime/src"
cp -R "$work/runtime/lib/include" "$runtime/include"
cp "$work/runtime/LICENSE" "$repo/packaging/licenses/tree-sitter.txt"
cp "$work/runtime/lib/src/unicode/LICENSE" "$repo/packaging/licenses/icu.txt"

vendor_grammar() {
  local grammar="$1" target="$2"
  rm -rf "$target"
  mkdir -p "$target/include"
  cp -R "$work/markdown/$grammar/src" "$target/src"
  rm -f "$target/src/grammar.json" "$target/src/node-types.json"
  cp "$work/markdown/$grammar/bindings/swift/"*/*.h "$target/include/"
}
vendor_grammar tree-sitter-markdown "$repo/Sources/CTreeSitterMarkdown"
vendor_grammar tree-sitter-markdown-inline "$repo/Sources/CTreeSitterMarkdownInline"
cp "$work/markdown/LICENSE" "$repo/packaging/licenses/tree-sitter-markdown.txt"

echo "tree-sitter $1: $(git -C "$work/runtime" rev-parse HEAD)"
echo "tree-sitter-markdown $2: $(git -C "$work/markdown" rev-parse HEAD)"
