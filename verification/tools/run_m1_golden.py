#!/usr/bin/env python3
"""Build the independent M1 golden harness and compare RTL against frozen goldens.

Usage:
  python verification/tools/run_m1_golden.py [--build] [--only T-M1-001 ...]

The RTL is read-only input. Build products and hex copies go under
verification/build/m1_rtl and verification/build/obj_m1_golden. A concise log
is written to verification/results/m1_rtl_vs_golden.log.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VERIF = ROOT / "verification"
GOLDEN = VERIF / "tests" / "m1" / "expected"
IMAGES = VERIF / "build" / "m1"
OUT = VERIF / "build" / "m1_rtl"
OBJ = VERIF / "build" / "obj_m1_golden"
LOG = VERIF / "results" / "m1_rtl_vs_golden.log"
RTL_DIR = ROOT / "rtl"
VERILATOR = Path(r"C:\msys64\ucrt64\bin\verilator_bin.exe")
VERILATOR_ROOT = r"C:\msys64\ucrt64\share\verilator"
EXE = OBJ / "xianli32_m1_golden.exe"

TRACE_RE = re.compile(
    r"^TRACE seq=(\d+) eip=([0-9a-fA-F]+) len=(\d+) instr=([0-9a-fA-F]+) "
    r"gpr=([0-9a-fA-F,]+) eflags=([0-9a-fA-F]+) cr0=([0-9a-fA-F]+) "
    r"cr2=([0-9a-fA-F]+) cr3=([0-9a-fA-F]+) cs_base=([0-9a-fA-F]+) ss_base=([0-9a-fA-F]+)$"
)
EXC_RE = re.compile(
    r"^EXC seq=(\d+) vector=(\d+) error_code=([0-9a-fA-F]+) has_error=([01]) saved_eip=([0-9a-fA-F]+)$"
)
RAM_RE = re.compile(r"^RAM addr=([0-9a-fA-F]+) len=([0-9a-fA-F]+) hex=([0-9a-fA-F]+)$")
STOP_RE = re.compile(r"^STOP halted=([01]) reason=(\d+) committed=(\d+) exc_seen=(\d+) seq=(\d+)$")


def build() -> None:
    OBJ.mkdir(parents=True, exist_ok=True)
    files = [
        RTL_DIR / "xianli32_pkg.sv",
        RTL_DIR / "xianli32_dec_pkg.sv",
        RTL_DIR / "xianli32_alu.sv",
        RTL_DIR / "xianli32_decoder.sv",
        RTL_DIR / "xianli32_mem.sv",
        RTL_DIR / "xianli32_muldiv.sv",
        RTL_DIR / "xianli32_mmu.sv",
        RTL_DIR / "xianli32_tlb.sv",
        RTL_DIR / "xianli32_core.sv",
        VERIF / "tb" / "tb_m1_golden.sv",
    ]
    cmd = [
        str(VERILATOR), "--binary", "--timing", "-Wno-fatal", "-Wno-DECLFILENAME",
        "-Wno-UNUSED", "--top-module", "tb_m1_golden", "--Mdir", str(OBJ),
        "-o", EXE.name, "--build-jobs", "0", *[str(p) for p in files],
    ]
    env = dict(os.environ)
    env["VERILATOR_ROOT"] = VERILATOR_ROOT
    print("[build] " + " ".join(cmd), flush=True)
    t0 = time.time()
    proc = subprocess.run(cmd, cwd=str(ROOT), env=env, capture_output=True, text=True, errors="replace")
    print(f"[build] exit={proc.returncode} elapsed={time.time()-t0:.1f}s")
    if proc.returncode != 0 or not EXE.exists():
        print(proc.stdout[-6000:])
        print(proc.stderr[-6000:])
        sys.exit(1)
    warnings = [ln for ln in (proc.stdout + "\n" + proc.stderr).splitlines() if "%Warning" in ln]
    print(f"[build] warnings={len(warnings)}")
    for ln in warnings[:12]:
        print("  " + ln[:240])


def write_hex(bin_path: Path, hex_path: Path) -> None:
    blob = bin_path.read_bytes()
    if len(blob) != 65536:
        raise SystemExit(f"bad image size {bin_path}: {len(blob)}")
    hex_path.write_text("".join(f"{b:02x}\n" for b in blob), encoding="ascii", newline="\n")


def parse_output(stdout: str) -> tuple[list[dict], list[dict], dict[str, str], dict, list[str]]:
    events: list[dict] = []
    raw: list[dict] = []
    rams: dict[str, str] = {}
    stop: dict = {}
    errors: list[str] = []
    for line in stdout.splitlines():
        line = line.strip()
        if line.startswith("TRACE "):
            m = TRACE_RE.match(line)
            if not m:
                errors.append("unparseable " + line[:160])
                continue
            seq, eip, length, instr, gpr, eflags, cr0, cr2, cr3, cs_base, ss_base = m.groups()
            length_i = int(length)
            ival = int(instr, 16)
            ibytes = ival.to_bytes(15, "little")[:length_i].hex()
            glist = [f"0x{int(x, 16):08X}" for x in gpr.split(",")]
            events.append({
                "seq": int(seq), "kind": "commit", "eip": int(eip, 16), "instr": ibytes,
                "len": length_i, "gpr": glist, "eflags": f"0x{int(eflags, 16):08X}",
            })
            raw.append({
                "cr0": f"0x{int(cr0, 16):08X}", "cr2": f"0x{int(cr2, 16):08X}",
                "cr3": f"0x{int(cr3, 16):08X}", "cs_base": f"0x{int(cs_base, 16):08X}",
                "ss_base": f"0x{int(ss_base, 16):08X}", "eip": f"0x{int(eip, 16):08X}",
            })
        elif line.startswith("EXC "):
            m = EXC_RE.match(line)
            if not m:
                errors.append("unparseable " + line[:160])
                continue
            seq, vector, err, has_err, saved = m.groups()
            events.append({
                "seq": int(seq), "kind": "exc", "vector": int(vector), "error_code": int(err, 16),
                "has_error": bool(int(has_err)), "saved_eip": int(saved, 16),
            })
        elif line.startswith("RAM "):
            m = RAM_RE.match(line)
            if not m:
                errors.append("unparseable " + line[:160])
                continue
            addr = int(m.group(1), 16)
            length = int(m.group(2), 16)
            hx = m.group(3).lower()
            if len(hx) != 2 * length:
                errors.append("bad RAM length for addr %x" % addr)
            rams[f"{addr:04x}:{length}"] = hx
        elif line.startswith("STOP "):
            m = STOP_RE.match(line)
            if m:
                stop = {
                    "halted": bool(int(m.group(1))), "reason": int(m.group(2)),
                    "committed": int(m.group(3)), "exc_seen": int(m.group(4)), "seq": int(m.group(5)),
                }
        elif line.startswith("FATAL ") or "%Error" in line or "Assertion failed" in line:
            errors.append(line[:300])
    return events, raw, rams, stop, errors


def compare(name: str, expected: dict, events: list[dict], raw: list[dict], rams: dict[str, str],
            stop: dict, errors: list[str]) -> tuple[bool, list[str]]:
    diffs: list[str] = []
    for err in errors[:3]:
        diffs.append("harness: " + err)
    exp_trace = expected["trace"]
    common = min(len(exp_trace), len(events))
    for i in range(common):
        if events[i] != exp_trace[i]:
            e = exp_trace[i]
            a = events[i]
            keys = sorted(set(e) | set(a))
            fields = []
            for key in keys:
                if e.get(key) != a.get(key):
                    fields.append(f"{key}: exp={e.get(key)} act={a.get(key)}")
            diffs.append(f"first trace diff seq={i}: " + "; ".join(fields)[:1100])
            if i > 0:
                prev = exp_trace[i - 1]
                diffs.append(f"  last matched seq={i-1}: eip={prev.get('eip', 0):#x} "
                             f"instr={prev.get('instr', '-')} len={prev.get('len', '-')}")
            break
    if len(events) != len(exp_trace):
        diffs.append(f"trace length: exp={len(exp_trace)} act={len(events)}")
        if len(events) > len(exp_trace):
            extra = events[len(exp_trace)]
            diffs.append(f"first extra event: {extra}")
        elif len(events) < len(exp_trace):
            e = exp_trace[len(events)]
            diffs.append(f"first missing event: seq={e.get('seq')} eip={e.get('eip', 0):#x} "
                         f"instr={e.get('instr', e.get('kind'))}")
    exp_sig = expected["signature"]
    for region in expected["ram_regions"]:
        key = f"{region['addr']:04x}:{region['length']}"
        actual = rams.get(key)
        want = region["hex"]
        if actual != want:
            if actual is None:
                diffs.append(f"RAM [{region['addr']:#x}+{region['length']:#x}]: missing from DUT output")
            else:
                pos = next((j for j in range(min(len(want), len(actual))) if want[j] != actual[j]), None)
                if pos is not None:
                    byte_idx = pos // 2
                    lo = max(0, byte_idx - 4) * 2
                    hi = min(len(want), byte_idx + 5) * 2
                    diffs.append(f"RAM [{region['addr']:#x}+{region['length']:#x}] diff at byte +{byte_idx:#x}: "
                                 f"exp={want[lo:hi]} act={actual[lo:hi]}")
                else:
                    diffs.append(f"RAM [{region['addr']:#x}+{region['length']:#x}]: length mismatch")
    if raw:
        last_raw = raw[-1]
        last_ev = events[-1]
        if last_ev.get("kind") == "commit":
            actual_final = {
                "eip": f"0x{last_ev['eip']:08X}",
                "eflags": last_ev["eflags"],
                "gpr": last_ev["gpr"],
            }
            for key in ("eip", "eflags", "gpr"):
                if actual_final[key] != exp_sig.get(key):
                    diffs.append(f"final {key}: exp={exp_sig.get(key)} act={actual_final[key]}")
        for key in ("cr0", "cr2", "cr3", "cs_base", "ss_base"):
            if last_raw.get(key) != exp_sig.get(key):
                diffs.append(f"final {key}: exp={exp_sig.get(key)} act={last_raw.get(key)}")
    else:
        diffs.append("no trace events emitted")
    if not stop:
        diffs.append("no STOP summary (simulation aborted or timed out)")
    else:
        if not stop["halted"] and exp_sig["halted"]:
            diffs.append(f"DUT not halted at stop (reason={stop['reason']}, committed={stop['committed']}, "
                         f"exc_seen={stop['exc_seen']})")
        if stop["committed"] + stop["exc_seen"] != len(events):
            diffs.append(f"count mismatch: TB committed+exc={stop['committed']+stop['exc_seen']} parsed={len(events)}")
    return (len(diffs) == 0), diffs


def main() -> int:
    global RTL_DIR, OBJ, EXE, LOG
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", action="store_true")
    ap.add_argument("--only", nargs="*", default=[])
    ap.add_argument("--rtl-dir", default="", help="frozen RTL directory; default repository rtl/")
    ap.add_argument("--log-name", default="m1_rtl_vs_golden.log")
    args = ap.parse_args()
    if args.rtl_dir:
        RTL_DIR = Path(args.rtl_dir).resolve()
        if Path(args.log_name).name != args.log_name:
            raise SystemExit("--log-name must be a basename")
        tag = "".join(ch if ch.isalnum() else "_" for ch in RTL_DIR.parent.name)[-40:]
        OBJ = VERIF / "build" / ("obj_m1_golden_" + tag)
        EXE = OBJ / "xianli32_m1_golden.exe"
        LOG = VERIF / "results" / args.log_name
    missing = [name for name in ("xianli32_pkg.sv", "xianli32_dec_pkg.sv", "xianli32_alu.sv",
                                 "xianli32_decoder.sv", "xianli32_mem.sv", "xianli32_muldiv.sv", "xianli32_mmu.sv", "xianli32_tlb.sv",
                                 "xianli32_core.sv") if not (RTL_DIR / name).is_file()]
    if missing:
        raise SystemExit(f"missing RTL inputs in {RTL_DIR}: {missing}")
    if args.build or not EXE.exists():
        build()
    OUT.mkdir(parents=True, exist_ok=True)
    goldens = sorted(GOLDEN.glob("*.expected.json"))
    if args.only:
        wanted = {x.upper() for x in args.only}
        goldens = [p for p in goldens if p.name.split("_")[0].upper() in wanted or p.name.startswith(tuple(wanted))]
    lines: list[str] = []
    passed = 0
    def emit(s: str = "") -> None:
        print(s)
        lines.append(s)
    emit(f"xianli32 M1 RTL vs frozen golden: {len(goldens)} tests, started {time.strftime('%Y-%m-%d %H:%M:%S')}")
    emit(f"RTL dir: {RTL_DIR}")
    for name in ("xianli32_pkg.sv", "xianli32_dec_pkg.sv", "xianli32_alu.sv", "xianli32_decoder.sv",
                 "xianli32_mem.sv", "xianli32_muldiv.sv", "xianli32_mmu.sv", "xianli32_tlb.sv", "xianli32_core.sv"):
        emit(f"  {hashlib.sha256((RTL_DIR / name).read_bytes()).hexdigest()}  {RTL_DIR / name}")
    for gp in goldens:
        exp = json.loads(gp.read_text(encoding="utf-8"))
        stem = gp.name[: -len(".expected.json")]
        name = exp["image"][: -len(".bin")]
        bin_path = IMAGES / exp["image"]
        hex_path = OUT / (stem + ".hex")
        write_hex(bin_path, hex_path)
        t0 = time.time()
        try:
            proc = subprocess.run([str(EXE), f"+IMAGE={hex_path.as_posix()}"], cwd=str(OBJ),
                                  capture_output=True, text=True, errors="replace", timeout=150)
            stdout = proc.stdout
            rc = proc.returncode
        except subprocess.TimeoutExpired as exc:
            stdout = (exc.stdout or b"").decode("utf-8", "replace") if isinstance(exc.stdout, bytes) else (exc.stdout or "")
            rc = -9
        elapsed = time.time() - t0
        (OUT / (stem + ".rtl.log")).write_text(stdout, encoding="utf-8", newline="\n")
        events, raw, rams, stop, errs = parse_output(stdout)
        if rc != 0:
            errs.append(f"simulator exit code {rc}")
        ok, diffs = compare(name, exp, events, raw, rams, stop, errs)
        status = "PASS" if ok else "FAIL"
        if ok:
            passed += 1
        emit(f"{status} {name} events={len(events)}/{len(exp['trace'])} elapsed={elapsed:.2f}s" +
             (f" stop={stop}" if stop else ""))
        for d in diffs[:8]:
            emit("  " + d)
        if proc.stderr.strip() and not ok:
            emit("  stderr-tail: " + proc.stderr.strip().splitlines()[-1][:300])
    emit(f"SUMMARY passed={passed} failed={len(goldens)-passed} total={len(goldens)} finished {time.strftime('%Y-%m-%d %H:%M:%S')}")
    LOG.parent.mkdir(parents=True, exist_ok=True)
    LOG.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    print(f"log: {LOG}")
    return 0 if passed == len(goldens) else 1


if __name__ == "__main__":
    raise SystemExit(main())
