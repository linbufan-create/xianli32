"""Independent reference interpreter for the Xianli-32 M1 subset.

This is a small, readable golden model written from the Intel SDM encoding
rules and the verification ISA manifest (verification/isa/isa_subset.json).
It does NOT use RTL, QEMU, or any x86 emulator library.

M1 execution model:
  - reset real-mode 16-bit code segment, CS.base=0xFFFF0000, EIP=0xFFF0
  - GPR/EFLAGS updates and memory writes commit atomically per instruction
  - 32-bit operand forms are reached with 0x66; 0x67 selects 32-bit addressing
  - only the subset documented in isa_subset.json is decoded; everything else
    raises #UD (exc_trace vector 6, saved_eip=start EIP, then halted)
  - HLT commits once (trace eip after HLT) and halts

Run standalone self-tests: python verification/ref/test_m1_ref.py
"""

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import x86_flags as xf  # noqa: E402

MASK32 = 0xFFFFFFFF
MAX_INSN_BYTES = 15
ROM_BASE = 0xFFFF0000
ROM_SIZE = 0x10000
RAM_SIZE = 1 << 20

RESET_CS_BASE = 0xFFFF0000
RESET_EIP = 0x0000FFF0
RESET_CR0 = 0x60000010
RESET_EFLAGS = 0x00000002

# EFLAGS selectors used in the trace JSON emitted by the SV testbench.
ARITH_MASK = xf.ALL_FLAGS
LOGICAL_MASK = xf.ALL_FLAGS  # model/RTL deterministic convention: AF written 0
INC_DEC_MASK = xf.ALL_FLAGS  # CF is copied from previous flags, rest updated
REGION_SPECS = ((0x1000, 0x100), (0x7E00, 0x300))

GPR_NAMES = ("EAX", "ECX", "EDX", "EBX", "ESP", "EBP", "ESI", "EDI")
ALU_BASES = {
    0x00: "add", 0x08: "or", 0x10: "adc", 0x18: "sbb",
    0x20: "and", 0x28: "sub", 0x30: "xor", 0x38: "cmp",
}
GROUP1_OPS = ("add", "or", "adc", "sbb", "and", "sub", "xor", "cmp")
JCC_NAMES = ("O", "NO", "B", "NB", "Z", "NZ", "BE", "NBE", "S", "NS", "P", "NP", "L", "GE", "LE", "G")


class UD(Exception):
    """Undefined/unsupported encoding: #UD, saved_eip = instruction start."""


class MC(Exception):
    """Bus error: #MC vector 18, saved_eip = instruction start."""


def _sign_extend(value: int, bits: int) -> int:
    sign = 1 << (bits - 1)
    return (value & (sign - 1)) - (value & sign) if (value & sign) else value


def _signed32(v: int) -> int:
    return v - 0x100000000 if v & 0x80000000 else v


def _hex(v: int, digits: int = 8) -> str:
    return f"0x{v & 0xFFFFFFFF:08X}"


class Reader:
    """Bounded instruction-byte reader (max 15 bytes, wraps EIP at 32 bits)."""

    def __init__(self, machine: "Machine") -> None:
        self.m = machine
        self.pos = 0

    def byte(self) -> int:
        if self.pos >= MAX_INSN_BYTES:
            raise UD("instruction exceeds 15 bytes")
        b = self.m._fetch_code_byte((self.m.cs_base + self.m.eip + self.pos) & MASK32)
        self.pos += 1
        return b

    def take(self, n: int) -> list[int]:
        if self.pos + n > MAX_INSN_BYTES:
            raise UD("instruction exceeds 15 bytes")
        return [self.byte() for _ in range(n)]

    def u8(self) -> int:
        return self.take(1)[0]

    def u16(self) -> int:
        b = self.take(2)
        return b[0] | (b[1] << 8)

    def u32(self) -> int:
        b = self.take(4)
        return b[0] | (b[1] << 8) | (b[2] << 16) | (b[3] << 24)

    def s8(self) -> int:
        return _sign_extend(self.u8(), 8)

    def s16(self) -> int:
        return _sign_extend(self.u16(), 16)

    def s32(self) -> int:
        return _sign_extend(self.u32(), 32)


