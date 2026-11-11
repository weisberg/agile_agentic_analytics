#!/usr/bin/env python3
"""Record or verify the files in a SQL analysis handoff without executing SQL."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import tempfile
from pathlib import Path, PurePosixPath

MANIFEST = "manifest.json"
REQUIRED = {"analysis.json", "query.sql", "definitions.json", "quality.json", "README.md"}
EXECUTION_STATES = ("prepared", "executed")
SNAPSHOT_STATES = ("pinned", "mutable", "unknown")


def bundle_file(root, name):
    if not isinstance(name, str) or not name or "\\" in name:
        raise ValueError("artifact names must be bundle-relative POSIX paths")
    relative = PurePosixPath(name)
    if relative.is_absolute() or ".." in relative.parts or name != relative.as_posix() or name in {".", MANIFEST}:
        raise ValueError(f"invalid bundle-relative artifact path: {name!r}")
    path = root / relative
    if path.resolve() != path or not path.is_file():
        raise ValueError(f"artifact is missing or uses a symlink: {name}")
    return path


def fingerprint(path):
    digest = hashlib.sha256()
    size = 0
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
            size += len(chunk)
    return {"sha256": digest.hexdigest(), "bytes": size}


def validate_request(root):
    request = json.loads(bundle_file(root, "analysis.json").read_text(encoding="utf-8"))
    if not isinstance(request, dict):
        raise TypeError("analysis.json must be an object")
    for field in ("question", "rerun_command"):
        if not isinstance(request.get(field), str) or not request[field].strip():
            raise ValueError(f"analysis.json requires a nonempty {field}")
    if request.get("execution_state") not in EXECUTION_STATES:
        raise ValueError("execution_state must be prepared or executed")
    sources = request.get("sources")
    if not isinstance(sources, list) or not sources:
        raise ValueError("analysis.json requires a nonempty sources list")
    for source in sources:
        if not isinstance(source, dict) or source.get("snapshot_state") not in SNAPSHOT_STATES:
            raise ValueError("each source needs a snapshot_state of pinned, mutable, or unknown")
        required = ["name", "snapshot"] if source["snapshot_state"] == "pinned" else ["name"]
        for field in required:
            if not isinstance(source.get(field), str) or not source[field].strip():
                raise ValueError(f"each {source['snapshot_state']} source requires a nonempty {field}")
    reference = request.get("execution_reference")
    if request["execution_state"] == "executed" and (not isinstance(reference, str) or not reference.strip()):
        raise ValueError("executed runs require an execution_reference")
    for name in ("definitions.json", "quality.json"):
        payload = json.loads(bundle_file(root, name).read_text(encoding="utf-8"))
        if not isinstance(payload, (dict, list)) or not payload:
            raise ValueError(f"{name} requires a nonempty object or list")
    for name in ("query.sql", "README.md"):
        if not bundle_file(root, name).read_text(encoding="utf-8").strip():
            raise ValueError(f"{name} is empty")
    return {
        "recorded_execution_state": request["execution_state"],
        "recorded_source_snapshot_state": (
            "pinned" if all(source["snapshot_state"] == "pinned" for source in sources) else "not_fully_pinned"
        ),
    }


def create_manifest(root, extras):
    if not root.is_dir():
        raise ValueError(f"bundle directory does not exist: {root}")
    status = validate_request(root)
    artifacts = {name: fingerprint(bundle_file(root, name)) for name in sorted(REQUIRED | set(extras))}
    return {"schema_version": 1, **status, "artifacts": artifacts}


def verify_manifest(root):
    path = root / MANIFEST
    if path.is_symlink():
        raise ValueError("manifest cannot be a symlink")
    recorded = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(recorded, dict) or recorded.get("schema_version") != 1:
        raise ValueError("unsupported handoff manifest schema")
    artifacts = recorded.get("artifacts")
    if not isinstance(artifacts, dict) or not REQUIRED.issubset(artifacts):
        raise ValueError("manifest is missing required artifacts")
    for name, expected in artifacts.items():
        if (
            not isinstance(expected, dict)
            or type(expected.get("bytes")) is not int
            or not isinstance(expected.get("sha256"), str)
            or not re.fullmatch(r"[0-9a-f]{64}", expected["sha256"])
        ):
            raise ValueError(f"invalid fingerprint: {name}")
        if fingerprint(bundle_file(root, name)) != expected:
            raise ValueError(f"artifact changed since capture: {name}")
    status = validate_request(root)
    if any(recorded.get(key) != value for key, value in status.items()):
        raise ValueError("manifest status does not match analysis.json")
    return status


def write_manifest(path, manifest):
    with tempfile.TemporaryDirectory(dir=path.parent) as directory:
        temporary = Path(directory) / MANIFEST
        temporary.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        os.link(temporary, path)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_subparsers(dest="action", required=True)
    capture = actions.add_parser("capture")
    capture.add_argument("bundle", type=Path)
    capture.add_argument("--artifact", action="append", default=[], help="Additional relative file to fingerprint")
    verify = actions.add_parser("verify")
    verify.add_argument("bundle", type=Path)
    args = parser.parse_args()

    root = args.bundle.resolve()
    try:
        if args.action == "capture":
            manifest = create_manifest(root, args.artifact)
            write_manifest(root / MANIFEST, manifest)
            result = {"status": "captured", "manifest": str(root / MANIFEST)}
        else:
            result = {"status": "verified_file_integrity", **verify_manifest(root)}
    except (OSError, TypeError, ValueError) as error:
        parser.exit(1, f"handoff error: {error}\n")
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
