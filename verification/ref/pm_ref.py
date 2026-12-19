"""Independent, bounded protected-mode reference for Xianli-32 bring-up tests.

This is a hand-written instruction interpreter used only to produce golden
traces for small directed tests.  It was written from the Intel SDM and the
published pm-core interface contract; it does not read RTL, QEMU or DUT
results.  It is deliberately narrow: only the instructions used by the
T-PM-* images are decoded.  Anything else raises #UD.

Physical memory is a flat 1 MiB array with the same low-20-bit aliasing used
by the existing golden testbench.  The 64 KiB image is loaded at 0xF0000.
Reset starts at CS.base=0xFFFF0000, EIP=0xFFF0; the real-mode reset stub
jumps near to 0xF000 and builds the tables in low RAM.

Flags are computed with the separately hand-checked x86_flags primitives.
AF after logical OR is architecturally undefined and excluded by
eflags_mask; all other status bits in the exercised instructions are defined.

The PUSHF/POPF and CLI/STI subset follows the published pm-core contract, not
the full SDM privilege rules. At PM CPL0, PUSHFD/POPFD and PUSHF/POPF expose
the 0x7FD5 mask including IOPL/NT/IF/TF/OF etc; 16-bit POPF writes only the
low 16 bits and preserves the old upper 16. In real mode the software-visible
mask is 0x0FD5, high 16 bits are cleared, and PUSHFD/PUSHF push a
zero-extended low-16 image. Bit1 is forced high in all cases; there are no
CPL/IOPL privilege checks and no STI shadow. A green contract test here is not
a claim of full SDM protected-mode flags conformance.
"""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))
from x86_flags import (  # noqa: E402
    AF, ALL_FLAGS, ARITH_DEFINED, CF, LOGICAL_DEFINED, OF, PF, SF, ZF,
    Flags, add as xf_add, or_ as xf_or,
)

MASK32 = 0xFFFFFFFF
LOW20 = 0xFFFFF
IMAGE_BASE = 0xF0000
IMAGE_SIZE = 0x10000
RESET_EIP = 0xFFF0
RESET_CR0 = 0x60000010
RESET_EFLAGS = 0x2
IF_B = 1 << 9
TF_B = 1 << 8
OF_B = 1 << 11
NT_B = 1 << 14
# IRETD at CPL0 keeps architecturally defined low EFLAGS bits, including IF
# (bit9), TF, DF, OF and IOPL; reserved bits stay clear and bit1 stays one.
IRET_MASK = 0x7FD5
EFLAGS_PM_MASK = 0x7FD5
EFLAGS_RM_MASK = 0x0FD5
CR0_WRITE_MASK = 0x6000003F  # preserve CD,NW and low six bits as agreed

REGS32 = ("EAX", "ECX", "EDX", "EBX", "ESP", "EBP", "ESI", "EDI")
SEG_REGFIELDS = {0: "ES", 1: "CS", 2: "SS", 3: "DS", 4: "FS", 5: "GS"}
SEG_ORDER = ("CS", "SS", "DS", "ES", "FS", "GS")


def hx(v: int | None) -> str | None:
    return None if v is None else f"0x{v:x}"


class Fault(Exception):
    """Architectural fault. error_code=None means the exception pushes none.

    ``derived`` marks an exception produced by a failed delivery or a software
    interrupt gate check.  Such an exception is already the architectural
    consequence of an earlier instruction/event; if delivering it also fails,
    the model escalates directly to #DF rather than inventing another
    intermediate exception.
    """

    def __init__(self, name: str, vector: int, error_code: int | None = None,
                 *, derived: bool = False) -> None:
        super().__init__(name)
        self.name = name
        self.vector = vector
        self.error_code = error_code
        self.derived = derived


class CodeReader:
    """Fetch bytes sequentially through CS.base+EIP and remember the raw bytes."""

    def __init__(self, m: "PMMachine") -> None:
        self.m = m
        self.raw = bytearray()

    def u8(self) -> int:
        off = len(self.raw)
        b = self.m._read_code((self.m.eip + off) & MASK32)
        self.raw.append(b)
        return b

    def uint(self, nbytes: int) -> int:
        v = 0
        for i in range(nbytes):
            v |= self.u8() << (8 * i)
        return v

    def s8(self) -> int:
        v = self.u8()
        return v - 0x100 if v & 0x80 else v


def decode_descriptor(raw: bytes) -> dict[str, int]:
    if len(raw) != 8:
        raise ValueError("descriptor must be 8 bytes")
    limit0 = raw[0] | (raw[1] << 8)
    # Intel SDM figure 3-8: bytes 0..1 limit15:0, 2..4 base23:0,
    # byte 5 access, byte 6 flags/limit19:16, byte 7 base31:24.
    base24 = raw[2] | (raw[3] << 8) | (raw[4] << 16)
    access = raw[5]
    flags = raw[6] >> 4
    limit19 = raw[6] & 0x0F
    base = base24 | (raw[7] << 24)
    limit = limit0 | (limit19 << 16)
    gran = (flags >> 3) & 1
    db = (flags >> 2) & 1
    if gran:
        limit = ((limit << 12) | 0xFFF) & MASK32
    return {
        "base": base,
        "limit": limit,
        "access": access,
        "flags": flags,
        "p": (access >> 7) & 1,
        "dpl": (access >> 5) & 3,
        "s": (access >> 4) & 1,
        "type": access & 0x0F,
        "gran": gran,
        "db": db,
    }


