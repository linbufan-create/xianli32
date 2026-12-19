#!/usr/bin/env python3
"""Hand-written contract assertions for the slice-A reference model.

This does not touch RTL or golden JSON: it reruns IRQMach on assembled images
and checks explicit, contract-derived expectations (vector, entry mode, return
point, marker bytes, REP trace shape). A failure here is investigated before
blaming DUT.
"""
from __future__ import annotations

import sys
from pathlib import Path

VERIF = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(VERIF / "ref"))
from irq_ref import IRQMach, TRIGGER_ADDR  # noqa: E402

IMG = VERIF / "build" / "irq"
EXPECT = {
    "T-IRQ-001_level_interrupt_gate": dict(vec=0x82, gate=0x0E, ret=0xF083, entry=0xF08F, eflags=0x2, n=30, ret_after=0xF08F),
    "T-IRQ-002_trap_gate_keeps_if": dict(vec=0x83, gate=0x0F, ret=0xF083, entry=0xF09A, eflags=0x202, n=34, ret_after=0xF08F),
    "T-IRQ-003_cli_hold_sti_shadow": dict(vec=0x82, gate=0x0E, ret=0xF088, entry=0xF094, eflags=0x2, n=35, ret_after=0xF094),
    "T-IRQ-004_movss_shadow": dict(vec=0x82, gate=0x0E, ret=0xF088, entry=0xF094, eflags=0x2, n=34, ret_after=0xF094),
    "T-IRQ-005_popss_shadow": dict(vec=0x82, gate=0x0E, ret=0xF08D, entry=0xF099, eflags=0x2, n=36, ret_after=0xF099),
}


def run(stem: str) -> IRQMach:
    m = IRQMach()
    m.load_image(IMG / (stem + ".bin"))
    m.run(raise_on_terminal=False)
    if m.last_reason:
        raise AssertionError(f"{stem}: unexpected terminal {m.last_reason}")
    return m


def bytes_at(m: IRQMach, offset: int, n: int) -> bytes:
    return m._mem_read("DS", offset, n).to_bytes(n, "little")


