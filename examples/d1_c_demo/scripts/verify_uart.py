#!/usr/bin/env python3
"""Check D1 output from the top-level uart_txd_o pin decode only.

Authoritative data: RX records written by the testbench, which samples ONLY
the dut.uart_txd_o pin at 192 clocks/bit, 8-N-1. CPU I/O trace records, DUT
self-reported checksums and stdout are NOT used to construct the output.
"""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from _common import (EX, EXPECTED_TXT, EXPECTED_WORDS, EXPECTED_CHECKSUM, END_LINE, NAMES,
                     OUTPUT_LEN, OUTPUT_SHA256, fnv1a_words)


def parse_summary(path):
    s, rx = {}, []
    for ln in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if ln.startswith("SUMMARY "):
            for m in re.finditer(r"(\w+)=\s*(\S+)", ln[len("SUMMARY "):]):
                s[m.group(1)] = m.group(2)
        elif ln.startswith("RX "):
            p = ln.split()
            assert len(p) == 5, ln
            rx.append({"i": int(p[1]), "start": int(p[2]), "stop": int(p[3]), "byte": int(p[4], 16)})
    return s, rx


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default=str(EX / "build"), help="generated-output directory")
    ap.add_argument("--label", default="run1")
    a = ap.parse_args()
    if not re.fullmatch(r"[A-Za-z0-9_-]+", a.label):
        ap.error("bad label")
    work = Path(a.work).resolve()
    logs = work / "logs"
    S, rx = parse_summary(logs / f"summary_{a.label}.txt")
    raw = bytes(b["byte"] for b in rx)
    failures, checks = [], {"n": 0}

    def chk(name, cond, detail=""):
        checks["n"] += 1
        if not cond:
            failures.append(f"{name} {detail}".strip())

    def si(k):
        return int(S[k], 0)

    exp = (EX / "expected" / "demo_uart.expected.txt").read_bytes()
    regen = (lambda: b"\n".join([f"{n}={v:08X}".encode("ascii") for n, v in zip(NAMES, EXPECTED_WORDS)] +
                                [f"CHECKSUM={EXPECTED_CHECKSUM:08X}".encode("ascii"), END_LINE.encode("ascii")]) + b"\n")()
    # Independent expectation self-consistency.
    chk("expectation_selfcheck_fnv1a", fnv1a_words(EXPECTED_WORDS) == EXPECTED_CHECKSUM)
    chk("expectation_selfcheck_word_list_equals_file", regen == exp)
    chk("expectation_frozen_file_sha256", hashlib.sha256(exp).hexdigest() == OUTPUT_SHA256)
    chk("expectation_frozen_file_len_413", len(exp) == OUTPUT_LEN)

    # Pin-decoded bytes vs exact expected output.
    chk("rx_count_field_413", si("rx_count") == 413, str(S.get("rx_count")))
    chk("rx_record_count_413", len(rx) == 413, str(len(rx)))
    chk("rx_indices_sequential", [b["i"] for b in rx] == list(range(len(rx))))
    chk("pin_bytes_len_413", len(raw) == OUTPUT_LEN, str(len(raw)))
    chk("pin_bytes_exact_expectation", raw == exp)
    chk("pin_bytes_sha256_80e2", hashlib.sha256(raw).hexdigest() == OUTPUT_SHA256, hashlib.sha256(raw).hexdigest())
    chk("output_ascii_printable_lf", all(b == 10 or 32 <= b < 127 for b in raw))
    txt = raw.decode("ascii", errors="replace")
    chk("trailing_newline", txt.endswith("\n"))
    body = txt[:-1].split("\n")
    chk("line_count_23", len(body) == 23, str(len(body)))
    got_words = []
    for k, name in enumerate(NAMES):
        pref = name + "="
        ok = k < len(body) and body[k].startswith(pref) and re.fullmatch(r"[0-9A-F]{8}", body[k][len(pref):]) is not None
        chk(f"line_{name}_format", ok, body[k] if k < len(body) else "missing")
        if ok:
            got_words.append(int(body[k][len(pref):], 16))
    chk("21_result_words_exact", got_words == EXPECTED_WORDS)
    recomputed = fnv1a_words(got_words)
    chk("recomputed_fnv1a_equals_095C788E", recomputed == EXPECTED_CHECKSUM, f"{recomputed:08X}")
    ck_line = body[21] if len(body) > 21 else ""
    chk("checksum_line_equals_recomputed", ck_line == f"CHECKSUM={recomputed:08X}", ck_line)
    chk("checksum_line_equals_fixed", ck_line == "CHECKSUM=095C788E", ck_line)
    chk("end_line_exact", len(body) == 23 and body[-1] == END_LINE, body[-1] if body else "missing")

    # Framing / baud / quiet-window corroboration from the same pin decoder.
    chk("image_words_785", si("image_words") == 785)
    chk("timeout_0", si("timeout") == 0)
    chk("halted_1", si("halted") == 1)
    chk("exc_count_0", si("exc_count") == 0)
    chk("frame_err_0", si("frame_err") == 0)
    chk("rx_overflow_0", si("rx_overflow") == 0)
    chk("uart_bit_clks_192", si("uart_bit_clks") == 192)
    chk("uart_divisor_param_12", si("uart_divisor_param") == 12)
    if len(rx) == 413:
        chk("each_frame_start_to_stop_1824", all(b["stop"] - b["start"] == 1824 for b in rx))
        first_gap = rx[1]["start"] - rx[0]["start"]
        # Free-running 16x baud tick: first frame phase delta=1..12 gives
        # 1909+delta in 1910..1921 clocks; all subsequent frames are 1920.
        chk("first_start_gap_within_1910_1921", 1910 <= first_gap <= 1921, str(first_gap))
        chk("later_411_start_gaps_1920", all(rx[i]["start"] - rx[i - 1]["start"] == 1920 for i in range(2, len(rx))))
        chk("later_start_after_prev_stop_96", all(rx[i]["start"] - rx[i - 1]["stop"] == 96 for i in range(2, len(rx))))
        chk("steady_state_span_411x1920", rx[-1]["start"] - rx[1]["start"] == 411 * 1920)
    else:
        first_gap = None
    chk("silence_pin_low_0", si("silence_pin_low") == 0)
    chk("silence_rx_count_at_summary_413", si("rx_count_at_summary") == 413)
    chk("silence_rx_state_idle", si("rx_state_final") == 0)
    chk("silence_seen_ge_arg", si("silence_cycles_seen") >= si("silence_cycles_arg"))
    if len(rx) == 413:
        last_end = rx[-1]["stop"] + 96
        chk("last_stop_bit_ends_before_halt", last_end <= si("halt_rise_cyc"), f"{last_end} vs {S.get('halt_rise_cyc')}")
    (logs / f"uart_{a.label}.bin").write_bytes(raw)
    (logs / f"uart_{a.label}.txt").write_bytes(raw)
    rep = {"label": a.label, "source": "top-level uart_txd_o pin RX records only", "checks": checks["n"],
           "failures": failures, "bytes": len(raw), "sha256": hashlib.sha256(raw).hexdigest(),
           "lines": len(body), "checksum_reported": ck_line, "checksum_recomputed": f"{recomputed:08X}",
           "end_line": body[-1] if body else "", "first_start_gap_clks": first_gap,
           "first_rx_start": rx[0]["start"] if rx else None, "last_rx_stop": rx[-1]["stop"] if rx else None,
           "halt_rise_cyc": si("halt_rise_cyc"), "final_cyc": si("final_cyc"),
           "result": "PASS" if not failures else "FAIL"}
    (logs / f"verify_{a.label}.json").write_text(json.dumps(rep, indent=2), encoding="utf-8")
    print(f"label={a.label} checks={checks['n']} failures={len(failures)} bytes={len(raw)} lines={len(body)} sha256={rep['sha256']}")
    print(f"  checksum_reported={ck_line} checksum_recomputed={rep['checksum_recomputed']} end={rep['end_line']!r}")
    print(f"  first_start_gap={first_gap} first_rx_start={rep['first_rx_start']} last_rx_stop={rep['last_rx_stop']} halt={rep['halt_rise_cyc']} final={rep['final_cyc']}")
    for f in failures:
        print("  FAIL", f)
    print("RESULT:", rep["result"])
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
