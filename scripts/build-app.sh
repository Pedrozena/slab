#!/bin/bash
# Builds build/Slab.app.
#
#   scripts/build-app.sh                  universal (Apple silicon + Intel) release build, signed ad hoc
#   ARCHS=arm64 scripts/build-app.sh      one architecture only (faster)
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/build-app.sh
#   ZIP=1 scripts/build-app.sh            also write build/Slab-<version>.zip
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${VERSION:-$(cat VERSION)}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
ARCHS="${ARCHS:-arm64 x86_64}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="build/Slab.app"
# Recorded in Info.plist, so `scripts/update.sh` and Slab's Check for Updates know what is installed
# and where its source is.
COMMIT="$(git rev-parse HEAD 2>/dev/null || true)"
SOURCE_DIR="$(pwd -P)"

arch_flags=()
for arch in $ARCHS; do arch_flags+=(--arch "$arch"); done

echo "Building Slab $VERSION ($ARCHS)"
swift build -c release "${arch_flags[@]}"
BIN_DIR="$(swift build -c release "${arch_flags[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN_DIR/Slab" "$APP/Contents/MacOS/Slab"
# Copied into every shortcut as its executable.
cp "$BIN_DIR/SlabLauncher" "$APP/Contents/Helpers/SlabLauncher"
# Copied into the shortcuts that run a copy of their app; it becomes the "<App> via Slab" link handler.
cp "$BIN_DIR/SlabLinks" "$APP/Contents/Helpers/SlabLinks"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -insert SlabCommit -string "$COMMIT" "$APP/Contents/Info.plist"
plutil -insert SlabSourcePath -string "$SOURCE_DIR" "$APP/Contents/Info.plist"
"$APP/Contents/MacOS/Slab" render-app-icon Resources/AppIcon.jpg "$APP/Contents/Resources/AppIcon.icns"

sign_flags=(--force --options runtime --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != "-" ]; then sign_flags+=(--timestamp); fi
# The helpers are signed on their own first, because shortcuts carry copies of them.
codesign "${sign_flags[@]}" --identifier io.github.pedrozena.SlabLauncher "$APP/Contents/Helpers/SlabLauncher"
codesign "${sign_flags[@]}" --identifier io.github.pedrozena.SlabLinks "$APP/Contents/Helpers/SlabLinks"
codesign "${sign_flags[@]}" "$APP"
codesign --verify --strict --deep "$APP"

if [ "${ZIP:-0}" = "1" ]; then
  ditto -c -k --keepParent "$APP" "build/Slab-$VERSION.zip"
  echo "Wrote build/Slab-$VERSION.zip"
fi
echo "Built $APP"
