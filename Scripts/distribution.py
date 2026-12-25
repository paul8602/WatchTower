"""Common metadata, binary checks and non-overwriting DMG packaging for macOS."""
import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = "WatchTower.app"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def metadata():
    values = {}
    for line in (ROOT / "Version.xcconfig").read_text().splitlines():
        line = line.partition("//")[0].strip()
        if line:
            key, value = [v.strip() for v in line.split("=", 1)]
            require(key not in values, f"重复配置 {key}")
            values[key] = value
    for key, pattern in {
        "MARKETING_VERSION": r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}",
        "CURRENT_PROJECT_VERSION": r"[1-9][0-9]*",
        "MACOSX_DEPLOYMENT_TARGET": r"[0-9]+\.[0-9]+",
        "WATCHTOWER_BUNDLE_ID": r"[a-zA-Z0-9.-]+",
        "WATCHTOWER_ARCHS": r"(?:arm64|x86_64)(?: (?:arm64|x86_64))*",
    }.items():
        require(re.fullmatch(pattern, values.get(key, "")), f"版本配置无效 {key}")
    return values


CONFIG = metadata()
VERSION = CONFIG["MARKETING_VERSION"]
BUILD = CONFIG["CURRENT_PROJECT_VERSION"]
MINIMUM = CONFIG["MACOSX_DEPLOYMENT_TARGET"]
BUNDLE_ID = CONFIG["WATCHTOWER_BUNDLE_ID"]
ARCHS = CONFIG["WATCHTOWER_ARCHS"].split()
DMG = f"WatchTower-{VERSION}.dmg"
TAG = f"v{VERSION}"


def run(*args):
    return subprocess.run([str(a) for a in args], check=True, stdout=subprocess.PIPE,
                          text=True).stdout.strip()


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for data in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(data)
    return digest.hexdigest()


def write_plist(output):
    values = dict(CONFIG, PRODUCT_BUNDLE_IDENTIFIER=BUNDLE_ID)
    template = (ROOT / "WatchTower/Info.plist").read_text()
    expanded = re.sub(r"\$\((\w+)\)", lambda m: values[m[1]], template)
    require("$(" not in expanded, "Info.plist 存在未展开的设置")
    output.write_bytes(plistlib.dumps(plistlib.loads(expanded.encode())))


def signature(path, arch=None, team=None):
    command = ["codesign", "-d", "--verbose=4"]
    if arch:
        command += ["--arch", arch]
    details = subprocess.run(command + [path], text=True, capture_output=True, check=True).stderr
    if arch:
        require(re.search(r"flags=.*\bruntime\b", details), f"{arch} 未开启强化运行时")
        require(f"Identifier={BUNDLE_ID}\n" in details, "签名标识不匹配")
    if team:
        require(re.fullmatch("[A-Z0-9]{10}", team), "Team ID 无效")
        require(f"TeamIdentifier={team}\n" in details and "Authority=Developer ID Application: " in details
                and "Timestamp=" in details and "Signature=adhoc" not in details,
                f"{path.name} 必须使用指定团队的 Developer ID Application 和安全时间戳")
        # Verify the certificate chain and Developer ID Application leaf OID, not just its display name.
        run("codesign", "--verify", "--strict", "--all-architectures",
            "-R=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists "
            f'and certificate leaf[subject.OU] = "{team}"', path)


