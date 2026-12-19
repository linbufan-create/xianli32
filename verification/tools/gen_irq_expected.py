#!/usr/bin/env python3
"""Generate external-IRQ slice-A goldens from independent irq_ref.py only.

Usage: python verification/tools/build_irq_images.py
       python verification/tools/gen_irq_expected.py [--only ID ...]
Never copies expected values from RTL, QEMU or any DUT log.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

VERIF = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(VERIF / "ref"))
from irq_ref import run_irq_image  # noqa: E402

BUILD = VERIF / "build" / "irq"
GOLDEN = VERIF / "golden" / "irq"

REGIONS = {
    "T-IRQ-001_level_interrupt_gate": [(0x1200, 8)],
    "T-IRQ-002_trap_gate_keeps_if": [(0x1200, 16)],
    "T-IRQ-003_cli_hold_sti_shadow": [(0x1200, 8)],
    "T-IRQ-004_movss_shadow": [(0x1200, 8)],
    "T-IRQ-005_popss_shadow": [(0x1200, 8)],
    "T-IRQ-006_sti_cli_no_ack": [(0x1200, 8)],
    "T-IRQ-007_rep_movsd_delayed": [(0x1200, 8), (0x1320, 12)],
    "T-IRQ-008_popfd_shadow": [(0x1200, 24)],
    "T-IRQ-009_bad_gate_to_df": [(0x1200, 0x40)],
    "T-IRQ-010_popfd_no_rearm": [(0x1210, 12)],
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=[])
    args = ap.parse_args()
    GOLDEN.mkdir(parents=True, exist_ok=True)
    failed = 0
    count = 0
    for img in sorted(BUILD.glob("*.bin")):
        stem = img.stem
        if stem not in REGIONS:
            continue
        if args.only and not any(stem.startswith(p) for p in args.only):
            continue
        try:
            res = run_irq_image(img, GOLDEN / (stem + ".json"), REGIONS[stem])
        except Exception as exc:
            failed += 1
            print(f"FAIL {stem}: {exc}")
            continue
        count += 1
        print(f"OK   {stem}: events={len(res['events'])} acks={len(res['acks'])} "
              f"final EIP={res['final']['eip']} halted={res['final']['halted']}")
    if failed or not count:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
