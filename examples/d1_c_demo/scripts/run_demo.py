#!/usr/bin/env python3
"""One-command reproducible D1 run: rebuild guest + sim, run RTL, verify pins."""
import argparse
import json
import subprocess
import sys
from pathlib import Path
from _common import EX


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default=str(EX / "build"), help="generated-output directory (kept outside published sources)")
    ap.add_argument("--zig", required=True, help="path to Zig 0.17.1 executable")
    ap.add_argument("--verilator", default=None, help="path to verilator_bin (or set VERILATOR_BIN)")
    ap.add_argument("--verilator-root", default=None, help="Verilator root (or set VERILATOR_ROOT)")
    ap.add_argument("--runs", type=int, choices=(1, 2), default=2)
    ap.add_argument("--jobs", type=int, choices=(1, 2), default=2)
    a = ap.parse_args()
    work = Path(a.work).resolve()
    logs = work / "logs"
    logs.mkdir(parents=True, exist_ok=True)
    scripts = EX / "scripts"
    transcript = []
    stages = []

    def stage(name, argv):
        cmd = [sys.executable, str(scripts / name)] + argv
        r = subprocess.run(cmd, cwd=str(EX), capture_output=True, text=True, encoding="utf-8", errors="replace")
        transcript.append("$ " + " ".join(cmd) + "\n" + r.stdout + ("\n[stderr]\n" + r.stderr if r.stderr.strip() else "") + f"\n[exit {r.returncode}]\n")
        stages.append({"script": name, "argv": argv, "exit": r.returncode})
        print(f"== {name}: exit {r.returncode}", flush=True)
        print(r.stdout.strip(), flush=True)
        if r.stderr.strip():
            print(r.stderr.strip(), flush=True)
        if r.returncode != 0:
            (logs / "run_demo.log").write_text("\n".join(transcript), encoding="utf-8")
            raise SystemExit(f"stage failed: {name}")
        return r

    stage("build_guest.py", ["--work", str(work), "--zig", a.zig])
    bsim = ["--work", str(work), "--jobs", str(a.jobs)]
    if a.verilator:
        bsim += ["--verilator", a.verilator]
    if a.verilator_root:
        bsim += ["--verilator-root", a.verilator_root]
    stage("build_sim.py", bsim)
    labels = ["run1", "run2"][:a.runs]
    results = {}
    for label in labels:
        stage("run_sim.py", ["--work", str(work), "--label", label])
        stage("verify_uart.py", ["--work", str(work), "--label", label])
        results[label] = json.loads((logs / f"verify_{label}.json").read_text(encoding="utf-8"))
    if len(labels) == 2:
        a0, a1 = results["run1"], results["run2"]
        raw0 = (logs / "uart_run1.bin").read_bytes()
        raw1 = (logs / "uart_run2.bin").read_bytes()
        same = raw0 == raw1 and a0["sha256"] == a1["sha256"] and a0["first_rx_start"] == a1["first_rx_start"]
        stages.append({"check": "two_runs_identical_pin_bytes_sha_first_rx", "ok": same})
        print("two runs identical (pin bytes, sha256, first RX start):", same)
        if not same:
            (logs / "run_demo.log").write_text("\n".join(transcript), encoding="utf-8")
            raise SystemExit("run1/run2 differ")
    (logs / "run_demo.log").write_text("\n".join(transcript), encoding="utf-8")
    (logs / "run_demo_summary.json").write_text(json.dumps({"work": str(work), "stages": stages, "results": results, "result": "PASS"}, indent=2), encoding="utf-8")
    print(f"RESULT: PASS ({len(labels)} RTL run(s)); logs under {logs}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
