"""Reuse only a recent, successful hosted ARM test job on unchanged main sources."""
import json
import os
import subprocess
import sys
from datetime import datetime, timedelta, timezone


def api(path):
    endpoint = f"repos/{os.environ['GITHUB_REPOSITORY']}/actions/{path}"
    return json.loads(subprocess.check_output(["gh", "api", endpoint], timeout=20))


def test_steps(sha):
    workflow = subprocess.check_output(["git", "show", f"{sha}:.github/workflows/release.yml"])
    verify = workflow.split(b"\n  verify:\n", 1)[1]
    return verify.split(b"\n    steps:\n", 1)[1].split(b"\n      - uses: actions/upload-artifact", 1)[0]


def same_inputs(sha):
    # No exclusions for code, project settings, version, assets or build/test scripts.
    return subprocess.run([
        "git", "diff", "--quiet", sha, "HEAD", "--", ".",
        ":(exclude).github/workflows/release.yml", ":(exclude).github/verified-arm.py",
        ":(exclude)docs/release.md",
    ]).returncode == 0 and subprocess.run(
        ["git", "merge-base", "--is-ancestor", sha, "HEAD"]
    ).returncode == 0 and test_steps(sha) == test_steps("HEAD")


def verified_job():
    runs = api("workflows/release.yml/runs?branch=main&event=push&per_page=10")
    for run in runs["workflow_runs"]:
        if str(run["id"]) == os.environ["GITHUB_RUN_ID"] or not same_inputs(run["head_sha"]):
            continue
        for job in api(f"runs/{run['id']}/jobs")["jobs"]:
            if (job["name"] != "verify (macos-15)" or job["conclusion"] != "success"
                    or job["head_sha"] != run["head_sha"] or job["labels"] != ["macos-15"]):
                continue
            completed = datetime.fromisoformat(job["completed_at"].replace("Z", "+00:00"))
            if not timedelta() <= datetime.now(timezone.utc) - completed < timedelta(days=1):
                continue
            passed = {s["name"] for s in job["steps"] if s["conclusion"] == "success"}
            if {"Run Scripts/test-release.sh", "Run the shared XCTest suite (hostless on Intel VMs)"} <= passed:
                return job["html_url"]


if __name__ == "__main__":
    try:
        url = verified_job()
    except (KeyError, IndexError, OSError, ValueError, TypeError, subprocess.SubprocessError) as error:
        print("Unable to verify a previous job, running fresh ARM tests:", error)
        sys.exit(1)
    if not url:
        sys.exit(1)
    print("Verified unchanged inputs against successful ARM tests:", url)
