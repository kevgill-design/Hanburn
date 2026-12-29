#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
swift build -c release --arch arm64
APP="$ROOT/HanBurn.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/.build/release/LaserGRBLMac" "$APP/Contents/MacOS/LaserGRBLMac"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/ORSSerialPort-LICENSE.txt" "$APP/Contents/Resources/ORSSerialPort-LICENSE.txt"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/Resources/HanBurn-T1.icns" "$APP/Contents/Resources/HanBurn-T1.icns"
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
echo "Built: $APP"