class Machine:
    def __init__(self) -> None:
        self.ram = bytearray(RAM_SIZE)
        self.rom = bytearray(ROM_SIZE)
        self.regs: list[int] = [0] * 8  # order in xianli32_pkg / trace: EAX,ECX,EDX,EBX,ESP,EBP,ESI,EDI
        self.eip = RESET_EIP
        self.eflags = RESET_EFLAGS
        self.cr0 = RESET_CR0
        self.cr2 = 0
        self.cr3 = 0
        self.cs_base = RESET_CS_BASE
        self.ss_base = 0
        self.ds_base = 0
        self.es_base = 0
        self.fs_base = 0
        self.gs_base = 0
        self.halted = False
        self.ud_count = 0
        self.mc_count = 0
        self.events: list[dict[str, Any]] = []

    # ------------------------------------------------------------------ memory
    def load_rom(self, image: bytes | bytearray | Path | str) -> None:
        if isinstance(image, (str, Path)):
            image = Path(image).read_bytes()
        if len(image) != ROM_SIZE:
            raise ValueError(f"M1 ROM image must be exactly {ROM_SIZE} bytes, got {len(image)}")
        self.rom[:] = image

    def _fetch_code_byte(self, linear: int) -> int:
        linear &= MASK32
        if linear >= ROM_BASE:
            return self.rom[linear - ROM_BASE]
        if linear < len(self.ram):
            return self.ram[linear]
        raise MC(_hex(linear))

    def _read_linear(self, linear: int, nbytes: int) -> bytes:
        out = bytearray()
        for i in range(nbytes):
            a = (linear + i) & MASK32
            if a >= ROM_BASE:
                out.append(self.rom[a - ROM_BASE])
            elif a < len(self.ram):
                out.append(self.ram[a])
            else:
                raise MC(_hex(a))
        return bytes(out)

    def _write_linear(self, linear: int, data: bytes) -> None:
        for i, b in enumerate(data):
            a = (linear + i) & MASK32
            if a < len(self.ram):
                self.ram[a] = b
            else:
                raise MC(_hex(a))

    def read_mem(self, linear: int, nbytes: int) -> int:
        data = self._read_linear(linear & MASK32, nbytes)
        return int.from_bytes(data, "little")

    def write_mem(self, linear: int, nbytes: int, value: int) -> None:
        self._write_linear(linear & MASK32, (value & ((1 << (8 * nbytes)) - 1)).to_bytes(nbytes, "little"))

    def _read_reg(self, idx: int, bits: int) -> int:
        if bits == 32:
            return self.regs[idx] & MASK32
        if bits == 8:
            if idx < 4:
                return self.regs[idx] & 0xFF
            return (self.regs[idx - 4] >> 8) & 0xFF
        raise ValueError(f"unsupported register width {bits}")

    def _write_reg(self, idx: int, bits: int, value: int) -> None:
        if bits == 32:
            self.regs[idx] = value & MASK32
            return
        if bits == 8:
            if idx < 4:
                self.regs[idx] = (self.regs[idx] & 0xFFFFFF00) | (value & 0xFF)
            else:
                self.regs[idx - 4] = (self.regs[idx - 4] & 0xFFFF00FF) | ((value & 0xFF) << 8)
            return
        raise ValueError(f"unsupported register width {bits}")

    # ------------------------------------------------------------- instruction
    def _decode(self) -> dict[str, Any]:
        r = Reader(self)
        start_pos = 0
        p66 = False
        p67 = False
        while True:
            b = r.byte()
            if b == 0x66:
                if p66:
                    raise UD("duplicate 0x66")
                p66 = True
                start_pos = r.pos
                continue
            if b == 0x67:
                if p67:
                    raise UD("duplicate 0x67")
                p67 = True
                start_pos = r.pos
                continue
            break
        del start_pos
        op = b
        raw_prefix = r.pos - 1
        op32 = p66  # reset real-mode default operand size is 16; 0x66 -> 32
        addr32 = p67
        end = lambda: r.pos  # noqa: E731
        del end

        def finish(mnemonic: str, **kw: Any) -> dict[str, Any]:
            kw.update(mnemonic=mnemonic, raw=[self._fetch_code_byte((self.cs_base + self.eip + i) & MASK32) for i in range(r.pos)])
            return kw

        def modrm(width: int) -> dict[str, Any]:
            m = r.u8()
            mod, reg, rm = m >> 6, (m >> 3) & 7, m & 7
            if mod == 3:
                return {"is_mem": False, "reg": rm, "regfield": reg, "width": width, "ea": None, "segbase": 0}
            if not addr32:
                # 16-bit ModRM addressing (BX/BP/SI/DI combinations).
                rm16 = rm
                if mod == 0 and rm16 == 6:
                    disp = r.u16()
                    ea = disp
                    seg = self.ds_base
                else:
                    bases = {
                        0: (self.regs[3], self.regs[6]),  # BX + SI
                        1: (self.regs[3], self.regs[7]),  # BX + DI
                        2: (self.regs[5], self.regs[6]),  # BP + SI
                        3: (self.regs[5], self.regs[7]),  # BP + DI
                        4: (self.regs[6], 0),             # SI
                        5: (self.regs[7], 0),             # DI
                        6: (self.regs[5], 0),             # BP
                        7: (self.regs[3], 0),             # BX
                    }
                    base, index = bases[rm16]
                    if mod == 0:
                        disp = 0
                    elif mod == 1:
                        disp = r.s8()
                    else:
                        disp = r.u16()
                    ea = (base + index + disp) & 0xFFFF
                    seg = self.ss_base if rm16 in (2, 3, 6) else self.ds_base
                return {"is_mem": True, "regfield": reg, "width": width, "ea": (seg + ea) & MASK32, "segbase": seg}

            # 32-bit ModRM/SIB addressing.
            if mod == 0 and rm == 5:
                ea = r.u32()
                seg = self.ds_base
            else:
                seg = self.ss_base if rm in (4, 5) else self.ds_base
                base_val = self.regs[rm]
                index_val = 0
                scale = 1
                if rm == 4:
                    sib = r.u8()
                    scale = 1 << (sib >> 6)
                    idx = (sib >> 3) & 7
                    base = sib & 7
                    index_val = 0 if idx == 4 else self.regs[idx]
                    if mod == 0 and base == 5:
                        base_val = 0
                        seg = self.ds_base
                    else:
                        base_val = self.regs[base]
                        seg = self.ss_base if base in (4, 5) else self.ds_base
                if mod == 0:
                    disp = 0
                elif mod == 1:
                    disp = r.s8()
                else:
                    disp = r.u32()
                ea = (base_val + index_val * scale + disp) & MASK32
            return {"is_mem": True, "regfield": reg, "width": width, "ea": ea, "segbase": seg}

        # ---- prefix-only / simple opcodes ---------------------------------
        if op in (0x90, 0xF4):
            if p66 or p67:
                raise UD("prefix on NOP/HLT")
            return finish("NOP" if op == 0x90 else "HLT")

        # ---- MOV immediates / r/m -----------------------------------------
        if 0xB0 <= op <= 0xB7:
            if p66:
                raise UD("66 prefix on MOV r8,imm8 not in M1 forms")
            return finish("MOV", kind="mov_r_imm", width=8, reg=op - 0xB0, imm=r.u8())
        if 0xB8 <= op <= 0xBF:
            if not op32:
                raise UD("16-bit MOV r16,imm16 is M2")
            return finish("MOV", kind="mov_r_imm", width=32, reg=op - 0xB8, imm=r.u32())
        if op in (0x88, 0x89, 0x8A, 0x8B):
            width = 8 if op in (0x88, 0x8A) else 32
            if width == 32 and not op32:
                raise UD("16-bit MOV r/m16 is M2")
            if width == 8 and p66:
                pass  # operand-size prefix is ignored for byte operations
            rm = modrm(width)
            to_rm = op in (0x88, 0x89)
            return finish("MOV", kind="mov_to_rm" if to_rm else "mov_to_reg", width=width,
                          rm=rm, reg=rm["regfield"])
        if op in (0xC6, 0xC7):
            width = 8 if op == 0xC6 else 32
            if width == 32 and not op32:
                raise UD("16-bit MOV r/m16,imm16 is M2")
            rm = modrm(width)
            if rm["regfield"] != 0:
                raise UD("MOV immediate /digit must be 0")
            imm = r.u8() if width == 8 else r.u32()
            return finish("MOV", kind="mov_rm_imm", width=width, rm=rm, imm=imm)

        # ---- ALU binary opcodes --------------------------------------------
        if (op & 0xF8) in ALU_BASES and (op & 7) <= 5:
            low = op & 7
            name = ALU_BASES[op & 0xF8]
            needs32 = low in (1, 3, 5)
            if needs32 and not op32:
                raise UD("16-bit ALU form is M2")
            if low in (0, 1):
                width = 8 if low == 0 else 32
                rm = modrm(width)
                return finish(name.upper(), kind="alu_rm_reg", width=width, rm=rm, reg=rm["regfield"])
            if low in (2, 3):
                width = 8 if low == 2 else 32
                rm = modrm(width)
                return finish(name.upper(), kind="alu_reg_rm", width=width, rm=rm, reg=rm["regfield"])
            width = 8 if low == 4 else 32
            imm = r.u8() if width == 8 else r.u32()
            return finish(name.upper(), kind="alu_acc_imm", width=width, reg=0, imm=imm)

        if op in (0x80, 0x81, 0x83):
            width = 8 if op == 0x80 else 32
            if op in (0x81, 0x83) and not op32:
                raise UD("16-bit group1 form is M2")
            rm = modrm(width)
            aluop = rm["regfield"]
            name = GROUP1_OPS[aluop]
            if op == 0x80:
                imm = r.u8()
            elif op == 0x81:
                imm = r.u32()
            else:
                imm = r.s8() & MASK32
            return finish(name.upper(), kind="alu_rm_imm", width=width, rm=rm, imm=imm)

        if op in (0x84, 0x85):
            width = 8 if op == 0x84 else 32
            if width == 32 and not op32:
                raise UD("16-bit TEST r/m16 is M2")
            rm = modrm(width)
            return finish("TEST", kind="test_rm_reg", width=width, rm=rm, reg=rm["regfield"])
        if op in (0xA8, 0xA9):
            width = 8 if op == 0xA8 else 32
            if width == 32 and not op32:
                raise UD("16-bit TEST eAX is M2")
            imm = r.u8() if width == 8 else r.u32()
            return finish("TEST", kind="test_acc_imm", width=width, reg=0, imm=imm)

        if op in (0xF6, 0xF7):
            width = 8 if op == 0xF6 else 32
            if width == 32 and not op32:
                raise UD("16-bit F7 group is M2")
            rm = modrm(width)
            sub = rm["regfield"]
            if sub == 0:
                imm = r.u8() if width == 8 else r.u32()
                return finish("TEST", kind="test_rm_imm", width=width, rm=rm, imm=imm)
            if sub == 2:
                return finish("NOT", kind="unary", width=width, rm=rm)
            if sub == 3:
                return finish("NEG", kind="unary", width=width, rm=rm)
            raise UD("F6/F7 /digit not in M1 subset (MUL/DIV are M2)")

        if op in (0xFE, 0xFF):
            width = 8 if op == 0xFE else 32
            if width == 32 and not op32:
                raise UD("16-bit FF group is M2")
            rm = modrm(width)
            sub = rm["regfield"]
            if sub == 0:
                return finish("INC", kind="unary", width=width, rm=rm)
            if sub == 1:
                return finish("DEC", kind="unary", width=width, rm=rm)
            raise UD("FE/FF /digit not in M1 subset")

        # ---- short one-byte INC/DEC reg (32-bit with 66) -------------------
        if 0x40 <= op <= 0x47:
            if not op32:
                raise UD("16-bit INC r16 short form is M2")
            return finish("INC", kind="reg_unary", width=32, reg=op - 0x40)
        if 0x48 <= op <= 0x4F:
            if not op32:
                raise UD("16-bit DEC r16 short form is M2")
            return finish("DEC", kind="reg_unary", width=32, reg=op - 0x48)

        # ---- stack ---------------------------------------------------------
        if 0x50 <= op <= 0x57:
            if not op32:
                raise UD("16-bit PUSH r16 is M2")
            return finish("PUSH", kind="push_reg", width=32, reg=op - 0x50)
        if 0x58 <= op <= 0x5F:
            if not op32:
                raise UD("16-bit POP r16 is M2")
            return finish("POP", kind="pop_reg", width=32, reg=op - 0x58)
        if op == 0x68:
            if not op32:
                raise UD("16-bit PUSH imm16 is M2")
            return finish("PUSH", kind="push_imm", width=32, imm=r.u32())
        if op == 0x6A:
            if not op32:
                raise UD("16-bit PUSH imm8 is M2")
            return finish("PUSH", kind="push_imm", width=32, imm=r.s8() & MASK32)

        # ---- control transfer ----------------------------------------------
        if op == 0xEB:
            return finish("JMP", kind="jmp_rel", rel=r.s8(), relbits=8, op32=op32)
        if op == 0xE9:
            rel = r.s32() if op32 else r.s16()
            return finish("JMP", kind="jmp_rel", rel=rel, relbits=32 if op32 else 16, op32=op32)
        if 0x70 <= op <= 0x7F:
            return finish("Jcc", kind="jcc_rel", cond=op & 0xF, rel=r.s8(), relbits=8, op32=op32)
        if op == 0x0F:
            op2 = r.u8()
            if 0x80 <= op2 <= 0x8F:
                rel = r.u32() if op32 else r.s16()
                if op32 and rel & 0x80000000:
                    rel -= 0x100000000
                return finish("Jcc", kind="jcc_rel", cond=op2 & 0xF, rel=rel,
                              relbits=32 if op32 else 16, op32=op32)
            raise UD("0F opcode not in M1 subset")
        if op == 0xE8:
            if not op32:
                raise UD("16-bit CALL rel16 is M2")
            return finish("CALL", kind="call_rel", rel=r.s32(), relbits=32, op32=True)
        if op in (0xC2, 0xC3):
            if not op32:
                raise UD("16-bit RET near is M2")
            imm = r.u16() if op == 0xC2 else 0
            return finish("RET", kind="ret", imm=imm)
        raise UD(f"unsupported opcode 0x{op:02X}")

    # Helper with explicit signed32 extraction for Reader (keeps class tidy).
    def _unused(self) -> None:  # pragma: no cover
        pass

    def _read_rm(self, rm: dict[str, Any]) -> int:
        width = rm["width"]
        nbytes = width // 8
        if rm["is_mem"]:
            return self.read_mem(rm["ea"], nbytes)
        return self._read_reg(rm["reg"], width)

    def _write_rm(self, rm: dict[str, Any], value: int) -> None:
        width = rm["width"]
        nbytes = width // 8
        if rm["is_mem"]:
            self.write_mem(rm["ea"], nbytes, value)
        else:
            self._write_reg(rm["reg"], width, value)

    def _push32(self, value: int) -> None:
        esp = (self.regs[4] - 4) & MASK32
        self.write_mem((self.ss_base + esp) & MASK32, 4, value)
        self.regs[4] = esp

    def _pop32(self) -> int:
        esp = self.regs[4]
        value = self.read_mem((self.ss_base + esp) & MASK32, 4)
        self.regs[4] = (esp + 4) & MASK32
        return value

    def _flags_obj(self) -> xf.Flags:
        return xf.Flags.from_bits(self.eflags)

    def _set_flags(self, flags: xf.Flags, mask: int) -> None:
        self.eflags = xf.eflags_from_flags(self.eflags, flags, mask)

    def _condition(self, cond: int) -> bool:
        f = self._flags_obj()
        return {
            0x0: bool(f.of), 0x1: not f.of,
            0x2: bool(f.cf), 0x3: not f.cf,
            0x4: bool(f.zf), 0x5: not f.zf,
            0x6: bool(f.cf or f.zf), 0x7: not (f.cf or f.zf),
            0x8: bool(f.sf), 0x9: not f.sf,
            0xA: bool(f.pf), 0xB: not f.pf,
            0xC: bool(f.sf != f.of), 0xD: f.sf == f.of,
            0xE: bool(f.zf or (f.sf != f.of)), 0xF: (not f.zf) and (f.sf == f.of),
        }[cond]

    def _alu_apply(self, name: str, a: int, b: int, width: int) -> tuple[int | None, xf.Flags | None, int]:
        """Return (result_or_None, new_flags_or_None, write_mask)."""
        prev = self._flags_obj()
        lower = name.lower()
        if lower in ("add", "adc", "sub", "sbb"):
            if lower == "add":
                r, f = xf.add(a, b, width)
            elif lower == "adc":
                r, f = xf.adc(a, b, prev.cf, width)
            elif lower == "sub":
                r, f = xf.sub(a, b, width)
            else:
                r, f = xf.sbb(a, b, prev.cf, width)
            return r, f, ARITH_MASK
        if lower in ("and", "or", "xor"):
            fn = {"and": xf.and_, "or": xf.or_, "xor": xf.xor}[lower]
            r, f = fn(a, b, width)
            return r, f, LOGICAL_MASK
        if lower == "cmp":
            return None, xf.cmp(a, b, width), ARITH_MASK
        if lower == "test":
            return None, xf.test(a, b, width), LOGICAL_MASK
        if lower == "neg":
            r, f = xf.neg(a, width)
            return r, f, ARITH_MASK
        if lower == "inc":
            r, f = xf.inc(a, prev.cf, width)
            return r, f, INC_DEC_MASK
        if lower == "dec":
            r, f = xf.dec(a, prev.cf, width)
            return r, f, INC_DEC_MASK
        if lower == "not":
            return (~a) & ((1 << width) - 1), None, 0
        raise ValueError(name)

    def _execute(self, ins: dict[str, Any]) -> None:
        mn = ins["mnemonic"]
        kind = ins.get("kind")
        width = ins.get("width", 32)
        next_ip = (self.eip + len(ins["raw"])) & MASK32

        if mn == "NOP":
            self.eip = next_ip
            return
        if mn == "HLT":
            self.eip = next_ip
            self.halted = True
            return
        if mn == "MOV":
            if kind == "mov_r_imm":
                self._write_reg(ins["reg"], width, ins["imm"])
            elif kind == "mov_to_rm":  # 88/89: register -> r/m
                val = self._read_reg(ins["reg"], width)
                self._write_rm(ins["rm"], val)
            elif kind == "mov_to_reg":  # 8A/8B: r/m -> register
                val = self._read_rm(ins["rm"])
                self._write_reg(ins["reg"], width, val)
            elif kind == "mov_rm_imm":
                self._write_rm(ins["rm"], ins["imm"])
            else:
                raise ValueError(kind)
            self.eip = next_ip
            return
        if mn in ("ADD", "ADC", "SUB", "SBB", "AND", "OR", "XOR", "CMP", "TEST"):
            if kind in ("alu_rm_reg", "test_rm_reg"):
                dst = self._read_rm(ins["rm"])
                src = self._read_reg(ins["reg"], width)
                result, flags, mask = self._alu_apply(mn, dst, src, width)
                assert flags is not None
                self._set_flags(flags, mask)
                if result is not None:
                    self._write_rm(ins["rm"], result)
            elif kind == "test_rm_imm":
                dst = self._read_rm(ins["rm"])
                result, flags, mask = self._alu_apply(mn, dst, ins["imm"], width)
                assert flags is not None and result is None
                self._set_flags(flags, mask)
            elif kind in ("alu_reg_rm",):
                dst = self._read_reg(ins["reg"], width)
                src = self._read_rm(ins["rm"])
                result, flags, mask = self._alu_apply(mn, dst, src, width)
                assert flags is not None and result is not None
                self._set_flags(flags, mask)
                self._write_reg(ins["reg"], width, result)
            elif kind in ("alu_acc_imm", "test_acc_imm"):
                dst = self._read_reg(0, width)
                result, flags, mask = self._alu_apply(mn, dst, ins["imm"], width)
                assert flags is not None
                self._set_flags(flags, mask)
                if result is not None:
                    self._write_reg(0, width, result)
            elif kind == "alu_rm_imm":
                dst = self._read_rm(ins["rm"])
                result, flags, mask = self._alu_apply(mn, dst, ins["imm"], width)
                assert flags is not None
                self._set_flags(flags, mask)
                if result is not None:
                    self._write_rm(ins["rm"], result)
            elif kind == "alu_rm_reg":
                raise AssertionError("handled above")
            else:
                raise ValueError(kind)
            self.eip = next_ip
            return
        if mn in ("INC", "DEC", "NEG", "NOT"):
            if kind == "unary":
                dst = self._read_rm(ins["rm"])
                result, flags, mask = self._alu_apply(mn, dst, 0, width)
                if flags is not None:
                    self._set_flags(flags, mask)
                assert result is not None
                self._write_rm(ins["rm"], result)
            elif kind == "reg_unary":
                dst = self._read_reg(ins["reg"], width)
                result, flags, mask = self._alu_apply(mn, dst, 0, width)
                if flags is not None:
                    self._set_flags(flags, mask)
                assert result is not None
                self._write_reg(ins["reg"], width, result)
            else:
                raise ValueError(kind)
            self.eip = next_ip
            return
        if mn == "JMP":
            mask = MASK32 if ins["op32"] else 0xFFFF
            self.eip = (next_ip + ins["rel"]) & mask
            return
        if mn == "Jcc":
            if self._condition(ins["cond"]):
                mask = MASK32 if ins["op32"] else 0xFFFF
                self.eip = (next_ip + ins["rel"]) & mask
            else:
                self.eip = next_ip
            return
        if mn == "CALL":
            self._push32(next_ip)
            self.eip = (next_ip + ins["rel"]) & MASK32
            return
        if mn == "RET":
            self.eip = self._pop32()
            if ins["imm"]:
                self.regs[4] = (self.regs[4] + ins["imm"]) & MASK32
            return
        if mn == "PUSH":
            if kind == "push_reg":
                value = self._read_reg(ins["reg"], 32)
            elif kind == "push_imm":
                value = ins["imm"] & MASK32
            else:
                raise ValueError(kind)
            self._push32(value)
            self.eip = next_ip
            return
        if mn == "POP":
            if kind != "pop_reg":
                raise ValueError(kind)
            value = self._pop32()
            self._write_reg(ins["reg"], 32, value)
            self.eip = next_ip
            return
        raise ValueError(f"unhandled mnemonic {mn}/{kind}")

    # ------------------------------------------------------------------- step
    def step(self) -> dict[str, Any] | None:
        if self.halted:
            return None
        start_eip = self.eip
        seq = len(self.events)
        try:
            ins = self._decode()
            self._execute(ins)
        except UD as exc:
            self.ud_count += 1
            self.halted = True
            event = {"seq": seq, "kind": "exc", "vector": 6, "error_code": 0, "has_error": False,
                     "saved_eip": start_eip, "reason": str(exc)}
            self.events.append(event)
            return event
        except MC as exc:
            self.mc_count += 1
            self.halted = True
            event = {"seq": seq, "kind": "exc", "vector": 18, "error_code": 0, "has_error": False,
                     "saved_eip": start_eip, "reason": f"bus error at {exc}"}
            self.events.append(event)
            return event
        # HLT trace eip is the next instruction; ordinary commits use start EIP.
        trace_eip = self.eip if ins["mnemonic"] == "HLT" else start_eip
        event = {
            "seq": seq,
            "kind": "commit",
            "eip": trace_eip,
            "next_eip": self.eip,
            "instr": "".join(f"{b:02x}" for b in ins["raw"]),
            "len": len(ins["raw"]),
            "mnemonic": ins["mnemonic"],
            "gpr": [_hex(v) for v in self.regs],
            "eflags": _hex(self.eflags),
        }
        self.events.append(event)
        return event

    def run(self, max_steps: int = 20000) -> list[dict[str, Any]]:
        events: list[dict[str, Any]] = []
        while not self.halted:
            if len(events) >= max_steps:
                raise RuntimeError(f"program did not halt within {max_steps} instructions")
            ev = self.step()
            assert ev is not None
            events.append(ev)
        return events

    # ------------------------------------------------------------- signatures
    def ram_region_hex(self, addr: int, length: int) -> str:
        return self.ram[addr:addr + length].hex()

    def ram_regions(self) -> list[dict[str, Any]]:
        return [{"addr": addr, "length": length, "hex": self.ram_region_hex(addr, length)}
                for addr, length in REGION_SPECS]

    def signature(self) -> dict[str, Any]:
        return {
            "halted": self.halted,
            "gpr": [_hex(v) for v in self.regs],
            "eip": _hex(self.eip),
            "eflags": _hex(self.eflags),
            "cr0": _hex(self.cr0),
            "cr2": _hex(self.cr2),
            "cr3": _hex(self.cr3),
            "cs_base": _hex(self.cs_base),
            "ss_base": _hex(self.ss_base),
            "ud_count": self.ud_count,
            "mc_count": self.mc_count,
        }


