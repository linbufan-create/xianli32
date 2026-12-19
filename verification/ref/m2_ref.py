"""Independent golden reference for Xianli-32 M2, first integer/string slice.

Written from the Intel SDM encoding/flag rules and the M2 slice contract
agreed with the RTL owner.  It shares only the M1 memory/trace container and
the independently unit-tested x86_flags arithmetic with m1_ref; it never reads
RTL, QEMU or DUT results.

Real-mode defaults are 16-bit operands and 16-bit addresses; 0x66/0x67 select
32-bit.  The first slice keeps the M1 reset segment caches (CS.base=FFFF0000,
DS/ES/SS.base=0) and real-mode #UD/#DE are terminal lock-and-halt exceptions.

Trace extensions over M1: every commit carries rep (0/1), iter_last (0/1) and
eflags_mask.  Undefined flag bits are excluded from the mask; for REP/CMPS/
SCAS only architecturally defined bits are compared.
"""

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import m1_ref  # noqa: E402
import x86_flags as xf  # noqa: E402

MASK32 = 0xFFFFFFFF
CF_B = 1 << 0
PF_B = 1 << 2
AF_B = 1 << 4
ZF_B = 1 << 6
SF_B = 1 << 7
TF_B = 1 << 8
IF_B = 1 << 9
DF_B = 1 << 10
OF_B = 1 << 11
STATUS_BITS = CF_B | PF_B | AF_B | ZF_B | SF_B | OF_B
MUL_UNDEF = SF_B | ZF_B | AF_B | PF_B
SHIFT_UNDEF = AF_B  # + OF when count != 1

# Verification-side deterministic port-I/O slave model (see tb_m2_golden.sv).
# Only ports 0x0090 and 0x0190 are writable scratch latches; the fixed read
# ports model external devices.  The CPU contract is the SDM IN/OUT behaviour
# plus the agreed right-justified xianli32_io_req_t: 8/16-bit writes carry the
# zero-extended value, and IN writes only AL/AX (or EAX for 0x66) from the
# right-justified response.  No flags are changed.
IO_FIXED_READ = {
    0x0081: 0xA1B2C3D4,
    0x0181: 0x5E6F7788,
    0x00FF: 0xFFEEDDCC,
    0x1234: 0x89ABCDEF,
}
IO_SCRATCH_INIT = {0x0090: 0x11223344, 0x0190: 0xAABBCCDD}


class UD(m1_ref.UD):
    pass


class DE(Exception):
    """Divide error: #DE (vector 0), no error code, terminal in this slice."""


def sext(value: int, bits: int) -> int:
    sign = 1 << (bits - 1)
    return (value & (sign - 1)) - (value & sign)


def parity(v: int) -> int:
    return 1 if (bin(v & 0xFF).count("1") & 1) == 0 else 0


def sdiv_trunc(a: int, b: int) -> tuple[int, int]:
    """Signed division with quotient truncated toward zero (INT_MIN safe)."""
    q = abs(a) // abs(b)
    if (a < 0) != (b < 0):
        q = -q
    r = a - q * b
    return q, r


def shift_result(op: str, value: int, raw_count: int, width: int, old_cf: int) -> tuple[int, int, int]:
    """Return (result, new_status_flags, defined_status_mask) for shift/rotate.

    Count is masked to five bits first for every operand size (486+ rule).
    Result and CF are produced even where the SDM leaves a flag undefined;
    the returned defined mask is the comparison contract.
    """
    mask = (1 << width) - 1
    sign = 1 << (width - 1)
    value &= mask
    count = raw_count & 0x1F
    if op in ("SHL", "SAL", "SHR", "SAR"):
        defined = CF_B | SF_B | ZF_B | PF_B
        if count == 0:
            return value, 0, 0
        if count <= width:
            defined |= CF_B
        if count == 1:
            defined |= OF_B
        # otherwise CF may be undefined for count>width and OF for count>1
        if count > width:
            defined &= ~CF_B
        if count != 1:
            defined &= ~OF_B
        if op in ("SHL", "SAL"):
            if count < width:
                result = (value << count) & mask
                cf = (value >> (width - count)) & 1
            elif count == width:
                result = 0
                cf = value & 1
            else:
                result = 0
                cf = 0
            of = (1 if (result & sign) else 0) ^ cf
        elif op == "SHR":
            if count < width:
                result = value >> count
                cf = (value >> (count - 1)) & 1
            elif count == width:
                result = 0
                cf = (value >> (width - 1)) & 1
            else:
                result = 0
                cf = 0
            of = (value >> (width - 1)) & 1
        else:  # SAR
            if count < width:
                result = (sext(value, width) >> count) & mask
                cf = (value >> (count - 1)) & 1
            else:
                result = mask if (value & sign) else 0
                cf = (value >> (width - 1)) & 1
            of = 0
        sf = 1 if (result & sign) else 0
        zf = 1 if result == 0 else 0
        pf = parity(result)
        flags = (cf << 0) | (pf << 2) | (zf << 6) | (sf << 7) | (of << 11)
        return result, flags, defined

    # Rotates only define CF (and OF for count == 1); other flags are untouched.
    if count == 0:
        return value, 0, 0
    defined = CF_B | (OF_B if count == 1 else 0)
    if op == "ROL":
        eff = count % width
        if eff:
            result = ((value << eff) | (value >> (width - eff))) & mask
        else:
            result = value
        cf = result & 1
        of = ((result & sign) != 0) ^ (cf != 0)
    elif op == "ROR":
        eff = count % width
        if eff:
            result = ((value >> eff) | (value << (width - eff))) & mask
        else:
            result = value
        cf = (result >> (width - 1)) & 1
        of = ((result >> (width - 1)) ^ (result >> (width - 2))) & 1
    elif op in ("RCL", "RCR"):
        ext_bits = width + 1
        ext_mask = (1 << ext_bits) - 1
        combined = value | ((old_cf & 1) << width)
        eff = count % ext_bits
        if op == "RCL":
            if eff:
                combined = ((combined << eff) | (combined >> (ext_bits - eff))) & ext_mask
        else:
            if eff:
                combined = ((combined >> eff) | (combined << (ext_bits - eff))) & ext_mask
        result = combined & mask
        cf = (combined >> width) & 1
        if op == "RCL":
            of = ((result & sign) != 0) ^ (cf != 0)
        else:
            of = ((result >> (width - 1)) ^ (result >> (width - 2))) & 1
    else:
        raise ValueError(op)
    flags = (cf << 0) | (int(bool(of)) << 11)
    # Rotates leave SF/ZF/AF/PF untouched.  Caller merges only CF/OF bits.
    return result, flags, defined


def double_shift(op: str, dest: int, src: int, raw_count: int, width: int) -> tuple[int, int, int]:
    """SHLD/SHRD.  Count 0 leaves flags untouched; count > width is undefined
    (the generator does not emit such golden cases)."""
    mask = (1 << width) - 1
    sign = 1 << (width - 1)
    dest &= mask
    src &= mask
    count = raw_count & 0x1F
    if count == 0:
        return dest, 0, 0
    if count > width:
        raise ValueError("SHLD/SHRD count > operand width is architecturally undefined")
    if op == "SHLD":
        if count == width:
            result = src
        else:
            result = ((dest << count) | (src >> (width - count))) & mask
        cf = (dest >> (width - count)) & 1
        of = ((dest & sign) != 0) ^ ((result & sign) != 0)
    else:
        if count == width:
            result = src
        else:
            result = ((dest >> count) | (src << (width - count))) & mask
        cf = (dest >> (count - 1)) & 1
        of = ((dest & sign) != 0) ^ ((result & sign) != 0)
    defined = CF_B | SF_B | ZF_B | PF_B | (OF_B if count == 1 else 0)
    sf = 1 if (result & sign) else 0
    zf = 1 if result == 0 else 0
    pf = parity(result)
    flags = (cf << 0) | (pf << 2) | (zf << 6) | (sf << 7) | (int(bool(of)) << 11)
    return result, flags, defined


