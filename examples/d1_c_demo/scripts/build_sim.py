#!/usr/bin/env python3
"""Build the D1 Verilator executable from candidate-root rtl/ and this example."""
import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path
from _common import EX, CAND, RTL, TB, RTL_FILES


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--verilator", default=os.environ.get("VERILATOR_BIN") or shutil.which("verilator_bin") or shutil.which("verilator"),
                    help="path to verilator_bin executable (or set VERILATOR_BIN / PATH)")
    ap.add_argument("--verilator-root", default=os.environ.get("VERILATOR_ROOT"),
                    help="Verilator installation root when not inherited from the environment")
    ap.add_argument("--work", default=str(EX / "build"), help="generated-output directory")
    ap.add_argument("--jobs", type=int, choices=(1, 2), default=2, help="build jobs (this example is deliberately capped at 2)")
    a = ap.parse_args()
    if not a.verilator:
        ap.error("Verilator not found: pass --verilator or set VERILATOR_BIN")
    work = Path(a.work).resolve()
    obj = work / "obj_d1"
    logs = work / "logs"
    obj.mkdir(parents=True, exist_ok=True)
    logs.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ)
    if a.verilator_root:
        env["VERILATOR_ROOT"] = str(Path(a.verilator_root).resolve())
    rtl_files = [RTL / f for f in RTL_FILES]
    for p in rtl_files + [TB]:
        if not p.is_file():
            raise SystemExit(f"missing input: {p}")
    cmd = [str(Path(a.verilator).resolve()), "--binary", "--timing", "-Wno-fatal", "-Wno-DECLFILENAME",
           "-Wno-UNUSED", "-Wno-WIDTH", "-Wno-WIDTHEXPAND", "-Wno-WIDTHTRUNC",
           "--top-module", "tb_xianli32_d1_c_demo", "--Mdir", str(obj),
           "-o", "xianli32_d1_c_demo.exe", "--build-jobs", str(a.jobs),
           "+incdir+" + str(EX / "sim")] + [str(p) for p in rtl_files + [TB]]
    print("building D1 simulation from candidate RTL:", len(rtl_files), "files, jobs", a.jobs, flush=True)
    r = subprocess.run(cmd, cwd=str(CAND), env=env, capture_output=True, text=True, encoding="utf-8", errors="replace")
    (logs / "verilator_build.log").write_text(r.stdout + "\n[stderr]\n" + r.stderr + f"\n[exit {r.returncode}]\n", encoding="utf-8")
    exe = obj / "xianli32_d1_c_demo.exe"
    info = {"verilator": str(Path(a.verilator).resolve()), "verilator_root_env": env.get("VERILATOR_ROOT"),
            "jobs": a.jobs, "returncode": r.returncode, "exe": str(exe), "exe_exists": exe.is_file(),
            "tb_sha256": __import__("hashlib").sha256(TB.read_bytes()).hexdigest(),
            "rtl_files": [str(p) for p in rtl_files], "stdout_tail": r.stdout[-2500:], "stderr_tail": r.stderr[-2500:]}
    (logs / "build_sim.json").write_text(json.dumps(info, indent=2), encoding="utf-8")
    print(r.stdout[-1500:])
    if r.stderr.strip():
        print("[stderr]", r.stderr[-2500:])
    print("verilator exit", r.returncode, "exe", exe, "exists", exe.is_file())
    return 0 if r.returncode == 0 and exe.is_file() else 1


if __name__ == "__main__":
    sys.exit(main())
