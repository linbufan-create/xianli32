#!/usr/bin/env python3
"""Independent contract model for slice (A): external maskable IRQ.

Extends the hand-written pm_ref (never RTL or QEMU derived) with the published
ring-0 contract:
  * level request armed by a 32-bit write to magic address 0x001F00; the value
    low byte is the vector. Request stays pending until accepted once.
  * accept only at a fresh instruction boundary with PE=1, IF=1, no shadow.
  * STI and successful MOV SS / POP SS arm a one-instruction shadow. A
    successful POPF/POPFD that changes IF from 0 to 1 does the same. The next
    boundary drops that shadow once and still executes the instruction.
  * IRQ acceptance emits no commit/exception event, clears pending, pulses ack
    (recorded only as metadata for TB comparison) and enters the gate. The
    IRQ pin supplies ext=1, so a gate-level failure raises the derived
    exception selected by the unified 4A rule: present=0 gives
    #NP(vector, (vector<<3)|2|1), type/DPL/target violations give the
    corresponding #GP. That derived exception is recorded and delivery is
    attempted; if its own gate is missing the normal escalation records one
    #DF(0) with the interrupted boundary EIP, current CS and pre-IRQ EFLAGS.
  * REP MOVSD/STOSD execute atomically in this narrow model; a pending IRQ is
    delayed until after the final iteration (baseline, not interruptible REP).
The accepted-but-failed gate path is modelled; rollback of partially written
IRQ frames on a later stack fault is outside this small regression.
"""
from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
from pm_ref import (  # noqa: E402
    Fault, IF_B, NT_B, TF_B, IRET_MASK, MASK32, PMMachine, hx,
)

TRIGGER_ADDR = 0x001F00
REG_ECX, REG_EAX, REG_ESI, REG_EDI = 1, 0, 6, 7


