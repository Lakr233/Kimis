"""Offline contract fixtures: the only ASC process is a temporary argv-checking stub."""

import copy
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

COMMIT = "1" * 40
RUN = "11111111-1111-1111-1111-111111111111"
VERSION = "2.1.0"
APP = "1667275125"
IOS, MAC, OTHER, DRAFT = "ios-build", "mac-build", "different-build", "ios-version"
RUN_PATH = f"/v1/ciBuildRuns/{RUN}"
FLAGS = ["--expected-commit", COMMIT, "--expected-version", VERSION, "--run-id", RUN]
TOOL = Path(__file__).with_name("ios-release-preflight.py").resolve()
STUB = '''import json, os, sys
from pathlib import Path
root = Path(__file__).parent
commands = json.loads((root / "fixture.json").read_text())
assert os.environ["ASC_READ_ONLY"] == "1"
assert os.environ["ASC_AUTH"] == "fixture-team"
with (root / "calls").open("a+") as log:
    log.seek(0)
    index = len(log.readlines())
    log.write(json.dumps(sys.argv[1:]) + "\\n")
expected, response = commands[index]
assert sys.argv[1:] == expected, (sys.argv[1:], expected)
if isinstance(response, int):
    sys.exit(response)
if isinstance(response, str):
    print(response)
else:
    print(json.dumps(response))
'''


def resource(kind, id_, **fields):
    return {"type": kind, "id": id_, **fields}


def build(id_, platform):
    prerelease = resource("preReleaseVersions", f"pre-{id_}")
    info = resource("builds", id_, attributes={"version": "42", "processingState": "VALID",
                                              "expired": False, "expirationDate": "2099-01-01T00:00:00Z"},
                    relationships={"preReleaseVersion": {"data": prerelease}})
    return {"data": info, "included": [{**prerelease, "attributes": {"platform": platform, "version": VERSION}}]}


def fixture():
    scope = ["--app", APP, "--platform", "IOS", "--version", VERSION, "--paginate"]
    return [
        (["api", "GET", RUN_PATH], {"data": resource("ciBuildRuns", RUN, attributes={
            "executionProgress": "COMPLETE", "completionStatus": "SUCCEEDED", "sourceCommit": {"commitSha": COMMIT}})}),
        (["api", "GET", f"{RUN_PATH}/builds", "--paginate"], {"data": [resource("builds", IOS), resource("builds", MAC)]}),
        (["builds", "info", "--build-id", IOS, "--include", "preReleaseVersion"], build(IOS, "IOS")),
        (["builds", "info", "--build-id", MAC, "--include", "preReleaseVersion"], build(MAC, "MAC_OS")),
        (["builds", "list", *scope], {"data": [resource("builds", IOS), resource("builds", OTHER, attributes={"version": "42"})]}),
        (["versions", "list", *scope], {"data": [resource("appStoreVersions", DRAFT, attributes={
            "versionString": VERSION, "platform": "IOS", "appVersionState": "PREPARE_FOR_SUBMISSION", "releaseType": "AFTER_APPROVAL"})]}),
        (["api", "GET", f"/v1/appStoreVersions/{DRAFT}/relationships/build"], {"data": None}),
    ]


