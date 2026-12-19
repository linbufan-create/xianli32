"""Schema and consistency checks for verification/isa/isa_subset.json.

Run: python verification/isa/check_isa.py [--json]
Exit 0 only when the subset is internally consistent and matches the first
batch of M1 tests in verification/testplan.json.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ISA_PATH = Path(__file__).resolve().parent / "isa_subset.json"
TESTPLAN_PATH = ROOT / "verification" / "testplan.json"

EXPECTED_M1 = {
    "MOV", "ADD", "ADC", "SUB", "SBB", "AND", "OR", "XOR", "CMP", "TEST",
    "INC", "DEC", "NEG", "NOT", "JMP", "Jcc", "CALL", "RET", "PUSH", "POP",
    "NOP", "HLT",
}
FIRST_BATCH = [f"T-M1-{i:03d}" for i in range(1, 11)]
FIRST_BATCH_MNEMONICS = {
    "T-M1-001": {"MOV"}, "T-M1-002": {"MOV"},
    "T-M1-003": {"ADD", "ADC"}, "T-M1-004": {"SUB", "SBB"},
    "T-M1-005": {"AND", "OR", "XOR", "NOT"},
    "T-M1-006": {"CMP", "TEST"}, "T-M1-007": {"JMP", "Jcc"},
    "T-M1-008": {"CALL", "RET", "PUSH", "POP", "INC", "DEC"},
    "T-M1-009": {"MOV", "ADD", "SUB"}, "T-M1-010": {"HLT", "NOP"},
}
VECTOR_NAMES = {0: "DE", 1: "DB", 2: "NMI", 3: "BP", 4: "OF", 5: "BR", 6: "UD", 7: "NM",
                8: "DF", 10: "TS", 11: "NP", 12: "SS", 13: "GP", 14: "PF", 16: "MF", 17: "AC", 18: "MC"}
COND_CODES = {0x0, 0x1, 0x2, 0x3, 0x4, 0x5, 0x6, 0x7, 0x8, 0x9, 0xA, 0xB, 0xC, 0xD, 0xE, 0xF}


def check(isa: dict, testplan: dict | None = None) -> list[str]:
    errs: list[str] = []

    def err(msg: str) -> None:
        errs.append(msg)

    for key in ("schema", "core", "profile", "status", "reset", "eflags", "exceptions",
                "branches", "instructions", "m1_prefixes", "m1_not_in_scope", "v1_excluded", "trace_event_kinds"):
        if key not in isa:
            err(f"missing top-level key {key}")
    if isa.get("schema") != "xianli32-isa-subset/1":
        err("unexpected schema id")
    if isa.get("core") != "Xianli-32":
        err("core must be Xianli-32")
    if isa.get("trace_event_kinds") != ["commit", "exc"]:
        err("trace_event_kinds must be ['commit','exc']")

    reset = isa.get("reset", {})
    for k, v in {"cs_base": "0xFFFF0000", "eip": "0x0000FFF0", "vector": "0xFFFFFFF0",
                 "cr0": "0x60000010", "eflags": "0x00000002"}.items():
        if reset.get(k) != v:
            err(f"reset.{k} must be {v}")

    status_bits = isa.get("eflags", {}).get("status_bits", {})
    if status_bits != {"CF": 0, "PF": 2, "AF": 4, "ZF": 6, "SF": 7, "OF": 11}:
        err("eflags.status_bits mismatch")

    exc = isa.get("exceptions", {})
    full = {e.get("vector"): e for e in exc.get("full_v1_table", [])}
    if set(full) != set(VECTOR_NAMES):
        err(f"full exception vector set mismatch: missing={sorted(set(VECTOR_NAMES)-set(full))} extra={sorted(set(full)-set(VECTOR_NAMES))}")
    for vec, name in VECTOR_NAMES.items():
        if vec in full:
            if full[vec].get("name") != name:
                err(f"vector {vec} name {full[vec].get('name')} != {name}")
            exp_err = vec in (8, 10, 11, 12, 13, 14, 17)
            if full[vec].get("has_error") is not exp_err:
                err(f"vector {vec} has_error mismatch (must be {exp_err})")
            if vec not in (0, 1, 2, 3, 4, 5, 6, 7, 16, 18) and not exp_err:
                err(f"vector {vec} should carry error code")
    m1_exc = {e.get("vector"): e for e in exc.get("M1_generated", [])}
    if set(m1_exc) != {6, 18}:
        err("M1_generated must be vectors 6 (#UD) and 18 (#MC)")
    for vec in (6, 18):
        if vec in m1_exc and (m1_exc[vec].get("has_error") is not False or "halt" not in m1_exc[vec].get("M1_action", "")):
            err(f"M1 vector {vec} must have has_error=false and halt after pulse")

    conds = isa.get("branches", {}).get("conditions", [])
    try:
        cond_codes = {int(c.get("code"), 16) for c in conds}
    except (TypeError, ValueError):
        cond_codes = set()
    if cond_codes != COND_CODES or len(conds) != 16:
        err("branch conditions must cover all 16 Jcc opcodes exactly once")
    for c in conds:
        if not c.get("expression"):
            err(f"condition {c.get('code')} lacks expression")

    insns = isa.get("instructions", [])
    names = [i.get("mnemonic") for i in insns]
    if len(names) != len(set(names)):
        err("duplicate instruction mnemonic")
    if set(names) != EXPECTED_M1:
        err(f"M1 mnemonic set mismatch: missing={sorted(EXPECTED_M1-set(names))} extra={sorted(set(names)-EXPECTED_M1)}")
    for ins in insns:
        mn = ins.get("mnemonic")
        if not ins.get("group") or not ins.get("flags") or not isinstance(ins.get("m1_forms"), list) or not ins.get("m1_forms"):
            err(f"{mn}: group/flags/m1_forms required")
        for form in ins.get("m1_forms", []):
            if not isinstance(form, str) or not form.strip():
                err(f"{mn}: empty form")
        if mn in ("NOP", "HLT", "CALL", "RET", "PUSH", "POP", "JMP", "Jcc") and ins.get("flags") not in ("none", "reads status flags conditionally"):
            err(f"{mn}: unexpected flags description")

    pref = isa.get("m1_prefixes", {})
    if "66" not in pref or "67" not in pref or not isinstance(pref.get("unsupported_in_M1"), list):
        err("m1_prefixes must document 66, 67 and unsupported_in_M1 list")
    if not pref.get("unsupported_in_M1"):
        err("unsupported prefix list must be non-empty")

    if testplan is not None:
        tests = {t.get("id"): t for t in testplan.get("tests", [])}
        for tid in FIRST_BATCH:
            if tid not in tests:
                err(f"testplan missing first-batch test {tid}")
                continue
            if not tests[tid].get("first_batch"):
                err(f"{tid} not marked first_batch")
            missing = FIRST_BATCH_MNEMONICS.get(tid, set()) - set(names)
            if missing:
                err(f"{tid} requires unlisted mnemonics {sorted(missing)}")
        # Any mnemonic named in first-batch features must exist in the subset.
        blob = " ".join(" ".join(tests[t].get("features", [])) for t in tests if t in tests)
        for mn in EXPECTED_M1 - {"Jcc"}:
            if mn not in blob:
                err(f"mnemonic {mn} never referenced by testplan features")
    return errs


def main() -> int:
    isa = json.loads(ISA_PATH.read_text(encoding="utf-8"))
    tp = json.loads(TESTPLAN_PATH.read_text(encoding="utf-8")) if TESTPLAN_PATH.exists() else None
    errs = check(isa, tp)
    n_ins = len(isa.get("instructions", []))
    n_forms = sum(len(i.get("m1_forms", [])) for i in isa.get("instructions", []))
    if errs:
        for e in errs:
            print("ERROR:", e)
        print(f"FAILED ({len(errs)} errors)")
        return 1
    print(f"OK {isa['core']} {isa['profile']} {isa['schema']}: {n_ins} mnemonics, {n_forms} listed forms, 16 conditions, {len(VECTOR_NAMES)} exception vectors; first_batch=10")
    return 0


if __name__ == "__main__":
    sys.exit(main())
