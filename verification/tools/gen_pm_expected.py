#!/usr/bin/env python3
"""Regenerate protected-mode goldens from the independent contract interpreter.

Usage:
  python verification/tools/build_pm_images.py
  python verification/tools/gen_pm_expected.py [--only ID ...]
  python verification/tools/selftest_pm_ref.py

The JSON is written only by verification/ref/pm_ref.py. Never copy values
from RTL, a simulator, or a DUT trace into these files.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

VERIF = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(VERIF / "ref"))
from pm_ref import run_image  # noqa: E402

BUILD = VERIF / "build" / "pm"
GOLDEN = VERIF / "golden" / "pm"

# Final-state observation windows chosen when each hand-written test was
# designed. They cover every RAM location whose expected bytes are asserted
# by selftest_pm_ref.py.
REGIONS = {
    "T-PM-001_flat_boot": [(0x1200, 8)],
    "T-PM-002_segment_caches": [
        (0x2010, 4), (0x5100, 4), (0x6020, 4), (0x7030, 4), (0x4040, 4), (0x37F0, 16),
    ],
    "T-PM-003_divide_error_retry": [(0x1200, 40), (0x07F0, 16)],
    "T-PM-004_invalid_opcode_skip": [(0x1240, 8), (0x07F0, 16)],
    "T-PM-005_flags_stack": [(0x1200, 32), (0x07E0, 32), (0x1240, 16)],
    "T-PM-006_software_int": [(0x1200, 32), (0x1240, 16), (0x07E0, 32)],
    "T-PM-007_gate_failures": [(0x1200, 36), (0x1240, 36), (0x07F0, 16)],
    "T-PM-008_far_call_ret": [(0x1200, 40), (0x1240, 36), (0x07E0, 32)],
    "T-PM-009_far_call_faults": [(0x1200, 40), (0x1240, 36), (0x2010, 4)],
    "T-PM-010_retf_target_faults": [(0x1200, 60), (0x1240, 60), (0x07E0, 32)],
    "T-PM-011_df_delivered_idt8": [(0x1240, 32), (0x07E0, 32)],
    "T-PM-012_df_second_gate_invalid": [(0x1240, 24), (0x07E0, 32)],
    "T-PM-013_soft_gate_to_gp_to_df": [(0x1240, 32), (0x07E0, 32)],
    "T-PM-014_soft_gate_to_gp_to_df_terminal": [(0x1240, 24), (0x07E0, 32)],
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=[])
    args = ap.parse_args()
    GOLDEN.mkdir(parents=True, exist_ok=True)
    bins = sorted(BUILD.glob("*.bin"))
    failed = 0
    count = 0
    for img in bins:
        stem = img.stem
        if stem not in REGIONS:
            continue
        if args.only and not any(stem.startswith(p) for p in args.only):
            continue
        try:
            res = run_image(img, GOLDEN / (stem + ".json"), REGIONS[stem])
        except Exception as exc:
            failed += 1
            print(f"FAIL {stem}: {exc}")
            continue
        count += 1
        print(f"OK   {stem}: {len(res['events'])} events; final EIP={res['final']['eip']} CR0={res['final']['cr0']}")
    if failed or not count:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
