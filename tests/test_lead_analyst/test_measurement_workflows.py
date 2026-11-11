"""Exercise the installed-script interfaces with synthetic analysis artifacts."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parents[2] / "plugins" / "lead-analyst" / "scripts"
REFERENCE = SCRIPTS.parent / "references" / "metric-reconciliation.md"


def run(script, *args):
    return subprocess.run(
        [sys.executable, str(SCRIPTS / script), *map(str, args)], capture_output=True, text=True, check=False
    )


def write(path, content):
    path.write_text(content, encoding="utf-8")
    return path


@pytest.fixture
def comparison(tmp_path):
    # Use the documented example to check that it remains runnable as written.
    doc = REFERENCE.read_text(encoding="utf-8")
    spec = json.loads(doc.split("```json\n", 1)[1].split("```", 1)[0])
    left, right = [block.split("```", 1)[0] for block in doc.split("```csv\n")[1:]]
    spec_path = write(tmp_path / "comparison.json", json.dumps(spec))
    left_path = write(tmp_path / "actual.csv", left)
    right_path = write(tmp_path / "plan.csv", right)
    return spec_path, left_path, right_path


def compare(paths):
    spec, left, right = paths
    return run("reconcile_metrics.py", "--spec", spec, "--left", left, "--right", right)


def test_reconciliation_distinguishes_zero_missing_and_unavailable(comparison):
    _, left, right = comparison
    write(left, left.read_text() + "2025-05,North,available,0,100\n2025-05,South,available,1,10\n")
    write(right, right.read_text() + "2025-05,North,available,0,80\n")
    result = compare(comparison)
    assert result.returncode == 0, result.stderr
    report = json.loads(result.stdout)
    assert report["status"] == "outside_tolerance"
    north, south, zero, missing = report["rows"]
    assert north["left_minus_right"] == "-0.02"
    assert south["left"] == {"status": "unavailable", "value": None}
    assert south["left_minus_right"] is None
    assert zero["left_minus_right"] == "0"
    assert missing["right"]["status"] == "missing_row"
    assert missing["left_minus_right"] is None


def test_reconciliation_suppresses_all_deltas_on_scope_change(comparison):
    path, _, _ = comparison
    spec = json.loads(path.read_text())
    spec["right"]["scope"]["coverage"] = "one signup channel"
    write(path, json.dumps(spec))
    result = compare(comparison)
    assert result.returncode == 0, result.stderr
    report = json.loads(result.stdout)
    assert report["status"] == "incompatible_scope"
    assert set(report["scope_differences"]) == {"coverage"}
    assert all(row["left_minus_right"] is None for row in report["rows"])


@pytest.mark.parametrize(
    ("line", "message"),
    [
        ("2025-04,North,available,30,100\n", "duplicate comparison key"),
        ("2025-05,East,available,0,0\n", "positive denominator"),
    ],
)
def test_reconciliation_rejects_invalid_input(comparison, line, message):
    _, left, _ = comparison
    write(left, left.read_text() + line)
    result = compare(comparison)
    assert result.returncode == 1
    assert message in result.stderr
    assert result.stdout == ""


def test_reconciliation_checks_exact_rate_tolerance(comparison):
    path, left, right = comparison
    spec = json.loads(path.read_text())
    spec["absolute_tolerance"] = "0.5"
    write(path, json.dumps(spec))
    # 5/6 - 1/3 is exactly 0.5. Comparing independently rounded ratios
    # can move a row across an inclusive tolerance.
    header = "month,region,status,numerator,denominator\n"
    write(left, header + "2025-04,North,available,5,6\n")
    write(right, header + "2025-04,North,available,1,3\n")
    result = compare(comparison)
    assert result.returncode == 0, result.stderr
    report = json.loads(result.stdout)
    assert report["status"] == "within_tolerance"
    assert report["rows"][0]["left_minus_right"] == "0.5"


@pytest.fixture
def bundle(tmp_path):
    write(
        tmp_path / "analysis.json",
        json.dumps(
            {
                "question": "How many support requests were closed?",
                "rerun_command": "Run query.sql against the approved environment",
                "execution_state": "prepared",
                "sources": [{"name": "Support events", "snapshot_state": "mutable"}],
            }
        ),
    )
    write(tmp_path / "query.sql", "SELECT COUNT(*) FROM closed_requests;\n")
    write(tmp_path / "definitions.json", '{"metric": "closed_requests"}')
    write(tmp_path / "quality.json", '{"status": "pending"}')
    write(tmp_path / "README.md", "# Closed requests\n")
    write(tmp_path / "bindings.json", '{"period": "2025-04"}')
    return tmp_path


def test_handoff_verifies_and_detects_drift_without_overwriting(bundle):
    captured = run("analysis_handoff.py", "capture", bundle, "--artifact", "bindings.json")
    assert captured.returncode == 0, captured.stderr
    manifest = bundle / "manifest.json"
    original = manifest.read_bytes()
    verified = run("analysis_handoff.py", "verify", bundle)
    assert verified.returncode == 0, verified.stderr
    assert json.loads(verified.stdout) == {
        "status": "verified_file_integrity",
        "recorded_execution_state": "prepared",
        "recorded_source_snapshot_state": "not_fully_pinned",
    }
    write(bundle / "bindings.json", '{"period": "2025-05"}')
    changed = run("analysis_handoff.py", "verify", bundle)
    assert changed.returncode == 1
    assert "artifact changed since capture: bindings.json" in changed.stderr
    assert run("analysis_handoff.py", "capture", bundle).returncode == 1
    assert manifest.read_bytes() == original


def test_handoff_rejects_symlinks_and_unsubstantiated_execution(bundle):
    (bundle / "linked.json").symlink_to(bundle / "bindings.json")
    result = run("analysis_handoff.py", "capture", bundle, "--artifact", "linked.json")
    assert result.returncode == 1
    assert "uses a symlink" in result.stderr
    path = bundle / "analysis.json"
    request = json.loads(path.read_text())
    request["execution_state"] = "executed"
    write(path, json.dumps(request))
    result = run("analysis_handoff.py", "capture", bundle)
    assert result.returncode == 1
    assert "require an execution_reference" in result.stderr
    assert not (bundle / "manifest.json").exists()
