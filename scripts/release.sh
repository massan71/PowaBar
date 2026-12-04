#!/bin/bash
# Build, verify and publish a PowaBar release on GitHub.
#
#   scripts/release.sh <version> <notes.md> [--yes]
#
#   <version>   e.g. 0.2.0 (the tag will be v<version>)
#   <notes.md>  release notes ("What's new"); the install steps and the
#               zip's SHA-256 are appended automatically
#   --yes       publish without asking for confirmation
#
# If massan71/homebrew-tap is checked out next to this repository (or at
# $HOMEBREW_TAP_DIR), its PowaBar cask is updated and pushed too.
#
# Steps: checks the repository, sets the version (build number + 1), builds a
# clean universal app, zips it without Finder/iCloud attributes, verifies the
# unzipped app, then (after confirmation) commits, tags, pushes and creates the
# GitHub release. Nothing is pushed if any check fails.
#
# Optional: RELEASE_COMMIT_TRAILER is appended to the release commit message.

set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }

VERSION="${1:-}"
NOTES="${2:-}"
YES="${3:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || die "usage: scripts/release.sh <version> <notes.md> [--yes]"
[[ -f "$NOTES" ]] || die "notes file not found: $NOTES"
NOTES="$(cd "$(dirname "$NOTES")" && pwd)/$(basename "$NOTES")"
TAG="v$VERSION"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PLIST="Resources/Info.plist"

# --- Repository checks -------------------------------------------------------
command -v gh >/dev/null || die "GitHub CLI (gh) is not installed"
gh auth status >/dev/null 2>&1 || die "gh is not logged in (run: gh auth login)"
[[ "$(git branch --show-current)" == "main" ]] || die "not on main"
[[ -z "$(git status --porcelain)" ]] || die "working tree has uncommitted changes"
git fetch -q origin
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || die "main is not in sync with origin/main"
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "tag $TAG already exists"
git ls-remote --exit-code --tags origin "refs/tags/$TAG" >/dev/null 2>&1 && die "tag $TAG already exists on GitHub"
TAP_DIR="${HOMEBREW_TAP_DIR:-$ROOT/../homebrew-tap}"
CASK="$TAP_DIR/Casks/powabar.rb"
if [[ -f "$CASK" && -n "$(git -C "$TAP_DIR" status --porcelain)" ]]; then
  die "Homebrew tap $TAP_DIR has uncommitted changes"
fi

# --- Version -----------------------------------------------------------------
PB=/usr/libexec/PlistBuddy
OLD_BUILD="$($PB -c 'Print :CFBundleVersion' "$PLIST")"
BUILD=$((OLD_BUILD + 1))
restore() { git checkout -q -- "$PLIST"; }
trap 'echo "Aborted: version change reverted." >&2; restore' ERR INT
$PB -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $BUILD" "$PLIST"
echo "Version $VERSION (build $BUILD)"

# --- Build -------------------------------------------------------------------
OUT="build/release"
rm -rf "$OUT"
echo "Building universal release…"
UNIVERSAL=1 scripts/build-app.sh release >/dev/null

# Finder/iCloud extended attributes break the signature check, so copy without them
mkdir -p "$OUT/stage"
ditto --norsrc --noextattr --noacl "build/PowaBar.app" "$OUT/stage/PowaBar.app"
ZIP="$OUT/PowaBar-$VERSION.zip"
ditto -c -k --norsrc --noextattr --keepParent "$OUT/stage/PowaBar.app" "$ZIP"

# --- Verify the unzipped app -------------------------------------------------
CHECK="$(mktemp -d)"
ditto -x -k "$ZIP" "$CHECK"
APP="$CHECK/PowaBar.app"
codesign --verify --deep --strict "$APP" || die "signature check failed"
codesign -d -r- "$APP" 2>&1 | grep -q 'identifier "io.github.massan71.powabar"' || die "unexpected signing identifier"
ARCHS="$(lipo -archs "$APP/Contents/MacOS/PowaBar")"
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || die "not a universal binary: $ARCHS"
APP_VERSION="$($PB -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[[ "$APP_VERSION" == "$VERSION" ]] || die "app reports version $APP_VERSION"
"$APP/Contents/MacOS/PowaBar" --mcp <<<'{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
  | grep -q '"serverInfo"' || die "MCP server did not answer"
