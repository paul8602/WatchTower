#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(Scripts/release-mode.sh)" == publish ]] || exit 1
# Revalidate the downloaded image here. An existing approval file cannot authorize an upload.
proof=$(python3 Scripts/release.py approve candidate --tests evidence/tests.log)
printf '%s\n' "$proof" > approval.json
version=$(python3 Scripts/distribution.py get MARKETING_VERSION)
[[ "$GITHUB_REF_NAME" == "v$version" ]] || exit 1
file="WatchTower-$version.dmg"
jq -e --arg sha "$ACCEPTED_SHA256" --arg commit "$GITHUB_SHA" --arg tag "$GITHUB_REF_NAME" \
    --arg run "$CANDIDATE_RUN_ID" --arg file "$file" \
    '.sha256 == $sha and .commit == $commit and .tag == $tag and .run_id == $run and .dmg == $file' approval.json >/dev/null
# Fail closed if the repository cannot be queried. Include drafts visible to the release token.
existing=$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases?per_page=100" --jq '.[].tag_name')
if grep -Fxq "$GITHUB_REF_NAME" <<< "$existing"; then
    echo "该标签已有发布，拒绝覆盖" >&2
    exit 1
fi
notes=$(mktemp)
trap 'rm -f "$notes"' EXIT
cat docs/release-notes.md > "$notes"
printf '\n本次完成安装、升级与回退验收的平台为 %s。\n' "$(jq -r '.tested_platforms | join("、")' approval.json)" >> "$notes"
(cd candidate && shasum -a 256 -c "$file.sha256") || exit 1
[[ "$(shasum -a 256 "candidate/$file" | cut -d ' ' -f1)" == "$ACCEPTED_SHA256" ]] || exit 1
gh release create "$GITHUB_REF_NAME" "candidate/$file" "candidate/$file.sha256" \
    --repo "$GITHUB_REPOSITORY" --verify-tag --title "WatchTower $GITHUB_REF_NAME" --notes-file "$notes"
