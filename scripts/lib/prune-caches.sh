# Sourced by the build scripts. `prune_build_caches` deletes what two module caches under `.build/out` no longer
# use; the build keeps every copy it ever made, one of every system module per set of compiler flags.
#
#   SDKExplicitPrecompiledModules  one precompiled system module per file (`AppKit-<hash>.pcm`, `.swiftmodule`).
#   ModuleCache.noindex            clang's module cache, one folder per compiler context.
#
# Reads leave no trace: APFS does not update access times when a file is read, and touching a module would change
# the file stamps the build compares and could make it compile again. "Used" is therefore read from what the build
# writes:
#   - A precompiled system module is used while a module map of the build (`<target>-dependencies-<n>.json` under
#     Intermediates.noindex, written by every compile of a target with the exact module files that compile loads)
#     names it. Each run records the names it finds as empty marker files in `.build/module-use/`, so a module
#     counts as used for 7 days after its last mention, or after it was written.
#   - A folder of the clang cache is used when clang wrote a file in it in the last 7 days. Clang rebuilds a
#     module missing from its cache, so a folder pruned while still needed costs one rebuild of its modules.
# Only regular files and folders directly inside those two folders are deleted; any other file is left alone.
# Pruning runs before the build starts, and not at all while another SwiftPM command runs in this tree: SwiftPM
# writes its process ID into `.build/.lock` (without keeping the file open) and leaves it there when it ends.

prune_build_caches() {
  local build="$1/.build"
  local out="$build/out"
  local sdk="$out/SDKExplicitPrecompiledModules"
  local clang="$out/ModuleCache.noindex"
  local use="$build/module-use"
  local week=10080 # minutes
  [ -d "$out" ] || return 0
  local holder
  holder=$(head -c 16 "$build/.lock" 2>/dev/null | tr -cd '0-9') || true
  if [ -n "$holder" ] && ps -p "$holder" -o comm= 2>/dev/null | grep -q swift; then return 0; fi

  local freed=0 kb path name
  # Deletes one entry and adds its size in kilobytes to `freed`.
  _prune_entry() {
    kb=$(du -sk "$1" 2>/dev/null | cut -f1) || true
    if rm -rf -- "$1" 2>/dev/null; then freed=$((freed + ${kb:-0})); fi
  }

  if [ -d "$sdk" ]; then
    mkdir -p "$use"
    # Module paths in the maps are JSON strings with escaped slashes; only the file name after the folder is kept.
    if [ -d "$out/Intermediates.noindex" ]; then
      find "$out/Intermediates.noindex" -type d -name XCBuildData -prune -o \
        -type f -name '*-dependencies-*.json' -print0 \
        | xargs -0 cat 2>/dev/null | tr -d '\\' \
        | { grep -oE 'SDKExplicitPrecompiledModules/[^"/]+' || true; } \
        | sed 's#^SDKExplicitPrecompiledModules/##' | sort -u | tr '\n' '\0' \
        | (cd "$use" && xargs -0 touch --) || true
    fi
    while IFS= read -r -d '' path; do
      name="${path##*/}"
      if [ -f "$use/$name" ] && [ -z "$(find "$use/$name" -mmin -$week)" ]; then rm -f -- "$use/$name"; fi
      [ -f "$use/$name" ] || _prune_entry "$path"
    done < <(find "$sdk" -mindepth 1 -maxdepth 1 -type f \( -name '*.pcm' -o -name '*.swiftmodule' \) \
      -mmin +$week -print0)
    # Folders a build left behind while writing.
    while IFS= read -r -d '' path; do
      [ -n "$(find "$path" -mmin -$week -print -quit)" ] || _prune_entry "$path"
    done < <(find "$sdk" -mindepth 1 -maxdepth 1 -type d -name 'swbuild.tmp.*' -mmin +$week -print0)
    # Markers of modules that are gone.
    while IFS= read -r -d '' path; do
      [ -e "$sdk/${path##*/}" ] || rm -f -- "$path"
    done < <(find "$use" -mindepth 1 -maxdepth 1 -type f -print0)
  fi

  if [ -d "$clang" ]; then
    while IFS= read -r -d '' path; do
      [ -n "$(find "$path" -mmin -$week -print -quit)" ] || _prune_entry "$path"
    done < <(find "$clang" -mindepth 1 -maxdepth 1 -type d -print0)
  fi

  unset -f _prune_entry
  if [ "$freed" -gt 0 ]; then
    if [ "$freed" -ge 1048576 ]; then
      echo "pruned $(awk "BEGIN { printf \"%.1f\", $freed / 1048576 }") GB of unused build caches" >&2
    else
      echo "pruned $(((freed + 1023) / 1024)) MB of unused build caches" >&2
    fi
  fi
}
