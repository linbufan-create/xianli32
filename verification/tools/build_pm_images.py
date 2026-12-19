#!/usr/bin/env python3
"""Assemble verification/tests/pm/*.asm into 64 KiB flat images in build/pm.

Usage: python verification/tools/build_pm_images.py [--only ID ...]
No expected values are produced here; use gen_pm_expected.py for that.
"""
from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "tests" / "pm"
OUT = ROOT / "build" / "pm"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--only", nargs="*", default=[])
    args = ap.parse_args()
    nasm = shutil.which("nasm") or r"C:\Strawberry\c\bin\nasm.exe"
    OUT.mkdir(parents=True, exist_ok=True)
    sources = sorted(SRC.glob("*.asm"))
    if args.only:
        sources = [s for s in sources if any(s.stem.startswith(p) for p in args.only)]
    if not sources:
        print("no matching protected-mode sources", file=sys.stderr)
        return 2
    failed = 0
    for src in sources:
        out = OUT / (src.stem + ".bin")
        r = subprocess.run([nasm, "-f", "bin", "-o", str(out), str(src)],
                           text=True, capture_output=True)
        if r.returncode != 0:
            failed += 1
            print(f"FAIL {src.name}\n{r.stderr}")
            continue
        size = out.stat().st_size
        ok = size == 0x10000
        if not ok:
            failed += 1
        note = ("\n" + r.stderr.strip()) if r.stderr.strip() else ""
        print(f"{'OK  ' if ok else 'BAD '} {src.name} -> {out.relative_to(ROOT)} size={size}{note}")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
