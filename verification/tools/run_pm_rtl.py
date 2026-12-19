#!/usr/bin/env python3
"""Build and compare the independent protected-mode goldens against RTL.

Expected values live only in verification/golden/pm/*.json (written by
pm_ref.py). This script reads DUT traces, debug state, and RAM and reports
architectural differences. It never edits golden or RTL. ASCII logs only.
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
GOLDEN_DIR = VERIF / "golden" / "pm"
BUILD_DIR = VERIF / "build" / "pm_rtl"
RTL_DIR = ROOT
HEX_DIR = BUILD_DIR / "hex"
TRACE_DIR = BUILD_DIR / "traces"
OBJ_DIR = BUILD_DIR / "obj"
EXE = OBJ_DIR / "xianli32_pm_golden.exe"
TB = VERIF / "rtl" / "tb_pm_golden.sv"
RESULTS_DIR = VERIF / "results"
VERILATOR = Path("C:/msys64/ucrt64/bin/verilator_bin.exe")
VERILATOR_ROOT = Path("C:/msys64/ucrt64/share/verilator")
RTL = [
    "rtl/xianli32_pkg.sv",
    "rtl/xianli32_dec_pkg.sv",
    "rtl/xianli32_alu.sv",
    "rtl/xianli32_decoder.sv",
    "rtl/xianli32_mem.sv",
    "rtl/xianli32_muldiv.sv",
    "rtl/xianli32_mmu.sv",
    "rtl/xianli32_tlb.sv",
    "rtl/xianli32_core.sv",
]


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def use_rtl_dir(raw: str) -> None:
    """Select an independent RTL snapshot without changing default build/cache paths."""
    global RTL_DIR, BUILD_DIR, HEX_DIR, TRACE_DIR, OBJ_DIR, EXE
    RTL_DIR = Path(raw).resolve()
    if RTL_DIR != (ROOT / "rtl").resolve():
        BUILD_DIR = VERIF / "build" / ("pm_rtl_" + RTL_DIR.parent.name)
        HEX_DIR = BUILD_DIR / "hex"
        TRACE_DIR = BUILD_DIR / "traces"
        OBJ_DIR = BUILD_DIR / "obj"
        EXE = OBJ_DIR / "xianli32_pm_golden.exe"
    missing = [str(RTL_DIR / Path(s).name) for s in RTL if not (RTL_DIR / Path(s).name).is_file()]
    if missing:
        raise SystemExit("missing RTL in snapshot: " + ", ".join(missing))


def rtl_path(rel: str) -> Path:
    return RTL_DIR / Path(rel).name


def fingerprint() -> dict[str, str]:
    return {Path(s).name: sha256(rtl_path(s)) for s in RTL}


def build() -> None:
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    OBJ_DIR.mkdir(parents=True, exist_ok=True)
    if not VERILATOR.exists():
        raise SystemExit(f"missing Verilator: {VERILATOR}")
    env = dict(os.environ)
    env["VERILATOR_ROOT"] = str(VERILATOR_ROOT)
    cmd = [
        str(VERILATOR), "--binary", "--timing", "-Wno-fatal",
        "-Wno-DECLFILENAME", "-Wno-UNUSED", "--top-module", "tb_pm_golden",
        "--Mdir", str(OBJ_DIR), "-o", EXE.name, "--build-jobs", "0",
    ] + [str(rtl_path(s)) for s in RTL] + [str(TB)]
    t0 = time.time()
    print("BUILD", " ".join(cmd), flush=True)
    proc = subprocess.run(
        cmd, env=env, cwd=str(ROOT), text=True, encoding="utf-8", errors="replace",
        capture_output=True, timeout=600,
    )
    log = proc.stdout + proc.stderr
    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    (RESULTS_DIR / "pm_rtl_build.log").write_text(log, encoding="utf-8")
    print("\n".join(log.splitlines()[-12:]))
    print(f"BUILD elapsed={time.time()-t0:.1f}s rc={proc.returncode} exe={EXE}", flush=True)
    if proc.returncode != 0 or not EXE.exists():
        raise SystemExit("Verilator build failed; see results/pm_rtl_build.log")


def ensure_hex(stem: str) -> Path:
    HEX_DIR.mkdir(parents=True, exist_ok=True)
    img = VERIF / "build" / "pm" / (stem + ".bin")
    data = img.read_bytes()
    if len(data) != 65536:
        raise ValueError(f"PM image must be 64 KiB: {img} ({len(data)} bytes)")
    lines = ["@F0000"]
    for i in range(0, len(data), 16):
        lines.append(" ".join(f"{b:02X}" for b in data[i:i + 16]))
    part = HEX_DIR / (stem + ".hex")
    part.write_text("\n".join(lines) + "\n", encoding="ascii")
    return part


def parse_actual(text: str) -> tuple[list[dict], dict[int, int], dict[int, bytes], dict]:
    events: list[dict] = []
    dbg: dict[int, int] = {}
    ram: dict[int, bytes] = {}
    final: dict = {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            continue
        p = line.split()
        if p[0] == "T":
            # seq eip bytes len gpr[8] eflags cr0 cr2 cr3 cs_base ss_base
            # rep iter_last cs ds es ss fs gs
            if len(p) != 27:
                raise ValueError(f"malformed T line ({len(p)} tokens, expected 27): {line[:200]}")
            raw_bytes = bytes.fromhex(p[3])
            if len(raw_bytes) != int(p[4]):
                raise ValueError(f"T line len/bytes mismatch: {line[:200]}")
            events.append({
                "kind": "commit", "seq": int(p[1]), "eip": int(p[2], 16),
                "raw": raw_bytes, "len": int(p[4]),
                "gpr": [int(x, 16) for x in p[5:13]],
                "eflags": int(p[13], 16), "cr0": int(p[14], 16),
                "cs_base": int(p[17], 16), "ss_base": int(p[18], 16),
                "rep": int(p[19]), "iter_last": int(p[20]),
                "cs_sel": int(p[21], 16), "ds_sel": int(p[22], 16),
                "es_sel": int(p[23], 16), "ss_sel": int(p[24], 16),
                "fs_sel": int(p[25], 16), "gs_sel": int(p[26], 16),
            })
        elif p[0] == "E":
            # Only values actually on xianli32_exc_trace_t. The post-delivery
            # handler EFLAGS/ESP are checked through following commits/RAM.
            if len(p) != 6:
                raise ValueError(f"malformed E line: {line[:200]}")
            events.append({
                "kind": "exception", "seq": int(p[1]), "vector": int(p[2]),
                "error_code": int(p[3], 16), "has_error": int(p[4]),
                "saved_eip": int(p[5], 16),
            })
        elif p[0] == "D":
            dbg[int(p[1])] = int(p[2], 16)
        elif p[0] == "M":
            base = int(p[1], 16)
            data = bytes.fromhex(p[3])
            if len(data) != int(p[2]):
                raise ValueError(f"bad RAM dump length at {base:04x}")
            ram[base] = data
        elif p[0] == "FINAL":
            for kv in p[1:]:
                k, v = kv.split("=", 1)
                final[k] = int(v)
        elif p[0] == "FATAL":
            raise ValueError(line)
    return events, dbg, ram, final


def hval(v) -> int:
    return int(v, 16) if isinstance(v, str) else int(v)


def compare_events(expected: list[dict], actual: list[dict], skip_selectors: bool = False) -> list[str]:
    issues: list[str] = []
    for i in range(max(len(expected), len(actual))):
        if i >= len(actual):
            issues.append(f"event {i}: missing in RTL; expected seq={expected[i].get('seq')} "
                          f"kind={expected[i]['kind']} instr={expected[i].get('instr')}")
            break
        if i >= len(expected):
            issues.append(f"event {i}: unexpected extra RTL event {actual[i]}")
            break
        e, a = expected[i], actual[i]
        if e["kind"] != a["kind"]:
            issues.append(f"event {i}: kind expected {e['kind']} got {a['kind']} "
                          f"(expected@{e.get('eip')} [{e.get('instr')}], actual={a})")
            break
        diffs: list[str] = []
        if a["seq"] != e["seq"]:
            diffs.append(f"seq expected {e['seq']} got {a['seq']}")
        if e["kind"] == "commit":
            if a["eip"] != hval(e["eip"]):
                diffs.append(f"eip expected {hval(e['eip']):08x} got {a['eip']:08x}")
            want_raw = bytes.fromhex(e["bytes"])
            if a["raw"] != want_raw:
                diffs.append(f"raw bytes expected {e['bytes']} got {a['raw'].hex()}")
            if a["len"] != e["len"]:
                diffs.append(f"len expected {e['len']} got {a['len']}")
            egpr = [hval(x) for x in e["gpr"]]
            if a["gpr"] != egpr:
                for n, x, y in zip(["EAX", "ECX", "EDX", "EBX", "ESP", "EBP", "ESI", "EDI"], egpr, a["gpr"]):
                    if x != y:
                        diffs.append(f"{n} expected {x:08x} got {y:08x}")
            mask = hval(e["eflags_mask"])
            want_ef = hval(e["eflags"])
            if (a["eflags"] & mask) != (want_ef & mask):
                diffs.append(f"eflags(mask {mask:08x}) expected {want_ef & mask:08x} "
                             f"got {a['eflags'] & mask:08x} (raw got {a['eflags']:08x})")
            if a["cr0"] != hval(e["cr0"]):
                diffs.append(f"cr0 expected {hval(e['cr0']):08x} got {a['cr0']:08x}")
            sel_keys = () if skip_selectors else ("cs_sel", "ds_sel", "es_sel",
                                                   "ss_sel", "fs_sel", "gs_sel")
            for k in ("cs_base", "ss_base") + sel_keys:
                if a[k] != hval(e[k]):
                    diffs.append(f"{k} expected {hval(e[k]):08x} got {a[k]:08x}")
            for k in ("rep", "iter_last"):
                want_rep = e.get(k, 0)
                if a[k] != want_rep:
                    diffs.append(f"{k} expected {want_rep} got {a[k]}")
        else:
            if a["vector"] != e["vector"]:
                diffs.append(f"vector expected {e['vector']} got {a['vector']}")
            want_has = 0 if e.get("error_code") is None else 1
            if a["has_error"] != want_has:
                diffs.append(f"has_error expected {want_has} got {a['has_error']}")
            if want_has and a["error_code"] != hval(e["error_code"]):
                diffs.append(f"error_code expected {hval(e['error_code']):08x} got {a['error_code']:08x}")
            if a["saved_eip"] != hval(e["fault_eip"]):
                diffs.append(f"saved_eip/fault_eip expected {hval(e['fault_eip']):08x} got {a['saved_eip']:08x}")
        if diffs:
            if e["kind"] == "commit":
                issues.append(f"event {i} commit @{hval(e['eip']):08x} [{e['instr']}]: " + "; ".join(diffs))
            else:
                issues.append(f"event {i} exception: " + "; ".join(diffs))
        if len(issues) >= 10:
            issues.append("... further event differences suppressed")
            break
    return issues


def compare_final(rec: dict, dbg: dict[int, int], ram: dict[int, bytes], final: dict) -> list[str]:
    issues: list[str] = []
    sig = rec["final"]
    if not final:
        return ["no FINAL status line (simulation aborted or malformed trace)"]
    if final.get("overflow"):
        issues.append("RTL emitted more events than allowed (event overflow)")
    if final.get("timeout"):
        issues.append("RTL did not finish before cycle budget")
    if final.get("halted") != int(bool(sig["halted"])):
        issues.append(f"halted expected {int(bool(sig['halted']))} got {final.get('halted')}")
    if not sig["halted"]:
        return issues
    if len(dbg) != 28:
        return [f"debug snapshot incomplete: {len(dbg)}/28 registers"]
    names = ["EAX", "ECX", "EDX", "EBX", "ESP", "EBP", "ESI", "EDI"]
    for idx, (name, want_hex) in enumerate(zip(names, sig["gpr"])):
        want = hval(want_hex)
        if dbg[idx] != want:
            issues.append(f"final {name} expected {want:08x} got {dbg[idx]:08x}")
    if dbg[8] != hval(sig["eip"]):
        issues.append(f"final EIP expected {hval(sig['eip']):08x} got {dbg[8]:08x}")
    commits = [e for e in rec["events"] if e["kind"] == "commit"]
    mask = hval(commits[-1]["eflags_mask"]) if commits else 0xFFFFFFFF
    want_ef = hval(sig["eflags"])
    if (dbg[9] & mask) != (want_ef & mask):
        issues.append(f"final EFLAGS(mask {mask:08x}) expected {want_ef & mask:08x} "
                      f"got {dbg[9] & mask:08x} (raw {dbg[9]:08x})")
    checks = [
        ("CR0", 10, "cr0"), ("CS_SEL", 14, "cs_sel"), ("DS_SEL", 15, "ds_sel"),
        ("ES_SEL", 16, "es_sel"), ("SS_SEL", 17, "ss_sel"), ("FS_SEL", 18, "fs_sel"),
        ("GS_SEL", 19, "gs_sel"), ("CS_BASE", 20, "cs_base"), ("SS_BASE", 21, "ss_base"),
        ("GDTR_BASE", 22, "gdtr_base"), ("GDTR_LIMIT", 23, "gdtr_limit"),
        ("IDTR_BASE", 24, "idtr_base"), ("IDTR_LIMIT", 25, "idtr_limit"),
    ]
    for name, idx, key in checks:
        want = hval(sig[key])
        if dbg[idx] != want:
            issues.append(f"final {name} expected {want:08x} got {dbg[idx]:08x}")
    # DS/ES/FS/GS hidden bases are not on the debug mux; their effective
    # values are checked through the data-move commits and final RAM below.
    for region in sig["memory"]:
        addr = hval(region["address"])
        want = bytes.fromhex(region["bytes"])
        length = len(want)
        actual = None
        for base, chunk in ram.items():
            if base <= addr and addr + length <= base + len(chunk):
                off = addr - base
                actual = chunk[off:off + length]
                break
        if actual is None:
            issues.append(f"final RAM region {addr:04x}+{length} missing from RTL dump windows")
            continue
        if actual != want:
            for j, (x, y) in enumerate(zip(want, actual)):
                if x != y:
                    issues.append(f"final RAM {addr + j:04x} expected {x:02x} got {y:02x} "
                                  f"(region {addr:04x}+{length})")
                    break
    return issues


def run_one(exe: Path, rec: dict, stem: str, skip_selectors: bool = False) -> tuple[bool, list[str], str]:
    hexfile = ensure_hex(stem)
    exp_trace = rec["events"]
    cmd = [str(exe), f"+HEX={hexfile.as_posix()}", "+CYCLES=3000000",
           f"+MAX_EVENTS={len(exp_trace) + 16}"]
    env = dict(os.environ)
    env["VERILATOR_ROOT"] = str(VERILATOR_ROOT)
    proc = subprocess.run(cmd, cwd=str(BUILD_DIR), env=env, text=True, encoding="utf-8",
                          errors="replace", capture_output=True, timeout=180)
    out = proc.stdout
    TRACE_DIR.mkdir(parents=True, exist_ok=True)
    (TRACE_DIR / (stem + ".log")).write_text(out + proc.stderr, encoding="utf-8")
    if proc.returncode != 0:
        return False, [f"simulator rc={proc.returncode}: {proc.stderr.strip()[:300]}"], out
    try:
        events, dbg, ram, final = parse_actual(out)
    except Exception as exc:
        return False, [f"cannot parse RTL output: {exc}"], out
    issues = compare_events(exp_trace, events, skip_selectors=skip_selectors)
    issues += compare_final(rec, dbg, ram, final)
    return not issues, issues, out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", action="store_true", help="force Verilator rebuild")
    ap.add_argument("--only", default="", help="substring filter on test id")
    ap.add_argument("--no-save-log", action="store_true")
    ap.add_argument("--rtl-dir", default="", help="read-only RTL snapshot directory (default: repository rtl/)")
    ap.add_argument("--log-name", default="", help="optional results/<name>.log override for a full run")
    ap.add_argument("--diagnose-no-trace-selectors", action="store_true",
                    help="DIAGNOSTIC ONLY: omit per-commit selector tokens to look for other differences; never a pass")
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
        raise SystemExit("no protected-mode goldens found")
    lines: list[str] = []
    now = dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    lines.append(f"PM RTL vs independent contract golden (narrow ring-0 slice)  time={now}")
    lines.append(f"RTL dir: {RTL_DIR}")
    lines.append("RTL SHA256:")
    for name, digest in fingerprint().items():
        lines.append(f"  {digest}  {name}")
    lines.append(f"TB  SHA256 {sha256(TB)}  verification/rtl/tb_pm_golden.sv")
    lines.append("Scope: commit events compare eip/raw bytes/GPRs/masked EFLAGS/CR0/CS+SS bases/all selectors/REP;")
    lines.append("exception wire compares vector/error_code/has_error/saved_eip; handler EFLAGS/ESP effects are")
    lines.append("checked through following commits and final frame RAM. DS/ES/FS/GS hidden bases via data values.")
    if args.diagnose_no_trace_selectors:
        lines.append("DIAGNOSTIC ONLY: per-commit selector tokens are omitted; this run cannot certify a pass.")
    lines.append("")
    passed = failed = 0
    for f in files:
        stem = f.stem
        if args.only and args.only.lower() not in stem.lower():
            continue
        rec = json.loads(f.read_text(encoding="utf-8"))
        t0 = time.time()
        ok, issues, _ = run_one(EXE, rec, stem, skip_selectors=args.diagnose_no_trace_selectors)
        took = time.time() - t0
        ncommit = sum(1 for e in rec["events"] if e["kind"] == "commit")
        nexc = len(rec["events"]) - ncommit
        if ok:
            passed += 1
            lines.append(f"PASS {stem}  events={len(rec['events'])} commit={ncommit} exc={nexc} time={took:.2f}s")
        else:
            failed += 1
            lines.append(f"FAIL {stem}  events={len(rec['events'])} commit={ncommit} exc={nexc} time={took:.2f}s")
            for issue in issues[:16]:
                lines.append(f"     {issue}")
        print(lines[-1] if ok else f"FAIL {stem}", flush=True)
        if not ok:
            for issue in issues[:6]:
                print("   ", issue, flush=True)
    lines.append("")
    lines.append(f"SUMMARY passed={passed} failed={failed} total={passed + failed}")
    text = "\n".join(lines) + "\n"
    print(text)
    if not args.no_save_log and not args.only:
        RESULTS_DIR.mkdir(parents=True, exist_ok=True)
        name = args.log_name or ("pm_rtl_diagnostic_no_trace_selectors.log" if args.diagnose_no_trace_selectors else "pm_rtl_vs_golden.log")
        (RESULTS_DIR / name).write_text(text, encoding="ascii", errors="replace")
    return 0 if failed == 0 and passed > 0 else 1


if __name__ == "__main__":
    sys.exit(main())