def main() -> int:
    for stem, e in EXPECT.items():
        m = run(stem)
        assert len(m.acks) == 1, (stem, m.acks)
        a = m.acks[0]
        assert a["vector"] == e["vec"], (stem, a)
        assert a["gate_type"] == e["gate"], (stem, a)
        assert int(a["return_eip"], 16) == e["ret"], (stem, a)
        assert int(a["entry_eip"], 16) == e["entry"], (stem, a)
        assert int(a["entry_eflags"], 16) == e["eflags"], (stem, a)
        assert a["entry_cs"] == "0x18", (stem, a)
        assert len(m.events) == e["n"], (stem, len(m.events))
        # IRQ acknowledgement emits no event; the next event is handler's first commit.
        assert int(m.events[a["seq"]]["eip"], 16) == e["entry"], stem
        assert m.halted and m.eip == e["ret_after"], (stem, m.eip)
        # Both handlers write marker A0010001 at 0x1200 and B... at 0x1204.
        marker = bytes_at(m, 0x1200, 8)
        want = {"T-IRQ-001_level_interrupt_gate": "010001a0020001b0",
                "T-IRQ-002_trap_gate_keeps_if": "010002a0020002b0",
                "T-IRQ-003_cli_hold_sti_shadow": "010003a0020003b0",
                "T-IRQ-004_movss_shadow": "010004a0020004b0",
                "T-IRQ-005_popss_shadow": "010005a0020005b0"}[stem]
        assert marker.hex() == want, (stem, marker.hex())
        print(f"PASS {stem} vec=0x{a['vector']:x} gate=0x{a['gate_type']:x} return=0x{e['ret']:x} entry_eflags=0x{e['eflags']:x} marker={marker.hex()}")

    m = run("T-IRQ-006_sti_cli_no_ack")
    assert m.acks == [] and m.halted and m.pending, (m.acks, m.pending)
    assert len(m.events) == 32 and m.eip == 0xF093
    assert m.eflags & 0x200 == 0, hex(m.eflags)
    assert bytes_at(m, 0x1200, 8).hex() == "010006b000000000"
    print("PASS T-IRQ-006 no ack, pending held while IF=0, halted normally, marker=010006b0")

    m = run("T-IRQ-007_rep_movsd_delayed")
    assert len(m.acks) == 1 and m.acks[0]["vector"] == 0x82
    assert int(m.acks[0]["return_eip"], 16) == 0xF0B4
    assert len(m.events) == 41
    reps = [e for e in m.events if e.get("rep", 0)]
    assert len(reps) == 3, len(reps)
    assert [e["iter_last"] for e in reps] == [0, 0, 1], reps
    assert [int(e["eip"], 16) for e in reps] == [0xF0B2, 0xF0B2, 0xF0B4], reps
    assert m.acks[0]["seq"] == reps[-1]["seq"] + 1
    src = bytes_at(m, 0x1300, 12)
    dst = bytes_at(m, 0x1320, 12)
    assert src == dst and dst.hex() == "111111112222222233333333", (src.hex(), dst.hex())
    assert bytes_at(m, 0x1200, 8).hex() == "010007a0020007b0"
    print("PASS T-IRQ-007 IRQ after last REP iteration; 3 iterations, return=0xf0b4, copy+marker correct")

    # T-IRQ-008: POPFD enabling IF from 0 must defer acceptance until one
    # following instruction (the store to 0x1204) commits. The handler reads
    # that location and therefore records 1. Values are derived from the
    # instruction layout and x86 shadow rule, not from a DUT run.
    m = run("T-IRQ-008_popfd_shadow")
    assert len(m.acks) == 1, m.acks
    a = m.acks[0]
    assert a["vector"] == 0x82 and a["gate_type"] == 0x0E, a
    assert int(a["return_eip"], 16) == 0xF074, a
    assert int(a["entry_eip"], 16) == 0xF07F, a
    assert int(a["entry_eflags"], 16) == 0x2, a
    assert len(m.events) == 31, len(m.events)
    assert int(m.events[21]["eip"], 16) == 0xF069 and m.events[21]["instr"] == "popfd"
    assert int(m.events[22]["eip"], 16) == 0xF06A, "shadowed store did not commit first"
    assert m.events[a["seq"]]["eip"] == a["entry_eip"], (a, m.events[a["seq"]])
    word = lambda off: int.from_bytes(bytes_at(m, off, 4), "little")
    assert word(0x1204) == 1 and word(0x1210) == 1, (word(0x1204), word(0x1210))
    assert word(0x1208) == 0xA0080001 and word(0x1214) == 0xB0080002
    assert m.halted and m.eip == 0xF07F and m.eflags == 0x202
    print("PASS T-IRQ-008 POPFD 0->1 shadow: store commits before IRQ; handler observes 1; return=0xf074")

    # T-IRQ-009: 4A unified gate errors with ext=1. External vector 0x82
    # finds an absent gate descriptor, giving #NP(11, (0x82<<3)|2|1 = 0x413).
    # Delivery of that derived exception through IDT[11] also fails, so the
    # CPU escalates to #DF(0) through IDT[8] on the original stack. The
    # original-vector event remains in the trace; no marker runs.
    m = run("T-IRQ-009_bad_gate_to_df")
    assert len(m.acks) == 1, m.acks
    a = m.acks[0]
    assert a["vector"] == 0x82 and a["gate_fail"] == "#NP", a
    assert int(a["return_eip"], 16) == 0xF05C and a["error_code"] == "0x413", a
    exc = [e for e in m.events if e["kind"] == "exception"]
    assert len(exc) == 2, [(e["vector"], e.get("name")) for e in exc]
    first, ev = exc
    assert first["vector"] == 11 and first["name"] == "#NP" and \
        int(first["error_code"], 16) == 0x413, first
    assert int(first["fault_eip"], 16) == 0xF05C and first["seq"] == a["seq"], (first, a)
    assert first["eip"] == "0xf05c" and first["cs_sel"] == "0x8" and \
        first["eflags"] == "0x206" and first["delivery_fault"] == "#NP", first
    assert ev["vector"] == 8 and ev["name"] == "#DF" and int(ev["error_code"], 16) == 0, ev
    assert int(ev["fault_eip"], 16) == 0xF05C and ev["seq"] == first["seq"] + 1, (ev, first)
    assert ev["cs_sel"] == "0x18" and ev["eflags"] == "0x6" and \
        ev["eip"] == "0xf05c" and ev["gpr"][0] == "0x10", ev
    assert len(m.events) == 39, len(m.events)
    want_words = {0x1200: 0xA0090001, 0x1204: 0, 0x1210: 0xF05C, 0x1214: 8,
                  0x1218: 0x206, 0x121C: 0, 0x1220: 0x1250, 0x1224: 6}
    for off, want in want_words.items():
        assert word(off) == want, (hex(off), hex(word(off)), hex(want))
    assert m.halted and m.eip == 0xF09B and m.regs[4] == 0x1250 and m.eflags == 0x6
    print("PASS T-IRQ-009 bad external gate -> #NP(0x413) then #DF(0): frame EIP=0xf05c CS=8 EFLAGS=0x206 err=0 ESP=0x1250")

    # T-IRQ-010 negative control: STI arms the shadow; POPFD while IF is
    # already 1 must not arm a second shadow. The handler must therefore see
    # the untouched 0x1214 slot (0), and return before the DEAD0010 store.
    m = run("T-IRQ-010_popfd_no_rearm")
    assert len(m.acks) == 1 and len(m.events) == 29, (m.acks, len(m.events))
    a = m.acks[0]
    assert a["vector"] == 0x82 and a["gate_type"] == 0x0E and a["seq"] == 22, a
    assert int(a["return_eip"], 16) == 0xF066 and int(a["entry_eip"], 16) == 0xF071, a
    assert int(a["entry_eflags"], 16) == 0x2, a
    assert int(m.events[20]["eip"], 16) == 0xF064 and m.events[20]["instr"] == "sti"
    assert int(m.events[21]["eip"], 16) == 0xF065 and m.events[21]["instr"] == "popfd"
    assert word(0x1210) == 0 and word(0x1214) == 0xDEAD0010 and word(0x1218) == 0xA0100001
    assert m.halted and m.eip == 0xF071 and m.eflags == 0x202 and m.regs[4] == 0x1284
    print("PASS T-IRQ-010 POPFD old IF=1 does NOT re-arm: IRQ taken before next store; handler saw 0")
    print("ALL IRQ REFERENCE CONTRACT SELF-TESTS PASSED (10 scripts, hand-derived expectations)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
