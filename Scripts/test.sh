#!/bin/zsh
# Run the same XCTest sources without changing xcode-select or launching WatchTower.
set -euo pipefail
ROOT="${0:A:h:h}"
DEV=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
PLATFORM="$DEV/Platforms/MacOSX.platform/Developer"
MINIMUM=$(python3 "$ROOT/Scripts/distribution.py" get MACOSX_DEPLOYMENT_TARGET)

# Use the enabled test target's synchronized source folder, so a detached
# target or a disabled test action cannot silently pass this local check.
PROJECT="$ROOT/WatchTower.xcodeproj"
SCHEME="$PROJECT/xcshareddata/xcschemes/WatchTower.xcscheme"
TARGET=$(xmllint --xpath 'string(/Scheme/TestAction/Testables/TestableReference[not(@skipped="YES")]/BuildableReference[@BlueprintName="WatchTowerTests"]/@BlueprintIdentifier)' "$SCHEME")
if [[ -z "$TARGET" ]]; then
    echo "WatchTower 共享方案未启用 WatchTowerTests" >&2
    exit 1
fi
GROUP=$(plutil -extract "objects.$TARGET.fileSystemSynchronizedGroups.0" raw -o - "$PROJECT/project.pbxproj")
TEST_DIR=$(plutil -extract "objects.$GROUP.path" raw -o - "$PROJECT/project.pbxproj")

OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
SWIFTC=("$DEV/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
    -sdk "$PLATFORM/SDKs/MacOSX.sdk" -target "$(uname -m)-apple-macosx$MINIMUM"
    -swift-version 5 -plugin-path "$PLATFORM/usr/lib/swift/host/plugins")
"${SWIFTC[@]}" -enable-testing -emit-library -emit-module -module-name WatchTower \
    -emit-module-path "$OUT/WatchTower.swiftmodule" -o "$OUT/libWatchTower.dylib" \
    "$ROOT"/WatchTower/{Metrics,Notifications,Theme,Views}/**/*.swift
BUNDLE="$OUT/WatchTowerTests.xctest"
mkdir -p "$BUNDLE/Contents/MacOS"
"${SWIFTC[@]}" -module-name WatchTowerTests -I "$OUT" -L "$OUT" -lWatchTower \
    -F "$PLATFORM/Library/Frameworks" -I "$PLATFORM/usr/lib" -L "$PLATFORM/usr/lib" \
    -Xlinker -bundle -o "$BUNDLE/Contents/MacOS/WatchTowerTests" \
    "$ROOT/$TEST_DIR"/**/*.swift
"$DEV/usr/bin/xctest" "$BUNDLE" 2>&1 | tee "$OUT/result.log"
grep -Eq 'Executed [1-9][0-9]* tests?, with 0 failures?' "$OUT/result.log" &&
    grep -q "Test Suite 'All tests' passed" "$OUT/result.log" &&
    ! grep -Eq 'with [1-9][0-9]* failures?' "$OUT/result.log" ||
    { echo "独立 XCTest 未执行或存在失败" >&2; exit 1; }