def canonical_trace_events(events: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Fields compared against RTL trace for the M1 subset."""
    out: list[dict[str, Any]] = []
    for ev in events:
        if ev["kind"] == "commit":
            out.append({k: ev[k] for k in ("seq", "kind", "eip", "instr", "len", "gpr", "eflags")})
        else:
            out.append({k: ev[k] for k in ("seq", "kind", "vector", "error_code", "has_error", "saved_eip")})
    return out


def expected_record(image_path: Path, max_steps: int = 20000) -> dict[str, Any]:
    image = image_path.read_bytes()
    m = Machine()
    m.load_rom(image)
    events = m.run(max_steps=max_steps)
    return {
        "schema": "xianli32-m1-expected/1",
        "image": image_path.name,
        "image_sha256": hashlib.sha256(image).hexdigest(),
        "signature": m.signature(),
        "ram_regions": m.ram_regions(),
        "trace": canonical_trace_events(events),
    }


def trace_sha256(events: list[dict[str, Any]]) -> str:
    blob = json.dumps(canonical_trace_events(events), sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(blob).hexdigest()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: python m1_ref.py <64KB-ROM-image.bin>")
        raise SystemExit(2)
    rec = expected_record(Path(sys.argv[1]))
    print(json.dumps({"signature": rec["signature"], "events": len(rec["trace"])}, indent=2))
