#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="${1:-}"
VERSION="${2:-1.0.0}"
DIST_DIR="${ROOT}/dist"
STAGING_DIR="${ROOT}/build/dmg-staging"
DMG_PATH="${DIST_DIR}/WatchTower-${VERSION}.dmg"

if [[ -z "${APP_PATH}" ]]; then
  if [[ -d "${ROOT}/build/Build/Products/Release/WatchTower.app" ]]; then
    APP_PATH="${ROOT}/build/Build/Products/Release/WatchTower.app"
  elif [[ -d "${ROOT}/build/WatchTower.app" ]]; then
    APP_PATH="${ROOT}/build/WatchTower.app"
  else
    echo "找不到 WatchTower.app，请先完成构建。"
    exit 1
  fi
fi

if [[ ! -d "${APP_PATH}" ]]; then
  echo "应用不存在: ${APP_PATH}"
  exit 1
fi

rm -rf "${STAGING_DIR}"
mkdir -p "${STAGING_DIR}" "${DIST_DIR}"
cp -R "${APP_PATH}" "${STAGING_DIR}/WatchTower.app"
ln -s /Applications "${STAGING_DIR}/Applications"

rm -f "${DMG_PATH}"
hdiutil create \
  -volname "WatchTower" \
  -srcfolder "${STAGING_DIR}" \
  -ov \
  -format UDZO \
  "${DMG_PATH}"

echo "Packed ${DMG_PATH}"
