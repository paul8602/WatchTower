#!/bin/zsh
set -euo pipefail
ROOT="${0:A:h:h}"
app="${1:-$ROOT/build/Build/Products/Release/WatchTower.app}"
if [[ -z "${1:-}" && ! -d "$app" ]]; then app="$ROOT/build/WatchTower.app"; fi
args=()
if (( $# > 1 )); then args+=(--version "$2"); fi
exec python3 "$ROOT/Scripts/distribution.py" package "$app" \
    --output "${WATCHTOWER_DIST_DIR:-$ROOT/dist}" "${args[@]}"
