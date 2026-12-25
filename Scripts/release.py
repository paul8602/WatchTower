"""Prepare a signed candidate or verify an accepted artifact. Never upload a GitHub release here."""
import argparse
import base64
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import tempfile
import uuid

from distribution import (APP, ARCHS, BUILD, DMG, MINIMUM, ROOT, TAG, VERSION, check_app, check_dmg,
                          export_file, make_image, require, run, sha256, signature)

RECEIPTS = ("app-notary.json", "dmg-notary.json")
PROOF = "candidate.json"


def setting(name):
    value = os.environ.get(name, "").strip()
    require(value, f"未配置 {name}")
    return value


def test_count(log):
    text = log.read_text(errors="replace")
    passed = re.findall(r"Executed (\d+) tests?, with 0 failures?", text)
    require(passed and int(passed[-1]) > 0 and "** TEST SUCCEEDED **" in text
            and "** TEST FAILED **" not in text and not re.search(r"with [1-9]\d* failures?", text),
            "原生 XCTest 未执行、失败或缺少成功记录")
    return int(passed[-1])


def context(tag, commit, run_id, team):
    require(tag == TAG, f"版本不匹配，应为 {TAG}")
    require(re.fullmatch("[0-9a-f]{40}", commit), "无效提交号")
    require(re.fullmatch("[1-9][0-9]*", run_id), "无效的候选工作流编号")
    require(re.fullmatch("[A-Z0-9]{10}", team), "无效 Apple Team ID")
    return dict(tag=tag, commit=commit, run_id=run_id, team=team, version=VERSION, build=BUILD)


def receipt_id(path):
    result = json.loads(path.read_text())
    require(result.get("status") == "Accepted", f"{path.name} 公证未获 Accepted")
    return str(uuid.UUID(result["id"]))


def notarize(upload, staple_to, receipt, auth):
    result = run("xcrun", "notarytool", "submit", upload, *auth, "--wait", "--timeout", "30m",
                 "--output-format", "json", "--no-progress")
    receipt.write_text(result + "\n")
    request_id = receipt_id(receipt)
    run("xcrun", "stapler", "staple", staple_to)
    run("xcrun", "stapler", "validate", staple_to)
    return request_id


def identity(team, keychain):
    output = run("security", "find-identity", "-v", "-p", "codesigning", *keychain)
    ids = re.findall(r'\b([A-Fa-f0-9]{40}) "Developer ID Application: [^"\n]+ \(' +
                     re.escape(team) + r'\)"', output)
    require(len(ids) == 1, "需要该团队唯一有效的 Developer ID Application 证书及私钥")
    return ids[0]


