#!/bin/zsh
# Local / CI test build only. Official distribution is handled by release.py.
set -euo pipefail
ROOT="${0:A:h:h}"
DEV="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
BUILD_DIR="${WATCHTOWER_BUILD_DIR:-$ROOT/build}"
SWIFTC="$DEV/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
PLATFORM="$DEV/Platforms/MacOSX.platform/Developer"
SDK="$PLATFORM/SDKs/MacOSX.sdk"
if [[ ! -x "$SWIFTC" || ! -d "$SDK" ]]; then
    echo "需要完整 Xcode 工具链以编译 SwiftUI。" >&2
    exit 1
fi
minimum=$(python3 "$ROOT/Scripts/distribution.py" get MACOSX_DEPLOYMENT_TARGET)
architectures=$(python3 "$ROOT/Scripts/distribution.py" get WATCHTOWER_ARCHS)
mkdir -p "$BUILD_DIR"
work=$(mktemp -d "$BUILD_DIR/.swift-build.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/WatchTower.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/AppIcon.iconset"
sources=("$ROOT"/WatchTower/**/*.swift)
slices=()
for arch in ${=architectures}; do
    SDKROOT="$SDK" "$SWIFTC" -sdk "$SDK" -target "$arch-apple-macosx$minimum" -module-name WatchTower -parse-as-library -O -swift-version 5 \
        -plugin-path "$PLATFORM/usr/lib/swift/host/plugins" -o "$work/$arch" "${sources[@]}"
    slices+=("$work/$arch")
done
lipo -create "${slices[@]}" -output "$app/Contents/MacOS/WatchTower"
python3 "$ROOT/Scripts/distribution.py" plist "$app/Contents/Info.plist"
cp "$ROOT"/WatchTower/Resources/Assets.xcassets/AppIcon.appiconset/icon_*.png "$work/AppIcon.iconset/"
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --options runtime --sign - --entitlements "$ROOT/WatchTower/WatchTower.entitlements" "$app"
python3 "$ROOT/Scripts/distribution.py" app "$app"
if [[ -e "$BUILD_DIR/WatchTower.app" ]]; then mv "$BUILD_DIR/WatchTower.app" "$work/previous.app"; fi
if ! mv "$app" "$BUILD_DIR/WatchTower.app"; then
    if [[ -d "$work/previous.app" ]]; then mv "$work/previous.app" "$BUILD_DIR/WatchTower.app"; fi
    exit 1
fi
echo "Built $BUILD_DIR/WatchTower.app (ad hoc)"
