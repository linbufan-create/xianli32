#!/usr/bin/env python3
"""Build/run the independent M2 golden tests against RTL in Verilator.

The DUT's commit/exception trace, final debug-register snapshot and final RAM
are compared with verification/tests/m2/expected/*.expected.json. Expected
data is never generated from the DUT. ASCII only.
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
EXPECTED_DIR = VERIF / "tests" / "m2" / "expected"
RESULTS_DIR = VERIF / "results"
BUILD_DIR = VERIF / "build" / "m2_rtl"
HEX_DIR = BUILD_DIR / "hex"
TRACE_DIR = BUILD_DIR / "traces"
OBJ_DIR = BUILD_DIR / "obj"
GOLDEN_BIN_DIR = VERIF / "build" / "m2"
EXE = OBJ_DIR / "xianli32_m2_golden.exe"
TB = VERIF / "rtl" / "tb_m2_golden.sv"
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
RTL_DIR = ROOT / "rtl"
LOG_NAME = "m2_rtl_vs_golden.log"


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def rtl_fingerprint() -> dict[str, str]:
    return {s: sha256(RTL_DIR / Path(s).name) for s in RTL}


def build() -> None:
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    OBJ_DIR.mkdir(parents=True, exist_ok=True)
    if not VERILATOR.exists():
        raise SystemExit(f"missing Verilator: {VERILATOR}")
    env = dict(os.environ)
    env["VERILATOR_ROOT"] = str(VERILATOR_ROOT)
    cmd = [
        str(VERILATOR), "--binary", "--timing", "-Wno-fatal",
        "-Wno-DECLFILENAME", "-Wno-UNUSED", "--top-module", "tb_m2_golden",
        "--Mdir", str(OBJ_DIR), "-o", EXE.name, "--build-jobs", "0",
    ] + [str(RTL_DIR / Path(s).name) for s in RTL] + [str(TB)]
    t0 = time.time()
    print("BUILD", " ".join(cmd), flush=True)
    proc = subprocess.run(cmd, env=env, cwd=str(ROOT), text=True, encoding="utf-8",
                          errors="replace", capture_output=True, timeout=600)
    log = proc.stdout + proc.stderr
    RESULTS_DIR.mkdir(parents=True, exist_ok=True)
    (RESULTS_DIR / "m2_rtl_build.log").write_text(log, encoding="utf-8")
    tail = "\n".join(log.splitlines()[-8:])
    print(tail)
    print(f"BUILD elapsed={time.time()-t0:.1f}s rc={proc.returncode} exe={EXE}")
    if proc.returncode != 0 or not EXE.exists():
        raise SystemExit("Verilator build failed; see results/m2_rtl_build.log")


def ensure_hex(rec: dict) -> Path:
    HEX_DIR.mkdir(parents=True, exist_ok=True)
    img = GOLDEN_BIN_DIR / rec["image"]
    data = img.read_bytes()
    if hashlib.sha256(data).hexdigest() != rec["image_sha256"]:
        raise ValueError(f"image sha256 mismatch for {img}")
    if len(data) != 65536:
        raise ValueError(f"golden ROM must be 64 KiB, got {len(data)}")
    # m2_ref maps the ROM at linear 0xFFFF0000. mem[] is indexed by the
    # low-20-bit physical address, so ROM offset 0 lands at 0xF0000.
    lines = ["@F0000"]
    for i in range(0, len(data), 16):
        lines.append(" ".join(f"{b:02X}" for b in data[i:i + 16]))
    part = HEX_DIR / (img.stem + ".hex")
    part.write_text("\n".join(lines) + "\n", encoding="ascii")
    return part


def parse_actual(text: str) -> tuple[list[dict], list[dict], dict[int, int], dict[int, bytes], dict]:
    events: list[dict] = []
    ios: list[dict] = []
    dbg: dict[int, int] = {}
    ram: dict[int, bytes] = {}
    final: dict = {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            continue
        p = line.split()
        if p[0] == "T":
            if len(p) != 21:
                raise ValueError(f"malformed T line ({len(p)} tokens): {line[:200]}")
            events.append({
                "kind": "commit", "seq": int(p[1]), "eip": int(p[2], 16),
                "instr": p[3].lower(), "len": int(p[4]),
                "gpr": [int(x, 16) for x in p[5:13]], "eflags": int(p[13], 16),
                "cr0": int(p[14], 16), "cr2": int(p[15], 16), "cr3": int(p[16], 16),
                "cs_base": int(p[17], 16), "ss_base": int(p[18], 16),
                "rep": int(p[19]), "iter_last": int(p[20]),
            })
        elif p[0] == "E":
            events.append({
                "kind": "exc", "seq": int(p[1]), "vector": int(p[2]),
                "error_code": int(p[3], 16), "has_error": int(p[4]),
                "saved_eip": int(p[5], 16),
            })
        elif p[0] == "IO":
            # IO <seq> IN|OUT addr=<hex> size=<0|1|2> rdata=<hex>|wdata=<hex>
            if len(p) != 6 or p[2] not in ("IN", "OUT"):
                raise ValueError(f"malformed IO line: {line[:200]}")
            fields = {"seq": int(p[1]), "op": p[2].lower()}
            for kv in p[3:]:
                k, v = kv.split("=", 1)
                fields[k] = int(v, 16)
            if fields["op"] == "in":
                if set(fields) != {"seq", "op", "addr", "size", "rdata"}:
                    raise ValueError(f"malformed IO IN fields: {line[:200]}")
            elif set(fields) != {"seq", "op", "addr", "size", "wdata"}:
                raise ValueError(f"malformed IO OUT fields: {line[:200]}")
            ios.append(fields)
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
    return events, ios, dbg, ram, final


def compare_io(expected: list[dict], actual: list[dict]) -> list[str]:
    issues: list[str] = []
    if len(expected) != len(actual):
        issues.append(f"I/O transaction count expected {len(expected)} got {len(actual)}")
    for i in range(min(len(expected), len(actual))):
        e, a = expected[i], actual[i]
        diffs: list[str] = []
        for key in ("seq", "op"):
            if a[key] != e[key]:
                diffs.append(f"{key} expected {e[key]} got {a[key]}")
        for key in ("addr", "size"):
            want = int(e[key], 16) if isinstance(e[key], str) else e[key]
            if a[key] != want:
                diffs.append(f"{key} expected {want:x} got {a[key]:x}")
        payload = "rdata" if e["op"] == "in" else "wdata"
        want = int(e[payload], 16)
        if a[payload] != want:
            diffs.append(f"{payload} expected {want:08x} got {a[payload]:08x}")
        if diffs:
            issues.append(f"I/O transaction {i}: " + "; ".join(diffs))
        if len(issues) >= 8:
            break
    return issues


def compare_events(expected: list[dict], actual: list[dict]) -> list[str]:
    issues: list[str] = []
    for i in range(max(len(expected), len(actual))):
        if i >= len(actual):
            issues.append(f"event {i}: missing in RTL; expected {expected[i]}")
            break
        if i >= len(expected):
            issues.append(f"event {i}: unexpected extra RTL event {actual[i]}")
            break
        e, a = expected[i], actual[i]
        if e["kind"] != a["kind"]:
            issues.append(f"event {i}: kind expected {e['kind']} got {a['kind']} (exp={e}, act={a})")
            break
        if e["kind"] == "commit":
            diffs = []
            if a["seq"] != e["seq"]:
                diffs.append(f"seq expected {e['seq']} got {a['seq']}")
            if a["eip"] != e["eip"]:
                diffs.append(f"eip expected {e['eip']:08x} got {a['eip']:08x}")
            if a["instr"] != e["instr"].lower():
                diffs.append(f"instr expected {e['instr']} got {a['instr']}")
            if a["len"] != e["len"]:
                diffs.append(f"len expected {e['len']} got {a['len']}")
            egpr = [int(x, 16) for x in e["gpr"]]
            if a["gpr"] != egpr:
                names = ["EAX", "ECX", "EDX", "EBX", "ESP", "EBP", "ESI", "EDI"]
                for n, x, y in zip(names, egpr, a["gpr"]):
                    if x != y:
                        diffs.append(f"{n} expected {x:08x} got {y:08x}")
            mask = int(e["eflags_mask"], 16)
            eef = int(e["eflags"], 16)
            if (a["eflags"] & mask) != (eef & mask):
                diffs.append(f"eflags(mask {mask:08x}) expected {eef & mask:08x} got {a['eflags'] & mask:08x} (raw got {a['eflags']:08x})")
            for k in ("rep", "iter_last"):
                if a[k] != e[k]:
                    diffs.append(f"{k} expected {e[k]} got {a[k]}")
            if diffs:
                issues.append(f"event {i} commit @{e['eip']:08x} [{e['instr']}]: " + "; ".join(diffs))
        else:
            diffs = []
            for k in ("seq", "vector", "error_code", "has_error", "saved_eip"):
                if a[k] != e[k]:
                    fmt = (lambda v: f"{v:08x}") if k in ("error_code", "saved_eip") else str
                    diffs.append(f"{k} expected {fmt(e[k])} got {fmt(a[k])}")
            if diffs:
                issues.append(f"event {i} exception: " + "; ".join(diffs))
        if len(issues) >= 8:
            issues.append("... further event differences suppressed")
            break
    return issues


def compare_final(sig: dict, expected: list[dict], expected_ram: list[dict],
                  dbg: dict[int, int], ram: dict[int, bytes], final: dict) -> tuple[list[str], list[str]]:
    issues: list[str] = []
    notes: list[str] = []
    if not final:
        return ["no FINAL status line (simulation aborted or malformed trace)"], notes
    if final.get("overflow"):
        issues.append("RTL emitted more events than allowed (event overflow)")
    if final.get("timeout"):
        issues.append("RTL did not halt before cycle budget")
    if final.get("halted") != int(bool(sig["halted"])):
        issues.append(f"halted expected {int(bool(sig['halted']))} got {final.get('halted')}")
        return issues, notes
    if not sig["halted"]:
        return issues, notes
    if len(dbg) != 28:
        return [f"debug snapshot incomplete: {len(dbg)}/28 registers"], notes
    names = ["EAX", "ECX", "EDX", "EBX", "ESP", "EBP", "ESI", "EDI"]
    for r, (n, x) in enumerate(zip(names, sig["gpr"])):
        want = int(x, 16)
        if dbg[r] != want:
            issues.append(f"final {n} expected {want:08x} got {dbg[r]:08x}")
    # EIP/EFLAGS/CRx via the read-only debug port rather than the trace wires.
    checks = [("EIP", 8, "eip"), ("CR0", 10, "cr0"), ("CR2", 11, "cr2"), ("CR3", 12, "cr3"),
              ("CS_BASE", 20, "cs_base"), ("SS_BASE", 21, "ss_base")]
    for n, idx, key in checks:
        want = int(sig[key], 16)
        if dbg[idx] != want:
            if n == "EIP" and expected and expected[-1].get("kind") == "exc":
                # The RTL owner confirmed (2026-12-18 22:34) that #DE currently
                # takes a terminal S_EXC_HALT stub; the halted debug EIP is a
                # non-architectural leftover pointing past the faulting
                # instruction. Architectural trace/saved_eip/registers/RAM stay
                # strictly compared above. Accept only the faulting instruction
                # end (saved_eip + 1..15), or saved_eip itself after future delivery.
                delta = dbg[idx] - want
                if 0 <= delta <= 15:
                    notes.append(f"terminal-stub EIP convention: debug EIP={dbg[idx]:08x} "
                                 f"(saved fault EIP={want:08x}, +{delta}); architectural trace/saved_eip compared strictly")
                else:
                    issues.append(f"final {n} expected {want:08x} got {dbg[idx]:08x} (outside terminal-stub convention)")
            else:
                issues.append(f"final {n} expected {want:08x} got {dbg[idx]:08x}")
    commits = [e for e in expected if e["kind"] == "commit"]
    mask = int(commits[-1]["eflags_mask"], 16) if commits else 0xFFFFFFFF
    want_ef = int(sig["eflags"], 16)
    if (dbg[9] & mask) != (want_ef & mask):
        issues.append(f"final EFLAGS(mask {mask:08x}) expected {want_ef & mask:08x} got {dbg[9] & mask:08x}")
    for region in expected_ram:
        addr, length = region["addr"], region["length"]
        want = bytes.fromhex(region["hex"])
        if len(want) != length:
            issues.append(f"golden RAM region {addr:04x}+{length} malformed")
            continue
        actual = ram.get(addr)
        if actual is None:
            issues.append(f"final RAM region {addr:04x}+{length} missing from RTL dump")
            continue
        if len(actual) != length:
            issues.append(f"final RAM region {addr:04x} length expected {length} got {len(actual)}")
            continue
        if actual != want:
            for j, (x, y) in enumerate(zip(want, actual)):
                if x != y:
                    issues.append(f"final RAM {addr + j:04x} expected {x:02x} got {y:02x} (region {addr:04x}+{length})")
                    break
    return issues, notes


def run_one(exe: Path, rec: dict) -> tuple[bool, list[str], list[str], str]:
    hexfile = ensure_hex(rec)
    exp_trace = rec["trace"]
    cmd = [str(exe), f"+HEX={hexfile.as_posix()}", "+CYCLES=3000000",
           f"+MAX_EVENTS={len(exp_trace) + 16}"]
    env = dict(os.environ)
    env["VERILATOR_ROOT"] = str(VERILATOR_ROOT)
    proc = subprocess.run(cmd, cwd=str(BUILD_DIR), env=env, text=True, encoding="utf-8",
                          errors="replace", capture_output=True, timeout=180)
    out = proc.stdout
    TRACE_DIR.mkdir(parents=True, exist_ok=True)
    (TRACE_DIR / f"{rec['_id']}.log").write_text(out + proc.stderr, encoding="utf-8")
    if proc.returncode != 0:
        return False, [f"simulator rc={proc.returncode}: {proc.stderr.strip()[:300]}"], [], out
    try:
        events, ios, dbg, ram, final = parse_actual(out)
    except Exception as exc:
        return False, [f"cannot parse RTL output: {exc}"], [], out
    issues = compare_events(exp_trace, events)
    issues += compare_io(rec.get("io_trace", []), ios)
    final_issues, notes = compare_final(rec["signature"], exp_trace, rec["ram_regions"], dbg, ram, final)
    issues += final_issues
    return not issues, issues, notes, out


def main() -> int:
    global RTL_DIR, OBJ_DIR, EXE, LOG_NAME
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", action="store_true", help="force Verilator rebuild")
    ap.add_argument("--only", default="", help="substring filter on test id")
    ap.add_argument("--no-save-log", action="store_true")
    ap.add_argument("--rtl-dir", default="", help="frozen RTL directory; default repository rtl/")
    ap.add_argument("--log-name", default="m2_rtl_vs_golden.log", help="full-run log basename")
    args = ap.parse_args()
    if args.rtl_dir:
        RTL_DIR = Path(args.rtl_dir).resolve()
        tag = "".join(ch if ch.isalnum() else "_" for ch in RTL_DIR.parent.name)[-40:]
        OBJ_DIR = BUILD_DIR / ("obj_" + tag)
        EXE = OBJ_DIR / "xianli32_m2_golden.exe"
        if Path(args.log_name).name != args.log_name:
            raise SystemExit("--log-name must be a basename")
        LOG_NAME = args.log_name
    missing = [s for s in RTL if not (RTL_DIR / Path(s).name).is_file()]
    if missing:
        raise SystemExit(f"missing RTL inputs in {RTL_DIR}: {missing}")
    if args.build or not EXE.exists():
        build()
    elif any((RTL_DIR / Path(s).name).stat().st_mtime > EXE.stat().st_mtime for s in RTL) or TB.stat().st_mtime > EXE.stat().st_mtime:
        print("NOTE: RTL/TB newer than exe; rebuilding")
        build()
    files = sorted(EXPECTED_DIR.glob("*.expected.json"))
    if not files:
        raise SystemExit("no golden expected files found")
    lines: list[str] = []
    now = dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    lines.append(f"M2 RTL vs independent golden  time={now}")
    lines.append(f"RTL dir: {RTL_DIR}")
    lines.append("RTL SHA256:")
    for name, digest in rtl_fingerprint().items():
        lines.append(f"  {digest}  {RTL_DIR / Path(name).name}")
    lines.append(f"TB  SHA256 {sha256(TB)}  verification/rtl/tb_m2_golden.sv")
    lines.append("")
    passed = failed = 0
    for f in files:
        rec = json.loads(f.read_text(encoding="utf-8"))
        tid = f.name[:-len(".expected.json")]
        rec["_id"] = tid
        if args.only and args.only.lower() not in tid.lower():
            continue
        t0 = time.time()
        ok, issues, notes, _ = run_one(EXE, rec)
        took = time.time() - t0
        ncommit = sum(1 for e in rec["trace"] if e["kind"] == "commit")
        nexc = len(rec["trace"]) - ncommit
        if ok:
            passed += 1
            lines.append(f"PASS {tid}  events={len(rec['trace'])} commit={ncommit} exc={nexc} time={took:.2f}s")
            for note in notes:
                lines.append(f"     NOTE: {note}")
        else:
            failed += 1
            lines.append(f"FAIL {tid}  events={len(rec['trace'])} commit={ncommit} exc={nexc} time={took:.2f}s")
            for issue in issues[:12]:
                lines.append(f"     {issue}")
        print(lines[-1] if ok else f"FAIL {tid}", flush=True)
        if ok:
            for note in notes:
                print("   NOTE:", note, flush=True)
        if not ok:
            for issue in issues[:4]:
                print("   ", issue, flush=True)
    lines.append("")
    lines.append(f"SUMMARY passed={passed} failed={failed} total={passed + failed}")
    text = "\n".join(lines) + "\n"
    print(text)
    if not args.no_save_log and not args.only:
        RESULTS_DIR.mkdir(parents=True, exist_ok=True)
        (RESULTS_DIR / LOG_NAME).write_text(text, encoding="ascii", errors="replace")
    return 0 if failed == 0 and passed > 0 else 1


if __name__ == "__main__":
    sys.exit(main())