def private_command(*command):
    # Never include private arguments in a command error or GitHub log.
    result = subprocess.run(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    require(result.returncode == 0, f"临时钥匙串操作失败 {command[1]}")


def private_file(path, secret):
    with path.open("xb") as stream:
        os.fchmod(stream.fileno(), 0o600)
        stream.write(base64.b64decode(setting(secret), validate=True))


@contextmanager
def credentials(team):
    if os.environ.get("GITHUB_ACTIONS") != "true":
        cert = identity(team, [])
        yield ["--sign", cert], ["--keychain-profile", setting("NOTARY_PROFILE")]
        return

    # Only the dedicated signing job has these secrets. Never change the login keychain.
    for key in ("DEVELOPER_ID_P12_BASE64", "P12_PASSWORD", "ASC_KEY_P8_BASE64", "ASC_KEY_ID", "ASC_ISSUER_ID"):
        setting(key)
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        store = str(root / "signing.keychain-db")
        password = secrets.token_urlsafe(32)
        p12 = root / "identity.p12"
        api_key = root / "AuthKey.p8"
        private_file(p12, "DEVELOPER_ID_P12_BASE64")
        private_file(api_key, "ASC_KEY_P8_BASE64")
        private_command("security", "create-keychain", "-p", password, store)
        try:
            private_command("security", "set-keychain-settings", "-lut", "7200", store)
            private_command("security", "unlock-keychain", "-p", password, store)
            private_command("security", "import", str(p12), "-k", store, "-P", os.environ["P12_PASSWORD"],
                            "-T", "/usr/bin/codesign")
            private_command("security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:",
                            "-s", "-k", password, store)
            cert = identity(team, [store])
            yield ["--keychain", store, "--sign", cert], [
                "--key", api_key, "--key-id", setting("ASC_KEY_ID"), "--issuer", setting("ASC_ISSUER_ID")]
        finally:
            private_command("security", "delete-keychain", store)


def prepare(app, out, info, tests):
    require(tests > 0, "未通过测试")
    require(not os.path.lexists(out), "候选目录已存在，拒绝覆盖")
    check_app(app)
    out.parent.mkdir(parents=True, exist_ok=True)
    with credentials(info["team"]) as (sign, auth), tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        work = Path(tmp)
        signed = work / APP
        run("ditto", app, signed)
        run("codesign", "--force", "--options", "runtime", "--timestamp", *sign,
            "--entitlements", ROOT / "WatchTower/WatchTower.entitlements", signed)
        for arch in ARCHS:
            signature(signed, arch, info["team"])
        run("codesign", "--verify", "--deep", "--strict", "--all-architectures", signed)
        archive = work / "WatchTower.zip"
        run("ditto", "-c", "-k", "--keepParent", signed, archive)
        app_id = notarize(archive, signed, work / RECEIPTS[0], auth)
        executable = check_app(signed, info["team"])["executable_sha256"]
        image = work / DMG
        make_image(signed, image)
        run("codesign", "--timestamp", *sign, image)
        signature(image, team=info["team"])
        dmg_id = notarize(image, image, work / RECEIPTS[1], auth)
        result = check_dmg(image, info["team"])
        require(result["executable_sha256"] == executable, "镜像内程序与已公证程序不一致")
        proof = dict(info, **result, tests=tests, app_submission=app_id, dmg_submission=dmg_id)
        (work / PROOF).write_text(json.dumps(proof, sort_keys=True, indent=2) + "\n")
        (work / (DMG + ".sha256")).write_text(f'{result["sha256"]}  {DMG}\n')
        out.mkdir()
        for name in (*RECEIPTS, DMG, DMG + ".sha256", PROOF):
            export_file(work / name, out / name)
        return proof


def approve(folder, expected, accepted_sha, platforms, confirmed):
    require(confirmed, "安装、升级和回退尚未验收")
    require(re.fullmatch("[a-f0-9]{64}", accepted_sha), "缺少实测 DMG 的 SHA-256")
    tested = set()
    for device in platforms.split():
        match = re.fullmatch(r"(arm64|x86_64)@([0-9]+\.[0-9]+(?:\.[0-9]+)?)", device)
        require(match and tuple(map(int, match[2].split("."))) >= tuple(map(int, MINIMUM.split("."))),
                "实测平台格式应为 架构@系统版本")
        tested.add(match[1])
    require(tested == set(ARCHS), "未覆盖 DMG 内的全部处理器架构")
    require({p.name for p in folder.iterdir()} == {*RECEIPTS, DMG, DMG + ".sha256", PROOF}
            and all(p.is_file() and not p.is_symlink() for p in folder.iterdir()), "候选文件清单不一致")
    proof = json.loads((folder / PROOF).read_text())
    for key, value in expected.items():
        require(proof.get(key) == value, f"候选来源或版本不符 {key}")
    require(isinstance(proof.get("tests"), int) and proof["tests"] > 0, "缺少候选测试记录")
    for name, key in zip(RECEIPTS, ("app_submission", "dmg_submission")):
        require(receipt_id(folder / name) == proof.get(key), "公证回执不匹配")
    require(proof.get("sha256") == accepted_sha == sha256(folder / DMG), "DMG 与验收校验值不一致")
    require((folder / (DMG + ".sha256")).read_text() == f"{accepted_sha}  {DMG}\n", "校验文件不符")
    actual = check_dmg(folder / DMG, expected["team"])
    require(all(proof.get(k) == v for k, v in actual.items()), "候选元数据与实物不一致")
    return dict(proof, tested_platforms=platforms.split())


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=["candidate", "approve"])
    parser.add_argument("folder", type=Path)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--tests", type=Path, required=True)
    args = parser.parse_args()
    tests = test_count(args.tests)
    info = context(setting("GITHUB_REF_NAME"), setting("GITHUB_SHA"),
                   setting("CANDIDATE_RUN_ID"), setting("APPLE_TEAM_ID"))
    require(run("git", "rev-parse", "HEAD") == info["commit"], "检出提交与候选不一致")
    require(run("git", "rev-parse", TAG + "^{commit}") == info["commit"], "标签与候选不一致")
    if args.action == "candidate":
        require(args.app is not None, "缺少候选应用")
        proof = prepare(args.app.absolute(), args.folder.absolute(), info, tests)
    else:
        proof = approve(args.folder, info, setting("ACCEPTED_SHA256"), setting("TESTED_PLATFORMS"),
                        os.getenv("INSTALL_ACCEPTED") == "true")
    print(json.dumps(proof, sort_keys=True, indent=2))


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        raise SystemExit(str(exc))
