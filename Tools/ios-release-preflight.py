#!/usr/bin/env python3
"""Read-only App Store Connect preflight for an operator-approved Kimis iOS run."""

import argparse
from datetime import datetime, timezone
import json
import os
import re
import subprocess
import sys

APP = "1667275125"
PLATFORM = "IOS"
DRAFT = "PREPARE_FOR_SUBMISSION"
UUID = r"[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}"
VERSION = r"[0-9]+(?:\.[0-9]+){0,2}"
RESOURCE_ID = r"[A-Za-z0-9][A-Za-z0-9_-]*"


class Blocked(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Blocked(message)


def object_field(value, key):
    field = value.get(key) if isinstance(value, dict) else None
    require(isinstance(field, dict), f"missing or malformed ASC {key} object")
    return field


def matches(pattern, value):
    return isinstance(value, str) and re.fullmatch(pattern, value) is not None


def resource_id(data, kind):
    require(isinstance(data, dict) and data.get("type") == kind
            and matches(RESOURCE_ID, data.get("id")), f"unexpected ASC {kind} resource")
    return data["id"]


def asc(*args):
    label = " ".join(args[:2])
    try:
        result = subprocess.run(["asc", *args, "--output", "json"],
                                env={**os.environ, "ASC_READ_ONLY": "1"},
                                capture_output=True, text=True, timeout=120)
        require(result.returncode == 0, f"asc {label} failed (exit {result.returncode})")
        body = json.loads(result.stdout)
    except (OSError, subprocess.TimeoutExpired, ValueError) as exc:
        raise Blocked(f"asc {label} could not return JSON ({type(exc).__name__})") from exc
    require(isinstance(body, dict) and "data" in body and "errors" not in body,
            f"unexpected asc {label} response envelope")
    return body


def collection(body, kind):
    rows = body["data"]
    links = body.get("links", {})
    require(isinstance(rows, list) and isinstance(links, dict) and links.get("next") is None,
            f"expected a fully paginated ASC {kind} collection")
    ids = [resource_id(row, kind) for row in rows]
    require(len(ids) == len(set(ids)), f"duplicate ASC {kind} resource ID")
    return rows


def uploaded_build(build_id):
    body = asc("builds", "info", "--build-id", build_id, "--include", "preReleaseVersion")
    build = body["data"]
    require(resource_id(build, "builds") == build_id, "build info returned a different ID")
    relationship = object_field(object_field(build, "relationships"), "preReleaseVersion")
    linked_id = resource_id(relationship.get("data"), "preReleaseVersions")
    included = body.get("included")
    require(isinstance(included, list) and len(included) == 1
            and resource_id(included[0], "preReleaseVersions") == linked_id,
            "build info did not include the linked pre-release version")
    attrs = object_field(included[0], "attributes")
    platform, version = attrs.get("platform"), attrs.get("version")
    require(platform in ("IOS", "MAC_OS", "TV_OS", "VISION_OS") and matches(VERSION, version),
            "unexpected pre-release platform or marketing version")
    return platform, version, object_field(build, "attributes")


def check_expiration(attrs):
    require(attrs.get("expired") is False, "exact build is expired or missing expired=false")
    try:
        expiry = datetime.fromisoformat(attrs["expirationDate"].replace("Z", "+00:00"))
    except (KeyError, AttributeError, ValueError) as exc:
        raise Blocked("missing or malformed build expiration date") from exc
    require(expiry.tzinfo is not None and expiry > datetime.now(timezone.utc),
            "build expiration date is past or missing a time zone")


def preflight(commit, version, run):
    run_path = f"/v1/ciBuildRuns/{run}"
    data = asc("api", "GET", run_path)["data"]
    require(resource_id(data, "ciBuildRuns") == run, "CI run ID mismatch")
    attrs = object_field(data, "attributes")
    require(attrs.get("executionProgress") == "COMPLETE"
            and attrs.get("completionStatus") == "SUCCEEDED", "CI run is not complete and successful")
    require(object_field(attrs, "sourceCommit").get("commitSha") == commit, "CI run source commit mismatch")

    uploads = collection(asc("api", "GET", f"{run_path}/builds", "--paginate"), "builds")
    observed_ios = []
    exact = []
    for upload in uploads:
        build_id = upload["id"]
        platform, marketing_version, attrs = uploaded_build(build_id)
        if platform == PLATFORM:
            observed_ios.append(marketing_version)
            if marketing_version == version:
                exact.append((build_id, attrs))
    seen = ", ".join(sorted(set(observed_ios))) or "none"
    require(bool(exact), f"no run-uploaded IOS build for marketing version {version} (observed IOS: {seen})")
    require(len(exact) == 1, f"multiple run-uploaded IOS builds for marketing version {version}")
    build_id, attrs = exact[0]
    require(attrs.get("processingState") == "VALID", "exact build processing state is not VALID")
    check_expiration(attrs)
    scoped = collection(asc("builds", "list", "--app", APP, "--platform", PLATFORM,
                            "--version", version, "--paginate"), "builds")
    require(any(row["id"] == build_id for row in scoped), "exact build ID is absent from the Kimis IOS version list")

    versions = collection(asc("versions", "list", "--app", APP, "--platform", PLATFORM,
                              "--version", version, "--paginate"), "appStoreVersions")
    require(len(versions) == 1, "expected exactly one Kimis IOS App Store version")
    draft = versions[0]
    draft_id = draft["id"]
    attrs = object_field(draft, "attributes")
    require(attrs.get("platform") == PLATFORM and attrs.get("versionString") == version,
            "App Store version is not the exact IOS version")
    states = [attrs[key] for key in ("appVersionState", "appStoreState") if key in attrs]
    require(bool(states) and all(state == DRAFT for state in states), f"App Store version is not {DRAFT}")
    require(attrs.get("releaseType") == "AFTER_APPROVAL", "App Store version release type is not AFTER_APPROVAL")
    attached = asc("api", "GET", f"/v1/appStoreVersions/{draft_id}/relationships/build")["data"]
    attached_id = None if attached is None else resource_id(attached, "builds")
    require(attached_id in (None, build_id), "draft already has a different build attached")

    return {"app_id": APP, "platform": PLATFORM, "version": version, "commit": commit,
            "run_id": run, "build_id": build_id, "version_id": draft_id, "attached_build_id": attached_id}


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--expected-commit", required=True, help="approved full lowercase Git SHA (40 hex characters)")
    parser.add_argument("--expected-version", required=True, help="approved App Store marketing version")
    parser.add_argument("--run-id", required=True, help="approved Xcode Cloud CI build run UUID")
    args = parser.parse_args()
    for pattern, value, label in ((r"[0-9a-f]{40}", args.expected_commit, "expected full commit SHA"),
                                  (VERSION, args.expected_version, "expected marketing version"),
                                  (UUID, args.run_id, "Cloud run UUID")):
        if not matches(pattern, value):
            parser.error(f"invalid {label}")
    if not os.environ.get("ASC_AUTH", "").strip():
        parser.error("set ASC_AUTH to the approved connected Apple team alias")
    try:
        evidence = preflight(args.expected_commit, args.expected_version, args.run_id)
    except Blocked as exc:
        print(f"BLOCKED: {exc}", file=sys.stderr)
        return 1
    print(json.dumps(evidence, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
