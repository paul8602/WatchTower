#!/bin/bash
# Publish only the Xcode disk image from the successful build in this run.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(Scripts/release-mode.sh)" == personal ]] || exit 1
tag="$GITHUB_REF_NAME"
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" && "$(git rev-parse "refs/tags/$tag^{commit}")" == "$GITHUB_SHA" ]] || exit 1
# checkout may flatten annotated tags. Compare the commit, never the tag object ID.
remote=$(gh api "repos/$GITHUB_REPOSITORY/commits/refs/tags/$tag" --jq '.sha')
[[ "$remote" == "$GITHUB_SHA" ]] || { echo "远端标签指向了其他提交" >&2; exit 1; }
existing=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" --jq '.[].tag_name')
if grep -Fxq "$tag" <<< "$existing"; then
    echo "该版本已存在，拒绝覆盖" >&2
    exit 1
fi
file="WatchTower-${tag#v}.dmg"
python3 - <<'PY'
import json, sys
from pathlib import Path
sys.path.insert(0, "Scripts")
import distribution as d
root = Path("verified")
expected = dict(version=d.VERSION, build=d.BUILD, dmg=d.DMG, bundle=d.BUNDLE_ID,
                minimum=d.MINIMUM, archs=sorted(d.ARCHS))
xcode = json.loads((root / "xcode.json").read_text())
direct = json.loads((root / "direct.json").read_text())
for key, value in expected.items():
    d.require(xcode.get(key) == direct.get(key) == value, f"构建信息不匹配 {key}")
image = root / "dmg-xcode" / d.DMG
d.require(image.is_file() and not image.is_symlink(), "缺少构建步骤验证过的 DMG")
digest = d.sha256(image)
d.require(digest == xcode["sha256"], "DMG 与构建校验值不符")
with image.with_suffix(".dmg.sha256").open("x") as f:
    f.write(f"{digest}  {d.DMG}\n")
print("SHA-256", digest)
PY
notes=$(mktemp)
trap 'rm -f "$notes"' EXIT
{
    echo '> **自用版 · 临时签名，未公证**'
    echo '> 该应用没有 Developer ID 签名，未经过 Apple 公证。macOS 可能阻止打开。请保留系统安全设置。'
    echo
    cat docs/release-notes.md
} > "$notes"
(cd verified/dmg-xcode && shasum -a 256 -c "$file.sha256") || exit 1
gh release create "$tag" "verified/dmg-xcode/$file" "verified/dmg-xcode/$file.sha256" \
    --repo "$GITHUB_REPOSITORY" --verify-tag --notes-file "$notes" \
    --title "WatchTower $tag · 自用版（临时签名，未公证）"
