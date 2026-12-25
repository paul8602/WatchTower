#!/bin/bash
# Build both paths in a fresh directory, verify each app and mounted image against Version.xcconfig.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-build/compare}"
mkdir -p "$(dirname "$out")"
mkdir "$out"
xcodebuild -project WatchTower.xcodeproj -scheme WatchTower -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$out/xcode" CODE_SIGN_IDENTITY="-" build
WATCHTOWER_BUILD_DIR="$out/direct" Scripts/build.sh
WATCHTOWER_DIST_DIR="$out/dmg-xcode" Scripts/package-dmg.sh "$out/xcode/Build/Products/Release/WatchTower.app" | tee "$out/xcode.json"
WATCHTOWER_DIST_DIR="$out/dmg-direct" Scripts/package-dmg.sh "$out/direct/WatchTower.app" | tee "$out/direct.json"
python3 - "$out" <<'PY'
from pathlib import Path
import json, sys
a, b = [json.loads((Path(sys.argv[1]) / name).read_text()) for name in ("xcode.json", "direct.json")]
for key in ("version", "build", "bundle", "archs", "minimum", "dmg"):
    if a[key] != b[key]:
        raise SystemExit(f"构建结果不一致 {key}")
print("Verified Xcode and swiftc DMGs", "v" + a["version"], a["build"], a["archs"], a["minimum"])
PY
