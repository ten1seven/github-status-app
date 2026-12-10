#!/bin/zsh
# Builds a Release copy of GitHubStatus.app into dist/ and zips it for installing.
# Usage: scripts/package.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' GitHubStatus/Info.plist)
DERIVED=build/DerivedData
DIST=dist

command -v xcodegen >/dev/null || { echo "xcodegen is required: brew install xcodegen" >&2; exit 1; }

echo "Generating project…"
xcodegen generate >/dev/null

echo "Building Release…"
xcodebuild -project GitHubStatus.xcodeproj -scheme GitHubStatus -configuration Release \
  -derivedDataPath "$DERIVED" build 2>&1 | grep -E "error:|warning: .*sign|BUILD" || true

APP="$DERIVED/Build/Products/Release/GitHubStatus.app"
[[ -d "$APP" ]] || { echo "Build failed: $APP not found" >&2; exit 1; }

rm -rf "$DIST"
mkdir -p "$DIST"
cp -R "$APP" "$DIST/"
codesign --verify --deep --strict "$DIST/GitHubStatus.app"
ditto -c -k --keepParent "$DIST/GitHubStatus.app" "$DIST/GitHubStatus-$VERSION.zip"

echo
echo "Packaged:"
echo "  $DIST/GitHubStatus.app"
echo "  $DIST/GitHubStatus-$VERSION.zip"
codesign -dv "$DIST/GitHubStatus.app" 2>&1 | grep -E "^(Authority=Apple|Authority=Developer|TeamIdentifier)" | head -2
echo
echo "Install: drag dist/GitHubStatus.app into /Applications (needed for Launch at Login), then open it."
