#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
DIST_DIR="$PROJECT_DIR/dist"
APP_DIR="$DIST_DIR/AIUsage.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PROJECT_DIR/Resources/Info.plist")"
IMAGE="AIUsage-$VERSION-macOS-universal.dmg"

"$PROJECT_DIR/scripts/build-app.sh" --arch arm64 --arch x86_64
architectures=" $(lipo -archs "$APP_DIR/Contents/MacOS/AIUsage") "
if [[ "$architectures" != *' arm64 '* || "$architectures" != *' x86_64 '* ]]; then
    print -u2 'Expected both arm64 and x86_64 in AIUsage.'
    exit 1
fi
codesign --verify --deep --strict "$APP_DIR"
"$APP_DIR/Contents/MacOS/AIUsage" --self-test

TEMP_DIR="$(mktemp -d "$DIST_DIR/release.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_DIR"' EXIT
mkdir "$TEMP_DIR/image"
ditto "$APP_DIR" "$TEMP_DIR/image/AIUsage.app"
ln -s /Applications "$TEMP_DIR/image/Applications"
hdiutil create -srcfolder "$TEMP_DIR/image" -volname AIUsage -fs HFS+ -format UDZO "$TEMP_DIR/$IMAGE"
cd "$TEMP_DIR"
shasum -a 256 "$IMAGE" > "$IMAGE.sha256"
mv "$IMAGE" "$IMAGE.sha256" "$DIST_DIR/"
