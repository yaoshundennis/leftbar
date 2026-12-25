#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
APP_DIR="${LEFTBAR_BUILD_DIR:-$PROJECT_DIR/dist}/LeftBar.app"

build_args=(-c release --package-path "$PROJECT_DIR" "$@")
swift build "${build_args[@]}"
BIN_DIR="$(swift build "${build_args[@]}" --show-bin-path)"

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/LeftBar" "$APP_DIR/Contents/MacOS/LeftBar"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/AppIcon.png" "$APP_DIR/Contents/Resources/AppIcon.png"
cp "$PROJECT_DIR/Resources/"{ClaudeLogo,CodexLogo}.svg "$APP_DIR/Contents/Resources/"
cp "$PROJECT_DIR/Resources/translations.tsv" "$APP_DIR/Contents/Resources/translations.tsv"
codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
