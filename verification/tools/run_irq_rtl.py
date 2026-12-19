#!/usr/bin/env python3
"""Build and compare external-IRQ slice-A goldens against RTL.

Golden expectations come only from verification/ref/irq_ref.py. This runner
reads DUT traces/acks/final state and never edits golden, RTL or the bench.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verification"
TOOLS = VERIF / "tools"
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))
import run_pm_rtl as pmrun  # noqa: E402  reuse pure parsers/comparators only

GOLDEN_DIR = VERIF / "golden" / "irq"
BUILD_DIR = VERIF / "build" / "irq_rtl"
RTL_DIR = ROOT
HEX_DIR = BUILD_DIR / "hex"
TRACE_DIR = BUILD_DIR / "traces"
OBJ_DIR = BUILD_DIR / "obj"
EXE = OBJ_DIR / "xianli32_irq_golden.exe"
TB = VERIF / "rtl" / "tb_irq_golden.sv"
RESULTS_DIR = VERIF / "results"
VERILATOR = Path("C:/msys64/ucrt64/bin/verilator_bin.exe")
VERILATOR_ROOT = Path("C:/msys64/ucrt64/share/verilator")
RTL = pmrun.RTL


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def use_rtl_dir(raw: str) -> None:
    """Select an independent RTL snapshot without changing default build/cache paths."""
    global RTL_DIR, BUILD_DIR, HEX_DIR, TRACE_DIR, OBJ_DIR, EXE
    RTL_DIR = Path(raw).resolve()
    if RTL_DIR != (ROOT / "rtl").resolve():
        BUILD_DIR = VERIF / "build" / ("irq_rtl_" + RTL_DIR.parent.name)
        HEX_DIR = BUILD_DIR / "hex"
        TRACE_DIR = BUILD_DIR / "traces"
        OBJ_DIR = BUILD_DIR / "obj"
        EXE = OBJ_DIR / "xianli32_irq_golden.exe"
    missing = [str(RTL_DIR / Path(s).name) for s in RTL if not (RTL_DIR / Path(s).name).is_file()]
    if missing:
        raise SystemExit("missing RTL in snapshot: " + ", ".join(missing))


def rtl_path(rel: str) -> Path:
    return RTL_DIR / Path(rel).name


def build() -> None:
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    OBJ_DIR.mkdir(parents=True, exist_ok=True)
    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    if not VERILATOR.exists():
        raise SystemExit(f"missing Verilator: {VERILATOR}")
    env = dict(os.environ)
    env["VERILATOR_ROOT"] = str(VERILATOR_ROOT)
    cmd = [
        str(VERILATOR), "--binary", "--timing", "-Wno-fatal",
        "-Wno-DECLFILENAME", "-Wno-UNUSED", "--top-module", "tb_irq_golden",
        "--Mdir", str(OBJ_DIR), "-o", EXE.name, "--build-jobs", "0",
    ] + [str(rtl_path(s)) for s in RTL] + [str(TB)]
    t0 = time.time()
    proc = subprocess.run(cmd, env=env, cwd=str(ROOT), text=True, encoding="utf-8",
                          errors="replace", capture_output=True, timeout=600)
    log = proc.stdout + proc.stderr
    (RESULTS_DIR / "irq_rtl_build.log").write_text(log, encoding="utf-8")
    print("\n".join(log.splitlines()[-12:]))
    print(f"BUILD elapsed={time.time()-t0:.1f}s rc={proc.returncode} exe={EXE}", flush=True)
    if proc.returncode != 0 or not EXE.exists():
        raise SystemExit("Verilator build failed; see results/irq_rtl_build.log")


def ensure_hex(stem: str) -> Path:
    HEX_DIR.mkdir(parents=True, exist_ok=True)
    data = (VERIF / "build" / "irq" / (stem + ".bin")).read_bytes()
    if len(data) != 65536:
        raise ValueError(f"IRQ image must be 64 KiB: {stem} ({len(data)} bytes)")
    lines = ["@F0000"]
    for i in range(0, len(data), 16):
        lines.append(" ".join(f"{b:02X}" for b in data[i:i + 16]))
    part = HEX_DIR / (stem + ".hex")
    part.write_text("\n".join(lines) + "\n", encoding="ascii")
    return part


def compare_acks(expected: list[dict], actual: list[dict], final: dict) -> list[str]:
    issues: list[str] = []
    if final.get("ack_errors", 0) != 0:
        issues.append(f"ack_o asserted on consecutive clocks ({final.get('ack_errors')} width violations)")
    want = [int(a["vector"]) for a in expected]
    got = [a["vector"] for a in actual]
    if got != want:
        issues.append(f"ack count/vectors expected {want} got {got}")
    if final.get("acks") != len(expected):
        issues.append(f"final ack counter expected {len(expected)} got {final.get('acks')}")
    return issues


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", action="store_true")
    ap.add_argument("--only", default="")
    ap.add_argument("--no-save-log", action="store_true")
    ap.add_argument("--rtl-dir", default="", help="read-only RTL snapshot directory (default: repository rtl/)")
    ap.add_argument("--log-name", default="", help="optional results/<name>.log override for a full run")
    args = ap.parse_args()
    if args.rtl_dir:
        use_rtl_dir(args.rtl_dir)
    if args.log_name and (not args.log_name.endswith(".log") or Path(args.log_name).name != args.log_name):
        raise SystemExit("--log-name must be a plain filename ending in .log")
    if args.build or not EXE.exists():
        build()
    elif any(rtl_path(s).stat().st_mtime > EXE.stat().st_mtime for s in RTL) or TB.stat().st_mtime > EXE.stat().st_mtime:
        print("NOTE: RTL/TB newer than exe; rebuilding", flush=True)
        build()
    files = sorted(GOLDEN_DIR.glob("*.json"))
    if not files:
        raise SystemExit("no IRQ goldens found")
    lines = [f"IRQ slice-A RTL vs independent contract golden  time={dt.datetime.now().strftime('%Y-%m-%d %H:%M:%S')}"]
    lines.append(f"RTL dir: {RTL_DIR}")
    for rel in RTL:
        lines.append(f"RTL SHA256 {sha256(rtl_path(rel))}  {Path(rel).name}")
    lines.append(f"TB   SHA256 {sha256(TB)}")
    lines.append("Contract scope: ring-0 PE=1 external maskable level IRQ; source armed by store32 to 0x1F00;")
    lines.append("one-cycle ack pulse/vector compared; IF/shadow gating; interrupt/trap gate; REP delayed baseline.")
    lines.append("Covered additionally: POPF/POPFD 0->1 IF shadow; bad external IRQ gate escalates to one #DF(0) on a valid IDT[8], with full frame and handler PUSHF observed.")
    lines.append("Not covered: partial/failed stack delivery or rollback, failure of the #DF delivery itself (bad IDT[8]/stack), mid-REP interruptibility, ring3, NMI, PIC wiring.")
    lines.append("")
    passed = failed = 0
    for f in files:
        stem = f.stem
        if args.only and args.only.lower() not in stem.lower():
            continue
        rec = json.loads(f.read_text(encoding="utf-8"))
        hexfile = ensure_hex(stem)
        exp = rec["events"]
        cmd = [str(EXE), f"+HEX={hexfile.as_posix()}", "+CYCLES=3000000", f"+MAX_EVENTS={len(exp) + 16}"]
        env = dict(os.environ)
        env["VERILATOR_ROOT"] = str(VERILATOR_ROOT)
        t0 = time.time()
        proc = subprocess.run(cmd, cwd=str(BUILD_DIR), env=env, text=True, encoding="utf-8",
                              errors="replace", capture_output=True, timeout=180)
        took = time.time() - t0
        out = proc.stdout + proc.stderr
        TRACE_DIR.mkdir(parents=True, exist_ok=True)
        (TRACE_DIR / (stem + ".log")).write_text(out, encoding="utf-8")
        issues: list[str] = []
        actual_events: list[dict] = []
        ack_obs: list[dict] = []
        final: dict = {}
        try:
            if proc.returncode != 0:
                raise RuntimeError(f"simulator rc={proc.returncode}: {proc.stderr.strip()[:300]}")
            actual_events, dbg, ram, final = pmrun.parse_actual(out)
            for raw in out.splitlines():
                p = raw.split()
                if p and p[0] == "A" and len(p) == 3:
                    ack_obs.append({"seq": int(p[1]), "vector": int(p[2])})
            issues += pmrun.compare_events(exp, actual_events)
            issues += compare_acks(rec["acks"], ack_obs, final)
            issues += pmrun.compare_final(rec, dbg, ram, final)
        except Exception as exc:
            issues.append(f"cannot parse/compare RTL output: {exc}")
        ncommit = sum(1 for e in exp if e["kind"] == "commit")
        line = (f"{'PASS' if not issues else 'FAIL'} {stem}  events={len(exp)} commit={ncommit} "
                f"acks_expected={len(rec['acks'])} time={took:.2f}s")
        print(line, flush=True)
        if issues:
            failed += 1
            lines.append(line)
            for issue in issues[:16]:
                lines.append(f"     {issue}")
                print("   ", issue, flush=True)
        else:
            passed += 1
            lines.append(line)
    lines += ["", f"SUMMARY passed={passed} failed={failed} total={passed + failed}"]
    text = "\n".join(lines) + "\n"
    print(text)
    if not args.no_save_log and not args.only:
        RESULTS_DIR.mkdir(parents=True, exist_ok=True)
        (RESULTS_DIR / (args.log_name or "irq_rtl_vs_golden.log")).write_text(text, encoding="ascii", errors="replace")
    return 0 if failed == 0 and passed > 0 else 1


if __name__ == "__main__":
    sys.exit(main())
