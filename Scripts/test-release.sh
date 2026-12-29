#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tag="v$(python3 distribution.py get MARKETING_VERSION)"
unset REQUIRE_NOTARIZATION
check() {
    local actual
    actual=$(GITHUB_EVENT_NAME="$1" GITHUB_REF_TYPE="$2" GITHUB_REF_NAME="$3" RELEASE_OPERATION="$4" ./release-mode.sh) || actual=invalid
    [[ "$actual" == "$5" ]] || { echo "Expected $5, got $actual for $1 $2 $3 $4" >&2; exit 1; }
}
check push branch main test test
check push tag test-42 candidate test
check push tag "$tag" publish personal
check push tag "$tag" "" personal
check push tag "$tag-rc1" "" test
check push tag v0.0.0 "" invalid 2>/dev/null
REQUIRE_NOTARIZATION=true check push tag "$tag" "" test
check pull_request branch main publish test
check workflow_dispatch tag "$tag" test test
check workflow_dispatch branch "$tag" publish invalid 2>/dev/null
check workflow_dispatch tag "$tag-rc1" candidate invalid 2>/dev/null
check workflow_dispatch tag v0.0.0 publish invalid 2>/dev/null
check workflow_dispatch tag "$tag" release invalid 2>/dev/null
check workflow_dispatch tag "$tag" candidate candidate
check workflow_dispatch tag "$tag" publish publish
echo "15 release routing checks passed."
python3 -B test_release.py -v