class M2Machine(m1_ref.Machine):
    def __init__(self) -> None:
        super().__init__()
        self.last_eflags_mask = MASK32
        self.last_reason: str | None = None
        self.io_scratch = dict(IO_SCRATCH_INIT)
        self.io_trace: list[dict[str, Any]] = []

    # --------------------------------------------------------------- registers
    def _read_reg(self, idx: int, bits: int) -> int:
        if bits == 32:
            return self.regs[idx] & MASK32
        if bits == 16:
            return self.regs[idx] & 0xFFFF
        if bits == 8:
            if idx < 4:
                return self.regs[idx] & 0xFF
            return (self.regs[idx - 4] >> 8) & 0xFF
        raise ValueError(f"unsupported register width {bits}")

    def _write_reg(self, idx: int, bits: int, value: int) -> None:
        if bits == 32:
            self.regs[idx] = value & MASK32
        elif bits == 16:
            self.regs[idx] = (self.regs[idx] & 0xFFFF0000) | (value & 0xFFFF)
        elif bits == 8:
            if idx < 4:
                self.regs[idx] = (self.regs[idx] & 0xFFFFFF00) | (value & 0xFF)
            else:
                self.regs[idx - 4] = (self.regs[idx - 4] & 0xFFFF00FF) | ((value & 0xFF) << 8)
        else:
            raise ValueError(f"unsupported register width {bits}")

    def _seg_base(self, seg: str) -> int:
        return {
            "ES": self.es_base, "CS": self.cs_base, "SS": self.ss_base, "DS": self.ds_base,
            "FS": self.fs_base, "GS": self.gs_base,
        }[seg]

    def _flags(self) -> xf.Flags:
        return self._flags_obj()

    def _merge_status(self, new_bits: int, write_mask: int) -> None:
        """Merge helper flags and report which status bits are comparable.

        Helpers may return arbitrary values in undefined bits.  Non-logical
        helpers preserve untouched flags (for example old CF for INC/DEC).
        Logical AF is architecturally undefined: our deterministic model
        convention is zero (matching the RTL's AF-clear convention), while
        the commit mask excludes AF so that convention is not a requirement
        on other implementations.
        """
        old = self.eflags
        value = old & ~STATUS_BITS
        value |= new_bits & write_mask & STATUS_BITS
        for bit in (CF_B, PF_B, AF_B, ZF_B, SF_B, OF_B):
            if not (write_mask & bit):
                if write_mask == xf.LOGICAL_DEFINED:
                    # Deterministic AF=0 convention for logical ops.
                    value = (value & ~bit) | (new_bits & bit)
                else:
                    value = (value & ~bit) | (old & bit)
        self.eflags = value & MASK32
        self.last_eflags_mask = MASK32 & ~(STATUS_BITS & ~write_mask)

    def _set_arith(self, fn: Any, a: int, b: int, width: int) -> int:
        result, flags = fn(a, b, width)
        bits = (flags.cf << 0) | (flags.pf << 2) | (flags.af << 4) | (flags.zf << 6) | (flags.sf << 7) | (flags.of << 11)
        self._merge_status(bits, xf.ARITH_DEFINED if fn not in (xf.and_, xf.or_, xf.xor, xf.test) else xf.LOGICAL_DEFINED)
        return result

    # ------------------------------------------------------------------ decode
    def _decode(self) -> dict[str, Any]:
        r = m1_ref.Reader(self)
        p66 = False
        p67 = False
        rep: int | None = None
        seg_override: str | None = None
        while True:
            b = r.byte()
            if b == 0x66:
                if p66:
                    raise UD("duplicate 0x66")
                p66 = True
            elif b == 0x67:
                if p67:
                    raise UD("duplicate 0x67")
                p67 = True
            elif b in (0xF2, 0xF3):
                rep = b
            elif b in (0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65):
                seg_override = {0x26: "ES", 0x2E: "CS", 0x36: "SS", 0x3E: "DS", 0x64: "FS", 0x65: "GS"}[b]
            elif b == 0xF0:
                raise UD("LOCK prefix not implemented")
            else:
                break
        op = b
        opw = 32 if p66 else 16
        addr32 = p67

        def finish(mnemonic: str, **kw: Any) -> dict[str, Any]:
            kw.update(mnemonic=mnemonic, raw=[self._fetch_code_byte((self.cs_base + self.eip + i) & MASK32) for i in range(r.pos)], p66=p66, p67=p67)
            return kw

        def modrm(width: int) -> dict[str, Any]:
            m = r.u8()
            mod, reg, rm = m >> 6, (m >> 3) & 7, m & 7
            if mod == 3:
                return {"is_mem": False, "reg": rm, "regfield": reg, "width": width, "ea": 0, "offset": 0}
            if not addr32:
                bases16 = {
                    0: (self.regs[3] & 0xFFFF, self.regs[6] & 0xFFFF),
                    1: (self.regs[3] & 0xFFFF, self.regs[7] & 0xFFFF),
                    2: (self.regs[5] & 0xFFFF, self.regs[6] & 0xFFFF),
                    3: (self.regs[5] & 0xFFFF, self.regs[7] & 0xFFFF),
                    4: (self.regs[6] & 0xFFFF, 0), 5: (self.regs[7] & 0xFFFF, 0),
                    6: (self.regs[5] & 0xFFFF, 0), 7: (self.regs[3] & 0xFFFF, 0),
                }
                if mod == 0 and rm == 6:
                    offset = r.u16()
                    default_seg = "DS"
                else:
                    base_val, index_val = bases16[rm]
                    disp = 0 if mod == 0 else (sext(r.u8(), 8) if mod == 1 else r.u16())
                    offset = (base_val + index_val + disp) & 0xFFFF
                    default_seg = "SS" if rm in (2, 3, 6) else "DS"
            else:
                if mod == 0 and rm == 5:
                    offset = r.u32()
                    default_seg = "DS"
                else:
                    base_val = self.regs[rm]
                    index_val = 0
                    scale = 1
                    default_seg = "SS" if rm in (4, 5) else "DS"
                    sib_disp32 = False
                    if rm == 4:
                        sib = r.u8()
                        scale = 1 << (sib >> 6)
                        idx = (sib >> 3) & 7
                        base = sib & 7
                        index_val = 0 if idx == 4 else self.regs[idx]
                        if mod == 0 and base == 5:
                            # mod=0, SIB base=101 is [index*scale + disp32]:
                            # no base register, and a disp32 MUST be consumed.
                            base_val = 0
                            default_seg = "DS"
                            sib_disp32 = True
                        else:
                            base_val = self.regs[base]
                            default_seg = "SS" if base in (4, 5) else "DS"
                    if mod == 0:
                        disp = r.u32() if sib_disp32 else 0
                    else:
                        disp = sext(r.u8(), 8) if mod == 1 else r.u32()
                    offset = (base_val + index_val * scale + disp) & MASK32
            seg = seg_override or default_seg
            ea = (self._seg_base(seg) + offset) & MASK32
            return {"is_mem": True, "regfield": reg, "width": width, "offset": offset, "ea": ea, "seg": seg}

        def no_rep() -> None:
            if rep is not None:
                raise UD("REP prefix on non-string instruction")

        # ---- simple / control ------------------------------------------------
        if op == 0x90:
            no_rep()
            return finish("NOP")
        if op == 0xF4:
            no_rep()
            return finish("HLT")

        # ---- MOV -------------------------------------------------------------
        if 0xB0 <= op <= 0xB7:
            no_rep()
            return finish("MOV", kind="mov_r_imm", width=8, reg=op - 0xB0, imm=r.u8())
        if 0xB8 <= op <= 0xBF:
            no_rep()
            return finish("MOV", kind="mov_r_imm", width=opw, reg=op - 0xB8, imm=(r.u32() if p66 else r.u16()))
        if op in (0xA0, 0xA1, 0xA2, 0xA3):
            # MOV moffs forms: the literal displacement width follows address
            # size (16 by default in this real-mode model, 32 with 0x67),
            # while operand width follows 0x66. Byte forms A0/A2 ignore 0x66
            # for their operand but still use it only as an operand prefix.
            # Default segment is DS; an explicit segment prefix overrides it.
            no_rep()
            width = 8 if op in (0xA0, 0xA2) else opw
            offset = r.u32() if addr32 else r.u16()
            seg = seg_override or "DS"
            ea = (self._seg_base(seg) + offset) & MASK32
            rm = {"is_mem": True, "regfield": 0, "width": width,
                  "offset": offset, "ea": ea, "seg": seg}
            kind = "mov_moffs_to_reg" if op in (0xA0, 0xA1) else "mov_reg_to_moffs"
            return finish("MOV", kind=kind, width=width, rm=rm)
        if op in (0x88, 0x89, 0x8A, 0x8B):
            no_rep()
            width = 8 if op in (0x88, 0x8A) else opw
            rm = modrm(width)
            return finish("MOV", kind="mov_to_rm" if op in (0x88, 0x89) else "mov_to_reg", width=width, rm=rm, reg=rm["regfield"])
        if op in (0xC6, 0xC7):
            no_rep()
            width = 8 if op == 0xC6 else opw
            rm = modrm(width)
            if rm["regfield"] != 0:
                raise UD("C6/C7 /digit != 0")
            imm = r.u8() if width == 8 else (r.u32() if width == 32 else r.u16())
            return finish("MOV", kind="mov_rm_imm", width=width, rm=rm, imm=imm)

        # ---- XCHG ------------------------------------------------------------
        if 0x91 <= op <= 0x97:
            no_rep()
            return finish("XCHG", kind="xchg_acc", width=opw, reg=op - 0x90)
        if op in (0x86, 0x87):
            no_rep()
            width = 8 if op == 0x86 else opw
            rm = modrm(width)
            return finish("XCHG", kind="xchg_rm", width=width, rm=rm, reg=rm["regfield"])
        if op == 0x8D:
            no_rep()
            rm = modrm(opw)
            if not rm["is_mem"]:
                raise UD("LEA requires memory operand")
            return finish("LEA", kind="lea", width=opw, reg=rm["regfield"], rm=rm)

        # ---- LEA / ALU -------------------------------------------------------
        # 0x00..0x3F ALU forms: low 0..5 are valid, low 6/7 are the legacy
        # segment push/pop and BCD opcodes (not part of this core). The old
        # mask tested bit 2, which wrongly excluded 0x04/0x05,... the
        # accumulator-immediate forms (e.g. CMP AL,imm8 = 0x3C).
        if (op & 0xC0) == 0 and (op & 7) <= 5:
            no_rep()
            low = op & 7
            name = m1_ref.ALU_BASES[op & 0xF8]
            if low in (0, 1):
                width = 8 if low == 0 else opw
                rm = modrm(width)
                return finish(name.upper(), kind="alu_rm_reg", width=width, rm=rm, reg=rm["regfield"])
            if low in (2, 3):
                width = 8 if low == 2 else opw
                rm = modrm(width)
                return finish(name.upper(), kind="alu_reg_rm", width=width, rm=rm, reg=rm["regfield"])
            width = 8 if low == 4 else opw
            imm = r.u8() if width == 8 else (r.u32() if width == 32 else r.u16())
            return finish(name.upper(), kind="alu_acc_imm", width=width, reg=0, imm=imm)
        if op in (0x80, 0x81, 0x83):
            no_rep()
            width = 8 if op == 0x80 else opw
            rm = modrm(width)
            sub = rm["regfield"]
            if op == 0x80:
                imm = r.u8()
            elif op == 0x81:
                imm = r.u32() if width == 32 else r.u16()
            else:
                imm = sext(r.u8(), 8) & ((1 << width) - 1)
            return finish(m1_ref.GROUP1_OPS[sub].upper(), kind="alu_rm_imm", width=width, rm=rm, imm=imm, aluop=sub)
        if op in (0x84, 0x85):
            no_rep()
            width = 8 if op == 0x84 else opw
            rm = modrm(width)
            return finish("TEST", kind="test_rm_reg", width=width, rm=rm, reg=rm["regfield"])
        if op in (0xA8, 0xA9):
            no_rep()
            width = 8 if op == 0xA8 else opw
            imm = r.u8() if width == 8 else (r.u32() if width == 32 else r.u16())
            return finish("TEST", kind="test_acc_imm", width=width, imm=imm)
        if op in (0xFE, 0xFF):
            no_rep()
            width = 8 if op == 0xFE else opw
            rm = modrm(width)
            sub = rm["regfield"]
            if sub == 0:
                return finish("INC", kind="unary", width=width, rm=rm)
            if sub == 1:
                return finish("DEC", kind="unary", width=width, rm=rm)
            if op == 0xFF and sub == 2:
                return finish("CALL", kind="call_rm", width=width, rm=rm)
            if op == 0xFF and sub == 4:
                return finish("JMP", kind="jmp_rm", width=width, rm=rm)
            raise UD("FE/FF /digit not in this slice")
        if op == 0xC8:
            no_rep()
            alloc = r.u16()
            nesting = r.u8()
            return finish("ENTER", kind="enter", width=opw, alloc=alloc, nesting=nesting)
        if op == 0xC9:
            no_rep()
            return finish("LEAVE", kind="leave", width=opw)
        if 0x40 <= op <= 0x47 or 0x48 <= op <= 0x4F:
            no_rep()
            mnem = "INC" if op < 0x48 else "DEC"
            reg = op - (0x40 if op < 0x48 else 0x48)
            return finish(mnem, kind="reg_unary", width=opw, reg=reg)

        # ---- shifts / rotates ------------------------------------------------
        if op in (0xC0, 0xC1, 0xD0, 0xD1, 0xD2, 0xD3):
            no_rep()
            width = 8 if op in (0xC0, 0xD0, 0xD2) else opw
            rm = modrm(width)
            sub = rm["regfield"]
            names = ("ROL", "ROR", "RCL", "RCR", "SHL", "SHR", "SAL", "SAR")
            if op in (0xC0, 0xC1):
                count = r.u8()
            elif op in (0xD0, 0xD1):
                count = 1
            else:
                count = "CL"
            return finish(names[sub], kind="shift", width=width, rm=rm, count=count)

        # ---- F6/F7 group -----------------------------------------------------
        if op in (0xF6, 0xF7):
            no_rep()
            width = 8 if op == 0xF6 else opw
            rm = modrm(width)
            sub = rm["regfield"]
            if sub in (0, 1):
                imm = r.u8() if width == 8 else (r.u32() if width == 32 else r.u16())
                return finish("TEST", kind="test_rm_imm", width=width, rm=rm, imm=imm)
            names = {2: "NOT", 3: "NEG", 4: "MUL", 5: "IMUL", 6: "DIV", 7: "IDIV"}
            return finish(names[sub], kind=("unary" if sub in (2, 3) else "muldiv"), width=width, rm=rm)

        # ---- IMUL two/three operands ----------------------------------------
        if op in (0x69, 0x6B):
            no_rep()
            rm = modrm(opw)
            if op == 0x6B:
                imm = sext(r.u8(), 8) & ((1 << opw) - 1)
            else:
                imm = r.u32() if opw == 32 else r.u16()
            return finish("IMUL", kind="imul_rm_imm", width=opw, rm=rm, reg=rm["regfield"], imm=imm)

        # ---- control transfers ----------------------------------------------
        if op == 0xEB:
            no_rep()
            return finish("JMP", kind="jmp_rel", rel=sext(r.u8(), 8), relbits=8)
        if op == 0xE9:
            no_rep()
            rel = sext(r.u32(), 32) if p66 else sext(r.u16(), 16)
            return finish("JMP", kind="jmp_rel", rel=rel, relbits=opw)
        if 0x70 <= op <= 0x7F:
            no_rep()
            return finish("Jcc", kind="jcc_rel", cond=op & 0xF, rel=sext(r.u8(), 8), relbits=8)
        if op == 0x0F:
            op2 = r.u8()
            if 0x40 <= op2 <= 0x4F:
                no_rep()
                rm = modrm(opw)
                return finish("CMOVcc", kind="cmov", cond=op2 & 0xF, width=opw, rm=rm, reg=rm["regfield"])
            if op2 == 0x1F:
                no_rep()
                rm = modrm(opw)
                if rm["regfield"] != 0:
                    raise UD("0F 1F requires /0")
                return finish("NOP_MULTI", kind="multi_nop", width=opw, rm=rm)
            if 0x80 <= op2 <= 0x8F:
                no_rep()
                rel = sext(r.u32(), 32) if p66 else sext(r.u16(), 16)
                return finish("Jcc", kind="jcc_rel", cond=op2 & 0xF, rel=rel, relbits=opw)
            if op2 in (0xAF, 0xB6, 0xB7, 0xBE, 0xBF, 0xBC, 0xBD):
                no_rep()
                if op2 == 0xAF:
                    rm = modrm(opw)
                    return finish("IMUL", kind="imul_rm", width=opw, rm=rm, reg=rm["regfield"])
                if op2 in (0xB6, 0xB7):
                    srcw = 8 if op2 == 0xB6 else 16
                    rm = modrm(srcw)
                    return finish("MOVZX", kind="movx", width=opw, srcwidth=srcw, rm=rm, reg=rm["regfield"])
                if op2 in (0xBE, 0xBF):
                    srcw = 8 if op2 == 0xBE else 16
                    rm = modrm(srcw)
                    return finish("MOVSX", kind="movx", width=opw, srcwidth=srcw, rm=rm, reg=rm["regfield"])
                rm = modrm(opw)
                return finish("BSF" if op2 == 0xBC else "BSR", kind="bitscan", width=opw, rm=rm, reg=rm["regfield"])
            if op2 in (0xA4, 0xA5, 0xAC, 0xAD):
                no_rep()
                # 0F A4/AC/AD still honor the 66 operand-size prefix: without
                # 66 they are the 16-bit form, with 66 the 32-bit form.
                width = opw
                rm = modrm(width)
                count = r.u8() if op2 in (0xA4, 0xAC) else "CL"
                return finish("SHLD" if op2 in (0xA4, 0xA5) else "SHRD", kind="dshift", width=width, rm=rm, reg=rm["regfield"], count=count)
            if 0xC8 <= op2 <= 0xCF:
                no_rep()
                if not p66:
                    raise UD("BSWAP requires 32-bit operand size")
                return finish("BSWAP", kind="bswap", width=32, reg=op2 - 0xC8)
            if 0x90 <= op2 <= 0x9F:
                no_rep()
                rm = modrm(8)
                return finish("SETcc", kind="setcc", width=8, rm=rm, cond=op2 & 0xF)
            if op2 in (0xBA, 0xA3, 0xAB, 0xB3, 0xBB):
                no_rep()
                rm = modrm(opw)
                sub = rm["regfield"]
                if op2 == 0xBA:
                    if sub not in (4, 5, 6, 7):
                        raise UD("0F BA /digit not BT family")
                    imm = r.u8()
                    return finish({4: "BT", 5: "BTS", 6: "BTR", 7: "BTC"}[sub], kind="bit_imm", width=opw, rm=rm, imm=imm, sub=sub)
                names = {0xA3: "BT", 0xAB: "BTS", 0xB3: "BTR", 0xBB: "BTC"}
                return finish(names[op2], kind="bit_reg", width=opw, rm=rm, reg=rm["regfield"], sub={0xA3: 4, 0xAB: 5, 0xB3: 6, 0xBB: 7}[op2])
            raise UD(f"0F {op2:02X} not implemented")
        if op == 0xE8:
            no_rep()
            rel = sext(r.u32(), 32) if p66 else sext(r.u16(), 16)
            return finish("CALL", kind="call_rel", rel=rel, relbits=opw)
        if op in (0xC2, 0xC3):
            no_rep()
            return finish("RET", kind="ret", imm=(r.u16() if op == 0xC2 else 0), width=opw)
        if op in (0xE0, 0xE1, 0xE2):
            no_rep()
            return finish({0xE0: "LOOPNE", 0xE1: "LOOPE", 0xE2: "LOOP"}[op], kind="loop", rel=sext(r.u8(), 8), cond=op)
        if op == 0xE3:
            no_rep()
            return finish("JECXZ" if addr32 else "JCXZ", kind="jcxz", rel=sext(r.u8(), 8))

        # ---- 98/99, PUSH/POP ------------------------------------------------
        if op == 0x98:
            no_rep()
            return finish("CBW" if opw == 16 else "CWDE", kind="cbw", width=opw)
        if op == 0x99:
            no_rep()
            return finish("CWD" if opw == 16 else "CDQ", kind="cwd", width=opw)
        if 0x50 <= op <= 0x57:
            no_rep()
            return finish("PUSH", kind="push_reg", width=opw, reg=op - 0x50)
        if 0x58 <= op <= 0x5F:
            no_rep()
            return finish("POP", kind="pop_reg", width=opw, reg=op - 0x58)
        if op == 0x68:
            no_rep()
            return finish("PUSH", kind="push_imm", width=opw, imm=(r.u32() if p66 else r.u16()))
        if op == 0x6A:
            no_rep()
            return finish("PUSH", kind="push_imm", width=opw, imm=sext(r.u8(), 8) & ((1 << opw) - 1))
        if op in (0x60, 0x61):
            no_rep()
            return finish("PUSHA" if op == 0x60 else "POPA", kind="pusha", width=opw)
        if op == 0x9C:
            no_rep()
            return finish("PUSHF", kind="pushf", width=opw)
        if op == 0x9D:
            no_rep()
            return finish("POPF", kind="popf", width=opw)

        # ---- flag / accumulator byte ops ------------------------------------
        simple_flags = {0xF5: ("CMC", "cmc"), 0xF8: ("CLC", "clc"), 0xF9: ("STC", "stc"),
                        0xFC: ("CLD", "cld"), 0xFD: ("STD", "std"), 0xFA: ("CLI", "cli"),
                        0xFB: ("STI", "sti"), 0x9E: ("SAHF", "sahf"), 0x9F: ("LAHF", "lahf")}
        if op in simple_flags:
            no_rep()
            return finish(simple_flags[op][0], kind=simple_flags[op][1])

        # ---- port I/O (IN/OUT accumulator forms; no INS/OUTS) ---------------
        if op in (0xE4, 0xE5, 0xE6, 0xE7, 0xEC, 0xED, 0xEE, 0xEF):
            no_rep()
            is_in = op in (0xE4, 0xE5, 0xEC, 0xED)
            width = 8 if op in (0xE4, 0xE6, 0xEC, 0xEE) else opw
            use_dx = op in (0xEC, 0xED, 0xEE, 0xEF)
            port_imm = None if use_dx else r.u8()
            return finish("IN" if is_in else "OUT", kind=("io_in" if is_in else "io_out"),
                          width=width, use_dx=use_dx, port_imm=port_imm)

        # ---- string instructions -------------------------------------------
        if op in (0xA4, 0xA5, 0xA6, 0xA7, 0xAA, 0xAB, 0xAC, 0xAD, 0xAE, 0xAF):
            width = 8 if op in (0xA4, 0xA6, 0xAA, 0xAC, 0xAE) else opw
            kinds = {0xA4: "MOVS", 0xA5: "MOVS", 0xA6: "CMPS", 0xA7: "CMPS", 0xAA: "STOS", 0xAB: "STOS",
                     0xAC: "LODS", 0xAD: "LODS", 0xAE: "SCAS", 0xAF: "SCAS"}
            return finish(kinds[op], kind="string", width=width, rep=rep, addr32=addr32, seg=seg_override or "DS")
        raise UD(f"unsupported opcode 0x{op:02X}")

    # ---------------------------------------------------------------- helpers
    def _read_rm_m2(self, rm: dict[str, Any]) -> int:
        return self.read_mem(rm["ea"], rm["width"] // 8) if rm["is_mem"] else self._read_reg(rm["reg"], rm["width"])

    def _write_rm_m2(self, rm: dict[str, Any], value: int) -> None:
        if rm["is_mem"]:
            self.write_mem(rm["ea"], rm["width"] // 8, value)
        else:
            self._write_reg(rm["reg"], rm["width"], value)

    def _push(self, width: int, value: int) -> None:
        nbytes = width // 8
        if width == 32:
            esp = (self.regs[4] - 4) & MASK32
            self.write_mem((self.ss_base + esp) & MASK32, 4, value)
            self.regs[4] = esp
        else:
            sp = (self.regs[4] - 2) & 0xFFFF
            self.write_mem((self.ss_base + sp) & MASK32, 2, value)
            self.regs[4] = (self.regs[4] & 0xFFFF0000) | sp

    def _pop(self, width: int) -> int:
        if width == 32:
            esp = self.regs[4]
            value = self.read_mem((self.ss_base + esp) & MASK32, 4)
            self.regs[4] = (esp + 4) & MASK32
            return value
        sp = self.regs[4] & 0xFFFF
        value = self.read_mem((self.ss_base + sp) & MASK32, 2)
        self.regs[4] = (self.regs[4] & 0xFFFF0000) | ((sp + 2) & 0xFFFF)
        return value

    def _alu(self, name: str, a: int, b: int, width: int) -> int:
        mask = (1 << width) - 1
        a &= mask
        b &= mask
        prev = self._flags()
        low = name.lower()
        if low == "add":
            r, f = xf.add(a, b, width)
        elif low == "adc":
            r, f = xf.adc(a, b, prev.cf, width)
        elif low == "sub":
            r, f = xf.sub(a, b, width)
        elif low == "sbb":
            r, f = xf.sbb(a, b, prev.cf, width)
        elif low == "cmp":
            r, f = a & mask, xf.cmp(a, b, width)
        elif low == "and":
            r, f = xf.and_(a, b, width)
        elif low == "or":
            r, f = xf.or_(a, b, width)
        elif low == "xor":
            r, f = xf.xor(a, b, width)
        elif low == "test":
            r, f = a & b & mask, xf.test(a, b, width)
        elif low == "inc":
            r, f = xf.inc(a, prev.cf, width)
        elif low == "dec":
            r, f = xf.dec(a, prev.cf, width)
        elif low == "neg":
            r, f = xf.neg(a, width)
        else:
            raise ValueError(name)
        bits = (f.cf << 0) | (f.pf << 2) | (f.af << 4) | (f.zf << 6) | (f.sf << 7) | (f.of << 11)
        if low in ("and", "or", "xor", "test"):
            wm = xf.LOGICAL_DEFINED
        elif low in ("inc", "dec"):
            wm = xf.INC_DEC_DEFINED
        else:
            wm = xf.ARITH_DEFINED
        self._merge_status(bits, wm)
        return r & mask

    # -------------------------------------------------------------- execution
    def _execute(self, ins: dict[str, Any]) -> dict[str, Any] | None:
        self.last_eflags_mask = MASK32
        mn = ins["mnemonic"]
        kind = ins.get("kind")
        width = ins.get("width", 32)
        raw = ins["raw"]
        next_ip = (self.eip + len(raw)) & MASK32
        mask = (1 << width) - 1

        if mn == "NOP":
            self.eip = next_ip
            return None
        if mn == "HLT":
            self.eip = next_ip
            self.halted = True
            return None
        if mn == "NOP_MULTI":
            self.eip = next_ip
            return None
        if mn == "CMOVcc":
            src = self._read_rm_m2(ins["rm"])
            if self._condition(ins["cond"]):
                self._write_reg(ins["reg"], width, src)
            self.eip = next_ip
            return None
        if mn == "LEAVE":
            old_ebp = self.regs[5]
            off = old_ebp if width == 32 else (old_ebp & 0xFFFF)
            val = self.read_mem((self.ss_base + off) & MASK32, width // 8)
            self._write_reg(5, width, val)
            self._write_reg(4, width, (old_ebp + width // 8) & ((1 << width) - 1))
            self.eip = next_ip
            return None
        if mn == "ENTER":
            alloc = ins["alloc"]
            level = ins["nesting"] & 0x1F
            nb = width // 8
            orig_ebp = self.regs[5]
            self._push(width, orig_ebp)
            frame = self.regs[4]
            if level > 0:
                if level > 1:
                    wide = width == 32
                    ptr = ((orig_ebp - nb) & MASK32) if wide else ((orig_ebp & 0xFFFF0000) | ((orig_ebp - nb) & 0xFFFF))
                    for i in range(level - 1):
                        off = ptr if wide else (ptr & 0xFFFF)
                        val = self.read_mem((self.ss_base + off) & MASK32, nb)
                        self._push(width, val)
                        if i + 1 < level - 1:
                            ptr = ((ptr - nb) & MASK32) if wide else ((ptr & 0xFFFF0000) | ((ptr - nb) & 0xFFFF))
                self._push(width, frame)
            self._write_reg(5, width, frame)
            self._write_reg(4, width, (self.regs[4] - alloc) & ((1 << width) - 1))
            self.eip = next_ip
            return None
        if mn in ("IN", "OUT"):
            port = (self.regs[2] & 0xFFFF) if ins["use_dx"] else ins["port_imm"]
            size_code = {8: 0, 16: 1, 32: 2}[width]
            nbytes = width // 8
            if mn == "IN":
                raw_value = IO_FIXED_READ.get(port, self.io_scratch.get(port, 0xEEEEEEEE))
                # Slave returns a right-justified response for the requested size.
                value = raw_value & mask
                self.io_trace.append({"seq": len(self.io_trace), "op": "in", "addr": m1_ref._hex(port),
                                      "size": size_code, "rdata": m1_ref._hex(value)})
                self._write_reg(0, width, value)
            else:
                value = self._read_reg(0, width) & mask
                self.io_trace.append({"seq": len(self.io_trace), "op": "out", "addr": m1_ref._hex(port),
                                      "size": size_code, "wdata": m1_ref._hex(value)})
                if port in self.io_scratch:
                    latch = self.io_scratch[port]
                    for i in range(nbytes):
                        latch = (latch & ~(0xFF << (8 * i))) | (((value >> (8 * i)) & 0xFF) << (8 * i))
                    self.io_scratch[port] = latch & MASK32
            self.eip = next_ip
            return None
        if mn == "MOV":
            if kind == "mov_r_imm":
                self._write_reg(ins["reg"], width, ins["imm"])
            elif kind == "mov_to_rm":
                self._write_rm_m2(ins["rm"], self._read_reg(ins["reg"], width))
            elif kind == "mov_to_reg":
                self._write_reg(ins["reg"], width, self._read_rm_m2(ins["rm"]))
            elif kind == "mov_rm_imm":
                self._write_rm_m2(ins["rm"], ins["imm"])
            elif kind == "mov_moffs_to_reg":
                # A0/A1 always target the accumulator: AL or AX/EAX.
                self._write_reg(0, width, self._read_rm_m2(ins["rm"]))
            elif kind == "mov_reg_to_moffs":
                # A2/A3 always read AL or AX/EAX and write only that lane.
                self._write_rm_m2(ins["rm"], self._read_reg(0, width))
            self.eip = next_ip
            return None
        if mn.lower() in m1_ref.ALU_BASES.values() or mn in ("INC", "DEC"):
            lower = mn.lower()
            if kind == "alu_rm_reg":
                r = self._read_rm_m2(ins["rm"])
                v = self._read_reg(ins["reg"], width)
                res = self._alu(lower, r, v, width)
                if lower != "cmp":
                    self._write_rm_m2(ins["rm"], res)
            elif kind == "alu_reg_rm":
                a = self._read_reg(ins["reg"], width)
                b = self._read_rm_m2(ins["rm"])
                res = self._alu(lower, a, b, width)
                if lower != "cmp":
                    self._write_reg(ins["reg"], width, res)
            elif kind in ("alu_acc_imm", "alu_rm_imm"):
                rm = ins.get("rm") or {"is_mem": False, "reg": 0, "width": width}
                a = self._read_rm_m2(rm)
                res = self._alu(lower, a, ins["imm"], width)
                if lower != "cmp":
                    self._write_rm_m2(rm, res)
            elif kind == "unary":
                a = self._read_rm_m2(ins["rm"])
                res = self._alu(lower, a, 0 if lower == "inc" else 1, width)
                self._write_rm_m2(ins["rm"], res)
            elif kind == "reg_unary":
                a = self._read_reg(ins["reg"], width)
                res = self._alu(lower, a, 0 if lower == "inc" else 1, width)
                self._write_reg(ins["reg"], width, res)
            else:
                raise UD("internal ALU form")
            self.eip = next_ip
            return None
        if mn == "TEST":
            if kind == "test_rm_reg":
                self._alu("test", self._read_rm_m2(ins["rm"]), self._read_reg(ins["reg"], width), width)
            elif kind == "test_rm_imm":
                self._alu("test", self._read_rm_m2(ins["rm"]), ins["imm"], width)
            elif kind == "test_acc_imm":
                self._alu("test", self._read_reg(0, width), ins["imm"], width)
            self.eip = next_ip
            return None
        if mn == "LEA":
            self._write_reg(ins["reg"], width, ins["rm"]["offset"])
            self.eip = next_ip
            return None
        if mn == "XCHG":
            if kind == "xchg_acc":
                a = self._read_reg(0, width)
                b = self._read_reg(ins["reg"], width)
                self._write_reg(0, width, b)
                self._write_reg(ins["reg"], width, a)
            else:
                a = self._read_rm_m2(ins["rm"])
                b = self._read_reg(ins["reg"], width)
                self._write_rm_m2(ins["rm"], b)
                self._write_reg(ins["reg"], width, a)
            self.eip = next_ip
            return None
        if mn == "MOVZX" or mn == "MOVSX":
            src = self._read_rm_m2(ins["rm"])
            if mn == "MOVZX":
                dest = src & ((1 << ins["srcwidth"]) - 1)
            else:
                dest = sext(src & ((1 << ins["srcwidth"]) - 1), ins["srcwidth"]) & mask
            self._write_reg(ins["reg"], width, dest)
            self.eip = next_ip
            return None
        if mn == "BSWAP":
            v = self.regs[ins["reg"]] & MASK32
            self.regs[ins["reg"]] = int.from_bytes(v.to_bytes(4, "little"), "big")
            self.eip = next_ip
            return None
        if mn in ("ROL", "ROR", "RCL", "RCR", "SHL", "SHR", "SAL", "SAR"):
            val = self._read_rm_m2(ins["rm"])
            count = (self.regs[1] & 0xFF) if ins["count"] == "CL" else int(ins["count"])
            old_cf = self.eflags & 1
            result, bits, defined = shift_result(mn, val, count, width, old_cf)
            if count & 0x1F:
                self._write_rm_m2(ins["rm"], result)
                if mn in ("ROL", "ROR", "RCL", "RCR"):
                    self._merge_status(bits, defined & (CF_B | OF_B))
                    self.last_eflags_mask = MASK32 & ~(STATUS_BITS & ~defined)
                else:
                    self._merge_status(bits, defined)
                    # Implementation contract (agreed with RTL owner): SHL/SHR/SAR
                    # clear AF deterministically.  Pin AF=0 in machine state too,
                    # so later flag-preserving instructions do not compare a stale
                    # architecturally-undefined AF value.
                    self.eflags &= ~AF_B
                    # OF is defined only when the masked count is one.  For
                    # count > 1 it is architecturally undefined; do not compare
                    # it at this commit.  AF is pinned by core contract above.
                    self.last_eflags_mask = MASK32 & ~(STATUS_BITS & ~(defined | AF_B))
            self.eip = next_ip
            return None
        if mn in ("SHLD", "SHRD"):
            dest = self._read_rm_m2(ins["rm"])
            src = self._read_reg(ins["reg"], width)
            count = (self.regs[1] & 0xFF) if ins["count"] == "CL" else int(ins["count"])
            raw_count = count
            if raw_count & 0x1F:
                result, bits, defined = double_shift(mn, dest, src, count, width)
                self._write_rm_m2(ins["rm"], result)
                self._merge_status(bits, defined)
                self.last_eflags_mask = MASK32 & ~(STATUS_BITS & ~defined)
            self.eip = next_ip
            return None
        if mn == "MUL" or mn == "IMUL":
            src = self._read_rm_m2(ins["rm"])
            if mn == "MUL":
                acc = self._read_reg(0, width)
                product = (acc & mask) * (src & mask)
                low = product & mask
                if width == 8:
                    self._write_reg(0, 16, product & 0xFFFF)
                    overflow = product > 0xFF
                elif width == 16:
                    self._write_reg(0, 16, low)
                    self._write_reg(2, 16, (product >> 16) & 0xFFFF)
                    overflow = product > 0xFFFF
                else:
                    self._write_reg(0, 32, low)
                    self._write_reg(2, 32, (product >> 32) & MASK32)
                    overflow = product > MASK32
            else:
                if kind == "imul_rm":
                    src = self._read_rm_m2(ins["rm"])
                    product = sext(src & mask, width) * sext(self._read_reg(ins["reg"], width), width)
                    low = product & mask
                    overflow = product != sext(low, width)
                    self._write_reg(ins["reg"], width, low)
                elif kind == "imul_rm_imm":
                    src = self._read_rm_m2(ins["rm"])
                    product = sext(src & mask, width) * sext(ins["imm"] & mask, width)
                    low = product & mask
                    overflow = product != sext(low, width)
                    self._write_reg(ins["reg"], width, low)
                else:  # one-operand F7 /5, F6 /5
                    acc = self._read_reg(0, width)
                    product = sext(acc & mask, width) * sext(src & mask, width)
                    low = product & mask
                    full = product & ((1 << (2 * width)) - 1)
                    overflow = full != (sext(low, width) & ((1 << (2 * width)) - 1))
                    if width == 8:
                        self._write_reg(0, 16, full)
                    elif width == 16:
                        self._write_reg(0, 16, low)
                        self._write_reg(2, 16, (full >> 16) & 0xFFFF)
                    else:
                        self._write_reg(0, 32, low)
                        self._write_reg(2, 32, (full >> 32) & MASK32)
            bits = (OF_B if overflow else 0) | (CF_B if overflow else 0)
            self._merge_status(bits, CF_B | OF_B)
            self.last_eflags_mask = MASK32 & ~(STATUS_BITS & ~(CF_B | OF_B))
            self.eip = next_ip
            return None
        if mn in ("DIV", "IDIV"):
            divisor = self._read_rm_m2(ins["rm"])
            if width == 8:
                dividend = self._read_reg(0, 16)
                dof, dofm = sext(dividend, 16), -32768 <= sext(dividend, 16) <= 32767
                sdiv, smask = sext(divisor & 0xFF, 8), (-128, 127)
            elif width == 16:
                dividend = (self._read_reg(2, 16) << 16) | self._read_reg(0, 16)
                dof, dofm = sext(dividend, 32), -0x80000000 <= sext(dividend, 32) <= 0x7FFFFFFF
                sdiv, smask = sext(divisor & 0xFFFF, 16), (-32768, 32767)
            else:
                dividend = (self._read_reg(2, 32) << 32) | self._read_reg(0, 32)
                dof, dofm = sext(dividend, 64), -(1 << 63) <= sext(dividend, 64) <= (1 << 63) - 1
                sdiv, smask = sext(divisor & MASK32, 32), (-(1 << 31), (1 << 31) - 1)
            if divisor == 0:
                raise DE("divide error: divisor is zero")
            if mn == "DIV":
                q, rem = divmod(dividend, divisor)
                qmax = mask
            else:
                q, rem = sdiv_trunc(dof, sdiv)
                qmax = None
            if mn == "DIV":
                overflow = q > qmax
            else:
                overflow = not (smask[0] <= q <= smask[1])
            if overflow:
                raise DE("divide error: quotient overflow")
            if width == 8:
                self._write_reg(0, 16, ((rem & 0xFF) << 8) | (q & 0xFF))
            elif width == 16:
                self._write_reg(0, 16, q & 0xFFFF)
                self._write_reg(2, 16, rem & 0xFFFF)
            else:
                self._write_reg(0, 32, q & MASK32)
                self._write_reg(2, 32, rem & MASK32)
            self.last_eflags_mask = MASK32 & ~STATUS_BITS
            self.eip = next_ip
            return None
        if mn in ("NOT", "NEG"):
            val = self._read_rm_m2(ins["rm"])
            if mn == "NOT":
                self._write_rm_m2(ins["rm"], (~val) & mask)
            else:
                res = self._alu("neg", val, 0, width)
                self._write_rm_m2(ins["rm"], res)
            self.eip = next_ip
            return None
        if mn in ("CBW", "CWDE", "CWD", "CDQ"):
            if mn == "CBW":
                self._write_reg(0, 16, sext(self._read_reg(0, 8), 8) & 0xFFFF)
            elif mn == "CWDE":
                self._write_reg(0, 32, sext(self._read_reg(0, 16), 16) & MASK32)
            elif mn == "CWD":
                self._write_reg(2, 16, 0xFFFF if (self._read_reg(0, 16) & 0x8000) else 0)
            else:
                self._write_reg(2, 32, MASK32 if (self._read_reg(0, 32) & 0x80000000) else 0)
            self.eip = next_ip
            return None
        if mn == "JMP":
            if kind == "jmp_rm":
                self.eip = self._read_rm_m2(ins["rm"]) & mask
            else:
                self.eip = (next_ip + ins["rel"]) & MASK32
            return None
        if mn == "Jcc":
            self.eip = (next_ip + ins["rel"]) & MASK32 if self._condition(ins["cond"]) else next_ip
            return None
        if mn == "CALL":
            if kind == "call_rm":
                target = self._read_rm_m2(ins["rm"]) & mask
                self._push(width, next_ip)
                self.eip = target
            else:
                self._push(width, next_ip)
                self.eip = (next_ip + ins["rel"]) & MASK32
            return None
        if mn == "RET":
            self.eip = self._pop(width)
            if ins["imm"]:
                self._adjust_sp(width, ins["imm"])
            return None
        if mn in ("LOOP", "LOOPE", "LOOPNE", "JCXZ", "JECXZ"):
            addr32 = bool(ins.get("p67"))
            if mn == "JCXZ":
                take = (self.regs[1] & 0xFFFF) == 0
            elif mn == "JECXZ":
                take = self.regs[1] == 0
            else:
                c = (self.regs[1] - 1) & (MASK32 if addr32 else 0xFFFF)
                if addr32:
                    self.regs[1] = c
                else:
                    self.regs[1] = (self.regs[1] & 0xFFFF0000) | c
                take = c != 0
                if mn == "LOOPE":
                    take = take and bool(self.eflags & ZF_B)
                elif mn == "LOOPNE":
                    take = take and not bool(self.eflags & ZF_B)
            self.eip = (next_ip + ins["rel"]) & MASK32 if take else next_ip
            return None
        if mn == "PUSH":
            self._push(width, self._read_reg(ins["reg"], width) if kind == "push_reg" else ins["imm"])
            self.eip = next_ip
            return None
        if mn == "POP":
            self._write_reg(ins["reg"], width, self._pop(width))
            self.eip = next_ip
            return None
        if mn in ("PUSHA", "POPA"):
            self._pusha(width, mn == "PUSHA")
            self.eip = next_ip
            return None
        if mn == "PUSHF":
            self._push(width, self.eflags & (MASK32 if width == 32 else 0xFFFF))
            self.eip = next_ip
            return None
        if mn == "POPF":
            value = self._pop(width)
            changable = CF_B | PF_B | AF_B | ZF_B | SF_B | TF_B | IF_B | DF_B | OF_B | 0x40000 | 0x200000 | 0x400000
            keep = self.eflags & ~changable
            self.eflags = (keep | (value & changable) | 2) & MASK32
            self.eip = next_ip
            return None
        if mn in ("CMC", "CLC", "STC", "CLD", "STD", "CLI", "STI", "SAHF", "LAHF"):
            e = self.eflags
            if mn == "CMC":
                e ^= CF_B
            elif mn == "CLC":
                e &= ~CF_B
            elif mn == "STC":
                e |= CF_B
            elif mn == "CLD":
                e &= ~DF_B
            elif mn == "STD":
                e |= DF_B
            elif mn == "CLI":
                e &= ~IF_B
            elif mn == "STI":
                e |= IF_B
            elif mn == "SAHF":
                e = (e & ~0xFF) | ((self._read_reg(4, 8) & 0xD5) | 0x02) & 0xFF
            elif mn == "LAHF":
                # Intel SDM LAHF: AH := SF:ZF:0:AF:0:PF:1:CF.  Register
                # index 4 at width 8 is AH in this model's encoding.
                self._write_reg(4, 8, (e & 0xD5) | 0x02)
            self.eflags = e & MASK32
            self.eip = next_ip
            return None
        if mn == "SETcc":
            self._write_rm_m2(ins["rm"], 1 if self._condition(ins["cond"]) else 0)
            self.eip = next_ip
            return None
        if mn in ("BSF", "BSR"):
            src = self._read_rm_m2(ins["rm"]) & mask
            self.last_eflags_mask = MASK32 & ~(STATUS_BITS & ~ZF_B)
            if src == 0:
                self.eflags |= ZF_B
            else:
                self.eflags &= ~ZF_B
                bit = (src & -src).bit_length() - 1 if mn == "BSF" else src.bit_length() - 1
                self._write_reg(ins["reg"], width, bit)
            self.eip = next_ip
            return None
        if mn in ("BT", "BTS", "BTR", "BTC"):
            bit_index = (self.regs[ins["reg"]] if kind == "bit_reg" else ins["imm"])
            if ins["rm"]["is_mem"]:
                bit_width = 16 if ins["p66"] and False else width
                # Register form uses operand size; memory form uses signed bit offset
                # into a bit string (32-bit addressing in the tests).
                if kind == "bit_imm":
                    bit_index = sext(bit_index & 0xFF, 8)
                else:
                    bit_index = sext(bit_index & MASK32, 32) if width == 32 else sext(bit_index & 0xFFFF, 16)
                byte_off = bit_index >> 3
                bit_in_byte = bit_index & 7
                ea = (ins["rm"]["ea"] + byte_off) & MASK32
                cur = self.read_mem(ea, 1)
                old = (cur >> bit_in_byte) & 1
                if mn != "BT":
                    nb = cur & ~(1 << bit_in_byte) if mn in ("BTR", "BTC") else cur | (1 << bit_in_byte)
                    if mn == "BTC":
                        nb = cur ^ (1 << bit_in_byte)
                    self.write_mem(ea, 1, nb)
            else:
                bitno = bit_index % width
                old_val = self._read_rm_m2(ins["rm"])
                old = (old_val >> bitno) & 1
                if mn == "BTS":
                    self._write_rm_m2(ins["rm"], old_val | (1 << bitno))
                elif mn == "BTR":
                    self._write_rm_m2(ins["rm"], old_val & ~(1 << bitno))
                elif mn == "BTC":
                    self._write_rm_m2(ins["rm"], old_val ^ (1 << bitno))
            # BT-family copies the selected bit into CF (all other status bits
            # are left unchanged). Regression: 2026-12-18 the inverted branch
            # was caught by RTL on BT EAX,0 when EAX=5 (must set CF=1).
            if old:
                self.eflags |= CF_B
            else:
                self.eflags &= ~CF_B
            self.eip = next_ip
            return None
        if kind == "string":
            return self._exec_string(ins, next_ip)
        raise UD(f"execute: unhandled {mn}/{kind}")

    def _adjust_sp(self, width: int, amount: int) -> None:
        if width == 32:
            self.regs[4] = (self.regs[4] + amount) & MASK32
        else:
            self.regs[4] = (self.regs[4] & 0xFFFF0000) | ((self.regs[4] + amount) & 0xFFFF)

    def _pusha(self, width: int, is_push: bool) -> None:
        if is_push:
            orig = self.regs[4] & (MASK32 if width == 32 else 0xFFFF)
            vals = [self.regs[i] & (MASK32 if width == 32 else 0xFFFF) for i in (0, 1, 2, 3)]
            vals.append(orig)
            vals.extend(self.regs[i] & (MASK32 if width == 32 else 0xFFFF) for i in (5, 6, 7))
            for v in vals:
                self._push(width, v)
        else:
            vals = [self._pop(width) for _ in range(8)]
            # Pop order: EDI, ESI, EBP, (discard ESP slot), EBX, EDX, ECX, EAX.
            for reg, value in zip((7, 6, 5, 3, 2, 1, 0), (vals[0], vals[1], vals[2], vals[4], vals[5], vals[6], vals[7])):
                self._write_reg(reg, width, value)

    # string instructions, including per-iteration REP commits
    def _exec_string(self, ins: dict[str, Any], next_ip: int) -> dict[str, Any] | None:
        mn = ins["mnemonic"]
        width = ins["width"]
        nbytes = width // 8
        addr32 = ins["addr32"]
        rep = ins.get("rep")
        imask = MASK32 if width == 32 else ((1 << width) - 1)
        count_mask = MASK32 if addr32 else 0xFFFF
        delta = nbytes if not (self.eflags & DF_B) else -nbytes

        if rep is not None:
            count = self.regs[1] & count_mask
            if count == 0:
                # No iteration occurred: one completion commit, not a REP iteration.
                self.eip = next_ip
                return {"trace_eip": self.eip, "rep": 0, "iter_last": 0}
        else:
            count = 1

        # one iteration
        si = self.regs[6] & count_mask
        di = self.regs[7] & count_mask
        src_base = self._seg_base(ins.get("seg", "DS"))
        src_ea = (src_base + si) & MASK32
        dst_ea = (self.es_base + di) & MASK32
        if mn == "MOVS":
            val = self.read_mem(src_ea, nbytes)
            self.write_mem(dst_ea, nbytes, val)
        elif mn == "CMPS":
            a = self.read_mem(src_ea, nbytes)
            b = self.read_mem(dst_ea, nbytes)
            self._alu("cmp", a, b, width)
        elif mn == "STOS":
            val = self._read_reg(0, width) & imask
            self.write_mem(dst_ea, nbytes, val)
        elif mn == "LODS":
            val = self.read_mem(src_ea, nbytes)
            self._write_reg(0, width, val & imask)
        elif mn == "SCAS":
            a = self._read_reg(0, width) & imask
            b = self.read_mem(dst_ea, nbytes)
            self._alu("cmp", a, b, width)
        if mn in ("MOVS", "LODS", "CMPS"):
            new_si = (si + delta) & count_mask
            if addr32:
                self.regs[6] = new_si
            else:
                self.regs[6] = (self.regs[6] & 0xFFFF0000) | new_si
        if mn in ("MOVS", "STOS", "CMPS", "SCAS"):
            new_di = (di + delta) & count_mask
            if addr32:
                self.regs[7] = new_di
            else:
                self.regs[7] = (self.regs[7] & 0xFFFF0000) | new_di
        if rep is None:
            self.eip = next_ip
            return None
        count_after = (count - 1) & count_mask
        if addr32:
            self.regs[1] = count_after
        else:
            self.regs[1] = (self.regs[1] & 0xFFFF0000) | count_after
        finished = count_after == 0
        if mn == "CMPS" or mn == "SCAS":
            zf = bool(self.eflags & ZF_B)
            if rep == 0xF3:       # REPE/REPZ
                finished = finished or not zf
            elif rep == 0xF2:     # REPNE/REPNZ
                finished = finished or zf
        # F2/F3 on MOVS/STOS/LODS are both unconditional REP.
        self.eip = next_ip if finished else self.eip
        return {"trace_eip": next_ip if finished else self.eip, "rep": 1, "iter_last": 1 if finished else 0}

    # ------------------------------------------------------------------- step
    def step(self) -> dict[str, Any] | None:
        if self.halted:
            return None
        start_eip = self.eip
        seq = len(self.events)
        self.last_eflags_mask = MASK32
        try:
            ins = self._decode()
            meta = self._execute(ins) or {}
        except UD as exc:
            self.ud_count += 1
            self.halted = True
            event = {"seq": seq, "kind": "exc", "vector": 6, "error_code": 0, "has_error": False,
                     "saved_eip": start_eip, "reason": str(exc)}
            self.events.append(event)
            return event
        except DE as exc:
            self.halted = True
            event = {"seq": seq, "kind": "exc", "vector": 0, "error_code": 0, "has_error": False,
                     "saved_eip": start_eip, "reason": str(exc)}
            self.events.append(event)
            return event
        except m1_ref.MC as exc:
            self.mc_count += 1
            self.halted = True
            event = {"seq": seq, "kind": "exc", "vector": 18, "error_code": 0, "has_error": False,
                     "saved_eip": start_eip, "reason": f"bus error at {exc}"}
            self.events.append(event)
            return event
        trace_eip = meta.get("trace_eip", self.eip if ins["mnemonic"] == "HLT" else start_eip)
        event = {
            "seq": seq, "kind": "commit", "eip": trace_eip, "next_eip": self.eip,
            "instr": "".join(f"{b:02x}" for b in ins["raw"]), "len": len(ins["raw"]),
            "mnemonic": ins["mnemonic"], "gpr": [m1_ref._hex(v) for v in self.regs],
            "eflags": m1_ref._hex(self.eflags), "eflags_mask": m1_ref._hex(self.last_eflags_mask),
            "rep": int(meta.get("rep", 0)), "iter_last": int(meta.get("iter_last", 0)),
        }
        self.events.append(event)
        return event


def canonical_trace_events(events: list[dict[str, Any]]) -> list[dict[str, Any]]:
    out: list[dict[str, Any]] = []
    for ev in events:
        if ev["kind"] == "commit":
            out.append({k: ev[k] for k in ("seq", "kind", "eip", "instr", "len", "gpr", "eflags",
                                           "eflags_mask", "rep", "iter_last")})
        else:
            out.append({k: ev[k] for k in ("seq", "kind", "vector", "error_code", "has_error", "saved_eip")})
    return out


def expected_record(image_path: Path, max_steps: int = 20000) -> dict[str, Any]:
    image = Path(image_path).read_bytes()
    m = M2Machine()
    m.load_rom(image)
    events = m.run(max_steps=max_steps)
    return {
        "schema": "xianli32-m2-expected/1",
        "image": Path(image_path).name,
        "image_sha256": hashlib.sha256(image).hexdigest(),
        "signature": m.signature(),
        "ram_regions": m.ram_regions(),
        "trace": canonical_trace_events(events),
        "io_trace": m.io_trace,
    }


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: python m2_ref.py <64KB-ROM-image.bin>")
        raise SystemExit(2)
    rec = expected_record(Path(sys.argv[1]))
    print(json.dumps({"schema": rec["schema"], "signature": rec["signature"], "trace": rec["trace"]}, indent=2))