class PreflightTest(unittest.TestCase):
    def invoke(self, commands, flags=FLAGS, team="fixture-team"):
        expected = [[[*args, "--output", "json"], response] for args, response in commands]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            stub = path / "asc"
            stub.write_text(f"#!{sys.executable}\n{STUB}")
            stub.chmod(0o700)
            (path / "fixture.json").write_text(json.dumps(expected))
            env = {**os.environ, "PATH": f"{tmp}{os.pathsep}{os.environ['PATH']}",
                   "ASC_AUTH": team, "ASC_READ_ONLY": "0"}
            result = subprocess.run([sys.executable, str(TOOL), *flags], env=env,
                                    capture_output=True, text=True, timeout=10)
            log = path / "calls"
            actual = [json.loads(row) for row in log.read_text().splitlines()] if log.exists() else []
        self.assertEqual(actual, [call[0] for call in expected], result.stderr)
        return result

    def blocked(self, commands, message):
        result = self.invoke(commands)
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertIn(f"BLOCKED: {message}", result.stderr)

    def test_success_unattached_or_already_matching(self):
        for attached in (None, IOS):
            with self.subTest(attached=attached):
                commands = fixture()
                if attached:
                    commands[-1][1]["data"] = resource("builds", attached)
                    attrs = commands[-2][1]["data"][0]["attributes"]
                    attrs["appStoreState"] = attrs.pop("appVersionState")
                result = self.invoke(commands)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(json.loads(result.stdout), {
                    "app_id": APP, "platform": "IOS", "version": VERSION, "commit": COMMIT,
                    "run_id": RUN, "build_id": IOS, "version_id": DRAFT, "attached_build_id": attached,
                })

    def test_rejects_invalid_or_missing_operator_approval_before_asc(self):
        for index, invalid in ((1, COMMIT[:7]), (3, "2.1,2.2"), (5, "latest")):
            with self.subTest(index=index):
                flags = list(FLAGS)
                flags[index] = invalid
                self.assertEqual(self.invoke([], flags).returncode, 2)
        self.assertEqual(self.invoke([], FLAGS[:-2]).returncode, 2)
        self.assertEqual(self.invoke([], team="").returncode, 2)

    def test_rejects_unproven_run(self):
        for key, value, error in (
            ("executionProgress", "RUNNING", "CI run is not complete"),
            ("completionStatus", "FAILED", "CI run is not complete"),
            ("sourceCommit", {"commitSha": "2" * 40}, "CI run source commit mismatch"),
        ):
            with self.subTest(key=key):
                commands = fixture()[:1]
                commands[0][1]["data"]["attributes"][key] = value
                self.blocked(commands, error)

    def test_rejects_wrong_marketing_version_even_with_matching_mac_build_number(self):
        commands = fixture()[:4]
        commands[2][1]["included"][0]["attributes"]["version"] = "2.0.2"
        self.blocked(commands, f"no run-uploaded IOS build for marketing version {VERSION} (observed IOS: 2.0.2)")

    def test_rejects_ambiguous_ios_builds(self):
        commands = fixture()[:4]
        commands[3][1]["included"][0]["attributes"]["platform"] = "IOS"
        self.blocked(commands, "multiple run-uploaded IOS builds")

    def test_rejects_unverifiable_uploads(self):
        commands = fixture()[:2]
        commands[1][1]["data"] = []
        self.blocked(commands, "no run-uploaded IOS build")
        commands[1][1]["links"] = {"next": "not-consumed"}
        self.blocked(commands, "expected a fully paginated ASC builds collection")
        commands = fixture()[:3]
        commands[2][1]["included"][0]["id"] = "unlinked-version"
        self.blocked(commands, "build info did not include the linked pre-release version")

    def test_rejects_invalid_expired_and_unscoped_builds(self):
        for key, value, error in (
            ("processingState", "PROCESSING", "exact build processing state is not VALID"),
            ("expired", True, "exact build is expired"),
            ("expired", 0, "exact build is expired"),
            ("expirationDate", "2000-01-01T00:00:00Z", "build expiration date is past"),
            ("expirationDate", None, "missing or malformed build expiration date"),
        ):
            with self.subTest(key=key, value=value):
                commands = fixture()[:4]
                commands[2][1]["data"]["attributes"][key] = value
                self.blocked(commands, error)
        commands = fixture()[:5]
        commands[4][1]["data"].pop(0)  # Same build number, different resource ID.
        self.blocked(commands, "exact build ID is absent")

    def test_rejects_wrong_missing_or_ambiguous_draft(self):
        for key, value, error in (
            ("versionString", "2.0.2", "App Store version is not the exact IOS version"),
            ("platform", "MAC_OS", "App Store version is not the exact IOS version"),
            ("appVersionState", "READY_FOR_DISTRIBUTION", "App Store version is not PREPARE_FOR_SUBMISSION"),
            ("appStoreState", "READY_FOR_SALE", "App Store version is not PREPARE_FOR_SUBMISSION"),
            ("releaseType", "MANUAL", "App Store version release type is not AFTER_APPROVAL"),
        ):
            with self.subTest(key=key):
                commands = fixture()[:6]
                commands[5][1]["data"][0]["attributes"][key] = value
                self.blocked(commands, error)
        commands = fixture()[:6]
        rows = commands[5][1]["data"]
        rows.append({**copy.deepcopy(rows[0]), "id": "second-draft"})
        self.blocked(commands, "expected exactly one Kimis IOS App Store version")
        rows.clear()
        self.blocked(commands, "expected exactly one Kimis IOS App Store version")

    def test_rejects_other_attachment_and_unproven_null(self):
        commands = fixture()
        commands[6][1]["data"] = resource("builds", OTHER)
        self.blocked(commands, "draft already has a different build attached")
        commands[6][1].clear()
        self.blocked(commands, "unexpected asc api GET response envelope")

    def test_rejects_cli_failure_and_invalid_json(self):
        args = fixture()[0][0]
        self.blocked([(args, 23)], "asc api GET failed (exit 23)")
        self.blocked([(args, "not JSON")], "asc api GET could not return JSON")


if __name__ == "__main__":
    unittest.main()
