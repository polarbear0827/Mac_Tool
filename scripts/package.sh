#!/bin/bash
# Builds the app and packages build/MacTool-<version>.dmg and .zip for GitHub Releases.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:-$(cat VERSION)}"
scripts/build.sh "$VERSION"

APP="build/Mac Tool.app"
DMG="build/MacTool-$VERSION.dmg"
ZIP="build/MacTool-$VERSION.zip"
STAGE="build/dmg"

rm -rf "$STAGE" "$DMG" "$ZIP"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Mac Tool $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
ditto -c -k --keepParent "$APP" "$ZIP"
rm -rf "$STAGE"
shasum -a 256 "$DMG" "$ZIP"
