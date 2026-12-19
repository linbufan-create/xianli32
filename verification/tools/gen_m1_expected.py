#!/usr/bin/env python3
"""Generate golden expected records for every M1 image.

Prerequisites: python verification/tools/build_m1_images.py
Outputs: verification/tests/m1/expected/<stem>.expected.json
The golden is produced by the independent M1 reference interpreter; it is a
frozen contract for RTL testbenches, not a claim about silicon.
"""
from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "ref"))
import m1_ref  # noqa: E402

IMAGES = ROOT / "build" / "m1"
EXPECTED = ROOT / "tests" / "m1" / "expected"


def main() -> int:
    EXPECTED.mkdir(parents=True, exist_ok=True)
    images = sorted(IMAGES.glob("T-M1-*.bin"))
    if not images:
        print("ERROR: no images in build/m1; run tools/build_m1_images.py first")
        return 1
    for image in images:
        record = m1_ref.expected_record(image, max_steps=20000)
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
