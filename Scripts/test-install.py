"""Rehearse a local upgrade in temporary folders and unique preference domains."""
import argparse
from pathlib import Path
import os
import platform
import plistlib
import shutil
import subprocess
import tempfile
import uuid

from distribution import APP, BUNDLE_ID, MINIMUM, ROOT, check_dmg, mounted, require, run, sha256

# Published GitHub v1.0.0 asset, not an arbitrary executable provided at runtime.
PREVIOUS = "d8cfc267b1de68d77a1952f8d47529308afdc9432493626131d3582feacf4039"


def compile_probe(probe):
    dev = Path(os.getenv("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer"))
    platform_dir = dev / "Platforms/MacOSX.platform/Developer"
    sdk = platform_dir / "SDKs/MacOSX.sdk"
    sources = [p for folder in ("Metrics", "Notifications", "Theme", "Views")
               for p in (ROOT / "WatchTower" / folder).rglob("*.swift")]
    subprocess.run([dev / "Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc", "-sdk", sdk,
                    "-plugin-path", platform_dir / "usr/lib/swift/host/plugins", "-swift-version", "5",
                    "-parse-as-library", "-target", platform.machine() + "-apple-macosx" + MINIMUM,
                    *sources, ROOT / "Scripts/InstallProbe.swift", "-o", probe], check=True,
                   env=dict(os.environ, SDKROOT=str(sdk)))


def rehearse(directory, steps, probe):
    installed = directory / "Applications" / APP
    isolated = directory / "Probe" / APP
    domain = "app.watchtower.probe.t" + uuid.uuid4().hex
    try:
        for stage, source in steps:
            for target in (installed, isolated):
                if target.exists():
                    shutil.rmtree(target)
            run("ditto", source, installed)
            run("codesign", "--verify", "--all-architectures", "--deep", "--strict", installed)
            run("diff", "-qr", source, installed)
            # Only change a SECOND copy. The mounted asset and installation retain their signatures.
            run("ditto", installed, isolated)
            run("plutil", "-replace", "CFBundleIdentifier", "-string", domain, isolated / "Contents/Info.plist")
            run("codesign", "--force", "--options", "runtime", "--sign", "-", "--entitlements",
                ROOT / "WatchTower/WatchTower.entitlements", isolated)
            subprocess.run([probe, isolated, domain, stage], check=True, timeout=45)
    finally:
        subprocess.run(["defaults", "delete", domain], stderr=subprocess.DEVNULL)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("current", type=Path, help="local ad hoc DMG built from this checkout")
    parser.add_argument("previous", type=Path, help="official WatchTower-1.0.0.dmg")
    args = parser.parse_args()
    require(sha256(args.previous) == PREVIOUS, "旧包与已发布的 1.0.0 校验值不匹配")
    print(check_dmg(args.current), flush=True)
    run("hdiutil", "verify", args.previous)
    with tempfile.TemporaryDirectory() as temp, mounted(args.previous) as old, mounted(args.current) as new:
        info = plistlib.loads((old / APP / "Contents/Info.plist").read_bytes())
        require(info["CFBundleIdentifier"] == BUNDLE_ID and info["CFBundleShortVersionString"] == "1.0.0",
                "旧版标识不一致")
        work = Path(temp)
        probe = work / "InstallProbe"
        compile_probe(probe)
        rehearse(work / "Clean", [("clean", new / APP)], probe)
        rehearse(work / "Upgrade", [("old", old / APP), ("upgrade", new / APP),
                                    ("rollback", old / APP), ("reupgrade", new / APP)], probe)


if __name__ == "__main__":
    main()
