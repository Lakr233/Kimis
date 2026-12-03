#!/usr/bin/env python3
"""Read-only GitHub dispatch adapter for the local Kimis release preflight."""

import base64
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import time

local = runpy.run_path(str(Path(__file__).with_name("ios-release-preflight.py")))
Blocked, require = local["Blocked"], local["require"]
matches = local["matches"]
REPO = "Lakr233/Kimis"
MAIN = "refs/heads/main"
RELEASE = "refs/heads/release"
WORKFLOW = f"{REPO}/.github/workflows/ios-app-review.yml@{MAIN}"


def check_release_head(commit):
    git_env = {key: value for key, value in os.environ.items() if not key.startswith("ASC_")}
    try:
        result = subprocess.run(["git", "ls-remote", "--exit-code", "--refs",
                                 f"https://github.com/{REPO}.git", RELEASE],
                                capture_output=True, text=True, timeout=30,
                                env={**git_env, "GIT_TERMINAL_PROMPT": "0"})
    except (OSError, subprocess.TimeoutExpired, UnicodeError) as exc:
        raise Blocked("could not verify remote release HEAD") from exc
    require(result.returncode == 0, "could not verify remote release HEAD")
    require(result.stdout.splitlines() == [f"{commit}\t{RELEASE}"],
            "approved SHA is not current remote release HEAD")


def check_token(env):
    require(not any(env.get(key) for key in (
        "ASC_AUTH", "ASC_PROFILE", "ASC_KEY_TYPE", "ASC_KEY_ID", "ASC_ISSUER_ID",
        "ASC_PRIVATE_KEY", "ASC_PRIVATE_KEY_PATH", "ASC_PRIVATE_KEY_B64", "ASC_BEARER_TOKEN_COMMAND",
    )), "only a short-lived, externally signed GET-scoped token may be configured")
    token = env.get("ASC_BEARER_TOKEN", "")
    require(len(token) <= 32000, "GET-scoped bearer token is malformed")
    parts = token.split(".")
    require(len(parts) == 3 and all(matches(r"[A-Za-z0-9_-]+", part) for part in parts),
            "configure the short-lived GET-scoped environment token")

    def unique_object(pairs):
        obj = dict(pairs)
        require(len(obj) == len(pairs), "GET-scoped bearer token contains duplicate claims")
        return obj

    def decode(part):
        try:
            data = json.loads(base64.urlsafe_b64decode(part + "=" * (-len(part) % 4)), object_pairs_hook=unique_object)
        except (ValueError, UnicodeError, RecursionError) as exc:
            raise Blocked("GET-scoped bearer token is malformed") from exc
        require(isinstance(data, dict), "GET-scoped bearer token is malformed")
        return data

    header, claims = decode(parts[0]), decode(parts[1])
    # This is a claim sanity check, not signature verification; Apple verifies the JWT.
    require(header.get("alg") == "ES256" and claims.get("aud") == "appstoreconnect-v1"
            and claims.get("sub") == "user" and "iss" not in claims,
            "expected a token signed by an individual ASC key")
    issued, expiry = claims.get("iat"), claims.get("exp")
    now = time.time()
    require(type(issued) is int and type(expiry) is int and issued <= now < expiry
            and 0 < expiry - issued <= 1200, "GET-scoped bearer token is expired or has invalid lifetime")
    scope = claims.get("scope")
    require(isinstance(scope, list) and bool(scope) and all(
        matches(r"GET /v1/[A-Za-z0-9_/-]+(?:\?[^\s#]+)?", entry) for entry in scope),
        "bearer token must carry only explicit App Store Connect GET scopes")


def run(env):
    require((env.get("GITHUB_EVENT_NAME"), env.get("GITHUB_REPOSITORY"), env.get("GITHUB_REF"),
             env.get("GITHUB_WORKFLOW_REF")) == ("workflow_dispatch", REPO, MAIN, WORKFLOW),
            "only the trusted main workflow_dispatch is accepted")
    commit, version, cloud_run = (env.get(key) for key in ("RELEASE_SHA", "MARKETING_VERSION", "CLOUD_RUN_ID"))
    require(matches(r"[0-9a-f]{40}", commit) and matches(local["VERSION"], version)
            and matches(local["UUID"], cloud_run), "expected full SHA, exact marketing version, and Cloud run UUID")
    check_release_head(commit)
    check_token(env)
    evidence = local["preflight"](commit, version, cloud_run)
    check_release_head(commit)
    return evidence


def summarize(evidence):
    fields = ("app_id", "platform", "version", "commit", "run_id", "build_id", "version_id", "attached_build_id")
    # Keep GitHub Markdown and workflow-command syntax out of all emitted evidence.
    require(isinstance(evidence, dict) and set(evidence) == set(fields) and all(matches(r"[A-Za-z0-9][A-Za-z0-9._-]*", evidence[key])
            or key == "attached_build_id" and evidence[key] is None for key in fields),
            "unexpected preflight evidence schema")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as stream:
            stream.write("## iOS App Store review preflight (read-only)\n\n")
            stream.write("Verified release HEAD before and after the ASC checks. No submission was made.\n\n")
            for key in fields:
                stream.write(f"- **{key}**: `{evidence[key] if evidence[key] is not None else 'unattached'}`\n")


def main():
    try:
        result = run(os.environ)
        summarize(result)
    except (Blocked, OSError) as exc:
        print(f"BLOCKED: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(result, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
