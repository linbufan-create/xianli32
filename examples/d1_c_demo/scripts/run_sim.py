#!/usr/bin/env python3
"""Run one D1 simulation; the TB decodes only top-level uart_txd_o."""
import argparse
import re
import subprocess
import sys
import time
from pathlib import Path
from _common import EX


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default=str(EX / "build"), help="generated-output directory used for build and logs")
    ap.add_argument("--label", default="run1", help="run label (letters, digits, underscore, dash)")
    ap.add_argument("--image", default=None, help="hex image (default: <work>/guest/demo.image.hex from build_guest.py)")
    ap.add_argument("--words", type=int, default=785)
    ap.add_argument("--max-cycles", type=int, default=8000000)
    ap.add_argument("--silence-cycles", type=int, default=20000)
    a = ap.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9_-]+", a.label):
        ap.error("label may only contain letters, digits, underscore, dash")
    work = Path(a.work).resolve()
    logs = work / "logs"
    logs.mkdir(parents=True, exist_ok=True)
    exe = work / "obj_d1" / "xianli32_d1_c_demo.exe"
    image = Path(a.image).resolve() if a.image else work / "guest" / "demo.image.hex"
    if not exe.is_file():
        raise SystemExit(f"missing simulator {exe}; run scripts/build_sim.py first")
    if not image.is_file():
        raise SystemExit(f"missing hex image {image}; run scripts/build_guest.py first")
    trace = logs / f"trace_{a.label}.log"
    summary = logs / f"summary_{a.label}.txt"
    stdout_log = logs / f"sim_{a.label}.stdout.log"
    cmd = [str(exe), f"+image={image}", f"+image_words={a.words}", f"+trace={trace}",
           f"+summary={summary}", f"+max_cycles={a.max_cycles}", f"+silence_cycles={a.silence_cycles}"]
    t0 = time.time()
    r = subprocess.run(cmd, cwd=str(work), capture_output=True, text=True, encoding="utf-8", errors="replace")
    dt = time.time() - t0
    stdout_log.write_text("$ " + " ".join(cmd) + f"\n[elapsed {dt:.2f}s] [exit {r.returncode}]\n" +
                          r.stdout + ("\n[stderr]\n" + r.stderr if r.stderr.strip() else ""), encoding="utf-8")
    print(f"label={a.label} exit={r.returncode} elapsed={dt:.2f}s")
    print(r.stdout.strip())
    if r.stderr.strip():
        print("[stderr]", r.stderr[-1500:], file=sys.stderr)
    print("summary:", summary, "size", summary.stat().st_size if summary.exists() else None)
    print("trace:", trace, "size", trace.stat().st_size if trace.exists() else None)
    return 0 if r.returncode == 0 and summary.is_file() and trace.is_file() else 1


if __name__ == "__main__":
    sys.exit(main())
