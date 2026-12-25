#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${ROOT}/build/WatchTower.app"
MACOS_DIR="${OUT}/Contents/MacOS"
RES_DIR="${OUT}/Contents/Resources"
ICONSET="${ROOT}/build/AppIcon.iconset"

XCODE_SWIFTC="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
XCODE_SDK="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
XCODE_PLUGIN="/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins"

if [[ -x "${XCODE_SWIFTC}" && -d "${XCODE_SDK}" && -d "${XCODE_PLUGIN}" ]]; then
  SWIFTC="${XCODE_SWIFTC}"
  SDK="${XCODE_SDK}"
  PLUGIN="${XCODE_PLUGIN}"
else
  echo "需要完整 Xcode 工具链以编译 SwiftUI。"
  exit 1
fi

rm -rf "${OUT}" "${ICONSET}"
mkdir -p "${MACOS_DIR}" "${RES_DIR}" "${ICONSET}"

SOURCES=("${(@f)$(find "${ROOT}/WatchTower" -name '*.swift' | sort)}")

"${SWIFTC}" \
  -sdk "${SDK}" \
  -target arm64-apple-macosx14.0 \
  -parse-as-library \
  -swift-version 5 \
  -plugin-path "${PLUGIN}" \
  -framework SwiftUI \
  -framework AppKit \
  -framework Charts \
  -framework IOKit \
  -framework ServiceManagement \
  -framework Combine \
  -o "${MACOS_DIR}/WatchTower" \
  "${SOURCES[@]}"

cp "${ROOT}/WatchTower/Info.plist" "${OUT}/Contents/Info.plist"

ICON_SRC="${ROOT}/WatchTower/Resources/Assets.xcassets/AppIcon.appiconset"
cp "${ICON_SRC}/icon_16x16.png" "${ICONSET}/icon_16x16.png"
cp "${ICON_SRC}/icon_16x16@2x.png" "${ICONSET}/diana.k@example.org"
cp "${ICON_SRC}/icon_32x32.png" "${ICONSET}/icon_32x32.png"
cp "${ICON_SRC}/icon_32x32@2x.png" "${ICONSET}/ivan.p@example.net"
cp "${ICON_SRC}/icon_128x128.png" "${ICONSET}/icon_128x128.png"
cp "${ICON_SRC}/icon_128x128@2x.png" "${ICONSET}/wendy.h@example.net"
cp "${ICON_SRC}/icon_256x256.png" "${ICONSET}/icon_256x256.png"
cp "${ICON_SRC}/icon_256x256@2x.png" "${ICONSET}/wendy.h@example.net"
cp "${ICON_SRC}/icon_512x512.png" "${ICONSET}/icon_512x512.png"
cp "${ICON_SRC}/icon_512x512@2x.png" "${ICONSET}/walt.e@example.net"

if command -v iconutil >/dev/null 2>&1; then
  iconutil -c icns "${ICONSET}" -o "${RES_DIR}/AppIcon.icns"
fi

codesign --force --sign - --entitlements "${ROOT}/WatchTower/WatchTower.entitlements" "${OUT}" >/dev/null

echo "Built ${OUT}"
