"""Offline release rehearsals. No use of a real keychain, notary service or release API."""
from contextlib import nullcontext
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import uuid

import distribution as dist
import release as rel


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.folder = self.root / "candidate"
        self.info = rel.context(dist.TAG, "a" * 40, "42", "AABBCCDDEE")
        self.platforms = "arm64@26.1 x86_64@15.7"
        self.image = self.folder / dist.DMG
        self.receipt = self.root / "receipt.json"
        self.accepted = json.dumps({"status": "Accepted", "id": str(uuid.uuid4())})

    def test_shared_xcode_and_direct_metadata(self):
        path = self.root / "Info.plist"
        dist.write_plist(path)
        plist = plistlib.loads(path.read_bytes())
        self.assertEqual((plist["CFBundleIdentifier"], plist["CFBundleShortVersionString"],
                          plist["CFBundleVersion"], plist["LSMinimumSystemVersion"]),
                         (dist.BUNDLE_ID, dist.VERSION, dist.BUILD, dist.MINIMUM))
        project = dist.ROOT / "WatchTower.xcodeproj/project.pbxproj"
        objects = json.loads(dist.run("plutil", "-convert", "json", "-o", "-", project))["objects"]
        configs = [o for o in objects.values() if o["isa"] == "XCBuildConfiguration"]
        base = [o for o in configs if "baseConfigurationReference" in o]
        self.assertEqual(sorted(o["name"] for o in base), ["Debug", "Release"])
        for config in base:
            self.assertEqual(objects[config["baseConfigurationReference"]]["path"], "Version.xcconfig")
            if config["name"] == "Release":
                self.assertEqual(config["buildSettings"]["ARCHS"], "$(WATCHTOWER_ARCHS)")
                self.assertEqual(config["buildSettings"]["ONLY_ACTIVE_ARCH"], "NO")
        settings = [o["buildSettings"] for o in configs]
        app = [v for v in settings if v.get("INFOPLIST_FILE") == "WatchTower/Info.plist"]
        self.assertEqual(len(app), 2)
        for v in app:
            self.assertEqual(v["PRODUCT_BUNDLE_IDENTIFIER"], "$(WATCHTOWER_BUNDLE_ID)")
            self.assertEqual(v["ENABLE_HARDENED_RUNTIME"], "YES")
        for v in settings:
            self.assertFalse(set(dist.CONFIG).intersection(v))

    def test_failed_empty_skipped_or_incomplete_xctest(self):
        log = self.root / "tests.log"
        for value in ["** TEST SUCCEEDED **", "Executed 1 test, with 0 failures",
                      "Executed 0 tests, with 0 failures\n** TEST SUCCEEDED **",
                      "Executed 2 tests, with 1 failure\n** TEST FAILED **",
                      "Executed 2 tests, with 0 failures\n** TEST FAILED **\n** TEST SUCCEEDED **"]:
            log.write_text(value)
            with self.assertRaises(ValueError):
                rel.test_count(log)
        log.write_text("Executed 58 tests, with 0 failures (0 unexpected)\n** TEST SUCCEEDED **")
        self.assertEqual(rel.test_count(log), 58)
        with self.assertRaises(ValueError):
            rel.prepare(self.root, self.folder, self.info, 0)
        self.assertFalse(self.folder.exists())

    def test_wrong_tag_or_invalid_commit(self):
        for tag, sha in [(dist.TAG + "-rc1", "a" * 40), ("v0.0.0", "a" * 40), (dist.TAG, "short")]:
            with self.assertRaises(ValueError):
                rel.context(tag, sha, "42", self.info["team"])

    def test_missing_credentials_cannot_sign(self):
        for ci in ["true", "false"]:
            with patch.dict(os.environ, {"GITHUB_ACTIONS": ci}, clear=True), \
                    patch.object(rel, "run", return_value="0 valid identities found") as command, \
                    patch.object(rel, "check_app"), self.assertRaises(ValueError):
                rel.prepare(self.root, self.folder, self.info, 1)
            self.assertFalse(self.folder.exists())
            self.assertTrue(all(call.args[0] == "security" for call in command.call_args_list))

    def test_reject_ad_hoc_wrong_team_or_missing_timestamp(self):
        for text in ["Signature=adhoc", "Authority=Developer ID Application: Example\nTeamIdentifier=BAD\nTimestamp=1",
                     "Authority=Developer ID Application: Example\nTeamIdentifier=AABBCCDDEE"]:
            with patch.object(dist.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, stderr=text + "\n")), \
                    self.assertRaises(ValueError):
                dist.signature(self.image, team=self.info["team"])

    def test_notary_invalid_even_if_command_exits_zero(self):
        for status in ["Invalid", "Rejected", "In Progress"]:
            response = json.dumps({"id": str(uuid.uuid4()), "status": status})
            with patch.object(rel, "run", return_value=response) as command, self.assertRaises(ValueError):
                rel.notarize(self.image, self.image, self.receipt, [])
            self.assertEqual(command.call_count, 1)

    def test_timeout_and_ticket_validation_stop(self):
        error = subprocess.CalledProcessError(1, "xcrun")
        for steps in [[error], [self.accepted, error], [self.accepted, "", error]]:
            with patch.object(rel, "run", side_effect=steps), self.assertRaises(subprocess.CalledProcessError):
                rel.notarize(self.image, self.image, self.receipt, [])

    def fake_candidate(self, reject=None):
        # Only replace external Apple tools. Use real manifest, receipts, file protection and hashes.
        def command(*args):
            if args[:3] == ("xcrun", "notarytool", "submit"):
                status = "Invalid" if args[3].suffix == reject else "Accepted"
                return json.dumps({"status": status, "id": str(uuid.uuid4())})
            return ""

        def image_info(image, team):
            self.assertEqual(team, self.info["team"])
            return dict(sha256=dist.sha256(image), dmg=dist.DMG, executable_sha256="e" * 64,
                        archs=dist.ARCHS, minimum=dist.MINIMUM, version=dist.VERSION, build=dist.BUILD)

        with patch.object(rel, "run", side_effect=command), patch.object(rel, "signature"), \
                patch.object(rel, "credentials", return_value=nullcontext(([], []))), \
                patch.object(rel, "check_app", return_value={"executable_sha256": "e" * 64}), \
                patch.object(rel, "make_image", side_effect=lambda _, path: path.write_bytes(b"candidate")), \
                patch.object(rel, "check_dmg", side_effect=image_info):
            proof = rel.prepare(self.root, self.folder, self.info, 58)
        self.digest = proof["sha256"]
        self.real_check = image_info
        return proof

    def approve(self, **kwargs):
        args = dict(expected=self.info, accepted_sha=self.digest, platforms=self.platforms, confirmed=True)
        args.update(kwargs)
        with patch.object(rel, "check_dmg", side_effect=self.real_check):
            return rel.approve(self.folder, **args)

    def test_failed_app_or_image_notarization_exports_nothing(self):
        for ext in [".zip", ".dmg"]:
            with self.assertRaises(ValueError):
                self.fake_candidate(reject=ext)
            self.assertFalse(self.folder.exists())

    def test_acceptance_requires_matching_run_commit_version_and_device_checks(self):
        self.fake_candidate()
        for args in [dict(confirmed=False), dict(platforms="arm64@26.1"), dict(platforms="arm64@13.0 x86_64@15.0"),
                     dict(accepted_sha="f" * 64), dict(expected=dict(self.info, run_id="123")),
                     dict(expected=dict(self.info, commit="b" * 40)), dict(expected=dict(self.info, build="9999"))]:
            with self.assertRaises(ValueError):
                self.approve(**args)

    def test_receipts_checksum_and_image_must_match(self):
        self.fake_candidate()
        for name, value in [(rel.RECEIPTS[0], self.accepted), (rel.RECEIPTS[1], '{"status":"Invalid"}'),
                            (dist.DMG + ".sha256", "bogus"), (dist.DMG, "changed")]:
            path = self.folder / name
            old = path.read_bytes()
            path.write_text(value)
            with self.assertRaises(ValueError):
                self.approve()
            path.write_bytes(old)

    def test_existing_files_are_never_overwritten(self):
        self.fake_candidate()
        with self.assertRaises(ValueError):
            self.fake_candidate()
        with self.assertRaises(FileExistsError):
            dist.export_file(self.folder / rel.PROOF, self.image)
        self.assertEqual(dist.sha256(self.image), self.digest)

    def test_personal_release_rechecks_tag_image_and_warning_before_upload(self):
        scripts = self.root / "Scripts"
        scripts.mkdir()
        for name in ["publish-personal.sh", "release-mode.sh", "distribution.py"]:
            shutil.copy2(dist.ROOT / "Scripts" / name, scripts)
        shutil.copy2(dist.ROOT / "Version.xcconfig", self.root)
        (self.root / "docs").mkdir()
        (self.root / "docs/release-notes.md").write_text("release notes")
        folder = self.root / "verified"
        (folder / "dmg-xcode").mkdir(parents=True)
        image = folder / "dmg-xcode" / dist.DMG
        image.write_bytes(b"tested")
        proof = dict(version=dist.VERSION, build=dist.BUILD, bundle=dist.BUNDLE_ID, minimum=dist.MINIMUM,
                     dmg=dist.DMG, archs=sorted(dist.ARCHS), sha256=dist.sha256(image))
        for name in ["xcode.json", "direct.json"]:
            (folder / name).write_text(json.dumps(proof))
        # checkout can replace a local annotated tag with a direct ref to the commit.
        (self.root / "git").write_text("""#!/bin/bash
case "$2" in
  HEAD) echo "$GITHUB_SHA" ;;
  "refs/tags/$GITHUB_REF_NAME^{commit}") echo "${LOCAL_COMMIT:-$GITHUB_SHA}" ;;
  "refs/tags/$GITHUB_REF_NAME") echo "$GITHUB_SHA" ;;
  *) exit 2 ;;
esac
""")
        (self.root / "gh").write_text("""#!/bin/bash
case "$1 $2" in
  "api --paginate") echo "$EXISTING" ;;
  "api repos/$GITHUB_REPOSITORY/commits/refs/tags/$GITHUB_REF_NAME")
    [[ "$3" == "--jq" && "$4" == ".sha" ]] || exit 2
    echo "$REMOTE" ;;
  "api repos/$GITHUB_REPOSITORY/git/ref/tags/$GITHUB_REF_NAME") echo "$TAG_OBJECT" ;;
  "release create")
    echo "$@" > invoked
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == --notes-file ]]; then cat "$2" > notes; exit 0; fi
        shift
    done
    exit 2 ;;
  *) exit 2 ;;
esac
""")
        for name in ("gh", "git"):
            (self.root / name).chmod(0o700)
        env = dict(PATH=f"{self.root}:" + os.environ["PATH"], GITHUB_REPOSITORY="dry/run",
                   GITHUB_EVENT_NAME="push", GITHUB_REF_TYPE="tag", GITHUB_REF_NAME=dist.TAG,
                   GITHUB_SHA="a" * 40, REMOTE="a" * 40, TAG_OBJECT="b" * 40, GH_HOST="invalid.invalid")
        def publish(**changes):
            return subprocess.run([scripts / "publish-personal.sh"], cwd=self.root, capture_output=True,
                                  text=True, env=dict(env, **changes))
        invoked = self.root / "invoked"
        for changes in [dict(REMOTE="c" * 40), dict(LOCAL_COMMIT="c" * 40),
                        dict(EXISTING=dist.TAG), dict(REQUIRE_NOTARIZATION="true"),
                        dict(GITHUB_REF_TYPE="branch"), dict(GITHUB_REF_NAME="v0.0.0")]:
            self.assertNotEqual(publish(**changes).returncode, 0)
            self.assertFalse(invoked.exists())
        image.write_bytes(b"modified")
        self.assertNotEqual(publish().returncode, 0)
        self.assertFalse(invoked.exists())
        image.write_bytes(b"tested")
        result = publish()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("临时签名，未公证", invoked.read_text())
        self.assertIn("临时签名，未公证", (self.root / "notes").read_text())
        self.assertIn(dist.DMG + ".sha256", invoked.read_text())
        self.assertIn(dist.sha256(image), image.with_suffix(".dmg.sha256").read_text())
        image.with_suffix(".dmg.sha256").unlink()
        result = publish(TAG_OBJECT=env["GITHUB_SHA"])
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_publish_only_exact_accepted_image_with_offline_cli(self):
        self.fake_candidate()
        proof = self.approve()
        self.assertEqual(proof["sha256"], dist.sha256(self.image))
        (self.root / "fixture.json").write_text(json.dumps(proof))
        scripts = self.root / "Scripts"
        scripts.mkdir()
        for name in ["publish.sh", "distribution.py", "release-mode.sh"]:
            shutil.copy2(dist.ROOT / "Scripts" / name, scripts)
        # This fixture is the output of the real approval path above, with only Apple tooling mocked.
        (scripts / "release.py").write_text('print(open("fixture.json").read())')
        shutil.copy2(dist.ROOT / "Version.xcconfig", self.root)
        (self.root / "docs").mkdir()
        (self.root / "docs/release-notes.md").write_text("dry run")
        fake = self.root / "gh"
        fake.write_text("""#!/bin/bash
case "$1 $2" in
  "api --paginate") echo "$EXISTING" ;;
  "release create") printf '%s\\n' "$@" > invoked ;;
  *) exit 2 ;;
esac
""")
        fake.chmod(0o700)
        env = dict(PATH=f"{self.root}:" + os.environ["PATH"], GITHUB_REPOSITORY="dry/run",
                   GITHUB_EVENT_NAME="workflow_dispatch", GITHUB_REF_TYPE="tag", RELEASE_OPERATION="publish",
                   GITHUB_REF_NAME=dist.TAG, GITHUB_SHA=self.info["commit"], CANDIDATE_RUN_ID="42",
                   ACCEPTED_SHA256=self.digest, GH_HOST="invalid.invalid")
        def publish(existing=""):
            return subprocess.run([scripts / "publish.sh"], cwd=self.root, capture_output=True, text=True,
                                  env=dict(env, EXISTING=existing))
        invoked = self.root / "invoked"
        env["GITHUB_EVENT_NAME"] = "push"
        self.assertNotEqual(publish().returncode, 0)
        self.assertFalse(invoked.exists())
        env["GITHUB_EVENT_NAME"] = "workflow_dispatch"
        self.assertNotEqual(publish(dist.TAG).returncode, 0)
        self.assertFalse(invoked.exists())
        result = publish()
        self.assertEqual(result.returncode, 0, result.stderr)
        command = invoked.read_text().splitlines()
        self.assertEqual(command[:5], ["release", "create", dist.TAG, "candidate/" + dist.DMG,
                                       "candidate/" + dist.DMG + ".sha256"])
        self.assertIn("--verify-tag", command)
        self.assertNotIn("--clobber", command)
        invoked.unlink()
        self.image.write_bytes(b"replaced after approval")
        self.assertNotEqual(publish().returncode, 0)
        self.assertFalse(invoked.exists())
        (self.folder / (dist.DMG + ".sha256")).write_text(f"{dist.sha256(self.image)}  {dist.DMG}\n")
        self.assertNotEqual(publish().returncode, 0)
        self.assertFalse(invoked.exists())


if __name__ == "__main__":
    unittest.main()