class IRQMach(PMMachine):
    def __init__(self) -> None:
        super().__init__()
        self.pending = False
        self.pending_vec = 0
        self.shadow = False
        self._if_before = bool(self.eflags & IF_B)
        self.acks: list[dict[str, Any]] = []
        self.irq_trace: list[dict[str, Any]] = []

    # ---------------------------------------------------------- IRQ source
    def _mem_write(self, segname: str, offset: int, nbytes: int, value: int) -> None:
        super()._mem_write(segname, offset, nbytes, value)
        linear = (self.seg[segname]["base"] + (offset & MASK32)) & MASK32
        if (linear & 0xFFFFF) == TRIGGER_ADDR:
            if nbytes != 4:
                raise RuntimeError("IRQ trigger port expects a 32-bit store")
            self.pending = True
            self.pending_vec = value & 0xFF

    # -------------------------------------------------------- commit hooks
    def _commit(self, start_eip: int, raw: bytes, instr: str) -> None:
        super()._commit(start_eip, raw, instr)
        if raw == b"\xfb":                       # STI, no prefixes in these images
            self.shadow = True
        elif raw and raw[0] == 0x8E and len(raw) >= 2 and ((raw[1] >> 3) & 7) == 2:
            self.shadow = True                   # successful MOV SS, r/m16
        elif raw == b"\x17":
            self.shadow = True                   # POP SS in 32-bit code
        elif raw == b"\x9d" and not self._if_before and (self.eflags & IF_B):
            self.shadow = True                   # POPF/POPFD enables IF from 0

    # ------------------------------------------------------------- delivery
    def _accept_irq(self) -> None:
        vec = self.pending_vec
        saved_eip = self.eip
        saved_cs = self.seg["CS"]["sel"] & 0xFFFF
        self.pending = False
        self.shadow = False
        try:
            target, gate_type = self._gate(vec, 1)
        except Fault as delivery:
            # The source has been acknowledged even though delivery failed.
            # The delivered fault is the derived exception from _gate (ext=1
            # in its gate error code).  Record the IRQ acknowledgement first;
            # the hardware-fault path then records that derived exception and
            # either delivers it or escalates once to #DF(0).
            rec = {"seq": self.seq, "return_eip": hx(saved_eip), "vector": vec,
                   "gate_fail": delivery.name, "error_code": hx(delivery.error_code)}
            self.acks.append(rec)
            self.irq_trace.append({"kind": "irq_gate_fail", **rec})
            self._hardware_fault(delivery)
            return
        pushed_flags = ((self.eflags & IRET_MASK) | 2) & MASK32
        self._push32(pushed_flags)
        self._push32(saved_cs)
        self._push32(saved_eip)
        self.eflags = pushed_flags & ~(TF_B | NT_B)
        if gate_type == 0x0E:
            self.eflags &= ~IF_B
        self.eflags &= MASK32
        self.last_eflags_mask = MASK32
        self.eip = target
        rec = {"seq": self.seq, "return_eip": hx(saved_eip), "vector": vec,
               "gate_type": gate_type, "entry_eip": hx(target),
               "entry_cs": hx(self.seg["CS"]["sel"]), "entry_eflags": hx(self.eflags)}
        self.acks.append(rec)
        self.irq_trace.append({"kind": "irq_accept", **rec})

    # ----------------------------------------------- extra narrow opcodes
    def _pop_ss(self) -> None:
        start = self.eip
        if not self.seg["CS"]["db"]:
            raise RuntimeError("POP SS model only supports 32-bit code")
        val = self._pop32()
        self._load_data_seg("SS", val & 0xFFFF)
        self.last_eflags_mask = MASK32
        self.eip = (start + 1) & MASK32
        self._commit(start, b"\x17", "pop ss")

    def _rep_commit(self, raw: bytes, instr: str, trace_eip: int,
                    rep_flag: int, last: int) -> None:
        snap = self._snapshot()
        self.events.append({
            "seq": self.seq, "kind": "commit", "instr": instr,
            "eip": hx(trace_eip), "len": len(raw), "bytes": raw.hex(),
            **{k: v for k, v in snap.items() if k not in ("seq", "eip")},
            "rep": rep_flag, "iter_last": last,
        })
        self.seq += 1

    def _rep_string(self, prefix: int, op: int) -> None:
        start = self.eip
        raw = bytes([prefix, op])
        nxt = (start + len(raw)) & MASK32
        name = "rep movsd" if op == 0xA5 else "rep stosd"
        count = self.regs[REG_ECX] & MASK32
        if count == 0:
            self.last_eflags_mask = MASK32
            self.eip = nxt
            self._rep_commit(raw, name + " (count=0)", nxt, 0, 0)
            return
        if count > 4096:
            raise RuntimeError("unreasonably large REP count in contract model")
        for i in range(count):
            if op == 0xA5:
                val = self._mem_read("DS", self.regs[REG_ESI], 4)
                self._mem_write("ES", self.regs[REG_EDI], 4, val)
                self.regs[REG_ESI] = (self.regs[REG_ESI] + 4) & MASK32
                self.regs[REG_EDI] = (self.regs[REG_EDI] + 4) & MASK32
            else:
                self._mem_write("ES", self.regs[REG_EDI], 4, self.regs[REG_EAX])
                self.regs[REG_EDI] = (self.regs[REG_EDI] + 4) & MASK32
            self.regs[REG_ECX] = (count - i - 1) & MASK32
            last = int(i == count - 1)
            self.last_eflags_mask = MASK32
            self._rep_commit(raw, name, nxt if last else start, 1, last)
        self.eip = nxt

    def step(self) -> None:
        # S_FETCH boundary: a pending one-instruction shadow is consumed first.
        if self.shadow:
            self.shadow = False
        elif (self.cr0 & 1) and (self.eflags & IF_B) and self.pending:
            self._accept_irq()
            return
        b0 = self._read_code(self.eip)
        b1 = self._read_code((self.eip + 1) & MASK32)
        if b0 == 0x17:
            self._pop_ss()
        elif b0 in (0xF2, 0xF3) and b1 in (0xA5, 0xAB):
            self._rep_string(b0, b1)
        else:
            self._if_before = bool(self.eflags & IF_B)
            super().step()


def run_irq_image(image_path: str | Path, output_path: str | Path,
                  memory_regions: list[tuple[int, int]] | None = None) -> dict[str, Any]:
    m = IRQMach()
    m.load_image(image_path)
    if hasattr(m, "terminal_df_expected"):
        m.terminal_df_expected = False
    m.run(raise_on_terminal=False)
    if m.last_reason:
        raise RuntimeError(f"terminal fault in irq reference: {m.last_reason}")
    regions = list(memory_regions or [])
    regions = [(TRIGGER_ADDR, 4)] + [r for r in regions if r[0] != TRIGGER_ADDR]
    result = {
        "schema": "xianli32-irq-golden-v1",
        "source": "verification/ref/irq_ref.py (independent hand-written contract model; not RTL/QEMU derived)",
        "image": Path(image_path).name,
        "contract": "slice-A-external-irq-ring0-v1",
        "events": m.events,
        "acks": m.acks,
        "final": m.final_state(regions),
    }
    Path(output_path).write_text(json.dumps(result, ensure_ascii=True, indent=1) + "\n", encoding="utf-8")
    return result
