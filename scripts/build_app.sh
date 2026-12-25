#!/usr/bin/env bash
# Builds EcoCore.app (ad-hoc signed, universal arm64+x86_64) and a distributable
# zip in dist/ containing EcoCore-<version>/EcoCore.app and 安装说明.txt.
#
# Usage: ./scripts/build_app.sh [debug|release]   (default: release)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP_NAME="EcoCore"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT/Resources/Info.plist")"
APP="$ROOT/$APP_NAME.app"
DIST="$ROOT/dist"
ZIP="$DIST/$APP_NAME-$VERSION.zip"

cd "$ROOT"

if [[ ! -f "$ROOT/Resources/AppIcon.icns" ]]; then
  "$ROOT/scripts/make-icon.sh"
fi

# Universal binary (Apple Silicon + Intel) built in a single multi-arch pass.
swift build -c "$CONFIG" --product EcoCore --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c "$CONFIG" --arch arm64 --arch x86_64 --show-bin-path)"
BIN="$BIN_DIR/EcoCore"
ARCHS="$(lipo -archs "$BIN")"
[[ " $ARCHS " == *" arm64 "* && " $ARCHS " == *" x86_64 "* ]] || {
  echo "error: universal binary missing an architecture (got: $ARCHS)" >&2
  exit 1
}

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
chmod 755 "$APP/Contents/MacOS/$APP_NAME"
chmod 644 "$APP/Contents/Info.plist" "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature: required to run on Apple Silicon without a Developer ID.
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

mkdir -p "$DIST"
STAGE="$DIST/$APP_NAME-$VERSION"
rm -rf "$STAGE" "$ZIP"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
cp "$ROOT/Resources/安装说明.txt" "$STAGE/安装说明.txt"
chmod 644 "$STAGE/安装说明.txt"
chmod +x "$ROOT/scripts/make_zip.py"
python3 "$ROOT/scripts/make_zip.py" "$STAGE" "$ZIP"
rm -rf "$STAGE"

echo "app: $APP"
echo "zip: $ZIP (EcoCore-$VERSION/EcoCore.app + 安装说明.txt)"