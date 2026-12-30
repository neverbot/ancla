#!/bin/bash
# Builds a release of Ancla: the signed app in a disk image with its checksums, and the documentation site.
#
# usage: scripts/make-release.sh <version> [--dry-run | --draft]
#
# <version> must be the CFBundleShortVersionString of packaging/Info.plist. The script runs the tests, builds
# dist/Ancla.app, packages dist/Ancla-<version>.dmg and dist/SHA256SUMS, makes the screenshots, writes the site with
# them into docs/ and commits it.
# Then it prints the commands that publish the release: pushing master, and filing the draft release.
#
#   --dry-run  builds everything, writes the site into dist/site, and commits nothing
#   --draft    builds nothing: once master is pushed, files the draft release on GitHub with `gh` from the files
#              already in dist/; a draft carries no tag until it is published on GitHub
set -euo pipefail

usage="usage: scripts/make-release.sh <version> [--dry-run | --draft]"
repo=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo"

version=""
dry_run=0
draft=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    --draft) draft=1 ;;
    -*) echo "$usage" >&2; exit 2 ;;
    *) [ -z "$version" ] || { echo "$usage" >&2; exit 2; }; version="$1" ;;
  esac
  shift
done
[ -n "$version" ] || { echo "$usage" >&2; exit 2; }
[ "$dry_run" = 0 ] || [ "$draft" = 0 ] || { echo "--dry-run and --draft do not go together" >&2; exit 2; }

say() { printf '\n==> %s\n' "$1"; }
die() { echo "$1" >&2; exit 1; }

# 1. Checks, one reason at a time, before anything is built.
say "Checking"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "the version must look like 1.2.3, not '$version'"
plist_version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$repo/packaging/Info.plist")
[ "$plist_version" = "$version" ] || die "packaging/Info.plist says $plist_version, not $version"
[ -z "$(git status --porcelain)" ] || die "the working tree has changes; commit or stash them first"
branch=$(git rev-parse --abbrev-ref HEAD)
[ "$branch" = master ] || die "releases are made from master, not from '$branch'"
echo "version  $version"
echo "commit   $(git rev-parse --short HEAD)"

dmg="$repo/dist/Ancla-$version.dmg"
notes="$repo/dist/release-notes.md"
release=(gh release create "v$version" --draft --target master --title "Ancla $version"
  --notes-file "$notes" "$dmg" "$repo/dist/SHA256SUMS")

# The draft, from a build this script made earlier.
if [ "$draft" = 1 ]; then
  command -v gh >/dev/null || die "the gh command line tool is not installed"
  [ -f "$dmg" ] && [ -f "$notes" ] && [ -f "$repo/dist/SHA256SUMS" ] \
    || die "dist/ has no build of $version; run scripts/make-release.sh $version first"
  (cd "$repo/dist" && shasum -a 256 -c --quiet SHA256SUMS) || die "dist/SHA256SUMS does not match the disk image"
  git fetch --quiet origin master
  [ "$(git rev-parse HEAD)" = "$(git rev-parse origin/master)" ] \
    || die "origin/master does not have this commit yet; run git push origin master first"
  say "Filing the draft release"
  "${release[@]}"
  echo "the release is a draft: review it on GitHub and publish it there"
  exit 0
fi

# 2. Tests.
say "Running the tests"
"$repo/scripts/test.sh"

# 3. The app, signed ad hoc and verified by make-app.sh.
say "Building Ancla.app"
"$repo/scripts/make-app.sh"

# 4. The disk image: the app and a link to Applications, signed ad hoc, then the checksums.
say "Packaging"
rm -f "$dmg" "$repo/dist/SHA256SUMS"
staging=$(mktemp -d)
mounted=""
cleanup() {
  [ -z "$mounted" ] || hdiutil detach -quiet "$mounted" || true
  rm -rf "$staging"
}
trap cleanup EXIT
cp -R "$repo/dist/Ancla.app" "$staging/Ancla.app"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -volname "Ancla $version" -srcfolder "$staging" -ov -format UDZO "$dmg"
codesign --force --sign - "$dmg"
(cd "$repo/dist" && shasum -a 256 "Ancla-$version.dmg" > SHA256SUMS)

# 5. The copy inside the image must still be signed and carry the version.
say "Verifying the disk image"
mounted=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mounted" "$dmg"
codesign --verify --strict --verbose=2 "$mounted/Ancla.app"
packaged=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$mounted/Ancla.app/Contents/Info.plist")
hdiutil detach -quiet "$mounted"
rmdir "$mounted"
mounted=""
[ "$packaged" = "$version" ] || die "the packaged app says version $packaged, not $version"
ls -lh "$dmg" | awk '{print $5, $9}'

# 6. The documentation site, with screenshots of this version.
say "Making the screenshots"
"$repo/scripts/make-shots.sh"

say "Building the documentation site"
if [ "$dry_run" = 1 ]; then
  "$repo/scripts/make-site.sh" --output "$repo/dist/site"
else
  "$repo/scripts/make-site.sh"
  # The generated files, and the ones a previous build wrote that are gone now.
  files=(docs/.site-files)
  while IFS= read -r path; do files+=("docs/$path"); done < docs/.site-files
  while IFS= read -r path; do
    [ -e "$path" ] || git rm --cached --quiet -- "$path"
  done < <(git ls-files -- docs)
  git add -- "${files[@]}"
  if git diff --cached --quiet; then
    echo "the site in docs/ has not changed"
  else
    git commit -q -m "docs: publish the documentation site for $version"
    echo "committed $(git rev-parse --short HEAD)"
  fi
fi

# 7. Release notes.
{
  cat <<NOTES
Ancla $version for Mac computers with Apple silicon, macOS 14 or later.

Download \`Ancla-$version.dmg\`, open it and drag Ancla to Applications.

Ancla is signed ad hoc, so macOS blocks its first launch. Open System Settings > Privacy & Security and choose
**Open Anyway**, or run:

\`\`\`sh
xattr -dr com.apple.quarantine /Applications/Ancla.app
\`\`\`

After an update, macOS asks once before Ancla reads the saved sign-in; choose **Always Allow**.

\`SHA256SUMS\` holds the checksum of the disk image.
NOTES
  # Release tags are made on GitHub when a draft is published; fetch them so the previous one is known here.
  git fetch --quiet --tags origin || true
  previous=$(git describe --tags --abbrev=0 2>/dev/null || true)
  changes=""
  [ -z "$previous" ] || changes=$(git log --reverse --pretty='- %s' "$previous..HEAD" | grep -E '^- (feat|fix)(\(.*\))?!?: ' || true)
  if [ -n "$changes" ]; then
    printf '\n## Changes\n'
    printf '%s\n' "$changes"
  fi
} > "$notes"

if [ "$dry_run" = 1 ]; then
  say "Dry run: nothing committed"
  echo "the disk image, checksums, notes and site are in dist/"
  exit 0
fi

say "Ready"
echo "push master, then file the draft release:"
echo
echo "  git push origin master"
echo "  scripts/make-release.sh $version --draft"
