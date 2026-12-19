#!/usr/bin/env python3
"""Freeze M2 golden records from the independent reference interpreter.

Prerequisites: python verification/tools/build_m2_images.py
Outputs: verification/tests/m2/expected/<stem>.expected.json

The interpreter is never fed RTL output. Re-running this script after changing
the model changes the contract, so model changes require a reviewed diff and
new hand-derived vectors in verification/ref/test_m2_ref.py.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "ref"))
import m2_ref  # noqa: E402

IMAGES = ROOT / "build" / "m2"
EXPECTED = ROOT / "tests" / "m2" / "expected"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=[])
    args = ap.parse_args()
    EXPECTED.mkdir(parents=True, exist_ok=True)
    images = sorted(IMAGES.glob("T-M2-*.bin"))
    if args.only:
        images = [i for i in images if any(i.stem.startswith(p) for p in args.only)]
    if not images:
        print("ERROR: no images in build/m2; run tools/build_m2_images.py first")
        return 1
    for image in images:
        record = m2_ref.expected_record(image, max_steps=20000)
        out = EXPECTED / (image.stem + ".expected.json")
        out.write_bytes((json.dumps(record, indent=2) + "\n").encode("utf-8"))
        commits = [e for e in record["trace"] if e["kind"] == "commit"]
        exc = [e for e in record["trace"] if e["kind"] == "exc"]
        digest = hashlib.sha256(image.read_bytes()).hexdigest()[:12]
        print(f"GOLD {image.name:42s} sha256={digest} events={len(record['trace']):3d} "
              f"commits={len(commits):3d} exc={len(exc)} bytes={out.stat().st_size}")
    print(f"OK: {len(images)} golden records -> {EXPECTED}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
