#!/usr/bin/env python3
"""Validate verification/testplan.json (stdlib only).

Usage: python verification/tools/check_testplan.py
Exit code 0 when the manifest is internally consistent, 1 otherwise.
"""
from __future__ import annotations

import collections
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "testplan.json"
ID_RE = re.compile(r"^T-[A-Z0-9]+-\d{3}$")
PRIORITIES = {"P0", "P1", "P2", "P3"}
REQUIRED_TEST_KEYS = {
    "id", "gate", "priority", "first_batch", "kind",
    "title", "features", "check", "oracle",
}
FIRST_BATCH_EXPECTED = [
    "T-M1-001", "T-M1-002", "T-M1-003", "T-M1-004", "T-M1-005",
    "T-M1-006", "T-M1-007", "T-M1-008", "T-M1-009", "T-M1-010",
]


def main() -> int:
    errors: list[str] = []
    try:
        data = json.loads(MANIFEST.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        print(f"FAIL cannot read manifest: {exc}")
        return 1

    if data.get("schema") != "xianli32-verify-testplan/1":
        errors.append(f"unexpected schema: {data.get('schema')!r}")

    gates = data.get("gates")
    tests = data.get("tests")
    if not isinstance(gates, list) or not gates:
        errors.append("gates must be a non-empty list")
        gates = []
    if not isinstance(tests, list) or not tests:
        errors.append("tests must be a non-empty list")
        tests = []

    gate_ids: set[str] = set()
    for i, gate in enumerate(gates):
        if not isinstance(gate, dict):
            errors.append(f"gate[{i}] is not an object")
            continue
        for key in ("id", "title", "exit"):
            if not isinstance(gate.get(key), str) or not gate[key].strip():
                errors.append(f"gate[{i}] missing non-empty {key}")
        gid = gate.get("id")
        if gid in gate_ids:
            errors.append(f"duplicate gate id: {gid}")
        if isinstance(gid, str):
            gate_ids.add(gid)

    seen: set[str] = set()
    by_gate: collections.Counter[str] = collections.Counter()
    by_priority: collections.Counter[str] = collections.Counter()
    first_batch: list[str] = []
    for i, test in enumerate(tests):
        if not isinstance(test, dict):
            errors.append(f"tests[{i}] is not an object")
            continue
        tid = test.get("id", f"tests[{i}]")
        missing = REQUIRED_TEST_KEYS - test.keys()
        if missing:
            errors.append(f"{tid}: missing keys {sorted(missing)}")
        if not isinstance(tid, str) or not ID_RE.match(tid):
            errors.append(f"{tid}: id must match {ID_RE.pattern}")
        elif tid in seen:
            errors.append(f"duplicate test id: {tid}")
        else:
            seen.add(tid)
        if test.get("gate") not in gate_ids:
            errors.append(f"{tid}: unknown gate {test.get('gate')!r}")
        if test.get("priority") not in PRIORITIES:
            errors.append(f"{tid}: invalid priority {test.get('priority')!r}")
        if not isinstance(test.get("first_batch"), bool):
            errors.append(f"{tid}: first_batch must be bool")
        if not isinstance(test.get("title"), str) or not test["title"].strip():
            errors.append(f"{tid}: title must be non-empty string")
        feats = test.get("features")
        if not isinstance(feats, list) or not feats or not all(isinstance(f, str) and f for f in feats):
            errors.append(f"{tid}: features must be non-empty list of strings")
        for key in ("kind", "check", "oracle"):
            if not isinstance(test.get(key), str) or not test[key].strip():
                errors.append(f"{tid}: {key} must be non-empty string")
        if test.get("first_batch") is True:
            first_batch.append(tid)
            if test.get("priority") != "P0":
                errors.append(f"{tid}: first_batch tests must be P0")
        by_gate[str(test.get("gate"))] += 1
        by_priority[str(test.get("priority"))] += 1

    if first_batch != FIRST_BATCH_EXPECTED:
        errors.append(f"first_batch mismatch: got {first_batch}, expected {FIRST_BATCH_EXPECTED}")
    for gid in gate_ids:
        if by_gate[gid] == 0:
            errors.append(f"gate {gid} has no tests")

    print(f"manifest: {MANIFEST}")
    print(f"gates: {len(gate_ids)}  tests: {len(tests)}  first_batch: {len(first_batch)}")
    print("by gate:     " + "  ".join(f"{gid}={by_gate[gid]}" for gid in sorted(gate_ids)))
    print("by priority: " + "  ".join(f"{p}={by_priority[p]}" for p in sorted(by_priority)))
    print("first_batch: " + ", ".join(first_batch))
    if errors:
        print(f"FAIL ({len(errors)} errors)")
        for err in errors:
            print("  - " + err)
        return 1
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