def check_app(app, team=None):
    require(app.name == APP and app.is_dir() and not app.is_symlink(), "未找到 WatchTower.app")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    for key, expected in {"CFBundleShortVersionString": VERSION, "CFBundleVersion": BUILD,
                          "CFBundleIdentifier": BUNDLE_ID, "CFBundleExecutable": "WatchTower",
                          "LSMinimumSystemVersion": MINIMUM}.items():
        require(info.get(key) == expected, f"{key} 应为 {expected}，实际为 {info.get(key)}")
    exe = app / "Contents/MacOS/WatchTower"
    require(os.access(exe, os.X_OK), "可执行文件缺失")
    require(not any(app.rglob("*.xctest")), "应用中包含测试包")
    resources = app / "Contents/Resources"
    require(any(p.stat().st_size for p in resources.glob("*.icns")) or
            (resources / "Assets.car").is_file(), "图标资源缺失")
    archs = run("lipo", "-archs", exe).split()
    require(sorted(archs) == sorted(ARCHS), f"架构不一致 {archs}")
    run("codesign", "--verify", "--all-architectures", "--deep", "--strict", app)
    for arch in archs:
        load = run("vtool", "-arch", arch, "-show-build", exe)
        require(re.search(r"platform\s+MACOS\b", load) and
                re.search(r"minos\s+" + re.escape(MINIMUM) + r"(?:\.0)?\s", load),
                f"{arch} 的 Mach-O 目标系统不匹配")
        signature(app, arch, team)
    if team:
        run("xcrun", "stapler", "validate", app)
        run("syspolicy_check", "distribution", app)
        run("spctl", "--assess", "--type", "execute", "--verbose=2", app)
    return dict(version=VERSION, build=BUILD, minimum=MINIMUM, bundle=BUNDLE_ID,
                archs=sorted(archs), executable_sha256=sha256(exe))


@contextlib.contextmanager
def mounted(image):
    with tempfile.TemporaryDirectory(prefix="watchtower-mount-") as temp:
        volume = Path(temp) / "volume"
        volume.mkdir()
        run("hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", volume, image)
        try:
            yield volume
        finally:
            run("hdiutil", "detach", volume)


def check_dmg(image, team=None):
    require(image.name == DMG and image.is_file() and not image.is_symlink(), "安装包名称或路径错误")
    run("hdiutil", "verify", image)
    if team:
        signature(image, team=team)
        run("xcrun", "stapler", "validate", image)
        run("spctl", "--assess", "--type", "open", "--context", "context:primary-signature",
            "--verbose=2", image)
    with mounted(image) as volume:
        require(os.readlink(volume / "Applications") == "/Applications", "Applications 链接错误")
        require({p.name for p in volume.iterdir() if not p.name.startswith(".")} == {APP, "Applications"},
                "镜像顶层内容异常")
        result = check_app(volume / APP, team)
    return dict(result, dmg=DMG, sha256=sha256(image))


def make_image(app, image):
    with tempfile.TemporaryDirectory(prefix="watchtower-stage-") as folder:
        root = Path(folder)
        run("ditto", app, root / APP)
        (root / "Applications").symlink_to("/Applications")
        run("hdiutil", "create", "-volname", "WatchTower", "-srcfolder", root, "-format", "UDZO", image)


def export_file(source, destination):
    # Linking within one volume is atomic and refuses an existing file or symlink.
    os.link(source, destination)


def package(app, directory):
    expected = check_app(app)
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / DMG
    require(not os.path.lexists(target), f"拒绝覆盖已有安装包 {target}")
    with tempfile.TemporaryDirectory(dir=directory) as work:
        image = Path(work) / DMG
        make_image(app, image)
        result = check_dmg(image)
        require(result["executable_sha256"] == expected["executable_sha256"], "镜像内程序已变化")
        export_file(image, target)
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["get", "plist", "app", "dmg", "package"])
    parser.add_argument("path")
    parser.add_argument("--version", default=VERSION)
    parser.add_argument("--team", help="Require Developer ID, notarization, tickets and system policy")
    parser.add_argument("--output", type=Path, default=ROOT / "dist")
    args = parser.parse_args()
    require(args.version == VERSION, f"版本必须与 Version.xcconfig 一致，应为 {VERSION}")
    if args.team is not None:
        require(args.action in ("app", "dmg") and re.fullmatch("[A-Z0-9]{10}", args.team),
                "正式校验需要 app 或 dmg 和有效的 Team ID")
    path = Path(args.path).absolute()
    if args.action == "get":
        print(CONFIG[args.path])
    elif args.action == "plist":
        write_plist(path)
    else:
        if args.action == "package":
            result = package(path, args.output.absolute())
        else:
            result = check_app(path, args.team) if args.action == "app" else check_dmg(path, args.team)
        print(json.dumps(result, ensure_ascii=False, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        raise SystemExit(str(exc))
