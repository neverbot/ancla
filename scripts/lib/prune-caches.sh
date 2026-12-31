# Sourced by the build scripts. `prune_build_caches` deletes what the caches under `.build/out` no longer use; the
# build keeps every copy it ever made, one per set of compiler flags or per SDK.
#
#   SDKExplicitPrecompiledModules                    precompiled system modules (`AppKit-<hash>.pcm`, `.swiftmodule`)
#   Intermediates.noindex/ExplicitPrecompiledModules clang modules of the C targets, each `.pcm` with its `.d`,
#                                                    `.dia` and `.scan`
#   Intermediates.noindex/SwiftExplicitPrecompiledModules  Swift modules of the same kind
#   ModuleCache.noindex                              clang's module cache, one folder per compiler context
#   SDKStatCaches.noindex                            one file per SDK and set of flags
#
# Reads leave no trace: APFS does not update access times when a file is read, and touching a module would change
# the file stamps the build compares and could make it compile again. "Used" is therefore read from what the build
# writes:
#   - A precompiled module is used while a record of the build names it: the module maps of Swift compiles
#     (`<target>-dependencies-<n>.json`) and the dependency files of C compiles (`<file>.d`), both under
#     Intermediates.noindex and rewritten by every compile with the exact module files it loads. Each run records
#     the names it finds as empty marker files in `.build/module-use/<cache>/`, so a module counts as used for 7
#     days after its last mention, or after it was written. A module goes with the files that share its name.
#   - A folder of the clang cache is used when clang wrote a file in it in the last 7 days. Clang rebuilds a
#     module missing from its cache, so a folder pruned while still needed costs one rebuild of its modules.
#   - An SDK stat cache is named after its SDK (`macosx<version>-<build>-<hash>`): those of the SDK in use stay,
#     and one of another SDK goes once it has not been written for 7 days.
# XCBuildData is left alone: the build keeps its own last few build descriptions and removes older ones, and
# `build.db` is the one database of the current build.
# Only regular files and folders directly inside those folders are deleted, never symbolic links. Pruning runs
# before the build starts, and not at all while another SwiftPM command runs in this tree: SwiftPM writes its
# process ID into `.build/.lock` (without keeping the file open) and leaves it there when it ends.

prune_build_caches() {
  local build="$1/.build"
  local out="$build/out"
  local intermediates="$out/Intermediates.noindex"
  local use="$build/module-use"
  local week=10080 # minutes
  [ -d "$out" ] || return 0
  local holder
  holder=$(head -c 16 "$build/.lock" 2>/dev/null | tr -cd '0-9') || true
  if [ -n "$holder" ] && ps -p "$holder" -o comm= 2>/dev/null | grep -q swift; then return 0; fi

  local freed=0 kb path stem cache dir used
  # Deletes one entry and adds its size in kilobytes to `freed`.
  _prune_entry() {
    kb=$(du -sk "$1" 2>/dev/null | cut -f1) || true
    if rm -rf -- "$1" 2>/dev/null; then freed=$((freed + ${kb:-0})); fi
  }
  # Deletes the folders directly inside $1 with nothing written in them for a week.
  _prune_stale_folders() {
    while IFS= read -r -d '' path; do
      [ -n "$(find "$path" -mmin -$week -print -quit)" ] || _prune_entry "$path"
    done < <(find "$1" -mindepth 1 -maxdepth 1 -type d "${@:2}" -print0)
  }

  # Markers of the modules the build's records name, one folder per cache: sdk, clang, swift. Paths in the records
  # are escaped (JSON slashes, spaces in dependency files); only the file name after the cache folder is kept,
  # without its extension.
  mkdir -p "$use/sdk" "$use/clang" "$use/swift"
  find "$use" -mindepth 1 -maxdepth 1 -type f -delete 2>/dev/null || true
  local named='(SDKExplicitPrecompiledModules|Intermediates\.noindex/(Swift)?ExplicitPrecompiledModules)'
  named="$named/[A-Za-z0-9_.+-]+"
  if [ -d "$intermediates" ]; then
    find "$intermediates" -type d \( -name XCBuildData -o -name ExplicitPrecompiledModules \) -prune -o \
      -type f \( -name '*-dependencies-*.json' -o -name '*.d' \) -print0 \
      | xargs -0 cat 2>/dev/null | tr -d '\\' \
      | { grep -oE "$named" || true; } \
      | sed -E 's#^SDKExplicitPrecompiledModules/#sdk/#; s#^Intermediates\.noindex/ExplicitPrecompiledModules/#clang/#;
          s#^Intermediates\.noindex/SwiftExplicitPrecompiledModules/#swift/#; s#\.[^./]*$##' \
      | sort -u | tr '\n' '\0' \
      | (cd "$use" && xargs -0 touch --) || true
  fi

  for cache in sdk clang swift; do
    case "$cache" in
      sdk) dir="$out/SDKExplicitPrecompiledModules" ;;
      clang) dir="$intermediates/ExplicitPrecompiledModules" ;;
      swift) dir="$intermediates/SwiftExplicitPrecompiledModules" ;;
    esac
    [ -d "$dir" ] || continue
    # A marker older than a week says nothing; the ones left name the modules used in the last week.
    find "$use/$cache" -mindepth 1 -maxdepth 1 -type f -mmin +$week -delete 2>/dev/null || true
    # A module with any of its files written in the last week stays whole.
    used=$'\n'$(cd "$use/$cache" && ls -A)$'\n'$(find "$dir" -mindepth 1 -maxdepth 1 -type f -mmin -$week \
      | sed 's#.*/##; s#\.[^.]*$##')$'\n'
    while IFS= read -r -d '' path; do
      stem="${path##*/}"
      stem="${stem%.*}"
      case "$used" in
        *$'\n'"$stem"$'\n'*) ;;
        *) _prune_entry "$path" ;;
      esac
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -type f \
      \( -name '*.pcm' -o -name '*.swiftmodule' -o -name '*.d' -o -name '*.dia' -o -name '*.scan' \) \
      -mmin +$week -print0)
    # Folders a build left behind while writing.
    _prune_stale_folders "$dir" -name 'swbuild.tmp.*'
  done

  [ ! -d "$out/ModuleCache.noindex" ] || _prune_stale_folders "$out/ModuleCache.noindex"

  if [ -d "$out/SDKStatCaches.noindex" ]; then
    local sdk_name
    sdk_name="macosx$(xcrun --show-sdk-version 2>/dev/null)-$(xcrun --show-sdk-build-version 2>/dev/null)-"
    while IFS= read -r -d '' path; do
      _prune_entry "$path"
    done < <(find "$out/SDKStatCaches.noindex" -mindepth 1 -maxdepth 1 -type f -name '*.sdkstatcache' \
      ! -name "$sdk_name*" -mmin +$week -print0)
  fi

  unset -f _prune_entry _prune_stale_folders
  if [ "$freed" -gt 0 ]; then
    if [ "$freed" -ge 1048576 ]; then
      echo "pruned $(awk "BEGIN { printf \"%.1f\", $freed / 1048576 }") GB of unused build caches" >&2
    else
      echo "pruned $(((freed + 1023) / 1024)) MB of unused build caches" >&2
    fi
  fi
}
