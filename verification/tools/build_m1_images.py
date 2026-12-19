"""Assemble every verification/tests/m1/*.asm into build/m1/<name>.bin (64KB ROM images)."""
from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "tests" / "m1"
OUT = ROOT / "build" / "m1"


def main() -> int:
    nasm = shutil.which("nasm")
    if not nasm:
        print("nasm not found in PATH", file=sys.stderr)
        return 2
    OUT.mkdir(parents=True, exist_ok=True)
    failed = 0
    sources = sorted(SRC.glob("*.asm"))
    for src in sources:
        out = OUT / (src.stem + ".bin")
        r = subprocess.run([nasm, "-f", "bin", "-o", str(out), str(src)], text=True, capture_output=True)
        if r.returncode != 0:
            failed += 1
            print(f"FAIL {src.name}\n{r.stderr}")
            continue
        size = out.stat().st_size
        ok = size == 0x10000
        if not ok:
            failed += 1
        print(f"{'OK  ' if ok else 'BAD '} {src.name} -> {out.relative_to(ROOT)} size={size}" + (f"\n{r.stderr}" if r.stderr.strip() else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
