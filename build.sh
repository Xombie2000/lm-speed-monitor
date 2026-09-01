#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h}"
BUILD_DIR="$PROJECT_DIR/.build"
APP_DIR="$BUILD_DIR/LM Speed Monitor.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_SOURCE="$BUILD_DIR/AppIcon-1024.png"

rm -rf "$BUILD_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

xcrun swiftc \
    -parse-as-library \
    -swift-version 5 \
    -O \
    -whole-module-optimization \
    -target arm64-apple-macos15.0 \
    -framework SwiftUI \
    -framework AppKit \
    -framework Charts \
    "$PROJECT_DIR"/Sources/*.swift \
    -o "$MACOS_DIR/LM Speed Monitor"

cp "$PROJECT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

xcrun swift "$PROJECT_DIR/Tools/IconGenerator.swift" "$ICON_SOURCE"
xcrun swift "$PROJECT_DIR/Tools/ICNSGenerator.swift" "$ICON_SOURCE" "$RESOURCES_DIR/AppIcon.icns"

codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "$APP_DIR"