class PMMachine:
    def __init__(self) -> None:
        self.ram = bytearray(1 << 20)
        self.regs = [0] * 8
        self.eip = RESET_EIP
        self.eflags = RESET_EFLAGS
        self.last_eflags_mask = MASK32
        self.cr0 = RESET_CR0
        self.gdtr_base = 0
        self.gdtr_limit = 0xFFFF
        self.idtr_base = 0
        self.idtr_limit = 0x3FF
        self.seg: dict[str, dict[str, int]] = {
            "CS": {"sel": 0xF000, "base": 0xFFFF0000, "limit": 0xFFFF, "db": 0, "valid": 1},
            "SS": {"sel": 0, "base": 0, "limit": 0xFFFF, "db": 0, "valid": 0},
            "DS": {"sel": 0, "base": 0, "limit": 0xFFFF, "db": 0, "valid": 0},
            "ES": {"sel": 0, "base": 0, "limit": 0xFFFF, "db": 0, "valid": 0},
            "FS": {"sel": 0, "base": 0, "limit": 0xFFFF, "db": 0, "valid": 0},
            "GS": {"sel": 0, "base": 0, "limit": 0xFFFF, "db": 0, "valid": 0},
        }
        self.halted = False
        self.events: list[dict[str, Any]] = []
        self.seq = 0
        self.last_reason: str | None = None
        self.terminal_df_expected = False

    # ------------------------------------------------------------- RAM
    def load_image(self, image: bytes | bytearray | Path | str) -> None:
        if isinstance(image, (str, Path)):
            image = Path(image).read_bytes()
        if len(image) != IMAGE_SIZE:
            raise ValueError(f"image must be {IMAGE_SIZE} bytes, got {len(image)}")
        self.ram[IMAGE_BASE:IMAGE_BASE + IMAGE_SIZE] = image

    @staticmethod
    def _alias(linear: int) -> int:
        return linear & LOW20

    def _read_code(self, offset: int) -> int:
        linear = (self.seg["CS"]["base"] + offset) & MASK32
        return self.ram[self._alias(linear)]

    def read_phys(self, linear: int, nbytes: int) -> int:
        base = self._alias(linear)
        if base + nbytes > len(self.ram):
            raise RuntimeError(f"physical read crosses 1MiB: {linear:#x}+{nbytes}")
        return int.from_bytes(self.ram[base:base + nbytes], "little")

    def write_phys(self, linear: int, nbytes: int, value: int) -> None:
        base = self._alias(linear)
        if base + nbytes > len(self.ram):
            raise RuntimeError(f"physical write crosses 1MiB: {linear:#x}+{nbytes}")
        self.ram[base:base + nbytes] = (value & ((1 << (8 * nbytes)) - 1)).to_bytes(nbytes, "little")

    # ------------------------------------------------------- registers
    def _get(self, idx: int, bits: int = 32) -> int:
        v = self.regs[idx] & MASK32
        if bits == 32:
            return v
        if bits == 16:
            return v & 0xFFFF
        raise ValueError(f"unsupported register width {bits}")

    def _put(self, idx: int, bits: int, value: int) -> None:
        if bits == 32:
            self.regs[idx] = value & MASK32
        elif bits == 16:
            self.regs[idx] = (self.regs[idx] & 0xFFFF0000) | (value & 0xFFFF)
        else:
            raise ValueError(f"unsupported register width {bits}")

    def _merge_flags(self, flags: Flags, write_mask: int) -> None:
        keep = ~(write_mask & ALL_FLAGS) & MASK32
        self.eflags = ((self.eflags & keep) | (flags.bits() & write_mask)) & MASK32
        self.last_eflags_mask = MASK32 & ~(ALL_FLAGS & ~write_mask)

    # ----------------------------------------------------- segmentation
    def _seg_offset_bytes(self, segname: str, offset: int, nbytes: int, write: bool = False) -> bytes:
        s = self.seg[segname]
        offset &= MASK32
        if offset + nbytes - 1 > s["limit"]:
            if segname == "SS":
                raise Fault("#SS", 12, 0)
            raise Fault("#GP", 13, 0)
        if segname == "CS":
            raise Fault("#GP", 13, 0)
        # No expand-down or writable checks are needed by these images.
        if write and not (self._cache_writable & (1 << SEG_ORDER.index(segname))):
            raise Fault("#GP", 13, 0)
        linear = (s["base"] + offset) & MASK32
        base = self._alias(linear)
        if base + nbytes > len(self.ram):
            raise RuntimeError(f"data access crosses RAM: {linear:#x}+{nbytes}")
        return bytes(self.ram[base:base + nbytes])

    def _mem_read(self, segname: str, offset: int, nbytes: int) -> int:
        return int.from_bytes(self._seg_offset_bytes(segname, offset, nbytes), "little")

    def _mem_write(self, segname: str, offset: int, nbytes: int, value: int) -> None:
        s = self.seg[segname]
        offset &= MASK32
        if offset + nbytes - 1 > s["limit"]:
            if segname == "SS":
                raise Fault("#SS", 12, 0)
            raise Fault("#GP", 13, 0)
        linear = (s["base"] + offset) & MASK32
        base = self._alias(linear)
        if base + nbytes > len(self.ram):
            raise RuntimeError(f"data write crosses RAM: {linear:#x}+{nbytes}")
        self.ram[base:base + nbytes] = (value & ((1 << (8 * nbytes)) - 1)).to_bytes(nbytes, "little")

    _cache_writable = 0  # set bits per loaded segment

    def _mark_access(self, segname: str, desc: dict[str, int], code: bool = False) -> None:
        bit = 1 << SEG_ORDER.index(segname)
        if code:
            self._cache_writable &= ~bit
        elif desc.get("type", 2) & 2:
            self._cache_writable |= bit
        else:
            self._cache_writable &= ~bit

    def _gdt_desc(self, selector: int) -> dict[str, int]:
        idx = (selector >> 3) & 0x1FFF
        off = idx * 8
        if off + 7 > self.gdtr_limit:
            raise Fault("#GP", 13, selector & 0xFFFC)
        raw = self.read_phys(self.gdtr_base + off, 8).to_bytes(8, "little")
        return decode_descriptor(raw)

    def _far_jump(self, selector: int, offset: int) -> None:
        if not (self.cr0 & 1):
            self.seg["CS"].update({"sel": selector, "base": (selector << 4) & MASK32,
                                   "limit": 0xFFFF, "db": 0, "valid": 1})
            self.eip = offset & 0xFFFF
            return
        if (selector & 0xFFFC) == 0 or (selector & 4):
            raise Fault("#GP", 13, 0 if (selector & 0xFFFC) == 0 else (selector & 0xFFFC))
        try:
            d = self._gdt_desc(selector)
        except Fault:
            raise Fault("#GP", 13, selector & 0xFFFC)
        if not d["p"]:
            raise Fault("#NP", 11, selector & 0xFFFC)
        t = d["type"]
        if not d["s"] or not (t & 8) or (t & 4) or d["dpl"] != 0 or (selector & 3) != 0 or not d["db"]:
            raise Fault("#GP", 13, selector & 0xFFFC)
        self.seg["CS"].update({"sel": selector & 0xFFFC, "base": d["base"], "limit": d["limit"],
                               "db": d["db"], "valid": 1})
        self._mark_access("CS", d, code=True)
        self.eip = offset & MASK32

    # Far CALL/RETF contract helpers. 16-bit stack-width operations wrap only
    # the low 16 bits of ESP, preserve ESP[31:16], and address SS by the
    # zero-extended low 16-bit stack offset.  All validation precedes any
    # state or memory commit.
    @staticmethod
    def _stack_sub_w(esp: int, amount: int, bits: int) -> int:
        if bits == 32:
            return (esp - amount) & MASK32
        return (esp & 0xFFFF0000) | ((esp - amount) & 0xFFFF)

    @staticmethod
    def _stack_add_w(esp: int, amount: int, bits: int) -> int:
        if bits == 32:
            return (esp + amount) & MASK32
        return (esp & 0xFFFF0000) | ((esp + amount) & 0xFFFF)

    def _far_code_target(self, sel: int, retf: bool) -> dict[str, int]:
        # Published ring-0 far-transfer contract, in validation order.
        if (sel >> 3) == 0:
            raise Fault("#GP", 13, 0)
        if sel & 4:
            # Hotfix-1 contract: selector-table fault codes preserve TI and
            # clear only RPL bits [1:0].
            raise Fault("#GP", 13, sel & 0xFFFC)
        idx = (sel >> 3) & 0x1FFF
        off = idx * 8
        if off + 7 > self.gdtr_limit:
            raise Fault("#GP", 13, sel & 0xFFFC)
        if sel & 3:
            raise Fault("#GP", 13, sel & 0xFFFC)
        raw = self.read_phys(self.gdtr_base + off, 8).to_bytes(8, "little")
        d = decode_descriptor(raw)
        if not d["p"]:
            raise Fault("#NP", 11, sel & 0xFFFC)
        t = d["type"]
        if not d["s"] or not (t & 8) or (t & 4) or d["dpl"] != 0:
            raise Fault("#GP", 13, sel & 0xFFFC)
        if retf and not d["db"]:
            # The narrow core's RETF accepts DB=1 ring-0 code only.
            raise Fault("#GP", 13, sel & 0xFFFC)
        return d

    def _far_call(self, selector: int, offset: int, bits: int, next_eip: int) -> None:
        if not (self.cr0 & 1):
            raise RuntimeError("real-mode far call not modelled by this narrow reference")
        d = self._far_code_target(selector, retf=False)
        width = 4 if bits == 32 else 2
        old_esp = self.regs[4]
        nsp_cs = self._stack_sub_w(old_esp, width, bits)
        nsp_eip = self._stack_sub_w(nsp_cs, width, bits)
        off_cs = nsp_cs if bits == 32 else (nsp_cs & 0xFFFF)
        off_eip = nsp_eip if bits == 32 else (nsp_eip & 0xFFFF)
        ss = self.seg["SS"]
        if off_cs + width - 1 > ss["limit"] or off_eip + width - 1 > ss["limit"]:
            raise Fault("#SS", 12, 0)
        # All checks done. Return-CS slot is at the higher address, EIP at the
        # lower (new top-of-stack). Values fit the selected 16/32-bit slot.
        self._mem_write("SS", off_cs, width, self.seg["CS"]["sel"])
        self._mem_write("SS", off_eip, width, next_eip)
        self.seg["CS"].update({
            "sel": selector, "base": d["base"], "limit": d["limit"],
            "db": d["db"], "valid": 1,
        })
        self._mark_access("CS", d, code=True)
        self.regs[4] = nsp_eip
        self.eip = ((offset & MASK32) if d["db"] else (offset & 0xFFFF))

    def _far_ret(self, bits: int, imm16: int) -> None:
        if not (self.cr0 & 1):
            raise RuntimeError("real-mode far return not modelled by this narrow reference")
        width = 4 if bits == 32 else 2
        old_esp = self.regs[4]
        off_eip = old_esp if bits == 32 else (old_esp & 0xFFFF)
        esp_cs = self._stack_add_w(old_esp, width, bits)
        off_cs = esp_cs if bits == 32 else (esp_cs & 0xFFFF)
        eip_value = self._mem_read("SS", off_eip, width)
        cs_value = self._mem_read("SS", off_cs, width)
        sel = cs_value & 0xFFFF
        d = self._far_code_target(sel, retf=True)
        nesp = self._stack_add_w(old_esp, width + width + imm16, bits)
        self.seg["CS"].update({
            "sel": sel, "base": d["base"], "limit": d["limit"],
            "db": d["db"], "valid": 1,
        })
        self._mark_access("CS", d, code=True)
        self.regs[4] = nesp
        # RETF accepts DB=1 targets only, so code32 becomes 1 even when the
        # operand-size-16 form supplied a zero-extended 16-bit return EIP.
        self.eip = (eip_value & MASK32) if bits == 32 else (eip_value & 0xFFFF)

    def _load_data_seg(self, segname: str, selector: int) -> None:
        selector &= 0xFFFF
        if not (self.cr0 & 1):
            self.seg[segname].update({"sel": selector, "base": (selector << 4) & MASK32,
                                      "limit": 0xFFFF, "db": 0, "valid": 1})
            self._cache_writable &= ~(1 << SEG_ORDER.index(segname))
            return
        if (selector & 0xFFFC) == 0:
            if segname == "SS":
                raise Fault("#GP", 13, 0)
            self.seg[segname].update({"sel": 0, "base": 0, "limit": 0, "db": 0, "valid": 0})
            self._cache_writable &= ~(1 << SEG_ORDER.index(segname))
            return
        # The narrow model supports GDT selectors only.
        if selector & 4:
            raise Fault("#GP", 13, selector & 0xFFFC)
        d = self._gdt_desc(selector)
        if segname == "SS":
            if not d["p"] or not d["s"] or (d["type"] & 8) or not (d["type"] & 2):
                raise Fault("#SS", 12, selector & 0xFFFC)
            if d["dpl"] != 0:
                raise Fault("#GP", 13, selector & 0xFFFC)
        else:
            if not d["p"]:
                raise Fault("#NP", 11, selector & 0xFFFC)
            t = d["type"]
            if not d["s"]:
                raise Fault("#GP", 13, selector & 0xFFFC)
            if t & 8:
                if not (t & 2) or (t & 4):
                    raise Fault("#GP", 13, selector & 0xFFFC)
            if ((selector >> 0) & 3) > d["dpl"]:
                raise Fault("#GP", 13, selector & 0xFFFC)
        self.seg[segname].update({"sel": selector & 0xFFFC, "base": d["base"], "limit": d["limit"],
                                  "db": d["db"], "valid": 1})
        self._mark_access(segname, d)

    # ---------------------------------------------------------- stack
    def _push32(self, value: int) -> None:
        esp = (self.regs[4] - 4) & MASK32
        self._mem_write("SS", esp, 4, value)
        self.regs[4] = esp

    def _pop32(self) -> int:
        esp = self.regs[4]
        v = self._mem_read("SS", esp, 4)
        self.regs[4] = (esp + 4) & MASK32
        return v

    # ------------------------------------------------------ trace
    def _snapshot(self) -> dict[str, Any]:
        ev: dict[str, Any] = {
            "seq": self.seq,
            "eip": hx(self.eip),
            "gpr": [hx(v) for v in self.regs],
            "eflags": hx(self.eflags),
            "eflags_mask": hx(self.last_eflags_mask),
            "cr0": hx(self.cr0),
        }
        for s in SEG_ORDER:
            ev[s.lower() + "_sel"] = hx(self.seg[s]["sel"])
            ev[s.lower() + "_base"] = hx(self.seg[s]["base"])
        return ev

    def _commit(self, start_eip: int, raw: bytes, instr: str) -> None:
        self.events.append({
            "seq": self.seq, "kind": "commit", "instr": instr,
            "eip": hx(start_eip), "len": len(raw), "bytes": raw.hex(),
            **{k: v for k, v in self._snapshot().items() if k not in ("seq", "eip")},
        })
        self.seq += 1

    # ---------------------------------------------------- protected events
    def _gate(self, vector: int, ext: int = 0) -> tuple[int, int]:
        """Check and enter a protected-mode interrupt/trap gate (4A contract).

        Gate-level errors use the unified code (vector<<3)|2|ext.  Only
        present=0 is #NP; type/DPL/limit faults are #GP.  Target CS is checked
        separately and uses target&~3; target present=0 is #NP.  Every fault
        raised here is a derived exception.  CS is updated only after all
        checks succeed.
        """
        cpl = getattr(self, "cpl", 0)
        def gate_fault(name: str, code: int) -> Fault:
            return Fault(name, 11 if name == "#NP" else 13, code, derived=True)

        if not (0 <= vector <= 255):
            raise gate_fault("#GP", ((vector & 0xFF) << 3) | 2 | ext)
        gatecode = (vector << 3) | 2 | ext
        goff = vector * 8
        if goff + 7 > self.idtr_limit:
            raise gate_fault("#GP", gatecode)
        raw = self.read_phys(self.idtr_base + goff, 8).to_bytes(8, "little")
        off_lo = raw[0] | (raw[1] << 8)
        sel = raw[2] | (raw[3] << 8)
        attr = raw[5]
        off_hi = raw[6] | (raw[7] << 8)
        target = (off_hi << 16) | off_lo
        if not (attr & 0x80):
            raise gate_fault("#NP", gatecode)
        if (attr & 0x1F) not in (0x0E, 0x0F):
            raise gate_fault("#GP", gatecode)
        if ((attr >> 5) & 3) < cpl:
            raise gate_fault("#GP", gatecode)
        # Target selector: null/non-GDT/out-of-limit -> #GP, absent -> #NP,
        # then type/DB/DPL/RPL/newCPL checks -> #GP.  Only the (0,0) and
        # (3,3) RPL=DPL=newCPL pairings are supported by 4A; this bounded
        # reference runs at CPL0, so the accepted pairing here is RPL=DPL=0.
        tnorm = sel & 0xFFFC
        if tnorm == 0 or (sel & 4):
            raise gate_fault("#GP", tnorm)
        idx = (sel >> 3) & 0x1FFF
        toff = idx * 8
        if toff + 7 > self.gdtr_limit:
            raise gate_fault("#GP", tnorm)
        d = decode_descriptor(self.read_phys(self.gdtr_base + toff, 8).to_bytes(8, "little"))
        if not d["p"]:
            raise gate_fault("#NP", tnorm)
        code_ok = (d["s"] and (d["type"] & 0x08) and (d["type"] & 0x02)
                   and not (d["type"] & 0x04))
        if not code_ok or not d["db"] or d["dpl"] != 0 or (sel & 3) != d["dpl"]:
            raise gate_fault("#GP", tnorm)
        self.seg["CS"].update({"sel": tnorm, "base": d["base"], "limit": d["limit"],
                               "db": d["db"], "valid": 1})
        self._mark_access("CS", d, code=True)
        return target, attr & 0x1F

    def _software_interrupt(self, vector: int, return_eip: int) -> None:
        """Deliver INT/INT3/INTO under the pm-core ring-0 contract.

        A software-originated gate failure is the derived exception produced by
        _gate: #NP(gatecode) for a missing gate and #GP(gatecode) otherwise,
        with gatecode=(vector<<3)|2 and ext=0.  Let the run loop record and
        attempt to deliver that derived exception directly.
        """
        saved_cs = self.seg["CS"]["sel"] & 0xFFFF
        target, gate_type = self._gate(vector, 0)
        pushed_flags = ((self.eflags & IRET_MASK) | 2) & MASK32
        self._push32(pushed_flags)
        self._push32(saved_cs)
        self._push32(return_eip & MASK32)
        self.eflags = pushed_flags & ~(TF_B | NT_B)
        if gate_type == 0x0E:
            self.eflags &= ~IF_B
        self.eflags &= MASK32
        self.last_eflags_mask = MASK32
        self.eip = target

    def _hardware_fault(self, f: Fault) -> None:
        if not (self.cr0 & 1):
            self.halted = True
            self.last_reason = f.name
            self.events.append({"seq": self.seq, "kind": "real_fault_terminal", "name": f.name})
            self.seq += 1
            return
        saved_eip = self.eip
        saved_cs = self.seg["CS"]["sel"] & 0xFFFF
        # The trace contract records every raise_exc_f, even when the gate
        # check that follows rejects delivery. Record the pre-delivery state
        # first; the successful path refreshes it with the post-delivery
        # snapshot below.
        ev = self._record_exception_raise(f, saved_eip)
        try:
            target, gate_type = self._gate(f.vector)
            self._push32(((self.eflags & IRET_MASK) | 2) & MASK32)
            self._push32(saved_cs)
            self._push32(saved_eip)
            if f.error_code is not None:
                self._push32(f.error_code & MASK32)
            # Intel SDM gate discipline: both gate kinds clear TF/NT, but
            # only an interrupt gate (type 0xE) clears IF. A trap gate
            # (type 0xF) leaves IF at its pre-exception value.
            self.eflags &= ~(TF_B | NT_B)
            if gate_type == 0x0E:
                self.eflags &= ~IF_B
            self.last_eflags_mask = MASK32
            self.eip = target
        except Fault as nested:
            ev["delivery_fault"] = nested.name
            if f.vector == 8:
                self._terminal_df(ev, f"#DF after {f.name}: {nested.name}", f.name, nested.name)
                return
            if getattr(f, "derived", False):
                # This exception was already produced by an earlier failed
                # delivery or software gate.  Its own delivery failure goes
                # straight to the single #DF(0) escalation attempt.
                self._escalate_to_df(saved_eip, saved_cs, f, nested)
                return
            # A direct hardware fault (for example #DE from DIV) whose gate is
            # bad first raises the derived gate exception selected by _gate
            # (#NP for present=0, #GP for type/target violations).  Record and
            # try to deliver that derived exception.  Only if this second
            # delivery also fails does the machine attempt #DF(0).
            ev2 = self._record_exception_raise(nested, saved_eip)
            try:
                target, gate_type = self._gate(nested.vector, 0)
                self._push32(((self.eflags & IRET_MASK) | 2) & MASK32)
                self._push32(saved_cs)
                self._push32(saved_eip)
                if nested.error_code is not None:
                    self._push32(nested.error_code & MASK32)
                self.eflags &= ~(TF_B | NT_B)
                if gate_type == 0x0E:
                    self.eflags &= ~IF_B
                self.last_eflags_mask = MASK32
                self.eip = target
            except Fault as second_failure:
                ev2["delivery_fault"] = second_failure.name
                self._escalate_to_df(saved_eip, saved_cs, f, second_failure)
                return
            self._finish_exception_raise(ev2, saved_eip)
            return
        self._finish_exception_raise(ev, saved_eip)

    def _record_exception_raise(self, f: Fault, saved_eip: int) -> dict[str, Any]:
        ev = {
            "seq": self.seq, "kind": "exception", "name": f.name, "vector": f.vector,
            "instr": f"<{f.name}>", "len": 0,
            "error_code": None if f.error_code is None else hx(f.error_code),
            "fault_eip": hx(saved_eip),
        }
        snap = self._snapshot()
        ev["eip"] = hx(saved_eip)
        ev.update({k: v for k, v in snap.items() if k not in ("seq", "eip")})
        self.events.append(ev)
        self.seq += 1
        return ev

    def _finish_exception_raise(self, ev: dict[str, Any], saved_eip: int) -> None:
        """Refresh a successful delivery's event with its post-entry state."""
        snap = self._snapshot()
        ev["eip"] = hx(saved_eip)
        ev.update({k: v for k, v in snap.items() if k not in ("seq", "eip")})

    def _terminal_df(self, ev: dict[str, Any], reason: str, cause: str, delivery_fault: str) -> None:
        self.halted = True
        self.last_reason = reason
        self.terminal_df_expected = True
        ev["terminal"] = True
        ev["cause"] = cause
        ev["delivery_fault"] = delivery_fault

    def _escalate_to_df(self, saved_eip: int, saved_cs: int, cause: Fault, first_failure: Fault) -> None:
        """Attempt the one architectural #DF(0) delivery after a failed gate.

        Only a second failure while delivering this #DF stops the machine.
        Both raise attempts are visible in the trace, in raise order.
        """
        df = Fault("#DF", 8, 0)
        ev = self._record_exception_raise(df, saved_eip)
        try:
            target, gate_type = self._gate(df.vector)
            self._push32(((self.eflags & IRET_MASK) | 2) & MASK32)
            self._push32(saved_cs)
            self._push32(saved_eip)
            self._push32(0)
            self.eflags &= ~(TF_B | NT_B)
            if gate_type == 0x0E:
                self.eflags &= ~IF_B
            self.eflags &= MASK32
            self.last_eflags_mask = MASK32
            self.eip = target
        except Fault as second_failure:
            ev["cause"] = cause.name
            ev["delivery_fault"] = first_failure.name + "/" + second_failure.name
            self._terminal_df(ev, f"#DF delivery failed after {cause.name}: {second_failure.name}",
                              cause.name, second_failure.name)
            return
        self._finish_exception_raise(ev, saved_eip)

    def _iret32(self) -> None:
        if not (self.cr0 & 1):
            raise Fault("#UD", 6)
        esp = self.regs[4]
        new_eip = self._mem_read("SS", esp, 4)
        new_cs = self._mem_read("SS", (esp + 4) & MASK32, 4) & 0xFFFF
        new_flags = self._mem_read("SS", (esp + 8) & MASK32, 4)
        if (new_cs & 0xFFFC) == 0 or (new_cs & 4):
            raise Fault("#GP", 13, 0 if (new_cs & 0xFFFC) == 0 else (new_cs & 0xFFFC))
        d = self._gdt_desc(new_cs)
        if not d["p"] or not d["s"] or not (d["type"] & 8) or not d["db"]:
            raise Fault("#GP", 13, new_cs & 0xFFFC)
        self.regs[4] = (esp + 12) & MASK32
        self.seg["CS"].update({"sel": new_cs & 0xFFFC, "base": d["base"], "limit": d["limit"],
                               "db": d["db"], "valid": 1})
        self._mark_access("CS", d, code=True)
        self.eip = new_eip
        self.eflags = ((new_flags & IRET_MASK) | 2) & MASK32
        self.last_eflags_mask = MASK32

    # --------------------------------------------------------- decoder
    @staticmethod
    def _modrm(m: "PMMachine", rd: CodeReader, b: int, addr_bits: int) -> dict[str, Any]:
        mod, reg, rm = b >> 6, (b >> 3) & 7, b & 7
        if mod == 3:
            return {"mod": mod, "reg": reg, "rm": rm, "is_mem": False, "seg": None, "offset": None}
        if addr_bits == 32:
            base_reg: int | None = None
            index_reg: int | None = None
            scale = 0
            if rm == 4:
                sib = rd.u8()
                scale = sib >> 6
                index_reg = None if (sib >> 3) & 7 == 4 else (sib >> 3) & 7
                bcode = sib & 7
                if bcode == 5 and mod == 0:
                    base_reg = None
                else:
                    base_reg = bcode
            elif rm == 5 and mod == 0:
                base_reg = None
            else:
                base_reg = rm
            disp = 0
            if mod == 0 and (base_reg is None):
                disp = rd.uint(4)
            elif mod == 1:
                disp = rd.s8() & MASK32
            elif mod == 2:
                disp = rd.uint(4)
            ea = disp
            if base_reg is not None:
                ea = (ea + m.regs[base_reg]) & MASK32
            if index_reg is not None:
                ea = (ea + ((m.regs[index_reg] << scale) & MASK32)) & MASK32
            default_ss = rm == 4 and (base_reg in (4, 5))
            return {"mod": mod, "reg": reg, "rm": rm, "is_mem": True,
                    "seg": "SS" if default_ss else "DS", "offset": ea}
        # 16-bit addressing: only direct [disp16] is exercised by the stub.
        if mod == 0 and rm == 6:
            return {"mod": 0, "reg": reg, "rm": 6, "is_mem": True, "seg": "DS", "offset": rd.uint(2)}
        raise Fault("#UD", 6)

    def _rm_get(self, rd32: CodeReader, m: dict[str, Any], bits: int, mnem: str) -> int:
        if not m["is_mem"]:
            return self._get(m["rm"], bits)
        if mnem == "mov_sreg":
            return self._mem_read(m["seg"], m["offset"], bits // 8)
        return self._mem_read(m["seg"], m["offset"], bits // 8)

    def _rm_put(self, m: dict[str, Any], bits: int, value: int) -> None:
        if not m["is_mem"]:
            self._put(m["rm"], bits, value)
        else:
            self._mem_write(m["seg"], m["offset"], bits // 8, value)

    def step(self) -> None:
        start = self.eip
        rd = CodeReader(self)
        p66 = False
        p67 = False
        seg_ovr: str | None = None
        while True:
            b = rd.u8()
            if b == 0x66:
                if p66:
                    raise Fault("#UD", 6)
                p66 = True
            elif b == 0x67:
                if p67:
                    raise Fault("#UD", 6)
                p67 = True
            elif b == 0x26:
                seg_ovr = "ES"
            elif b == 0x2E:
                seg_ovr = "CS"
            elif b == 0x36:
                seg_ovr = "SS"
            elif b == 0x3E:
                seg_ovr = "DS"
            elif b == 0x64:
                seg_ovr = "FS"
            elif b == 0x65:
                seg_ovr = "GS"
            elif b == 0xF0 or b == 0xF2 or b == 0xF3:
                raise Fault("#UD", 6)
            else:
                op = b
                break
        code32 = bool(self.seg["CS"]["db"])
        op32 = code32 != p66
        addr32 = code32 != p67
        bits = 32 if op32 else 16
        abits = 32 if addr32 else 16
        mnemonic = ""
        next_eip: int
        # ---------------------------------------------------- opcodes
        if op == 0x90:
            mnemonic, next_eip = "nop", (start + len(rd.raw)) & MASK32
        elif op in (0xFA, 0xFB):
            if op == 0xFA:
                self.eflags &= ~IF_B
                mnemonic = "cli"
            else:
                self.eflags |= IF_B
                mnemonic = "sti"
            self.eflags &= MASK32
            self.last_eflags_mask = MASK32
            next_eip = (start + len(rd.raw)) & MASK32
        elif op == 0xF4:
            mnemonic, next_eip = "hlt", (start + len(rd.raw)) & MASK32
            self.eflags &= MASK32
            self.last_eflags_mask = MASK32
            self.eip = next_eip
            # Architectural/debug EIP and the frozen trace convention both
            # name the instruction after HLT, not the HLT start address.
            self._commit(next_eip, rd.raw, mnemonic)
            self.halted = True
            return
        elif op == 0x9A:
            nb = 4 if bits == 32 else 2
            off = rd.uint(nb)
            sel = rd.uint(2)
            next_linear = (start + len(rd.raw)) & MASK32
            self._far_call(sel, off, bits, next_linear)
            self.last_eflags_mask = MASK32
            mnemonic = "call far"
            # finish_insn_f convention: the commit names the CALL start;
            # self.eip already holds the far target for the next step.
            next_eip = self.eip
        elif op in (0xCB, 0xCA):
            imm = rd.uint(2) if op == 0xCA else 0
            self._far_ret(bits, imm)
            self.last_eflags_mask = MASK32
            mnemonic = "retf imm16" if op == 0xCA else "retf"
            # As for CALL, architectural EIP is the returned target while the
            # trace event names the RETF instruction start.
            next_eip = self.eip
        elif op == 0x9C:
            if self.cr0 & 1:
                fldmask = EFLAGS_PM_MASK
            else:
                fldmask = EFLAGS_RM_MASK
            value = ((self.eflags & fldmask) | 2) & 0xFFFF
            if bits == 32:
                # Real mode zero-extends the low-16 image to a 32-bit push.
                self._push32(value)
                mnemonic = "pushfd"
            else:
                esp = (self.regs[4] - 2) & MASK32
                self._mem_write("SS", esp, 2, value)
                self.regs[4] = esp
                mnemonic = "pushfw"
            self.last_eflags_mask = MASK32
            next_eip = (start + len(rd.raw)) & MASK32
        elif op == 0x9D:
            if bits == 32:
                value = self._pop32()
                mnemonic = "popfd"
            else:
                esp = self.regs[4]
                value = self._mem_read("SS", esp, 2)
                self.regs[4] = (esp + 2) & MASK32
                mnemonic = "popfw"
            if self.cr0 & 1:
                if bits == 32:
                    self.eflags = ((value & EFLAGS_PM_MASK) | 2) & MASK32
                else:
                    # POPF in PM writes only the low 16 bits; the old upper
                    # half (e.g. IOPL/NT seeded by IRETD) stays intact.
                    self.eflags = ((self.eflags & 0xFFFF0000) |
                                   ((value & EFLAGS_PM_MASK) | 2)) & MASK32
            else:
                # Real mode POPF/POPFD writes only the 0x0FD5 low subset
                # and clears bits 31:16.
                self.eflags = ((value & EFLAGS_RM_MASK) | 2) & MASK32
            self.last_eflags_mask = MASK32
            next_eip = (start + len(rd.raw)) & MASK32
        elif op in (0xCC, 0xCD, 0xCE):
            if op == 0xCD:
                vector = rd.u8()
                mnemonic = f"int {vector:#x}"
            elif op == 0xCC:
                vector = 3
                mnemonic = "int3"
            else:
                vector = 4
                mnemonic = "into"
            next_eip = (start + len(rd.raw)) & MASK32
            if op == 0xCE and not (self.eflags & OF_B):
                # INTO with OF=0 is an ordinary, non-trapping instruction.
                pass
            else:
                if not (self.cr0 & 1):
                    raise Fault("#UD", 6)
                self._software_interrupt(vector, next_eip)
                # Software delivery commits the originating instruction with
                # the sequential EIP in its trace, while live EIP is the gate
                # target for the next step.
                self._commit(next_eip, rd.raw, mnemonic)
                return
        elif 0xB8 <= op <= 0xBF:
            imm = rd.uint(bits // 8)
            self._put(op - 0xB8, bits, imm)
            self.last_eflags_mask = MASK32
            mnemonic, next_eip = f"mov r{bits},imm", (start + len(rd.raw)) & MASK32
        elif op == 0x0F:
            op2 = rd.u8()
            if op2 == 0x0B:
                raise Fault("#UD", 6)
            if op2 == 0x20:
                mm = rd.u8()
                if (mm >> 6) != 3 or ((mm >> 3) & 7) != 0:
                    raise Fault("#UD", 6)
                self._put(mm & 7, 32, self.cr0)
                self.last_eflags_mask = MASK32
                mnemonic, next_eip = "mov r32,cr0", (start + len(rd.raw)) & MASK32
            elif op2 == 0x22:
                mm = rd.u8()
                if (mm >> 6) != 3 or ((mm >> 3) & 7) != 0:
                    raise Fault("#UD", 6)
                val = self._get(mm & 7, 32)
                if val & (1 << 31):
                    raise Fault("#GP", 13, 0)
                self.cr0 = val & CR0_WRITE_MASK
                self.last_eflags_mask = MASK32
                mnemonic, next_eip = "mov cr0,r32", (start + len(rd.raw)) & MASK32
            elif op2 == 0x01:
                mmb = rd.u8()
                reg = (mmb >> 3) & 7
                if reg not in (2, 3):
                    raise Fault("#UD", 6)
                mm = self._modrm(self, rd, mmb, abits)
                if not mm["is_mem"]:
                    raise Fault("#UD", 6)
                if seg_ovr is not None:
                    mm["seg"] = seg_ovr
                # Both LGDT and LIDT consume a full six-byte pseudo-descriptor.
                raw = self._mem_read(mm["seg"], mm["offset"], 6).to_bytes(6, "little")
                limit = raw[0] | (raw[1] << 8)
                base = int.from_bytes(raw[2:6], "little")
                if reg == 2:
                    self.gdtr_limit, self.gdtr_base = limit, base
                    mnemonic = "lgdt"
                else:
                    self.idtr_limit, self.idtr_base = limit, base
                    mnemonic = "lidt"
                self.last_eflags_mask = MASK32
                next_eip = (start + len(rd.raw)) & MASK32
            else:
                raise Fault("#UD", 6)
        elif op in (0x89, 0x8B):
            mmb = rd.u8()
            mm = self._modrm(self, rd, mmb, abits)
            if seg_ovr is not None and mm["is_mem"]:
                mm["seg"] = seg_ovr
            if op == 0x89:
                self._rm_put(mm, bits, self._get(mm["reg"], bits))
                mnemonic = f"mov r/m{bits},r"
            else:
                self._put(mm["reg"], bits, self._rm_get(rd, mm, bits, "mov"))
                mnemonic = f"mov r,r/m{bits}"
            self.last_eflags_mask = MASK32
            next_eip = (start + len(rd.raw)) & MASK32
        elif op == 0xC7:
            mmb = rd.u8()
            mm = self._modrm(self, rd, mmb, abits)
            if mm["reg"] != 0:
                raise Fault("#UD", 6)
            if seg_ovr is not None and mm["is_mem"]:
                mm["seg"] = seg_ovr
            imm = rd.uint(bits // 8)
            self._rm_put(mm, bits, imm)
            self.last_eflags_mask = MASK32
            mnemonic, next_eip = f"mov r/m{bits},imm", (start + len(rd.raw)) & MASK32
        elif op == 0x8E:
            mmb = rd.u8()
            mm = self._modrm(self, rd, mmb, abits)
            if seg_ovr is not None and mm["is_mem"]:
                mm["seg"] = seg_ovr
            if mm["reg"] not in SEG_REGFIELDS or mm["reg"] == 1:
                raise Fault("#UD", 6)
            segname = SEG_REGFIELDS[mm["reg"]]
            sel = self._rm_get(rd, mm, 16, "mov_sreg") & 0xFFFF
            self._load_data_seg(segname, sel)
            self.last_eflags_mask = MASK32
            mnemonic, next_eip = f"mov {segname.lower()},r/m16", (start + len(rd.raw)) & MASK32
        elif op in (0x50, 0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57):
            val = self._get(op - 0x50, bits)
            if bits != 32:
                raise Fault("#UD", 6)
            self._push32(val)
            self.last_eflags_mask = MASK32
            mnemonic, next_eip = "push r32", (start + len(rd.raw)) & MASK32
        elif op in (0x58, 0x59, 0x5A, 0x5B, 0x5C, 0x5D, 0x5E, 0x5F):
            if bits != 32:
                raise Fault("#UD", 6)
            val = self._pop32()
            self._put(op - 0x58, 32, val)
            self.last_eflags_mask = MASK32
            mnemonic, next_eip = "pop r32", (start + len(rd.raw)) & MASK32
        elif op == 0x01:
            mmb = rd.u8()
            mm = self._modrm(self, rd, mmb, abits)
            if seg_ovr is not None and mm["is_mem"]:
                mm["seg"] = seg_ovr
            a = self._rm_get(rd, mm, bits, "add")
            b = self._get(mm["reg"], bits)
            res, fl = xf_add(a, b, bits)
            self._merge_flags(fl, ARITH_DEFINED)
            self._rm_put(mm, bits, res)
            mnemonic = f"add r/m{bits},r"
            next_eip = (start + len(rd.raw)) & MASK32
        elif op == 0x83:
            mmb = rd.u8()
            mm = self._modrm(self, rd, mmb, abits)
            if mm["is_mem"]:
                raise Fault("#UD", 6)
            sub = mm["reg"]
            if sub not in (0, 1):
                raise Fault("#UD", 6)
            imm = rd.s8()
            a = self._get(mm["rm"], bits)
            b = imm & ((1 << bits) - 1)
            if sub == 0:
                res, fl = xf_add(a, b, bits)
                self._merge_flags(fl, ARITH_DEFINED)
                mnemonic = f"add r{bits},imm8"
            else:
                res, fl = xf_or(a, b, bits)
                self._merge_flags(fl, LOGICAL_DEFINED)
                mnemonic = f"or r{bits},imm8"
            self._put(mm["rm"], bits, res)
            next_eip = (start + len(rd.raw)) & MASK32
        elif op == 0xF7:
            mmb = rd.u8()
            mm = self._modrm(self, rd, mmb, abits)
            if mm["reg"] != 6 or bits != 32:
                raise Fault("#UD", 6)
            if seg_ovr is not None and mm["is_mem"]:
                mm["seg"] = seg_ovr
            d = self._rm_get(rd, mm, 32, "div")
            if d == 0:
                raise Fault("#DE", 0)
            dividend = (self._get(2) << 32) | self._get(0)
            q, r = divmod(dividend, d)
            if q > MASK32:
                raise Fault("#DE", 0)
            self._put(0, 32, q)
            self._put(2, 32, r)
            self.last_eflags_mask = MASK32
            mnemonic, next_eip = "div r/m32", (start + len(rd.raw)) & MASK32
        elif op == 0xCF:
            if bits != 32:
                raise Fault("#UD", 6)
            self._iret32()
            self.last_eflags_mask = MASK32
            mnemonic, next_eip = "iretd", (start + len(rd.raw)) & MASK32
            # _iret32 already installed the return EIP; do not overwrite it.
            next_eip = self.eip
        elif op == 0xEA:
            # Immediate far pointer is stored offset first, then selector
            # (Intel SDM JMP ptr16:16/32), unlike a call-gate descriptor.
            off = rd.uint(4 if bits == 32 else 2)
            sel = rd.uint(2)
            self._far_jump(sel, off)
            self.last_eflags_mask = MASK32
            mnemonic = "jmp far"
            next_eip = self.eip
        elif op == 0xEB:
            rel = rd.s8()
            next_eip = (start + len(rd.raw) + rel) & MASK32
            mnemonic = "jmp short"
        elif op == 0xE9:
            nb = 4 if bits == 32 else 2
            raw = rd.uint(nb)
            if raw & (1 << (8 * nb - 1)):
                raw -= 1 << (8 * nb)
            next_eip = (start + len(rd.raw) + raw) & (MASK32 if bits == 32 else 0xFFFF)
            mnemonic = f"jmp near{bits}"
        else:
            raise Fault("#UD", 6)
        # Most commits land at start+len; far jmp/iret/hlt supply their own.
        if op not in (0xEA, 0xCF):
            self.eip = next_eip
        self._commit(start, rd.raw, mnemonic)

    def run(self, max_steps: int = 500, raise_on_terminal: bool = True) -> None:
        steps = 0
        while not self.halted and steps < max_steps:
            steps += 1
            try:
                self.step()
            except Fault as f:
                self._hardware_fault(f)
        if not self.halted:
            raise RuntimeError(f"did not halt within {max_steps} steps; eip={self.eip:#x}")
        if self.last_reason and raise_on_terminal:
            raise RuntimeError(f"terminal fault in reference: {self.last_reason}")

    def final_state(self, memory_regions: list[tuple[int, int]] | None = None) -> dict[str, Any]:
        snap = self._snapshot()
        final: dict[str, Any] = {
            "halted": self.halted,
            "eip": snap["eip"],
            "gpr": snap["gpr"],
            "eflags": snap["eflags"],
            "cr0": snap["cr0"],
            "gdtr_base": hx(self.gdtr_base),
            "gdtr_limit": hx(self.gdtr_limit),
            "idtr_base": hx(self.idtr_base),
            "idtr_limit": hx(self.idtr_limit),
        }
        for s in SEG_ORDER:
            final[s.lower() + "_sel"] = snap[s.lower() + "_sel"]
            final[s.lower() + "_base"] = snap[s.lower() + "_base"]
        mem = []
        for base, length in (memory_regions or []):
            raw = self.ram[self._alias(base):self._alias(base) + length]
            mem.append({"address": hx(base), "bytes": raw.hex()})
        final["memory"] = mem
        return final


def run_image(image_path: str | Path, output_path: str | Path,
              memory_regions: list[tuple[int, int]] | None = None) -> dict[str, Any]:
    """Run one image to HLT and write a self-describing independent golden."""
    m = PMMachine()
    m.load_image(image_path)
    m.run(raise_on_terminal=False)
    if m.last_reason and not m.terminal_df_expected:
        raise RuntimeError(f"terminal fault in reference: {m.last_reason}")
    result = {
        "schema": "xianli32-pm-golden-v1",
        "source": "verification/ref/pm_ref.py (hand-written SDM interpreter; not RTL/QEMU derived)",
        "image": Path(image_path).name,
        "reset": {"eip": hx(RESET_EIP), "cr0": hx(RESET_CR0), "eflags": hx(RESET_EFLAGS),
                  "cs_base": "0xffff0000", "gdtr_limit": "0xffff", "idtr_limit": "0x3ff"},
        "events": m.events,
        "final": m.final_state(memory_regions),
    }
    Path(output_path).write_text(json.dumps(result, ensure_ascii=True, indent=1) + "\n", encoding="utf-8")
    return result


def _main(argv: list[str]) -> int:
    if len(argv) < 3:
        print("usage: pm_ref.py IMAGE OUT_JSON [BASE:LEN ...]")
        return 2
    regions = []
    for spec in argv[3:]:
        b, length = spec.split(":", 1)
        regions.append((int(b, 0), int(length, 0)))
    res = run_image(argv[1], argv[2], regions)
    print(f"pm_ref: {len(res['events'])} events; final EIP={res['final']['eip']} CR0={res['final']['cr0']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(_main(sys.argv))