rm -rf "$CHECK"
SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"
echo "Verified: signature, $ARCHS, version $APP_VERSION, MCP server"
echo "$ZIP ($(du -h "$ZIP" | cut -f1)) SHA-256 $SHA"

# --- Release notes -----------------------------------------------------------
FULL_NOTES="$OUT/notes.md"
{
  cat "$NOTES"
  cat <<NOTES_EOF

## Install

With Homebrew:

\`\`\`bash
brew install --cask massan71/tap/powabar
\`\`\`

Or download \`PowaBar-$VERSION.zip\`, unzip it and move \`PowaBar.app\` to \`/Applications\` (replace the old version).
**This build is not notarized** (signed with its own certificate, no Apple Developer ID): the first time, macOS blocks a downloaded copy; go to **System Settings → Privacy & Security** and click **Open Anyway**. The Homebrew cask takes care of this.

Requires macOS 14 or later. Universal binary (Apple Silicon and Intel).

SHA-256 of \`PowaBar-$VERSION.zip\`:
\`$SHA\`
NOTES_EOF
} > "$FULL_NOTES"

# --- Publish -----------------------------------------------------------------
if [[ "$YES" != "--yes" ]]; then
  read -r -p "Commit, tag and publish $TAG on GitHub? [y/N] " answer
  [[ "$answer" == "y" || "$answer" == "Y" ]] || { restore; echo "Not published; version change reverted."; exit 1; }
fi
trap - ERR INT

MESSAGE="Release $VERSION"
[[ -n "${RELEASE_COMMIT_TRAILER:-}" ]] && MESSAGE="$MESSAGE"$'\n\n'"$RELEASE_COMMIT_TRAILER"
git commit -q -m "$MESSAGE" -- "$PLIST"
git tag -a "$TAG" -m "PowaBar $VERSION"
git push -q origin main
git push -q origin "$TAG"
gh release create "$TAG" "$ZIP" --title "PowaBar $VERSION" --notes-file "$FULL_NOTES" --verify-tag

# Confirm GitHub has the same file
REMOTE_SHA="$(gh release view "$TAG" --json assets --jq '.assets[0].digest' | sed 's/^sha256://')"
[[ "$REMOTE_SHA" == "$SHA" ]] || die "uploaded file checksum differs: $REMOTE_SHA"
echo "Published $TAG: $(gh release view "$TAG" --json url --jq .url)"

# --- Homebrew cask -----------------------------------------------------------
# Updates massan71/homebrew-tap (checked out next to this repository, or at
# $HOMEBREW_TAP_DIR) so `brew upgrade --cask powabar` gets the new version.
if [[ -f "$CASK" ]]; then
  if [[ -n "$(git -C "$TAP_DIR" status --porcelain)" ]]; then
    echo "warning: $TAP_DIR has uncommitted changes; update Casks/powabar.rb by hand (version $VERSION, sha256 $SHA)" >&2
    exit 0
  fi
  git -C "$TAP_DIR" pull -q --ff-only
  sed -i '' -E "s/^  version \"[^\"]*\"/  version \"$VERSION\"/; s/^  sha256 \"[^\"]*\"/  sha256 \"$SHA\"/" "$CASK"
  grep -q "version \"$VERSION\"" "$CASK" && grep -q "sha256 \"$SHA\"" "$CASK" \
    || { echo "warning: could not update $CASK; update it by hand" >&2; git -C "$TAP_DIR" checkout -q -- Casks/powabar.rb; exit 0; }
  ruby -c "$CASK" >/dev/null
  CASK_MESSAGE="Update PowaBar to $VERSION"
  [[ -n "${RELEASE_COMMIT_TRAILER:-}" ]] && CASK_MESSAGE="$CASK_MESSAGE"$'\n\n'"$RELEASE_COMMIT_TRAILER"
  git -C "$TAP_DIR" commit -q -m "$CASK_MESSAGE" -- Casks/powabar.rb
  git -C "$TAP_DIR" push -q
  echo "Updated Homebrew cask: brew upgrade --cask powabar"
else
  echo "Homebrew tap not found at $TAP_DIR; cask not updated (version $VERSION, sha256 $SHA)"
fi
