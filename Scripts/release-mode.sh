#!/bin/bash
set -euo pipefail
# A version push publishes a clearly labelled personal build, never a signing job.
if [[ "${GITHUB_EVENT_NAME:-}" == push && "${GITHUB_REF_TYPE:-}" == tag &&
      "${GITHUB_REF_NAME:-}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    version=$(python3 "$(dirname "$0")/distribution.py" get MARKETING_VERSION)
    [[ "$GITHUB_REF_NAME" == "v$version" ]] || { echo "标签必须匹配 v$version" >&2; exit 1; }
    if [[ "${REQUIRE_NOTARIZATION:-}" == true ]]; then echo test; else echo personal; fi
    exit 0
fi
if [[ "${GITHUB_EVENT_NAME:-}" != workflow_dispatch ]]; then
    echo test
    exit 0
fi
case "${RELEASE_OPERATION:-test}" in
    test) echo test ;;
    candidate|publish)
        version=$(python3 "$(dirname "$0")/distribution.py" get MARKETING_VERSION)
        if [[ "${GITHUB_REF_TYPE:-}" != tag || "${GITHUB_REF_NAME:-}" != "v$version" ]]; then
            echo "候选和发布必须选择 v$version 标签" >&2
            exit 1
        fi
        echo "$RELEASE_OPERATION" ;;
    *) echo "无效的发布操作" >&2; exit 1 ;;
esac
