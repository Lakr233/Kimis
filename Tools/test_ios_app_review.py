"""Offline fixtures for trusted dispatch, branch drift, token claims, and output."""

import base64
from contextlib import redirect_stderr, redirect_stdout
import io
import json
import os
from pathlib import Path
import runpy
import tempfile
import time
import unittest
from unittest.mock import Mock, call, patch

adapter = runpy.run_path(str(Path(__file__).with_name("ios-app-review.py")))
run = adapter["run"]
Blocked = adapter["Blocked"]
SHA = "a" * 40
RUN = "11111111-1111-1111-1111-111111111111"
ENV = {"GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_REPOSITORY": "Lakr233/Kimis",
       "GITHUB_REF": "refs/heads/main", "GITHUB_WORKFLOW_REF": adapter["WORKFLOW"],
       "RELEASE_SHA": SHA, "MARKETING_VERSION": "2.1.0", "CLOUD_RUN_ID": RUN}
EVIDENCE = {"build_id": "exact-build", "version_id": "exact-version", "attached_build_id": None,
            "version": "2.1.0", "app_id": "1667275125", "platform": "IOS", "commit": SHA, "run_id": RUN}


def fake_token(**overrides):
    # Deliberately not signed. Tests validate claims only and never contact Apple.
    now = int(time.time())
    claims = {"sub": "user", "aud": "appstoreconnect-v1", "iat": now - 1, "exp": now + 120,
              "scope": [f"GET /v1/ciBuildRuns/{RUN}"]}
    return ".".join(base64.urlsafe_b64encode(json.dumps(value).encode()).decode().rstrip("=")
                    for value in ({"alg": "ES256"}, {**claims, **overrides}, "fake signature"))


class DispatchTest(unittest.TestCase):
    def setUp(self):
        self.env = {**ENV, "ASC_BEARER_TOKEN": fake_token()}
        self.head = Mock()
        self.preflight = Mock(return_value=EVIDENCE)
        self.enterContext(patch.dict(run.__globals__, check_release_head=self.head))
        self.enterContext(patch.dict(adapter["local"], preflight=self.preflight))

    def test_release_head_checked_before_and_after_read_only_preflight(self):
        order = Mock()
        order.attach_mock(self.head, "head")
        order.attach_mock(self.preflight, "preflight")
        self.assertEqual(run(self.env), EVIDENCE)
        self.assertEqual(order.mock_calls, [call.head(SHA), call.preflight(SHA, "2.1.0", RUN), call.head(SHA)])

    def test_untrusted_dispatch_or_input_blocked_before_network(self):
        for key, value in (("GITHUB_REPOSITORY", "someone/Kimis"), ("GITHUB_REF", "refs/tags/main"),
                           ("GITHUB_WORKFLOW_REF", "fake"), ("GITHUB_EVENT_NAME", "push"),
                           ("RELEASE_SHA", "$(echo nope)"), ("CLOUD_RUN_ID", "latest")):
            with self.subTest(key=key), self.assertRaises(Blocked):
                run({**self.env, key: value})
        self.preflight.assert_not_called()
        self.head.assert_not_called()

    def test_release_drift_before_preflight_or_before_evidence_blocks(self):
        stale = Blocked("approved SHA is not current remote release HEAD")
        self.head.side_effect = stale
        with self.assertRaisesRegex(Blocked, "not current remote release HEAD"):
            run(self.env)
        self.preflight.assert_not_called()
        self.head.side_effect = [None, stale]
        with self.assertRaisesRegex(Blocked, "not current remote release HEAD"):
            run(self.env)
        self.preflight.assert_called_once()

    def test_invalid_credentials_fail_without_asc(self):
        for env in ({"ASC_BEARER_TOKEN": ""}, {"ASC_PRIVATE_KEY": "must not be accepted"},
                    {"ASC_BEARER_TOKEN": fake_token(scope=[])},
                    {"ASC_BEARER_TOKEN": fake_token(iss="a-team")},
                    {"ASC_BEARER_TOKEN": fake_token(scope=["GET /v1/apps/1667275125", "PATCH /v1/reviewSubmissions/x"])},
                    {"ASC_BEARER_TOKEN": fake_token(exp=int(time.time()) - 2)},
                    {"ASC_BEARER_TOKEN": fake_token(exp=int(time.time()) + 1201)}):
            with self.assertRaises(Blocked):
                run({**self.env, **env})
        self.preflight.assert_not_called()

    def test_public_success_contains_only_static_pass(self):
        with tempfile.TemporaryDirectory() as directory:
            summary = Path(directory) / "summary.md"
            stdout, stderr = io.StringIO(), io.StringIO()
            with patch.dict(os.environ, {**self.env, "GITHUB_STEP_SUMMARY": str(summary)}, clear=True), \
                 redirect_stdout(stdout), redirect_stderr(stderr):
                self.assertEqual(adapter["main"](), 0)
            self.assertEqual(stdout.getvalue(), adapter["PASSED"] + "\n")
            self.assertEqual(summary.read_text(), stdout.getvalue())
            self.assertEqual(stderr.getvalue(), "")

    def test_public_failure_never_prints_observed_values_or_exception_details(self):
        errors = (Blocked("observed IOS 2.0.2 and sensitive resource ID"),
                  ValueError("unexpected token " + self.env["ASC_BEARER_TOKEN"]))
        for error in errors:
            with self.subTest(error=type(error).__name__), tempfile.TemporaryDirectory() as directory:
                summary = Path(directory) / "summary.md"
                stdout, stderr = io.StringIO(), io.StringIO()
                self.preflight.side_effect = error
                with patch.dict(os.environ, {**self.env, "GITHUB_STEP_SUMMARY": str(summary)}, clear=True), \
                     redirect_stdout(stdout), redirect_stderr(stderr):
                    self.assertEqual(adapter["main"](), 1)
                self.assertFalse(summary.exists())
                self.assertEqual(stdout.getvalue(), "")
                self.assertEqual(stderr.getvalue(), adapter["FAILED"] + "\n")


if __name__ == "__main__":
    unittest.main()
