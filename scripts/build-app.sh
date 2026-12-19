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

PRODUCTS=(Slab SlabLauncher SlabLinks)

echo "Building Slab $VERSION ($ARCHS)"
# One `swift build` per architecture, merged with lipo afterwards: several --arch flags make the
# native build system hand the build to Xcode's XCBuild, which the Command Line Tools don't have.
# Each architecture gets its own scratch path: Swift Build, SwiftPM's default from Swift 6.4, puts
# every architecture's products in the same .build/out/Products/Release.
BIN_DIR="build/bin"
rm -rf "$BIN_DIR"
mkdir -p "$BIN_DIR"
arch_bins=()
for arch in $ARCHS; do
  build_args=(-c release --arch "$arch" --scratch-path ".build/slab-$arch")
  swift build "${build_args[@]}"
  arch_bins+=("$(swift build "${build_args[@]}" --show-bin-path)")
done
for product in "${PRODUCTS[@]}"; do
  inputs=()
  for dir in "${arch_bins[@]}"; do inputs+=("$dir/$product"); done
  lipo -create "${inputs[@]}" -output "$BIN_DIR/$product"
  # -verify_arch fails without a word, so say what's missing.
  for arch in $ARCHS; do
    lipo "$BIN_DIR/$product" -verify_arch "$arch" ||
      { echo "error: $BIN_DIR/$product has no $arch slice (it has: $(lipo -archs "$BIN_DIR/$product"))" >&2; exit 1; }
  done
done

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
